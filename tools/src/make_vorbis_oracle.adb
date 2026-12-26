with Ada.Command_Line;
with Ada.Directories;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with GNAT.SHA256;
with Project_Tools.Processes;
with Audiolib_Fixtures.Oracle;
with Audiolib_Tool_Support;

--  The Vorbis offline oracle (owner decision 2026-12-26, docs/TESTING.md). For each case of
--  Audiolib_Fixtures.Oracle this writes the Ogg file (Encoded: the signal as a float WAV encoded with
--  FFmpeg's libvorbis encoder; Generated: the fixture writer's stream) and decodes it with FFmpeg's libvorbis
--  decoder to 16-bit samples under tests/fixtures/oracle/, printing each file's size and SHA-256 for the case
--  table. With --check it only verifies the committed files (and the generated streams) against the table.
--  It is run by hand when the cases change, never by the tests; FFmpeg is not needed otherwise.
procedure Make_Vorbis_Oracle is
   use Ada.Strings.Unbounded;
   package Processes renames Project_Tools.Processes;
   package Oracle renames Audiolib_Fixtures.Oracle;
   use type Oracle.Source_Kind;
   function A (Value : String) return Unbounded_String renames Processes.Argument;

   Target   : constant String := Audiolib_Tool_Support.Root & "/" & Oracle.Directory;
   Check    : constant Boolean :=
     Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--check";
   Failures : Natural := 0;

   function Digest_Of (Data : Audiolib_Fixtures.Byte_Array) return String is (GNAT.SHA256.Digest (Data));

   function Image (N : Integer) return String is (Audiolib_Tool_Support.Image (Long_Long_Integer (N)));

   function FFmpeg (Step : String; Items : Processes.Argument_Vectors.Vector) return Boolean is
     (Processes.Run_Status (Step, Target, Processes.Locate_Command ("ffmpeg"), Items) = 0);

   procedure Produce (Item : Oracle.Case_Info) is
      Ogg   : constant String := Target & "/" & Item.Name.all & ".ogg";
      PCM   : constant String := Target & "/" & Item.Name.all & ".s16";
      Input : constant String := Target & "/input.wav";
      Args  : Processes.Argument_Vectors.Vector;

      procedure Add (Value : String) is
      begin
         Args.Append (A (Value));
      end Add;
   begin
      if Item.Kind = Oracle.Encoded then
         Audiolib_Tool_Support.Write_Bytes (Input, Oracle.Signal_WAV (Item));
         Add ("-hide_banner"); Add ("-loglevel"); Add ("error"); Add ("-y"); Add ("-i"); Add (Input);
         Add ("-c:a"); Add ("libvorbis"); Add ("-q:a"); Add (Image (Item.Quality));
         Add ("-map_metadata"); Add ("-1"); Add ("-fflags"); Add ("+bitexact"); Add ("-flags:a"); Add ("+bitexact");
         Add ("-page_duration"); Add ("100000"); Add ("-f"); Add ("ogg"); Add (Ogg);
         if not FFmpeg ("encode " & Item.Name.all, Args) then
            Ada.Text_IO.Put_Line ("make_vorbis_oracle: FFmpeg could not encode " & Item.Name.all);
            Failures := Failures + 1;
         end if;
         Ada.Directories.Delete_File (Input);
      else
         Audiolib_Tool_Support.Write_Bytes (Ogg, Oracle.Generated_Ogg (Item));
      end if;
      Args.Clear;
      Add ("-hide_banner"); Add ("-loglevel"); Add ("error"); Add ("-y"); Add ("-c:a"); Add ("libvorbis");
      Add ("-i"); Add (Ogg); Add ("-f"); Add ("s16le"); Add ("-c:a"); Add ("pcm_s16le"); Add (PCM);
      if not FFmpeg ("decode " & Item.Name.all, Args) then
         Ada.Text_IO.Put_Line ("make_vorbis_oracle: FFmpeg could not decode " & Item.Name.all);
         Failures := Failures + 1;
      end if;
      if Item.Kind = Oracle.Generated then
         --  The generated stream is rebuilt by the tests; only its decode is kept.
         Ada.Directories.Delete_File (Ogg);
      end if;
   end Produce;

   procedure Verify (Label : String; Data : Audiolib_Fixtures.Byte_Array; Size : Natural; Digest : String) is
      Got : constant String := Digest_Of (Data);
   begin
      Ada.Text_IO.Put_Line (Label & " " & Image (Data'Length) & " " & Got
                            & (if Got = Digest and then Data'Length = Size then ""
                               else "  (differs from the case table)"));
      if Check and then (Got /= Digest or else Data'Length /= Size) then
         Failures := Failures + 1;
      end if;
   end Verify;

   procedure Verify_File (Label : String; Path : String; Size : Natural; Digest : String) is
   begin
      if not Ada.Directories.Exists (Path) then
         Ada.Text_IO.Put_Line ("make_vorbis_oracle: missing " & Label);
         Failures := Failures + 1;
      else
         Verify (Label, Audiolib_Tool_Support.Read_Bytes (Path), Size, Digest);
      end if;
   end Verify_File;
begin
   Ada.Directories.Create_Path (Target);
   for Item of Oracle.Cases loop
      if not Check then
         Produce (Item);
      end if;
      if Item.Kind = Oracle.Encoded then
         Verify_File (Item.Name.all & ".ogg", Target & "/" & Item.Name.all & ".ogg", Item.Ogg_Size,
                      Item.Ogg_Digest.all);
      else
         Verify (Item.Name.all & ".ogg (generated)", Oracle.Generated_Ogg (Item), Item.Ogg_Size, Item.Ogg_Digest.all);
      end if;
      Verify_File (Item.Name.all & ".s16", Target & "/" & Item.Name.all & ".s16", Item.PCM_Size,
                   Item.PCM_Digest.all);
   end loop;
   if Failures > 0 then
      Ada.Text_IO.Put_Line ("make_vorbis_oracle:" & Failures'Image & " failures");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Make_Vorbis_Oracle;
