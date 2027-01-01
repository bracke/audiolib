with Ada.Command_Line;
with Ada.Directories;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with GNAT.SHA256;
with Project_Tools.Processes;
with Audiolib.Fixture_Codes;
with Audiolib.Fixture_Express_Codes;
with Audiolib_Fixtures.DTS_Express_Oracle;
with Audiolib_Fixtures.DTS_Oracle;
with Audiolib_Tool_Support;

--  The DTS offline oracle (docs/TESTING.md). For each case of Audiolib_Fixtures.DTS_Oracle this writes the
--  generated stream and decodes it with FFmpeg's DTS decoder to 32-bit float samples under tests/fixtures/oracle/,
--  printing each file's size and SHA-256 for the case table. With --check it only verifies the committed files
--  against the table. Of the DTS Express cases it writes the streams only, as FFmpeg's window is not that of the
--  specification (docs/TESTING.md). It is run by hand when the cases change, never by the tests; FFmpeg is not needed
--  otherwise.
procedure Make_DTS_Oracle is
   use Ada.Strings.Unbounded;
   package Processes renames Project_Tools.Processes;
   package Express renames Audiolib_Fixtures.DTS_Express_Oracle;
   package Oracle renames Audiolib_Fixtures.DTS_Oracle;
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
      Audiolib_Tool_Support.Write_Bytes (Stream, Oracle.Stream (Item, Audiolib.Fixture_Codes.DTS_Code'Access));
      Add ("-hide_banner"); Add ("-cpuflags"); Add ("0"); Add ("-loglevel"); Add ("error");
      Add ("-y"); Add ("-core_only"); Add ("1"); Add ("-f"); Add ("dts"); Add ("-i"); Add (Stream);
      Add ("-f"); Add ("f32le"); Add ("-c:a"); Add ("pcm_f32le"); Add (PCM);
      if not FFmpeg ("decode " & Item.Name.all, Args) then
         Ada.Text_IO.Put_Line ("make_dts_oracle: FFmpeg could not decode " & Item.Name.all);
         Failures := Failures + 1;
      end if;
   end Produce;

   procedure Verify_File (Label : String; Path : String; Size : Natural; Digest : String) is
   begin
      if not Ada.Directories.Exists (Path) then
         Ada.Text_IO.Put_Line ("make_dts_oracle: missing " & Label);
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
   for Item of Express.Cases loop
      declare
         Name : constant String := Express.Stream_Name (Item);
      begin
         if not Check then
            Audiolib_Tool_Support.Write_Bytes
              (Target & "/" & Name, Express.Stream (Item, Audiolib.Fixture_Express_Codes.Express_Code'Access));
         end if;
         Verify_File (Name, Target & "/" & Name, Express.Stream_Size (Item), Item.Stream_Digest.all);
         Verify_File (Item.Name.all & ".f32", Target & "/" & Item.Name.all & ".f32", Express.PCM_Size (Item),
                      Item.PCM_Digest.all);
      end;
   end loop;
   if Failures > 0 then
      Ada.Text_IO.Put_Line ("make_dts_oracle:" & Failures'Image & " failures");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Make_DTS_Oracle;
