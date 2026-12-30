with Ada.Command_Line;
with Ada.Directories;
with Ada.Strings.Unbounded;
with Ada.Streams.Stream_IO;
with Ada.Text_IO;
with Ada.Unchecked_Deallocation;
with GNAT.SHA256;
with Project_Tools.Processes;
with Audiolib_Fixtures.External;
with Inflation;
with Audiolib_Tool_Support;

--  Fetch the FLAC decoder testbench at its pinned commit, the RFC 8251 Opus test vectors, the AAC conformance
--  streams of ISO/IEC 14496-26 and 23003-3, the AC-3, DTS, WavPack, TTA, MLP, TrueHD and WMA samples of FFmpeg's test
--  collection and the MPEG audio vectors of minimp3 (docs/TESTING.md).
--
--     alr --chdir=tools exec -- ./bin/fetch_vectors [--verify]
--
--  Fetches the pinned FLAC commit with git (a shallow fetch) into tests/fixtures/external/flac-test-files, and
--  the Opus archive with curl, checked against its pinned size and SHA-256 before tar unpacks it into
--  tests/fixtures/external/opus-testvectors, and the missing AAC, AC-3 and MPEG audio files with curl into
--  aac-conformance, ac3-samples and mpeg-vectors beside it; git ignores the directories. The xHE-AAC files are in
--  one large archive: curl downloads only their parts of it, into usac-conformance.
--  Every file is verified against the sizes and SHA-256 digests of Audiolib_Fixtures.External. A corpus already
--  present is only verified; --verify never fetches. The exit status is nonzero when a corpus cannot be fetched or
--  a file is missing or differs.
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

   --  Say whether every file of a corpus is there and as pinned; the program fails otherwise.
   procedure Report (Directory : String; Files : External.Corpus_Files) is
      Bad : constant String := External.Mismatches (Base & "/" & Directory, Files);
   begin
      if Bad = "" then
         Ada.Text_IO.Put_Line ("fetch_vectors: " & Directory & " verified ("
                               & Natural'Image (Files'Length) & " files)");
      else
         Ada.Text_IO.Put_Line ("fetch_vectors: " & Directory & " differs: " & Bad);
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      end if;
   end Report;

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

   function AAC_Address (Name : String) return String is
     ((if Ada.Directories.Extension (Name) = "mp4" then External.AAC_Streams_URL else External.AAC_References_URL)
      & Name);

   --  Take the missing files of the xHE-AAC corpus out of ISO's archive, downloading only their parts of it.
   procedure USAC_Files is
      Place : constant String := Base & "/" & External.USAC_Directory;

      --  The compressed data of file K.
      function Part (K : Positive) return String is
         Image : constant String := K'Image;
      begin
         return "part" & Image (Image'First + 1 .. Image'Last) & ".tmp";
      end Part;

      function Span (Item : External.Archive_Place) return String is
         First : constant String := Item.First'Image;
         Last  : constant String := Long_Long_Integer'Image (Item.First + Long_Long_Integer (Item.Size) - 1);
      begin
         return First (First'First + 1 .. First'Last) & "-" & Last (Last'First + 1 .. Last'Last);
      end Span;

      procedure Unpack (Item : External.Corpus_File; Packed : Positive; Part : String) is
         use Ada.Streams.Stream_IO;
         use type Ada.Streams.Stream_Element_Offset;
         type Bytes_Access is access Ada.Streams.Stream_Element_Array;
         procedure Free is new Ada.Unchecked_Deallocation (Ada.Streams.Stream_Element_Array, Bytes_Access);
         File   : File_Type;
         Data   : Bytes_Access := new Ada.Streams.Stream_Element_Array
                    (1 .. Ada.Streams.Stream_Element_Offset (Packed));
         Result : Bytes_Access := new Ada.Streams.Stream_Element_Array
                    (1 .. Ada.Streams.Stream_Element_Offset (Item.Size));
         Last   : Ada.Streams.Stream_Element_Offset;
         Valid  : Boolean;
      begin
         Open (File, In_File, Place & "/" & Part);
         Read (File, Data.all, Last);
         Close (File);
         Inflation.Inflate (Data (1 .. Last), Result'Last, Result.all, Valid);
         if Valid then
            Create (File, Out_File, Place & "/" & Item.Name.all);
            Write (File, Result.all);
            Close (File);
         else
            Ada.Text_IO.Put_Line ("fetch_vectors: could not unpack " & Item.Name.all);
         end if;
         Free (Data);
         Free (Result);
      end Unpack;

      --  The files First .. Last at the same time, each with its own range.
      procedure Fetch (First, Last : Positive) is
         Items : Processes.Argument_Vectors.Vector;
      begin
         Items.Append (A ("--parallel"));
         for K in First .. Last loop
            if Items.Last_Index > Items.First_Index then
               Items.Append (A ("--next"));
            end if;
            for Text of Processes.Argument_Items'
                          [A ("--fail"), A ("--silent"), A ("--show-error"), A ("--location"), A ("--retry"), A ("3"),
                           A ("--range"), A (Span (External.USAC_Places (K))), A ("--output"), A (Part (K)),
                           A (External.USAC_Archive_URL)]
            loop
               Items.Append (Text);
            end loop;
         end loop;
         if Processes.Run_Status ("download xHE-AAC conformance files", Place, Processes.Locate_Command ("curl"), Items)
           /= 0
         then
            Ada.Text_IO.Put_Line ("fetch_vectors: could not fetch every xHE-AAC file");
         end if;
         for K in First .. Last loop
            if Ada.Directories.Exists (Place & "/" & Part (K)) then
               Unpack (External.USAC_Files (K), External.USAC_Places (K).Size, Part (K));
               Ada.Directories.Delete_File (Place & "/" & Part (K));
            end if;
         end loop;
      end Fetch;

      Batch : constant := 10;
      First : Positive := External.USAC_Files'First;
      Last  : Natural;
   begin
      if not Verify then
         Ada.Directories.Create_Path (Place);
         while First <= External.USAC_Files'Last loop
            if Ada.Directories.Exists (Place & "/" & External.USAC_Files (First).Name.all) then
               First := First + 1;
            else
               Last := First;
               while Last < External.USAC_Files'Last and then Last - First + 1 < Batch
                 and then not Ada.Directories.Exists (Place & "/" & External.USAC_Files (Last + 1).Name.all)
               loop
                  Last := Last + 1;
               end loop;
               Fetch (First, Last);
               First := Last + 1;
            end if;
         end loop;
      end if;
      Report (External.USAC_Directory, External.USAC_Files);
   end USAC_Files;

   function AC3_Address (Name : String) return String is (External.AC3_URL & Name);

   function DTS_Address (Name : String) return String is (External.DTS_URL & Name);

   function MPEG_Address (Name : String) return String is (External.MPEG_URL & Name);

   function Lossless_Address (Name : String) return String is (External.Lossless_URL & Name);

   function WMA_Address (Name : String) return String is (External.WMA_URL & Name);

   --  Files for one run of curl: Windows limits a command line to 32,767 characters.
   Group : constant := 40;

   --  Fetch the missing files of a corpus, Group at a time; then verify all of them.
   procedure Single_Files
     (Directory, What : String;
      Files           : External.Corpus_Files;
      Address         : not null access function (Name : String) return String)
   is
      Place      : constant String := Base & "/" & Directory;
      Items      : Processes.Argument_Vectors.Vector;
      Waiting    : Natural := 0;   --  the files in Items

      procedure Fetch is
      begin
         if Waiting > 0
           and then Processes.Run_Status ("download " & What & " (" & Natural'Image (Waiting) & " files)", Place,
                                          Processes.Locate_Command ("curl"), Items) /= 0
         then
            Ada.Text_IO.Put_Line ("fetch_vectors: could not fetch every file of " & What);
         end if;
         Items.Clear;
         Waiting := 0;
      end Fetch;

      procedure Start is
      begin
         for Text of Processes.Argument_Items'
                       [A ("--fail"), A ("--silent"), A ("--show-error"), A ("--location"), A ("--retry"), A ("3"),
                        A ("--parallel"), A ("--parallel-max"), A ("8"), A ("--remove-on-error"), A ("--create-dirs")]
         loop
            Items.Append (Text);
         end loop;
      end Start;
   begin
      if not Verify then
         Ada.Directories.Create_Path (Place);
         for Item of Files loop
            if not Ada.Directories.Exists (Place & "/" & Item.Name.all) then
               if Waiting = 0 then
                  Start;
               end if;
               Items.Append (A ("--output"));
               Items.Append (A (Item.Name.all));
               Items.Append (A (Address (Item.Name.all)));
               Waiting := Waiting + 1;
               if Waiting = Group then
                  Fetch;
               end if;
            end if;
         end loop;
         Fetch;
      end if;
      Report (Directory, Files);
   end Single_Files;
begin
   if Root = "" then
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "fetch_vectors: run inside the audiolib tree");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      return;
   end if;
   Opus_Vectors;
   Single_Files (External.AAC_Directory, "the AAC conformance streams", External.AAC_Files, AAC_Address'Access);
   Single_Files (External.AAC_Directory, "the HE-AAC conformance streams", External.HE_AAC_Files, AAC_Address'Access);
   USAC_Files;
   Single_Files (External.AC3_Directory, "the AC-3 samples", External.AC3_Files, AC3_Address'Access);
   Single_Files (External.DTS_Directory, "the DTS samples", External.DTS_Files, DTS_Address'Access);
   Single_Files (External.MPEG_Directory, "the MPEG audio vectors", External.MPEG_Files, MPEG_Address'Access);
   Single_Files
     (External.Lossless_Directory, "the WavPack, TTA, MLP and TrueHD samples", External.Lossless_Files,
      Lossless_Address'Access);
   Single_Files
     (External.WMA_Directory, "the samples of Windows Media Audio", External.WMA_Files,
      WMA_Address'Access);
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
