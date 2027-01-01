with Ada.Command_Line;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with Audiolib;
with Audiolib.Buffers;
with Audiolib.Capabilities;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Readers;

--  Print what an audio file holds and decode it to the end.
--
--     inspect_audio FILE
--     inspect_audio --self-test [ORACLE_DIR]   write a small WAV file and inspect it, then inspect the
--                                              Vorbis oracle streams, and those of Opus and AAC where
--                                              audiolib was built with them (ORACLE_DIR:
--                                              tests/fixtures/oracle), checking descriptions and frame counts
procedure Inspect_Audio is
   use type Audiolib.Status_Code;
   use type Audiolib.Frame_Count;
   use type Audiolib.Codec_Id;
   use type Audiolib.Descriptions.Sample_Kind;
   use Ada.Text_IO;

   --  Inspect Name; return the frames decoded and the final status.
   procedure Inspect (Name : String; Frames : out Audiolib.Frame_Count; Status : out Audiolib.Status_Code) is
      Reader : Audiolib.Readers.Reader;
      Buffer : Audiolib.Buffers.Buffer;
   begin
      Frames := 0;
      Reader.Open_File (Name, Status);
      Put_Line ("file:      " & Name);
      Put_Line ("open:      " & Audiolib.Status_Image (Status));
      for I in 1 .. Reader.Diagnostics.Count loop
         Put_Line ("  " & Audiolib.Diagnostics.Code_Image (Reader.Diagnostics.Items (I).Code) & ": "
                   & Audiolib.Diagnostics.Detail_Text (Reader.Diagnostics.Items (I)));
      end loop;
      if Status /= Audiolib.Ok then
         return;
      end if;
      declare
         Info : constant Audiolib.Descriptions.Description := Reader.Description;
      begin
         Put_Line ("container: " & Audiolib.Container_Image (Info.Container));
         Put_Line ("codec:     " & Audiolib.Codec_Image (Info.Codec));
         Put_Line ("rate:     " & Info.Sample_Rate'Image & " Hz");
         Put_Line ("channels: " & Info.Channels'Image);
         Put_Line ("samples:   " & (if Info.Kind = Audiolib.Descriptions.Float_Samples then "float"
                                     else "integer," & Info.Bits_Per_Sample'Image & " bits"));
         if Info.Total_Known then
            Put_Line ("frames:   " & Info.Total_Frames'Image);
         end if;
         if Ada.Strings.Unbounded.Length (Info.Vendor) > 0 then
            Put_Line ("vendor:    " & Ada.Strings.Unbounded.To_String (Info.Vendor));
         end if;
         for Tag of Info.Tags loop
            Put_Line ("tag:       " & Audiolib.Descriptions.Name (Tag) & "=" & Audiolib.Descriptions.Value (Tag));
         end loop;
      end;
      loop
         Reader.Read (Buffer, 65_536, Status);
         exit when Status /= Audiolib.Ok;
         Frames := Frames + Audiolib.Frame_Count (Buffer.Frames);
      end loop;
      Put_Line ("decoded:  " & Frames'Image & " frames, " & Audiolib.Status_Image (Status));
   end Inspect;

   procedure Self_Test (Oracle : String) is
      use type Audiolib.Byte_Offset;
      Path  : constant String := Ada.Directories.Compose (Ada.Directories.Current_Directory, "inspect_audio_test.wav");
      Wav   : Audiolib.Byte_Array (1 .. 44 + 400) := [others => 0];
      File  : Ada.Streams.Stream_IO.File_Type;
      Frames : Audiolib.Frame_Count;
      Status : Audiolib.Status_Code;
      procedure Put32 (At_Byte : Audiolib.Byte_Offset; Value : Natural) is
      begin
         for K in 0 .. 3 loop
            Wav (At_Byte + Audiolib.Byte_Offset (K)) := Audiolib.Byte ((Value / 256 ** K) mod 256);
         end loop;
      end Put32;
      procedure Put_Text (At_Byte : Audiolib.Byte_Offset; Text : String) is
      begin
         for K in Text'Range loop
            Wav (At_Byte + Audiolib.Byte_Offset (K - Text'First)) := Character'Pos (Text (K));
         end loop;
      end Put_Text;
   begin
      --  100 stereo 16-bit frames of a rising ramp.
      Put_Text (1, "RIFF");
      Put32 (5, Wav'Length - 8);
      Put_Text (9, "WAVEfmt ");
      Put32 (17, 16);
      Put32 (21, 16#0002_0001#);
      Put32 (25, 22_050);
      Put32 (29, 22_050 * 4);
      Put32 (33, 16#0010_0004#);
      Put_Text (37, "data");
      Put32 (41, 400);
      for K in 0 .. 199 loop
         Wav (45 + Audiolib.Byte_Offset (2 * K)) := Audiolib.Byte (K mod 256);
      end loop;
      Ada.Streams.Stream_IO.Create (File, Ada.Streams.Stream_IO.Out_File, Path);
      Ada.Streams.Stream_IO.Write (File, Wav);
      Ada.Streams.Stream_IO.Close (File);
      Inspect (Path, Frames, Status);
      Ada.Directories.Delete_File (Path);
      if Status /= Audiolib.End_Of_Stream or else Frames /= 100 then
         Put_Line ("inspect_audio: self-test failed on the generated WAV file");
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      end if;
      --  The oracle streams: file name, codec, channels, rate and frames.
      declare
         type Text is access constant String;
         type Case_Info is record
            Name     : Text;
            Codec    : Audiolib.Codec_Id;
            Channels : Positive;
            Rate     : Positive;
            Frames   : Audiolib.Frame_Count;
         end record;
         Cases : constant array (1 .. 7) of Case_Info :=
           [(new String'("vorbis_qm1_mono_8000.ogg"), Audiolib.Vorbis, 1, 8_000, 8_000),
            (new String'("vorbis_q6_51_48000.ogg"), Audiolib.Vorbis, 6, 48_000, 14_400),
            (new String'("vorbis_q4_71_48000.ogg"), Audiolib.Vorbis, 8, 48_000, 12_000),
            (new String'("opus_silk_mono_voip.opus"), Audiolib.Opus, 1, 48_000, 43_311),
            (new String'("opus_51_family1.opus"), Audiolib.Opus, 6, 48_000, 28_811),
            (new String'("aac_stereo_44100.aac"), Audiolib.AAC, 2, 44_100, 49_152),
            (new String'("aac_51_48000.aac"), Audiolib.AAC, 6, 48_000, 25_600)];
      begin
         if not Ada.Directories.Exists (Oracle) then
            Put_Line ("inspect_audio: self-test failed: the oracle directory " & Oracle & " is missing");
            Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
            return;
         end if;
         for C of Cases
           when Audiolib.Capabilities.Patented_Formats
             or else not Audiolib.Capabilities.Is_Patented_Format (C.Codec)
         loop
            declare
               Name   : constant String := Oracle & "/" & C.Name.all;
               Reader : Audiolib.Readers.Reader;
            begin
               Inspect (Name, Frames, Status);
               Reader.Open_File (Name, Status);
               if Status /= Audiolib.Ok
                 or else Reader.Description.Codec /= C.Codec
                 or else Reader.Description.Channels /= C.Channels
                 or else Reader.Description.Sample_Rate /= C.Rate
                 or else Reader.Description.Total_Frames /= C.Frames
                 or else Frames /= C.Frames
               then
                  Put_Line ("inspect_audio: self-test failed on " & C.Name.all);
                  Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
               end if;
            end;
         end loop;
      end;
   end Self_Test;

   Frames : Audiolib.Frame_Count;
   Status : Audiolib.Status_Code;
begin
   if Ada.Command_Line.Argument_Count in 1 .. 2 and then Ada.Command_Line.Argument (1) = "--self-test" then
      Self_Test (if Ada.Command_Line.Argument_Count = 2 then Ada.Command_Line.Argument (2)
                 else "../tests/fixtures/oracle");
   elsif Ada.Command_Line.Argument_Count /= 1 then
      Put_Line ("usage: inspect_audio FILE | --self-test [ORACLE_DIR]");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   else
      Inspect (Ada.Command_Line.Argument (1), Frames, Status);
      if Status /= Audiolib.End_Of_Stream then
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      end if;
   end if;
end Inspect_Audio;
