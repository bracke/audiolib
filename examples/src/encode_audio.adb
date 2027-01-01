with Ada.Command_Line;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Text_IO;
with Audiolib;
with Audiolib.Buffers;
with Audiolib.Descriptions;
with Audiolib.Encoders;
with Audiolib.Readers;

--  Encode any supported input to a FLAC file (without loss, from integer samples) or an AAC file.
--
--     encode_audio INPUT OUTPUT.flac [fast|normal|best]
--     encode_audio INPUT OUTPUT.aac [fast|normal|best]   only where audiolib was built with AAC
--     encode_audio --self-test               encode a generated sound, read the file back and compare
procedure Encode_Audio is
   use Ada.Text_IO;
   use type Audiolib.Status_Code;
   use type Audiolib.Frame_Count;
   use type Audiolib.Byte;
   use type Audiolib.Byte_Offset;
   use type Audiolib.Codec_Id;
   use type Audiolib.Descriptions.Sample_Kind;

   package Encoders renames Audiolib.Encoders;
   package Files renames Ada.Streams.Stream_IO;

   --  A file under way. FLAC: Setup, then every packet; Setup is written again at the end, when it is complete. AAC:
   --  every packet behind a header of its own (ADTS), which repeats what Setup says.
   type Output is limited record
      File  : Files.File_Type;
      Codec : Audiolib.Codec_Id := Audiolib.FLAC;
      Coder : Encoders.Encoder;
   end record;

   procedure Start (Item : in out Output; Path : String; Want : Encoders.Settings; Status : out Audiolib.Status_Code)
   is
   begin
      Item.Coder.Configure (Want, Status);
      Item.Codec := Want.Codec;
      if Status = Audiolib.Ok then
         Files.Create (Item.File, Files.Out_File, Path);
         if Want.Codec = Audiolib.FLAC then
            Files.Write (Item.File, Item.Coder.Setup);
         end if;
      end if;
   end Start;

   procedure Write_Packet (Item : in out Output; Packet : Audiolib.Byte_Array) is
   begin
      if Item.Codec = Audiolib.AAC then
         declare
            Setup : constant Audiolib.Byte_Array := Item.Coder.Setup;
            Size  : constant Natural := Packet'Length + 7;
            Rate  : constant Audiolib.Byte :=
              (Setup (Setup'First) and 7) * 2 + Setup (Setup'First + 1) / 128;
            Form  : constant Audiolib.Byte := (Setup (Setup'First + 1) / 8) and 15;
         begin
            Files.Write (Item.File,
                         [16#FF#, 16#F1#, 64 + Rate * 4 + Form / 4, (Form and 3) * 64 + Audiolib.Byte (Size / 2_048),
                          Audiolib.Byte (Size / 8 mod 256), Audiolib.Byte (Size mod 8 * 32 + 31), 16#FC#]);
         end;
      end if;
      Files.Write (Item.File, Packet);
   end Write_Packet;

   procedure Add (Item : in out Output; Sound : Audiolib.Buffers.Buffer; Status : out Audiolib.Status_Code) is
      procedure Write (Packet : Audiolib.Byte_Array; Frames : Natural) is
         pragma Unreferenced (Frames);
      begin
         Write_Packet (Item, Packet);
      end Write;
   begin
      Item.Coder.Encode (Sound, Write'Access, Status);
   end Add;

   procedure Complete (Item : in out Output; Status : out Audiolib.Status_Code) is
      procedure Write (Packet : Audiolib.Byte_Array; Frames : Natural) is
         pragma Unreferenced (Frames);
      begin
         Write_Packet (Item, Packet);
      end Write;
   begin
      Item.Coder.Finish (Write'Access, Status);
      if Item.Codec = Audiolib.FLAC then
         Files.Set_Index (Item.File, 1);
         Files.Write (Item.File, Item.Coder.Setup);
      end if;
      Files.Close (Item.File);
   end Complete;

   --  Encode Input into the file Path, whose name says which codec. Status is Ok on success.
   procedure Convert
     (Input, Path : String; Effort : Encoders.Effort_Level; Frames : out Audiolib.Frame_Count;
      Status : out Audiolib.Status_Code)
   is
      Reader : Audiolib.Readers.Reader;
      Buffer : Audiolib.Buffers.Buffer;
      Result : Output;
      Codec  : constant Audiolib.Codec_Id :=
        (if Ada.Directories.Extension (Path) = "aac" then Audiolib.AAC else Audiolib.FLAC);
   begin
      Frames := 0;
      Reader.Open_File (Input, Status);
      if Status /= Audiolib.Ok then
         return;
      end if;
      declare
         Info : constant Audiolib.Descriptions.Description := Reader.Description;
      begin
         if Codec = Audiolib.FLAC and then Info.Kind /= Audiolib.Descriptions.Integer_Samples then
            Status := Audiolib.Unsupported_Feature;
            return;
         end if;
         Start (Result, Path,
                (Codec       => Codec,
                 Sample_Rate => Info.Sample_Rate,
                 Channels    => Info.Channels,
                 Positions   => Info.Positions,
                 Bits        => Info.Bits_Per_Sample,
                 Effort      => Effort,
                 others      => <>), Status);
      end;
      if Status /= Audiolib.Ok then
         return;
      end if;
      loop
         Reader.Read (Buffer, 16_384, Status);
         exit when Status /= Audiolib.Ok;
         Add (Result, Buffer, Status);
         exit when Status /= Audiolib.Ok;
      end loop;
      Frames := Result.Coder.Total_Frames;
      declare
         Last : Audiolib.Status_Code;
      begin
         Complete (Result, Last);
         if Status = Audiolib.End_Of_Stream then
            Status := Last;
         end if;
      end;
   end Convert;

   --  A generated sound, written as FLAC, is read back as it was, and as AAC with its length.
   procedure Self_Test is
      Path   : constant String := Ada.Directories.Compose (Ada.Directories.Current_Directory, "encode_audio.flac");
      Small  : constant String := Ada.Directories.Compose (Ada.Directories.Current_Directory, "encode_audio.aac");
      Again  : constant String := Ada.Directories.Compose (Ada.Directories.Current_Directory, "encode_again.flac");
      Length : constant := 30_000;

      function Sample (Channel, Frame : Natural) return Integer is
        ((Frame * (17 + Channel) mod 4_001 - 2_000) * (Frame / 100 mod 7));

      Reader : Audiolib.Readers.Reader;
      Buffer : Audiolib.Buffers.Buffer;
      Status : Audiolib.Status_Code;
      Frames : Audiolib.Frame_Count;
      Seen   : Natural := 0;
      Equal  : Boolean := True;
      WAV    : Audiolib.Byte_Array (1 .. 44 + 4 * Length) :=
        [82, 73, 70, 70, 0, 0, 0, 0, 87, 65, 86, 69, 102, 109, 116, 32, 16, 0, 0, 0, 1, 0, 2, 0,
         16#80#, 16#BB#, 0, 0, 0, 16#EE#, 2, 0, 4, 0, 16, 0, 100, 97, 116, 97, others => 0];

      procedure Put_32 (At_Byte : Audiolib.Byte_Offset; Value : Natural) is
      begin
         for K in 0 .. 3 loop
            WAV (At_Byte + Audiolib.Byte_Offset (K)) := Audiolib.Byte (Value / 256 ** K mod 256);
         end loop;
      end Put_32;

      File : Files.File_Type;
   begin
      Put_32 (5, 36 + 4 * Length);
      Put_32 (41, 4 * Length);
      for N in 0 .. Length - 1 loop
         for C in 0 .. 1 loop
            declare
               V : constant Natural := Sample (C, N) mod 65_536;
            begin
               WAV (45 + Audiolib.Byte_Offset (4 * N + 2 * C)) := Audiolib.Byte (V mod 256);
               WAV (46 + Audiolib.Byte_Offset (4 * N + 2 * C)) := Audiolib.Byte (V / 256);
            end;
         end loop;
      end loop;
      Files.Create (File, Files.Out_File, Again);
      Files.Write (File, WAV);
      Files.Close (File);
      Convert (Again, Path, Encoders.Best, Frames, Status);
      Equal := Status = Audiolib.Ok and then Frames = Length;
      Reader.Open_File (Path, Status);
      while Status = Audiolib.Ok loop
         Reader.Read (Buffer, 4_096, Status);
         exit when Status /= Audiolib.Ok;
         for N in 0 .. Buffer.Frames - 1 loop
            for C in 0 .. 1 loop
               Equal := Equal and then Integer (Buffer.Integer_Sample (C + 1, N)) = Sample (C, Seen + N);
            end loop;
         end loop;
         Seen := Seen + Buffer.Frames;
      end loop;
      Reader.Close;
      Equal := Equal and then Status = Audiolib.End_Of_Stream;
      Ada.Directories.Delete_File (Path);
      if Encoders.Can_Encode (Audiolib.AAC) then
         Convert (Again, Small, Encoders.Normal, Frames, Status);
         Equal := Equal and then Status = Audiolib.Ok and then Frames = Length;
         Reader.Open_File (Small, Status);
         Frames := 0;
         while Status = Audiolib.Ok loop
            Reader.Read (Buffer, 4_096, Status);
            exit when Status /= Audiolib.Ok;
            Frames := Frames + Audiolib.Frame_Count (Buffer.Frames);
         end loop;
         Reader.Close;
         --  Packets of 1024 frames, one of them before the sound.
         Equal := Equal and then Frames >= Length + 1_024 and then Frames < Length + 3 * 1_024;
         Ada.Directories.Delete_File (Small);
      end if;
      Ada.Directories.Delete_File (Again);
      if Equal and then Status = Audiolib.End_Of_Stream and then Seen = Length then
         Put_Line ("encode_audio: self-test passed");
      else
         Put_Line ("encode_audio: self-test failed");
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      end if;
   end Self_Test;

   use Ada.Command_Line;
begin
   if Argument_Count = 1 and then Argument (1) = "--self-test" then
      Self_Test;
   elsif Argument_Count in 2 .. 3
     and then (Argument_Count = 2 or else Argument (3) in "fast" | "normal" | "best")
   then
      declare
         Frames : Audiolib.Frame_Count;
         Status : Audiolib.Status_Code;
      begin
         Convert (Argument (1), Argument (2),
                  (if Argument_Count = 2 then Encoders.Normal else Encoders.Effort_Level'Value (Argument (3))),
                  Frames, Status);
         Put_Line ("encode_audio: " & Audiolib.Status_Image (Status) & "," & Frames'Image & " frames");
         if Status /= Audiolib.Ok then
            Set_Exit_Status (Failure);
         end if;
      end;
   else
      Put_Line ("usage: encode_audio INPUT OUTPUT.flac [fast|normal|best]");
      Set_Exit_Status (Failure);
   end if;
end Encode_Audio;
