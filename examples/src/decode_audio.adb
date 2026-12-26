with Ada.Command_Line;
with Ada.Directories;
with Ada.Exceptions;
with Ada.Streams.Stream_IO;
with Ada.Text_IO;
with Interfaces;
with Audiolib;
with Audiolib.Buffers;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Readers;

--  Decode any supported input to a WAV file.
--
--     decode_audio INPUT OUTPUT.wav
--     decode_audio --self-test [ORACLE_DIR]   decode generated WAV files and the Vorbis oracle streams, and
--                                             check the WAV files written (ORACLE_DIR: tests/fixtures/oracle)
--
--  Integer samples are written at 16, 24 or 32 bits (the smallest that holds them), float samples as 32-bit
--  IEEE float. More than two channels or more than 16 bits use WAVE_FORMAT_EXTENSIBLE; when every channel
--  has a distinct speaker position the channels are written in the order of the channel mask (as the
--  extensible format requires) and the mask is set, otherwise the mask is 0 and the order is kept.
procedure Decode_Audio is
   use Ada.Text_IO;
   use Interfaces;
   use type Audiolib.Status_Code;
   use type Audiolib.Byte_Offset;
   use type Audiolib.Frame_Count;
   use type Audiolib.Descriptions.Sample_Kind;
   use type Audiolib.Descriptions.Speaker_Position;
   use type Audiolib.Buffers.Output_Layout;
   use type Audiolib.Byte_Array;
   package Desc renames Audiolib.Descriptions;
   package Buffers renames Audiolib.Buffers;

   subtype Byte_Array is Audiolib.Byte_Array;

   --  The largest data chunk a RIFF file can describe after its headers.
   Max_Data : constant Long_Long_Integer := 2 ** 32 - 1 - 80;

   type Channel_Order is array (Audiolib.Channel_Index) of Audiolib.Channel_Index;

   --  The output order (Order (K) is the input channel written K-th) and the channel mask.
   procedure Order_Of (Info : Desc.Description; Order : out Channel_Order; Mask : out Unsigned_32) is
      Count : Natural := 0;
   begin
      Order := [for K in Audiolib.Channel_Index => K];
      Mask := 0;
      for C in 1 .. Info.Channels loop
         declare
            P : constant Desc.Speaker_Position := Info.Positions (C);
         begin
            if P in Desc.Mono | Desc.Unassigned
              or else (Mask and Shift_Left (1, Desc.Speaker_Position'Pos (P))) /= 0
            then
               Mask := 0;
               return;
            end if;
            Mask := Mask or Shift_Left (1, Desc.Speaker_Position'Pos (P));
         end;
      end loop;
      for P in Desc.Speaker_Position range Desc.Front_Left .. Desc.Top_Back_Right loop
         for C in 1 .. Info.Channels loop
            if Info.Positions (C) = P then
               Count := Count + 1;
               Order (Count) := C;
            end if;
         end loop;
      end loop;
   end Order_Of;

   procedure Put_16 (Into : in out Byte_Array; At_Byte : Audiolib.Byte_Offset; Value : Natural) is
   begin
      Into (At_Byte) := Audiolib.Byte (Value mod 256);
      Into (At_Byte + 1) := Audiolib.Byte (Value / 256);
   end Put_16;

   procedure Put_32 (Into : in out Byte_Array; At_Byte : Audiolib.Byte_Offset; Value : Unsigned_32) is
   begin
      for K in 0 .. 3 loop
         Into (At_Byte + Audiolib.Byte_Offset (K)) := Audiolib.Byte (Shift_Right (Value, 8 * K) and 16#FF#);
      end loop;
   end Put_32;

   procedure Put_Text (Into : in out Byte_Array; At_Byte : Audiolib.Byte_Offset; Text : String) is
   begin
      for K in Text'Range loop
         Into (At_Byte + Audiolib.Byte_Offset (K - Text'First)) := Character'Pos (Text (K));
      end loop;
   end Put_Text;

   --  The WAV header for Data_Bytes of samples: 44 bytes, or 68 for the extensible format.
   function Header
     (Channels : Positive; Rate : Positive; Layout : Buffers.Output_Layout; Mask : Unsigned_32;
      Data_Bytes : Unsigned_32) return Byte_Array
   is
      Extensible : constant Boolean := Channels > 2 or else Layout in Buffers.Signed_24 | Buffers.Signed_32;
      Width      : constant Positive := Buffers.Sample_Bytes (Layout);
      Float      : constant Boolean := Layout = Buffers.Float_32;
      Result     : Byte_Array (1 .. (if Extensible then 68 else 44)) := [others => 0];
      Fmt_Size   : constant Natural := (if Extensible then 40 else 16);
      Data_At    : constant Audiolib.Byte_Offset := 21 + Audiolib.Byte_Offset (Fmt_Size);
   begin
      Put_Text (Result, 1, "RIFF");
      Put_32 (Result, 5, Unsigned_32 (Result'Length - 8) + Data_Bytes + (Data_Bytes mod 2));
      Put_Text (Result, 9, "WAVEfmt ");
      Put_32 (Result, 17, Unsigned_32 (Fmt_Size));
      Put_16 (Result, 21, (if Extensible then 16#FFFE# elsif Float then 3 else 1));
      Put_16 (Result, 23, Channels);
      Put_32 (Result, 25, Unsigned_32 (Rate));
      Put_32 (Result, 29, Unsigned_32 (Rate) * Unsigned_32 (Channels * Width));
      Put_16 (Result, 33, Channels * Width);
      Put_16 (Result, 35, 8 * Width);
      if Extensible then
         Put_16 (Result, 37, 22);
         Put_16 (Result, 39, 8 * Width);
         Put_32 (Result, 41, Mask);
         --  The subformat GUID: 0000000X-0000-0010-8000-00AA00389B71, X = 1 (PCM) or 3 (IEEE float).
         Put_32 (Result, 45, (if Float then 3 else 1));
         Put_32 (Result, 49, 16#0010_0000#);
         Put_32 (Result, 53, 16#AA00_0080#);
         Put_32 (Result, 57, 16#719B_3800#);
      end if;
      Put_Text (Result, Data_At, "data");
      Put_32 (Result, Data_At + 4, Data_Bytes);
      return Result;
   end Header;

   --  Decode Input into the WAV file Output. Frames is the number of frames written; Status End_Of_Stream on
   --  success, otherwise the status that stopped it.
   procedure Convert (Input, Output : String; Frames : out Audiolib.Frame_Count; Status : out Audiolib.Status_Code) is
      use Ada.Streams.Stream_IO;
      Reader : Audiolib.Readers.Reader;
      Buffer : Buffers.Buffer;
      File   : Ada.Streams.Stream_IO.File_Type;
   begin
      Frames := 0;
      Reader.Open_File (Input, Status);
      if Status /= Audiolib.Ok then
         Put_Line ("decode_audio: " & Input & ": " & Audiolib.Status_Image (Status));
         for I in 1 .. Reader.Diagnostics.Count loop
            Put_Line ("  " & Audiolib.Diagnostics.Code_Image (Reader.Diagnostics.Items (I).Code) & ": "
                      & Audiolib.Diagnostics.Detail_Text (Reader.Diagnostics.Items (I)));
         end loop;
         return;
      end if;
      declare
         Info     : constant Desc.Description := Reader.Description;
         Layout   : constant Buffers.Output_Layout :=
           (if Info.Kind = Desc.Float_Samples then Buffers.Float_32
            elsif Info.Bits_Per_Sample <= 16 then Buffers.Signed_16
            elsif Info.Bits_Per_Sample <= 24 then Buffers.Signed_24
            else Buffers.Signed_32);
         Width    : constant Audiolib.Byte_Offset := Audiolib.Byte_Offset (Buffers.Sample_Bytes (Layout));
         Channels : constant Positive := Info.Channels;
         Order    : Channel_Order;
         Mask     : Unsigned_32;
         Written  : Long_Long_Integer := 0;
      begin
         Order_Of (Info, Order, Mask);
         Create (File, Out_File, Output);
         Write (File, Header (Channels, Info.Sample_Rate, Layout, Mask, 0));
         loop
            Reader.Read (Buffer, 16_384, Status);
            exit when Status /= Audiolib.Ok;
            declare
               Plain : Byte_Array (1 .. Audiolib.Byte_Offset (Buffer.Interleaved_Bytes (Layout)));
               Out_B : Byte_Array (Plain'Range);
               Frame : constant Audiolib.Byte_Offset := Width * Audiolib.Byte_Offset (Channels);
            begin
               Buffer.Interleave (Layout, Plain);
               for F in 0 .. Audiolib.Byte_Offset (Buffer.Frames) - 1 loop
                  for K in 1 .. Channels loop
                     declare
                        From : constant Audiolib.Byte_Offset :=
                          1 + F * Frame + Audiolib.Byte_Offset (Order (K) - 1) * Width;
                        To   : constant Audiolib.Byte_Offset := 1 + F * Frame + Audiolib.Byte_Offset (K - 1) * Width;
                     begin
                        Out_B (To .. To + Width - 1) := Plain (From .. From + Width - 1);
                     end;
                  end loop;
               end loop;
               if Written + Out_B'Length > Max_Data then
                  Put_Line ("decode_audio: the output would exceed the 4 GiB a WAV file can describe");
                  Status := Audiolib.Over_Limit;
                  Close (File);
                  return;
               end if;
               Write (File, Out_B);
               Written := Written + Out_B'Length;
               Frames := Frames + Audiolib.Frame_Count (Buffer.Frames);
            end;
         end loop;
         if Written mod 2 = 1 then
            Write (File, Byte_Array'(1 => 0));
         end if;
         --  The sizes, now that they are known.
         Set_Index (File, 1);
         Write (File, Header (Channels, Info.Sample_Rate, Layout, Mask, Unsigned_32 (Written)));
         Close (File);
         if Status /= Audiolib.End_Of_Stream then
            Put_Line ("decode_audio: " & Input & " stopped: " & Audiolib.Status_Image (Status));
         end if;
      end;
   end Convert;

   ---------------------------------------------------------------------------------------------------------------
   --  The self-test.

   Failures : Natural := 0;

   procedure Expect (Condition : Boolean; What : String) is
   begin
      if not Condition then
         Put_Line ("decode_audio: self-test failed: " & What);
         Failures := Failures + 1;
      end if;
   end Expect;

   function Load (Path : String) return Byte_Array is
      use Ada.Streams.Stream_IO;
      File : Ada.Streams.Stream_IO.File_Type;
   begin
      Open (File, In_File, Path);
      declare
         Result : Byte_Array (1 .. Audiolib.Byte_Offset (Size (File)));
         Last   : Audiolib.Byte_Offset;
      begin
         Read (File, Result, Last);
         Close (File);
         return Result (1 .. Last);
      end;
   end Load;

   procedure Store (Path : String; Data : Byte_Array) is
      use Ada.Streams.Stream_IO;
      File : Ada.Streams.Stream_IO.File_Type;
   begin
      Create (File, Out_File, Path);
      Write (File, Data);
      Close (File);
   end Store;

   Scratch : constant String := Ada.Directories.Current_Directory;

   --  A generated WAV file of a pseudo-random signal: integer samples of Bits, mask 0 (order kept).
   function Generated (Channels : Positive; Bits : Positive; Frames : Natural) return Byte_Array is
      Width : constant Positive := Bits / 8;
      Data  : Byte_Array (1 .. Audiolib.Byte_Offset (Frames * Channels * Width));
      Seed  : Unsigned_32 := 2_463_534_242;
      Layout : constant Buffers.Output_Layout :=
        (case Bits is when 16 => Buffers.Signed_16, when 24 => Buffers.Signed_24, when others => Buffers.Signed_32);
   begin
      for K in Data'Range loop
         Seed := Seed xor Shift_Left (Seed, 13);
         Seed := Seed xor Shift_Right (Seed, 17);
         Seed := Seed xor Shift_Left (Seed, 5);
         Data (K) := Audiolib.Byte (Seed and 16#FF#);
      end loop;
      return Header (Channels, 32_000, Layout, 0, Data'Length) & Data
        & (if Data'Length mod 2 = 1 then Byte_Array'(1 => 0) else Byte_Array'(1 .. 0 => 0));
   end Generated;

   --  A generated WAV file decodes to itself.
   procedure Round_Trip (Channels : Positive; Bits : Positive) is
      Input  : constant String := Ada.Directories.Compose (Scratch, "decode_audio_in.wav");
      Output : constant String := Ada.Directories.Compose (Scratch, "decode_audio_out.wav");
      Source : constant Byte_Array := Generated (Channels, Bits, 1_001);
      Frames : Audiolib.Frame_Count;
      Status : Audiolib.Status_Code;
      What   : constant String := Channels'Image & " channels," & Bits'Image & " bits";
   begin
      Store (Input, Source);
      Convert (Input, Output, Frames, Status);
      Expect (Status = Audiolib.End_Of_Stream and then Frames = 1_001, What & ": decodes");
      if Ada.Directories.Exists (Output) then
         Expect (Load (Output) = Source, What & ": the WAV written equals the generated input");
         Ada.Directories.Delete_File (Output);
      end if;
      Ada.Directories.Delete_File (Input);
   end Round_Trip;

   --  An oracle stream decodes to a float WAV file whose samples, in mask order, are within 2**-14 of the
   --  libvorbis oracle (in Vorbis order).
   procedure Oracle (Directory, Name : String) is
      Output   : constant String := Ada.Directories.Compose (Scratch, "decode_audio_oracle.wav");
      PCM      : constant Byte_Array := Load (Directory & "/" & Name & ".s16");
      Frames   : Audiolib.Frame_Count;
      Status   : Audiolib.Status_Code;
      Source   : Audiolib.Readers.Reader;
      Result   : Audiolib.Readers.Reader;
      Buffer   : Buffers.Buffer;
      Worst    : Long_Float := 0.0;
      Position : Natural := 0;
   begin
      Convert (Directory & "/" & Name & ".ogg", Output, Frames, Status);
      Expect (Status = Audiolib.End_Of_Stream, Name & ": decodes");
      Source.Open_File (Directory & "/" & Name & ".ogg", Status);
      Result.Open_File (Output, Status);
      Expect (Status = Audiolib.Ok, Name & ": the WAV written opens");
      if Status /= Audiolib.Ok then
         return;
      end if;
      declare
         In_Info  : constant Desc.Description := Source.Description;
         Out_Info : constant Desc.Description := Result.Description;
         Channels : constant Positive := In_Info.Channels;
         From     : array (1 .. Channels) of Positive := [others => 1];
      begin
         Expect (Out_Info.Channels = Channels and then Out_Info.Sample_Rate = In_Info.Sample_Rate
                 and then Out_Info.Kind = Desc.Float_Samples, Name & ": format");
         Expect (Natural (Frames) = PCM'Length / (2 * Channels) and then Out_Info.Total_Frames = Frames,
                 Name & ": frame count");
         for K in 1 .. Channels loop
            From (K) := K;
            for C in 1 .. Channels loop
               if In_Info.Positions (C) = Out_Info.Positions (K) then
                  From (K) := C;
               end if;
            end loop;
         end loop;
         loop
            Result.Read (Buffer, 4_096, Status);
            exit when Status /= Audiolib.Ok;
            for N in 0 .. Buffer.Frames - 1 loop
               for K in 1 .. Channels loop
                  declare
                     At_Byte : constant Audiolib.Byte_Offset :=
                       PCM'First + Audiolib.Byte_Offset (2 * ((Position + N) * Channels + From (K) - 1));
                     Raw     : constant Integer :=
                       Integer (PCM (At_Byte)) + 256 * Integer (PCM (At_Byte + 1));
                     Value   : constant Long_Float :=
                       Long_Float (if Raw >= 32_768 then Raw - 65_536 else Raw) / 32_767.0;
                  begin
                     Worst := Long_Float'Max (Worst, abs (Buffer.Float_Sample (K, N) - Value));
                  end;
               end loop;
            end loop;
            Position := Position + Buffer.Frames;
         end loop;
         Expect (Position = Natural (Frames) and then Worst <= 2.0 ** (-14),
                 Name & ": within 2**-14 of libvorbis (" & Long_Float'Image (Worst) & ")");
      end;
      Result.Close;
      Ada.Directories.Delete_File (Output);
   end Oracle;

   procedure Self_Test (Directory : String) is
   begin
      Round_Trip (2, 16);
      Round_Trip (1, 24);
      Round_Trip (6, 24);
      Round_Trip (3, 32);
      if not Ada.Directories.Exists (Directory) then
         Expect (False, "the oracle directory " & Directory & " is missing");
      else
         Oracle (Directory, "vorbis_q5_stereo_44100");
         Oracle (Directory, "vorbis_q6_51_48000");
         Oracle (Directory, "vorbis_q4_71_48000");
      end if;
      if Failures > 0 then
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      else
         Put_Line ("decode_audio: self-test passed");
      end if;
   end Self_Test;

   Frames : Audiolib.Frame_Count;
   Status : Audiolib.Status_Code;
   use Ada.Command_Line;
begin
   if Argument_Count >= 1 and then Argument (1) = "--self-test" and then Argument_Count <= 2 then
      Self_Test (if Argument_Count = 2 then Argument (2) else "../tests/fixtures/oracle");
   elsif Argument_Count = 2 and then Argument (1) (Argument (1)'First) /= '-' then
      Convert (Argument (1), Argument (2), Frames, Status);
      if Status = Audiolib.End_Of_Stream then
         Put_Line ("decode_audio:" & Frames'Image & " frames written to " & Argument (2));
      else
         Set_Exit_Status (Failure);
      end if;
   else
      Put_Line ("usage: decode_audio INPUT OUTPUT.wav | --self-test [ORACLE_DIR]");
      Set_Exit_Status (Failure);
   end if;
exception
   when E : Ada.Streams.Stream_IO.Name_Error | Ada.Streams.Stream_IO.Use_Error =>
      Put_Line ("decode_audio: " & Ada.Exceptions.Exception_Message (E));
      Set_Exit_Status (Failure);
end Decode_Audio;
