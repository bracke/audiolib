with Ada.Command_Line;
with Ada.Directories;
with Ada.Text_IO;
with GNAT.SHA256;
with Project_Tools.Processes;
with Audiolib_Fixtures.Flash;
with Audiolib_Tool_Support;

--  The evidence from FFmpeg for the sound formats of Flash (docs/TESTING.md). It writes the streams of
--  Audiolib_Fixtures.Flash, or has FFmpeg encode them, has FFmpeg decode them, and prints their digests for the table.
--  Nellymoser's samples and encoded streams stay under tests/fixtures/oracle/. The noise of Nellymoser is that of
--  audiolib only when the ffmpeg found is the changed build that docs/TESTING.md describes. With --check it only
--  verifies the digests. It is run by hand when the cases change, never by the tests.
procedure Make_Flash_Oracle is
   package Processes renames Project_Tools.Processes;
   package Flash renames Audiolib_Fixtures.Flash;
   use type Flash.Case_Kind;

   Target   : constant String := Audiolib_Tool_Support.Root & "/" & Flash.Directory;
   Scratch  : constant String := Audiolib_Tool_Support.Root & "/tests/fixtures/generated";
   Check    : constant Boolean :=
     Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--check";
   Failures : Natural := 0;

   procedure Fail (Text : String) is
   begin
      Ada.Text_IO.Put_Line ("make_flash_oracle: " & Text);
      Failures := Failures + 1;
   end Fail;

   Args : Processes.Argument_Vectors.Vector;

   procedure Add (Value : String) is
   begin
      Args.Append (Processes.Argument (Value));
   end Add;

   procedure Start is
   begin
      Args.Clear;
      Add ("-hide_banner");
      Add ("-loglevel");
      Add ("error");
      Add ("-y");
      Add ("-i");
   end Start;

   procedure Run (Step : String) is
   begin
      if Processes.Run_Status (Step, Scratch, Processes.Locate_Command ("ffmpeg"), Args) /= 0 then
         Fail ("FFmpeg failed: " & Step);
      end if;
   end Run;

   procedure Compare (Label, Got, Expected : String) is
   begin
      if Got /= Expected then
         if Check then
            Fail (Label & " differs from the case table");
         else
            Ada.Text_IO.Put_Line (Label & " " & Got);
         end if;
      end if;
   end Compare;

   procedure Handle (Item : Flash.Case_Info) is
      Name   : String renames Item.Name.all;
      Stream : constant String := (if Item.Kind = Flash.Encoded then Target else Scratch) & "/" & Name & ".flv";
      PCM    : constant String :=
        (if Item.Kind = Flash.ADPCM then Scratch & "/" & Name & ".s16" else Target & "/" & Name & ".f32");
   begin
      if Item.Kind /= Flash.Encoded then
         Audiolib_Tool_Support.Write_Bytes (Stream, Flash.File_Of (Item, Flash.Packets (Item)));
      elsif not Check then
         Audiolib_Tool_Support.Write_Bytes (Scratch & "/flash.wav", Flash.Signal_WAV (Item));
         Start;
         Add (Scratch & "/flash.wav");
         Add ("-map_metadata");
         Add ("-1");
         Add ("-fflags");
         Add ("+bitexact");
         Add ("-c:a");
         Add ("nellymoser");
         Add (Stream);
         Run ("encode " & Name);
      end if;
      if not Check then
         Start;
         Add (Stream);
         Add ("-f");
         Add (if Item.Kind = Flash.ADPCM then "s16le" else "f32le");
         Add (PCM);
         Run ("decode " & Name);
      end if;
      if not Ada.Directories.Exists (Stream) then
         Fail ("missing " & Stream);
         return;
      end if;
      Compare (Name & ".flv", GNAT.SHA256.Digest (Audiolib_Tool_Support.Read_Bytes (Stream)), Item.Stream_Digest.all);
      if not (Check and then Item.Kind = Flash.ADPCM) then
         if Ada.Directories.Exists (PCM) then
            Compare (Name & " samples", GNAT.SHA256.Digest (Audiolib_Tool_Support.Read_Bytes (PCM)),
                     Item.PCM_Digest.all);
         else
            Fail ("missing " & PCM);
         end if;
      end if;
   end Handle;
begin
   Ada.Directories.Create_Path (Target);
   Ada.Directories.Create_Path (Scratch);
   for Item of Flash.Cases loop
      Handle (Item);
   end loop;
   if Failures > 0 then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   else
      Ada.Text_IO.Put_Line ("make_flash_oracle:" & Flash.Cases'Length'Image & " cases");
   end if;
end Make_Flash_Oracle;
