with Ada.Command_Line;
with Ada.Directories;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with GNAT.SHA256;
with Project_Tools.Processes;
with Audiolib_Fixtures.Opus_Oracle;
with Audiolib_Tool_Support;

--  The Opus offline oracle (owner decision 2026-12-26, docs/TESTING.md). For each case of
--  Audiolib_Fixtures.Opus_Oracle this writes the signal as a float WAV, encodes it with FFmpeg's libopus encoder
--  into Ogg Opus, and decodes that with FFmpeg's libopus decoder to 32-bit float samples (libopus' float output,
--  without the soft clipping of its 16-bit output) under tests/fixtures/oracle/,
--  printing each file's size and SHA-256 for the case table. With --check it only verifies the committed files
--  against the table. It is run by hand when the cases change, never by the tests; FFmpeg is not needed
--  otherwise.
procedure Make_Opus_Oracle is
   use Ada.Strings.Unbounded;
   package Processes renames Project_Tools.Processes;
   package Oracle renames Audiolib_Fixtures.Opus_Oracle;
   function A (Value : String) return Unbounded_String renames Processes.Argument;

   Target   : constant String := Audiolib_Tool_Support.Root & "/" & Oracle.Directory;
   Check    : constant Boolean :=
     Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--check";
   Failures : Natural := 0;

   function Image (N : Integer) return String is (Audiolib_Tool_Support.Image (Long_Long_Integer (N)));

   function FFmpeg (Step : String; Items : Processes.Argument_Vectors.Vector) return Boolean is
     (Processes.Run_Status (Step, Target, Processes.Locate_Command ("ffmpeg"), Items) = 0);

   procedure Produce (Item : Oracle.Case_Info) is
      Opus  : constant String := Target & "/" & Item.Name.all & ".opus";
      PCM   : constant String := Target & "/" & Item.Name.all & ".f32";
      Input : constant String := Target & "/input.wav";
      Args  : Processes.Argument_Vectors.Vector;

      procedure Add (Value : String) is
      begin
         Args.Append (A (Value));
      end Add;
   begin
      Audiolib_Tool_Support.Write_Bytes (Input, Oracle.Signal_WAV (Item));
      Add ("-hide_banner"); Add ("-loglevel"); Add ("error"); Add ("-y"); Add ("-i"); Add (Input);
      Add ("-c:a"); Add ("libopus"); Add ("-application"); Add (Item.Application.all);
      Add ("-b:a"); Add (Image (Item.Bitrate) & "k"); Add ("-frame_duration"); Add (Item.Frame_Duration.all);
      if Item.Family >= 0 then
         Add ("-mapping_family"); Add (Image (Item.Family));
      end if;
      Add ("-map_metadata"); Add ("-1"); Add ("-fflags"); Add ("+bitexact"); Add ("-flags:a"); Add ("+bitexact");
      Add ("-f"); Add ("ogg"); Add (Opus);
      if not FFmpeg ("encode " & Item.Name.all, Args) then
         Ada.Text_IO.Put_Line ("make_opus_oracle: FFmpeg could not encode " & Item.Name.all);
         Failures := Failures + 1;
      end if;
      Ada.Directories.Delete_File (Input);
      Args.Clear;
      Add ("-hide_banner"); Add ("-loglevel"); Add ("error"); Add ("-y"); Add ("-request_sample_fmt"); Add ("flt");
      Add ("-c:a"); Add ("libopus"); Add ("-i"); Add (Opus); Add ("-f"); Add ("f32le"); Add ("-c:a"); Add ("pcm_f32le");
      Add (PCM);
      if not FFmpeg ("decode " & Item.Name.all, Args) then
         Ada.Text_IO.Put_Line ("make_opus_oracle: FFmpeg could not decode " & Item.Name.all);
         Failures := Failures + 1;
      end if;
   end Produce;

   procedure Verify_File (Label : String; Path : String; Size : Natural; Digest : String) is
   begin
      if not Ada.Directories.Exists (Path) then
         Ada.Text_IO.Put_Line ("make_opus_oracle: missing " & Label);
         Failures := Failures + 1;
         return;
      end if;
      declare
         Data : constant Audiolib_Fixtures.Byte_Array := Audiolib_Tool_Support.Read_Bytes (Path);
         Got  : constant String := GNAT.SHA256.Digest (Data);
      begin
         Ada.Text_IO.Put_Line (Label & " " & Image (Data'Length) & " " & Got
                               & (if Got = Digest and then Data'Length = Size then ""
                                  else "  (differs from the case table)"));
         if Check and then (Got /= Digest or else Data'Length /= Size) then
            Failures := Failures + 1;
         end if;
      end;
   end Verify_File;
begin
   Ada.Directories.Create_Path (Target);
   for Item of Oracle.Cases loop
      if not Check then
         Produce (Item);
      end if;
      Verify_File (Item.Name.all & ".opus", Target & "/" & Item.Name.all & ".opus", Item.Opus_Size,
                   Item.Opus_Digest.all);
      Verify_File (Item.Name.all & ".f32", Target & "/" & Item.Name.all & ".f32", Item.PCM_Size,
                   Item.PCM_Digest.all);
   end loop;
   if Failures > 0 then
      Ada.Text_IO.Put_Line ("make_opus_oracle:" & Failures'Image & " failures");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Make_Opus_Oracle;
