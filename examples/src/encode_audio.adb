with Ada.Command_Line;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Text_IO;
with Audiolib;
with Audiolib.Buffers;
with Audiolib.Descriptions;
with Audiolib.Encoders;
with Audiolib.Readers;

--  Encode any supported input that has integer samples to a FLAC file.
--
--     encode_audio INPUT OUTPUT.flac [fast|normal|best]
--     encode_audio --self-test               encode a generated sound, read the file back and compare
procedure Encode_Audio is
   use Ada.Text_IO;
   use type Audiolib.Status_Code;
   use type Audiolib.Frame_Count;
   use type Audiolib.Byte_Offset;
   use type Audiolib.Descriptions.Sample_Kind;

   package Encoders renames Audiolib.Encoders;
   package Files renames Ada.Streams.Stream_IO;

   --  A FLAC file under way: Setup, then every packet. Setup is written again at the end, when it is complete.
   type Output is limited record
      File  : Files.File_Type;
      Coder : Encoders.Encoder;
   end record;

   procedure Start (Item : in out Output; Path : String; Want : Encoders.Settings; Status : out Audiolib.Status_Code)
   is
   begin
      Item.Coder.Configure (Want, Status);
      if Status = Audiolib.Ok then
         Files.Create (Item.File, Files.Out_File, Path);
         Files.Write (Item.File, Item.Coder.Setup);
      end if;
   end Start;

   procedure Add (Item : in out Output; Sound : Audiolib.Buffers.Buffer; Status : out Audiolib.Status_Code) is
      procedure Write (Packet : Audiolib.Byte_Array; Frames : Positive) is
         pragma Unreferenced (Frames);
      begin
         Files.Write (Item.File, Packet);
      end Write;
   begin
      Item.Coder.Encode (Sound, Write'Access, Status);
   end Add;

   procedure Complete (Item : in out Output; Status : out Audiolib.Status_Code) is
      procedure Write (Packet : Audiolib.Byte_Array; Frames : Positive) is
         pragma Unreferenced (Frames);
      begin
         Files.Write (Item.File, Packet);
      end Write;
   begin
      Item.Coder.Finish (Write'Access, Status);
      Files.Set_Index (Item.File, 1);
      Files.Write (Item.File, Item.Coder.Setup);
      Files.Close (Item.File);
   end Complete;

   --  Encode Input into the FLAC file Path. Status is Ok on success.
   procedure Convert
     (Input, Path : String; Effort : Encoders.Effort_Level; Frames : out Audiolib.Frame_Count;
      Status : out Audiolib.Status_Code)
   is
      Reader : Audiolib.Readers.Reader;
      Buffer : Audiolib.Buffers.Buffer;
      Result : Output;
   begin
      Frames := 0;
      Reader.Open_File (Input, Status);
      if Status /= Audiolib.Ok then
         return;
      end if;
      declare
         Info : constant Audiolib.Descriptions.Description := Reader.Description;
      begin
         if Info.Kind /= Audiolib.Descriptions.Integer_Samples then
            Status := Audiolib.Unsupported_Feature;
            return;
         end if;
         Start (Result, Path,
                (Codec       => Audiolib.FLAC,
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

   --  A generated sound, written as FLAC, is read back as it was.
   procedure Self_Test is
      Path   : constant String := Ada.Directories.Compose (Ada.Directories.Current_Directory, "encode_audio.flac");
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
      Ada.Directories.Delete_File (Path);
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
