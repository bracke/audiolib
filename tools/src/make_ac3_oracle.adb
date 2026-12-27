with Ada.Command_Line;
with Ada.Directories;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with GNAT.SHA256;
with Project_Tools.Processes;
with Audiolib_Fixtures.AC3_Oracle;
with Audiolib_Tool_Support;

--  The AC-3 offline oracle (docs/TESTING.md). For each case of Audiolib_Fixtures.AC3_Oracle this writes the
--  generated stream and decodes it with FFmpeg's AC-3 decoder to 32-bit float samples under tests/fixtures/oracle/,
--  printing each file's size and SHA-256 for the case table. With --check it only verifies the committed files
--  against the table. It is run by hand when the cases change, never by the tests; FFmpeg is not needed otherwise.
procedure Make_AC3_Oracle is
   use Ada.Strings.Unbounded;
   package Processes renames Project_Tools.Processes;
   package Oracle renames Audiolib_Fixtures.AC3_Oracle;
   function A (Value : String) return Unbounded_String renames Processes.Argument;

   Target   : constant String := Audiolib_Tool_Support.Root & "/" & Oracle.Directory;
   Check    : constant Boolean :=
     Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--check";
   Failures : Natural := 0;

   function Image (N : Integer) return String is (Audiolib_Tool_Support.Image (Long_Long_Integer (N)));

   function FFmpeg (Step : String; Items : Processes.Argument_Vectors.Vector) return Boolean is
     (Processes.Run_Status (Step, Target, Processes.Locate_Command ("ffmpeg"), Items) = 0);

   procedure Produce (Item : Oracle.Case_Info) is
      Stream : constant String := Target & "/" & Oracle.Stream_Name (Item);
      PCM    : constant String := Target & "/" & Item.Name.all & ".f32";
      Args   : Processes.Argument_Vectors.Vector;

      procedure Add (Value : String) is
      begin
         Args.Append (A (Value));
      end Add;
   begin
      Audiolib_Tool_Support.Write_Bytes (Stream, Oracle.Stream (Item));
      Add ("-hide_banner"); Add ("-loglevel"); Add ("error"); Add ("-y"); Add ("-i"); Add (Stream);
      Add ("-f"); Add ("f32le"); Add ("-c:a"); Add ("pcm_f32le"); Add (PCM);
      if not FFmpeg ("decode " & Item.Name.all, Args) then
         Ada.Text_IO.Put_Line ("make_ac3_oracle: FFmpeg could not decode " & Item.Name.all);
         Failures := Failures + 1;
      end if;
   end Produce;

   procedure Verify_File (Label : String; Path : String; Size : Natural; Digest : String) is
   begin
      if not Ada.Directories.Exists (Path) then
         Ada.Text_IO.Put_Line ("make_ac3_oracle: missing " & Label);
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
      Verify_File (Oracle.Stream_Name (Item), Target & "/" & Oracle.Stream_Name (Item), Item.Stream_Size,
                   Item.Stream_Digest.all);
      Verify_File (Item.Name.all & ".f32", Target & "/" & Item.Name.all & ".f32", Item.PCM_Size,
                   Item.PCM_Digest.all);
   end loop;
   if Failures > 0 then
      Ada.Text_IO.Put_Line ("make_ac3_oracle:" & Failures'Image & " failures");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Make_AC3_Oracle;
