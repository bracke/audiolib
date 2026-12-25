with Ada.Command_Line;
with Ada.Directories;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with Project_Tools.Processes;
with Audiolib_Fixtures.External;
with Audiolib_Tool_Support;

--  Fetch the FLAC decoder testbench at its pinned commit (docs/TESTING.md).
--
--     alr --chdir=tools exec -- ./bin/fetch_vectors [--verify]
--
--  Fetches the pinned commit with git (a shallow fetch) into tests/fixtures/external/flac-test-files, a
--  directory git ignores, and verifies every file against the sizes and SHA-256 digests of
--  Audiolib_Fixtures.External. A corpus already present is only verified; --verify never fetches. The exit
--  status is nonzero when the corpus cannot be fetched or a file is missing or differs.
procedure Fetch_Vectors is
   use Ada.Strings.Unbounded;
   package Processes renames Project_Tools.Processes;
   package External renames Audiolib_Fixtures.External;
   function A (Value : String) return Unbounded_String renames Processes.Argument;

   Root   : constant String := Audiolib_Tool_Support.Root;
   Base   : constant String := Root & "/tests/fixtures/external";
   Target : constant String := Base & "/" & External.FLAC_Directory;
   Verify : constant Boolean :=
     Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--verify";

   function Git (Step : String; Items : Processes.Argument_Items) return Boolean is
     (Processes.Run_Status (Step, Target, Processes.Locate_Command ("git"), Processes.Arguments (Items)) = 0);
begin
   if Root = "" then
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "fetch_vectors: run inside the audiolib tree");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      return;
   end if;
   if not Ada.Directories.Exists (Target) then
      if Verify then
         Ada.Text_IO.Put_Line ("fetch_vectors: " & Target & " is missing");
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         return;
      end if;
      Ada.Directories.Create_Path (Target);
      if not (Git ("git init", [A ("init"), A ("--quiet")])
              and then Git ("git remote", [A ("remote"), A ("add"), A ("origin"), A (External.FLAC_Repository)])
              and then Git ("fetch " & External.FLAC_Commit,
                            [A ("fetch"), A ("--quiet"), A ("--depth"), A ("1"), A ("origin"),
                             A (External.FLAC_Commit)])
              and then Git ("check out", [A ("-c"), A ("advice.detachedHead=false"), A ("checkout"), A ("--quiet"),
                                          A ("FETCH_HEAD")]))
      then
         Ada.Text_IO.Put_Line ("fetch_vectors: could not fetch " & External.FLAC_Repository);
         Ada.Directories.Delete_Tree (Target);
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         return;
      end if;
   end if;
   declare
      Bad : constant String := External.Mismatches (Target, External.FLAC_Files);
   begin
      if Bad = "" then
         Ada.Text_IO.Put_Line ("fetch_vectors: " & External.FLAC_Directory & " verified ("
                               & Natural'Image (External.FLAC_Files'Length) & " files)");
      else
         Ada.Text_IO.Put_Line ("fetch_vectors: " & External.FLAC_Directory & " differs: " & Bad);
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      end if;
   end;
end Fetch_Vectors;
