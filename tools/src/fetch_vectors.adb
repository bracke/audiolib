with Ada.Command_Line;
with Ada.Directories;
with Ada.Strings.Unbounded;
with Ada.Streams.Stream_IO;
with Ada.Text_IO;
with GNAT.SHA256;
with Project_Tools.Processes;
with Audiolib_Fixtures.External;
with Audiolib_Tool_Support;

--  Fetch the FLAC decoder testbench at its pinned commit, the RFC 8251 Opus test vectors and the AAC conformance
--  streams of ISO/IEC 14496-26 (docs/TESTING.md).
--
--     alr --chdir=tools exec -- ./bin/fetch_vectors [--verify]
--
--  Fetches the pinned FLAC commit with git (a shallow fetch) into tests/fixtures/external/flac-test-files, and
--  the Opus archive with curl, checked against its pinned size and SHA-256 before tar unpacks it into
--  tests/fixtures/external/opus-testvectors, and the missing AAC files with curl into
--  tests/fixtures/external/aac-conformance; git ignores the directories. Every file is verified against the
--  sizes and SHA-256 digests of Audiolib_Fixtures.External. A corpus already present is only verified;
--  --verify never fetches. The exit status is nonzero when a corpus cannot be fetched or a file is missing or
--  differs.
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

   Opus_Target : constant String := Base & "/" & External.Opus_Directory;
   --  curl and tar run in Opus_Target and get the plain name: tar would take "C:" in a Windows path for a host.
   Archive_Name : constant String := "vectors.tar.gz";
   Archive      : constant String := Opus_Target & "/" & Archive_Name;

   function Git (Step : String; Items : Processes.Argument_Items) return Boolean is
     (Processes.Run_Status (Step, Target, Processes.Locate_Command ("git"), Processes.Arguments (Items)) = 0);

   function Run (Step, Command : String; Items : Processes.Argument_Items) return Boolean is
     (Processes.Run_Status (Step, Opus_Target, Processes.Locate_Command (Command), Processes.Arguments (Items)) = 0);

   --  Whether the file at Path has Size bytes and the SHA-256 Digest.
   function Pinned (Path : String; Size : Natural; Digest : String) return Boolean is
      use Ada.Streams.Stream_IO;
      use type Ada.Streams.Stream_Element_Offset;
      File    : File_Type;
      Context : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
      Chunk   : Ada.Streams.Stream_Element_Array (1 .. 1_048_576);
      Last    : Ada.Streams.Stream_Element_Offset;
   begin
      if not Ada.Directories.Exists (Path) or else Natural (Ada.Directories.Size (Path)) /= Size then
         return False;
      end if;
      Open (File, In_File, Path);
      loop
         Read (File, Chunk, Last);
         exit when Last < Chunk'First;
         GNAT.SHA256.Update (Context, Chunk (1 .. Last));
      end loop;
      Close (File);
      return GNAT.SHA256.Digest (Context) = Digest;
   end Pinned;

   --  Fetch, check and unpack the Opus archive unless the directory exists; then verify its files.
   procedure Opus_Vectors is
   begin
      if not Ada.Directories.Exists (Opus_Target) then
         if Verify then
            Ada.Text_IO.Put_Line ("fetch_vectors: " & Opus_Target & " is missing");
            Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
            return;
         end if;
         Ada.Directories.Create_Path (Opus_Target);
         if not (Run ("download " & External.Opus_URL, "curl",
                      [A ("--fail"), A ("--silent"), A ("--show-error"), A ("--location"), A ("--output"),
                       A (Archive_Name), A (External.Opus_URL)])
                 and then Pinned (Archive, External.Opus_Archive_Size, External.Opus_Archive_Digest)
                 and then Run ("unpack", "tar", [A ("-x"), A ("-z"), A ("-f"), A (Archive_Name)]))
         then
            Ada.Text_IO.Put_Line ("fetch_vectors: could not fetch or check " & External.Opus_URL);
            Ada.Directories.Delete_Tree (Opus_Target);
            Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
            return;
         end if;
         Ada.Directories.Delete_File (Archive);
      end if;
      declare
         Bad : constant String := External.Mismatches (Opus_Target, External.Opus_Files);
      begin
         if Bad = "" then
            Ada.Text_IO.Put_Line ("fetch_vectors: " & External.Opus_Directory & " verified ("
                                  & Natural'Image (External.Opus_Files'Length) & " files)");
         else
            Ada.Text_IO.Put_Line ("fetch_vectors: " & External.Opus_Directory & " differs: " & Bad);
            Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         end if;
      end;
   end Opus_Vectors;

   --  Fetch the missing files of the AAC conformance streams in one run of curl; then verify all of them.
   procedure AAC_Vectors is
      AAC_Target : constant String := Root & "/tests/fixtures/external/" & External.AAC_Directory;
      Items      : Processes.Argument_Vectors.Vector;
      Missing    : Natural := 0;
   begin
      for Item of External.AAC_Files loop
         if not Ada.Directories.Exists (AAC_Target & "/" & Item.Name.all) then
            Missing := Missing + 1;
         end if;
      end loop;
      if Missing > 0 and then not Verify then
         Ada.Directories.Create_Path (AAC_Target);
         for Text of Processes.Argument_Items'
                       [A ("--fail"), A ("--silent"), A ("--show-error"), A ("--location"), A ("--retry"), A ("3"),
                        A ("--parallel"), A ("--parallel-max"), A ("8"), A ("--remove-on-error")]
         loop
            Items.Append (Text);
         end loop;
         for Item of External.AAC_Files loop
            if not Ada.Directories.Exists (AAC_Target & "/" & Item.Name.all) then
               Items.Append (A ("--output"));
               Items.Append (A (Item.Name.all));
               Items.Append (A ((if Ada.Directories.Extension (Item.Name.all) = "mp4" then External.AAC_Streams_URL
                                 else External.AAC_References_URL) & Item.Name.all));
            end if;
         end loop;
         if Processes.Run_Status ("download the AAC conformance streams", AAC_Target,
                                  Processes.Locate_Command ("curl"), Items) /= 0
         then
            Ada.Text_IO.Put_Line ("fetch_vectors: could not fetch every file of " & External.AAC_Streams_URL);
         end if;
      end if;
      declare
         Bad : constant String := External.Mismatches (AAC_Target, External.AAC_Files);
      begin
         if Bad = "" then
            Ada.Text_IO.Put_Line ("fetch_vectors: " & External.AAC_Directory & " verified ("
                                  & Natural'Image (External.AAC_Files'Length) & " files)");
         else
            Ada.Text_IO.Put_Line ("fetch_vectors: " & External.AAC_Directory & " differs: " & Bad);
            Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         end if;
      end;
   end AAC_Vectors;
begin
   if Root = "" then
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "fetch_vectors: run inside the audiolib tree");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      return;
   end if;
   Opus_Vectors;
   AAC_Vectors;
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
              and then Git ("check out",
                            [A ("-c"), A ("advice.detachedHead=false"), A ("-c"), A ("core.autocrlf=false"),
                             A ("checkout"), A ("--quiet"), A ("FETCH_HEAD")]))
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
