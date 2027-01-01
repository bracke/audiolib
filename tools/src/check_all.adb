with Ada.Command_Line;
with Ada.Directories;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with GNAT.OS_Lib;
with Project_Tools.Files;
with Project_Tools.Lanes;
with Project_Tools.Processes;
with Audiolib_Checks;
with Audiolib_Tool_Support;

--  The audiolib quality gate. Run from anywhere inside the repository:
--
--     alr --chdir=tools exec -- ./bin/check_all [--release] [--fresh] [--only WORD ...]
--
--  --only runs just the lanes whose label contains one of the words, such as an acceptance ID ("M0-03") or
--  "fuzz". The test suite, fuzz and GNATdoc lanes are skipped while their inputs are those they last passed
--  with (recorded under obj/gate-stamps); --fresh and --release run them anyway. Independent lanes run side
--  by side.
--
--  Every lane runs a direct command (no shell) or an in-process Ada check and is named by the acceptance ID
--  it evidences. Lanes of milestones that are not complete are reported PENDING; with --release a pending
--  lane is a failure, and the expensive lanes (coverage) run, so a release pass is never printed while a
--  requirement is skipped. The exit status is nonzero when any lane fails.
procedure Check_All is
   use Ada.Strings.Unbounded;
   package Processes renames Project_Tools.Processes;
   use type Processes.Argument_Items;
   function A (Value : String) return Unbounded_String renames Processes.Argument;

   Release  : constant Boolean := Processes.Has_Argument ("--release");
   Root     : constant String := Audiolib_Tool_Support.Root;
   Alr      : constant String := Processes.Locate_Command ("alr");
   Failures : Natural := 0;
   Pending  : Natural := 0;

   --  The milestones whose acceptance criteria are implemented and evidenced by named tests or lanes.
   Completed : constant String := "M0 M1 M2 M3 M4 M5 M6 M7 M8 M9 M10 M11 M12 M13 M14 M15 M16 M17 M18 M19 M20 M21 M22 "
     & "M23 M24 M25 M26 M27";

   --  The remaining milestones of the first release (docs/ROADMAP.md).
   Open_Milestones : constant array (Positive range <>) of Unbounded_String :=
     [1 .. 0 => Null_Unbounded_String];

   procedure Report (Lane : String; Passed : Boolean) is
   begin
      Ada.Text_IO.Put_Line ((if Passed then "PASS    " else "FAIL    ") & Lane);
      if not Passed then
         Failures := Failures + 1;
      end if;
   end Report;

   procedure Report_Findings (Lane : String; Items : Audiolib_Checks.Findings) is
      Shown : Natural := 0;
   begin
      for Item of Items loop
         Shown := Shown + 1;
         exit when Shown > 20;
         Ada.Text_IO.Put_Line ("  " & Item);
      end loop;
      Report (Lane, Items.Is_Empty);
   end Report_Findings;

   function Run (Label, Dir, Program : String; Items : Processes.Argument_Items) return Boolean is
     (Processes.Run_Status (Label, Dir, Program, Processes.Arguments (Items), Quiet => True) = 0);

   --  Runs alr with Items in Dir as a lane, unless --only leaves the lane out.
   procedure Alr_Lane (Lane, Dir : String; Items : Processes.Argument_Items) is
   begin
      if Project_Tools.Lanes.Selected (Lane) then
         Report (Lane, Run (Lane, Dir, Alr, Items));
      end if;
   end Alr_Lane;

   --  An executable path with the platform's suffix (".exe" on Windows).
   function Exe (Path : String) return String is
      Suffix : GNAT.OS_Lib.String_Access := GNAT.OS_Lib.Get_Executable_Suffix;
      Result : constant String := Path & Suffix.all;
   begin
      GNAT.OS_Lib.Free (Suffix);
      return Result;
   end Exe;

   function Tool (Name : String) return String is (Exe (Root & "/tools/bin/" & Name));

   function Wanted (Lane : String) return Boolean renames Project_Tools.Lanes.Selected;

   --  Where a lane records the fingerprint of the inputs it last passed with.
   Stamps : constant String := Root & "/obj/gate-stamps/";

   function Paths (Items : Processes.Argument_Items) return Project_Tools.Files.Path_List is
     (Project_Tools.Files.Path_List (Items));

   --  The library's own code and the code it builds on.
   function Code_Inputs return Processes.Argument_Items is
     [A (Root & "/src"), A (Root & "/audiolib.gpr"), A (Root & "/alire.toml"), A (Root & "/../hostkit/src"),
      A (Root & "/../hostkit/hostkit.gpr")];

   --  The inputs of the test suite: the code, the tests and the fixture list.
   function Test_Print return String is
     (Project_Tools.Lanes.Fingerprint
        (Paths (Code_Inputs & [A (Root & "/tests/src"), A (Root & "/tests/alire.toml"),
                               A (Root & "/tests/fixtures/MANIFEST.md")])));

   --  The inputs of the fuzz lanes: the code, the fuzzer and the fixture list.
   function Fuzz_Print return String is
     (Project_Tools.Lanes.Fingerprint
        (Paths (Code_Inputs & [A (Root & "/tools/src"), A (Root & "/tests/fixtures/MANIFEST.md")])));

   procedure Run_Lanes_In is new Project_Tools.Lanes.Run_Lanes (Report);

   --  A lane for Run_Lanes, run with Program; with a Stamp name it may be skipped while its inputs are unchanged.
   function Lane
     (Label, Program : String; Items : Processes.Argument_Items; Stamp : String := "")
      return Project_Tools.Lanes.Lane_Job is
     (Project_Tools.Lanes.Lane (Label, Program, Items, (if Stamp = "" then "" else Stamps & Stamp)));

   --  Runs the wanted lanes of Items side by side in Dir and reports each; a release run never skips.
   procedure Run_Lanes (Items : Project_Tools.Lanes.Lane_Job_List; Print : String := ""; Dir : String := Root) is
   begin
      Run_Lanes_In (Items, Dir, Print, Always_Run => Release);
   end Run_Lanes;

   --  Whether a lane may be skipped: its inputs, of fingerprint Print, are those it last passed with.
   function Unchanged (Lane, Stamp, Print : String) return Boolean is
     (Project_Tools.Lanes.Unchanged (Lane, Stamps & Stamp, Print, Always_Run => Release));

   --  Records or forgets a lane's pass, so the next run may skip it.
   procedure Remember (Stamp, Print : String; Passed : Boolean) is
   begin
      Project_Tools.Lanes.Remember (Stamps & Stamp, Print, Passed, Always_Run => Release);
   end Remember;

   --  GNATdoc and its libadalang closure build only on Linux (see the CI workflow).
   Is_Linux : constant Boolean := Ada.Directories.Exists ("/proc/self");

   --  M0-01: the pinned toolchain is the one Alire runs.
   procedure Check_Toolchain is
      Status : aliased Integer := -1;
   begin
      if not Wanted ("M0-01 toolchain gnat_native 15.2.1") then
         return;
      end if;
      Ada.Directories.Set_Directory (Root);
      declare
         Output : constant String :=
           Processes.Command_Output
             (Alr, GNAT.OS_Lib.Argument_List'[new String'("-n"), new String'("exec"), new String'("--"),
                                              new String'("gnatls"), new String'("--version")],
              Status => Status'Access);
      begin
         if Wanted ("M0-01 toolchain gnat_native 15.2.1") then
            Report ("M0-01 toolchain gnat_native 15.2.1",
                    Status = 0 and then Ada.Strings.Fixed.Index (Output, "GNATLS 15.2.") > 0);
         end if;
      end;
   end Check_Toolchain;

   --  M0-01: library, tests, smoke crate and examples build from the pinned closure and their runs pass.
   procedure Check_Builds is
   begin
      Alr_Lane ("M0-01 library builds (validation, static) with zero warnings", Root,
                [A ("-n"), A ("build"), A ("--"), A ("-XAUDIOLIB_BUILD_MODE=validation"),
                 A ("-XMEDIA_PATENTED_FORMATS=disabled")]);
      Alr_Lane ("M0-01 library builds (release, static)", Root,
                [A ("-n"), A ("build"), A ("--"), A ("-XAUDIOLIB_BUILD_MODE=release"),
                 A ("-XMEDIA_PATENTED_FORMATS=disabled")]);
      Alr_Lane ("M0-01 library builds (validation, static-pic)", Root,
                [A ("-n"), A ("build"), A ("--"), A ("-XAUDIOLIB_LIBRARY_KIND=static-pic"),
                 A ("-XHOSTKIT_LIBRARY_TYPE=static-pic"), A ("-XMEDIA_PATENTED_FORMATS=disabled")]);
      Alr_Lane ("M0-01 library builds (validation, relocatable)", Root,
                [A ("-n"), A ("build"), A ("--"), A ("-XAUDIOLIB_LIBRARY_KIND=relocatable"),
                 A ("-XHOSTKIT_LIBRARY_TYPE=relocatable"), A ("-XMEDIA_PATENTED_FORMATS=disabled")]);
      Alr_Lane ("M27-01 library builds (release, static) with the patented formats", Root,
                [A ("-n"), A ("build"), A ("--"), A ("-XAUDIOLIB_BUILD_MODE=release"),
                 A ("-XMEDIA_PATENTED_FORMATS=enabled")]);
      Alr_Lane ("M0-01 test suite builds", Root & "/tests", [A ("-n"), A ("build")]);
      Alr_Lane ("M27-01 test suite builds without the patented formats", Root & "/tests",
                [A ("-n"), A ("build"), A ("--"), A ("-XMEDIA_PATENTED_FORMATS=disabled")]);
      Run_Lanes
        ([Lane ("M2-01 M5-02 M6-02 M7-02 M10-02 M13-02 M19-01 M20-02 M24-02 the FLAC, Opus, AAC, AC-3, DTS, "
                & "TrueHD, WMA and MPEG files match their digests", Tool ("fetch_vectors"), [1 .. 0 => <>]),
          Lane ("M3-02 M3-03 the Vorbis oracle files match their pinned digests", Tool ("make_vorbis_oracle"),
                [A ("--check")]),
          Lane ("M5-03 the Opus oracle files match their pinned digests", Tool ("make_opus_oracle"), [A ("--check")]),
          Lane ("M6-03 the AAC oracle files match their pinned digests", Tool ("make_aac_oracle"), [A ("--check")]),
          Lane ("M7-03 the AC-3 oracle files match their pinned digests", Tool ("make_ac3_oracle"), [A ("--check")]),
          Lane ("M13-03 M19-02 the DTS oracle files match their pinned digests", Tool ("make_dts_oracle"),
                [A ("--check")]),
          Lane ("M20-01 the MLP and TrueHD streams that FFmpeg confirmed match their pinned digests",
                Tool ("make_mlp_oracle"), [A ("--check")]),
          Lane ("M9-03 the ALAC files match their pinned digests", Tool ("make_alac_oracle"), [A ("--check")]),
          Lane ("M12-01 the ADPCM blocks that FFmpeg confirmed match their pinned digests",
                Tool ("make_adpcm_oracle"), [A ("--check")]),
          Lane ("M10-03 the MPEG audio oracle files match their pinned digests", Tool ("make_mpeg_oracle"),
                [A ("--check")]),
          Lane ("M17-01 the Speex oracle files match their pinned digests", Tool ("make_speex_oracle"),
                [A ("--check")]),
          Lane ("M18-01 the AMR oracle files match their pinned digests", Tool ("make_amr_oracle"),
                [A ("--check")]),
          Lane ("M23-01 M23-02 the oracle files of Flash sound match their pinned digests", Tool ("make_flash_oracle"),
                [A ("--check")]),
          Lane ("M24-01 the Windows Media Audio oracle files match their pinned digests", Tool ("make_wma_oracle"),
                [A ("--check")])]);
      Run_Lanes
        ([Lane ("M0-01 test suite passes (a failure exits nonzero)", Exe (Root & "/tests/bin/audiolib_tests"),
                [1 .. 0 => <>], Stamp => "tests"),
          Lane ("M27-01 M27-02 test suite passes without the patented formats",
                Exe (Root & "/tests/bin/plain/audiolib_tests"), [1 .. 0 => <>], Stamp => "tests-plain")],
         Print => Test_Print, Dir => Root & "/tests");
      Alr_Lane ("M0-01 public API smoke crate builds", Root & "/public_api_smoke", [A ("-n"), A ("build")]);
      if Wanted ("M0-01 public API smoke run passes") then
         Report ("M0-01 public API smoke run passes",
                 Run ("smoke", Root & "/public_api_smoke", Exe (Root & "/public_api_smoke/bin/public_api_smoke"),
                      [1 .. 0 => <>]));
      end if;
      Alr_Lane ("M0-01 examples build", Root & "/examples", [A ("-n"), A ("build")]);
      if Wanted ("M0-01 M4-01 inspect_audio self-test on a generated file and the Vorbis and Opus oracle streams") then
         Report ("M0-01 M4-01 inspect_audio self-test on a generated file and the Vorbis and Opus oracle streams",
                 Run ("inspect_audio", Root & "/examples", Exe (Root & "/examples/bin/inspect_audio"),
                      [A ("--self-test"), A (Root & "/tests/fixtures/oracle")]));
      end if;
      if Wanted ("M4-01 decode_audio self-test: generated WAV files and the Vorbis oracle streams to WAV") then
         Report ("M4-01 decode_audio self-test: generated WAV files and the Vorbis oracle streams to WAV",
                 Run ("decode_audio", Root & "/examples", Exe (Root & "/examples/bin/decode_audio"),
                      [A ("--self-test"), A (Root & "/tests/fixtures/oracle")]));
      end if;
      if Wanted ("M25-02 encode_audio self-test: a FLAC file is read back exactly, and an AAC file") then
         Report ("M25-02 encode_audio self-test: a FLAC file is read back exactly, and an AAC file",
                 Run ("encode_audio", Root & "/examples", Exe (Root & "/examples/bin/encode_audio"),
                      [1 .. 1 => A ("--self-test")]));
      end if;
   end Check_Builds;

   --  M0-02: every check rejects its mutations; the tree holds no foreign source or script.
   procedure Check_Tooling is
   begin
      if Wanted ("M0-02 tooling rejects foreign source, missing IDs, unsupported claims, unlicensed fixtures") then
         Report_Findings
           ("M0-02 tooling rejects foreign source, missing IDs, unsupported claims, unlicensed fixtures",
            Audiolib_Checks.Self_Test);
      end if;
      if Wanted ("M0-02 no foreign source or scripts in the tree") then
         Report_Findings ("M0-02 no foreign source or scripts in the tree", Audiolib_Checks.Foreign_Sources (Root));
      end if;
      declare
         Evidence : Unbounded_String;
      begin
         for Path of Project_Tools.Files.List_Tree (Root & "/tests/src", "*.adb") loop
            Append (Evidence, Project_Tools.Files.Read_Raw_File (To_String (Path)));
         end loop;
         Append (Evidence, Project_Tools.Files.Read_Raw_File (Root & "/tools/src/check_all.adb"));
         if Wanted ("M0-02 every acceptance ID of " & Completed & " is named by a test or lane") then
            Report_Findings
              ("M0-02 every acceptance ID of " & Completed & " is named by a test or lane",
               Audiolib_Checks.Missing_Acceptance_IDs
                 (Project_Tools.Files.Read_Raw_File (Root & "/docs/IMPLEMENTATION_PLAN.md"), Completed,
                  To_String (Evidence)));
         end if;
      end;
      if Wanted ("M0-02 every fixture has a licence") then
         Report_Findings ("M0-02 every fixture has a licence",
                          Audiolib_Checks.Unlicensed_Fixtures
                            (Project_Tools.Files.Read_Raw_File (Root & "/tests/fixtures/MANIFEST.md")));
      end if;
      if Wanted ("M0-02 fixture manifest matches the generators") then
         Report ("M0-02 fixture manifest matches the generators",
                 Run ("check_fixtures", Root, Tool ("check_fixtures"), [1 .. 0 => <>]));
      end if;
   end Check_Tooling;

   --  M0-03: GNATdoc generates the public documentation with no warning in a public specification.
   procedure Check_GNATdoc is
      Docs_Lane  : constant String := "M0-03 GNATdoc public documentation with zero warnings";
      Docs_Print : constant String :=
        Project_Tools.Lanes.Fingerprint (Paths ([A (Root & "/src"), A (Root & "/docs/public_docs.gpr")]));
      Status : aliased Integer := -1;
      Bad    : Natural := 0;
   begin
      if not Is_Linux then
         Ada.Text_IO.Put_Line ("SKIP    M0-03 GNATdoc public documentation (runs on the Linux lane)");
         return;
      elsif not Wanted (Docs_Lane) or else Unchanged (Docs_Lane, "gnatdoc", Docs_Print) then
         return;
      end if;
      Project_Tools.Files.Delete_Tree (Root & "/obj/docs/html");
      Ada.Directories.Create_Path (Root & "/obj/docs");
      Ada.Directories.Set_Directory (Root);
      declare
         Output : constant String :=
           Processes.Command_Output
             (Alr, GNAT.OS_Lib.Argument_List'
                [new String'("-n"), new String'("exec"), new String'("--"), new String'("gnatdoc"),
                 new String'("-P"), new String'("docs/public_docs.gpr"), new String'("--style"),
                 new String'("leading"), new String'("--generate"), new String'("public"),
                 new String'("--backend"), new String'("html"), new String'("--warnings"),
                 new String'("-O"), new String'("obj/docs/html")],
              Status => Status'Access, Err_To_Out => True);
         First : Positive := Output'First;
      begin
         while First <= Output'Last loop
            declare
               Last : Natural := Ada.Strings.Fixed.Index (Output (First .. Output'Last), [ASCII.LF]);
            begin
               if Last = 0 then
                  Last := Output'Last + 1;
               end if;
               declare
                  Line : constant String := Output (First .. Last - 1);
               begin
                  if Ada.Strings.Fixed.Index (Line, "audiolib") > 0
                    and then Ada.Strings.Fixed.Index (Line, "audiolib-internal") = 0
                    and then Ada.Strings.Fixed.Index (Line, ".ads:") > 0
                    and then not (Line'Length > 0 and then Line (Line'First) = '<')
                  then
                     Bad := Bad + 1;
                     if Bad <= 20 then
                        Ada.Text_IO.Put_Line ("  gnatdoc: " & Line);
                     end if;
                  end if;
               end;
               First := Last + 1;
            end;
         end loop;
      end;
      declare
         Passed : constant Boolean :=
           Status = 0 and then Bad = 0 and then Ada.Directories.Exists (Root & "/obj/docs/html/index.html");
      begin
         Report (Docs_Lane, Passed);
         Remember ("gnatdoc", Docs_Print, Passed);
      end;
   end Check_GNATdoc;

   --  M0-03: no advertised support without verification; public documentation complete.
   procedure Check_Documentation is
      Missing : Audiolib_Checks.Findings;
   begin
      if Wanted ("M0-03 the support matrix claims exactly the verified capabilities") then
         Report_Findings ("M0-03 the support matrix claims exactly the verified capabilities",
                          Audiolib_Checks.Unsupported_Claims
                            (Project_Tools.Files.Read_Raw_File (Root & "/docs/FORMAT_SUPPORT.md")));
      end if;
      for Spec of Project_Tools.Files.List_Tree (Root & "/src", "audiolib*.ads") loop
         declare
            Name : constant String := Ada.Directories.Simple_Name (To_String (Spec));
         begin
            if Ada.Strings.Fixed.Index (Name, "audiolib-internal") /= Name'First then
               Missing.Append_Vector
                 (Audiolib_Checks.Undocumented (Project_Tools.Files.Read_Raw_File (To_String (Spec)), Name));
            end if;
         end;
      end loop;
      if Wanted ("M0-03 every public declaration has a GNATdoc comment and every package a @summary") then
         Report_Findings ("M0-03 every public declaration has a GNATdoc comment and every package a @summary",
                          Missing);
      end if;
      Check_GNATdoc;
      if Wanted ("M0-03 docs/ERRORS.md lists every status and diagnostic code") then
         Report_Findings ("M0-03 docs/ERRORS.md lists every status and diagnostic code",
                          Audiolib_Checks.Unlisted_Codes
                            (Project_Tools.Files.Read_Raw_File (Root & "/docs/ERRORS.md")));
      end if;
      for Doc of Processes.Argument_Items'
                 [A ("README.md"), A ("AGENTS.md"), A ("CHANGELOG.md"), A ("LICENSE"), A ("docs/SPECIFICATION.md"),
                  A ("docs/IMPLEMENTATION_PLAN.md"), A ("docs/ARCHITECTURE.md"), A ("docs/API.md"),
                  A ("docs/FORMAT_SUPPORT.md"), A ("docs/STANDARDS.md"), A ("docs/DEPENDENCIES.md"),
                  A ("docs/SECURITY.md"), A ("docs/ERRORS.md"), A ("docs/TESTING.md"), A ("docs/ROADMAP.md")]
      loop
         if not Project_Tools.Files.File_Exists (Root & "/" & To_String (Doc)) then
            Missing.Append ("missing " & To_String (Doc));
         end if;
      end loop;
      if Wanted ("M0-03 the documentation set exists") then
         Report_Findings ("M0-03 the documentation set exists", Missing);
      end if;
   end Check_Documentation;

   --  M0-04: every crate of the resolved closure is reviewed in docs/DEPENDENCIES.md.
   procedure Check_Dependencies is
      Status : aliased Integer := -1;
      Missing : Audiolib_Checks.Findings;
   begin
      if not Wanted ("M0-04 every crate of the dependency closure is reviewed") then
         return;
      end if;
      Ada.Directories.Set_Directory (Root);
      declare
         Output : constant String :=
           Processes.Command_Output
             (Alr, GNAT.OS_Lib.Argument_List'[new String'("-n"), new String'("show"), new String'("--tree")],
              Status => Status'Access);
         Doc    : constant String := Project_Tools.Files.Read_Raw_File (Root & "/docs/DEPENDENCIES.md");
         --  A crate with only direct dependencies has no tree section.
         Tree   : constant Natural :=
           (if Ada.Strings.Fixed.Index (Output, "Dependencies (tree):") > 0
            then Ada.Strings.Fixed.Index (Output, "Dependencies (tree):")
            else Ada.Strings.Fixed.Index (Output, "Dependencies (direct):"));
         First  : Positive := (if Tree = 0 then Output'Last + 1 else Tree);
      begin
         while First <= Output'Last loop
            declare
               Last : Natural := Ada.Strings.Fixed.Index (Output (First .. Output'Last), [ASCII.LF]);
            begin
               if Last = 0 then
                  Last := Output'Last + 1;
               end if;
               declare
                  Line  : constant String := Output (First .. Last - 1);
                  Start : Natural := Line'First;
                  Equal : constant Natural := Ada.Strings.Fixed.Index (Line, "=");
               begin
                  while Start <= Line'Last and then Line (Start) in ' ' | '|' | '+' | '-' loop
                     Start := Start + 1;
                  end loop;
                  if Equal > Start then
                     declare
                        Crate : constant String := Line (Start .. Equal - 1);
                     begin
                        if Ada.Strings.Fixed.Index (Doc, "`" & Crate & "`") = 0 and then not Missing.Contains (Crate)
                        then
                           Missing.Append (Crate);
                        end if;
                     end;
                  end if;
               end;
               First := Last + 1;
            end;
         end loop;
         if Status /= 0 or else Tree = 0 then
            Missing.Append ("alr show --tree failed (status" & Status'Image & "): "
                            & Output (Output'First .. Natural'Min (Output'Last, Output'First + 300)));
         end if;
      end;
      if Wanted ("M0-04 every crate of the dependency closure is reviewed") then
         Report_Findings ("M0-04 every crate of the dependency closure is reviewed", Missing);
      end if;
   end Check_Dependencies;

   --  M0-02: every build mode keeps the checks and no source suppresses them.
   procedure Check_Checks_Kept is
      Weakened : Audiolib_Checks.Findings :=
        Audiolib_Checks.Weakened_Project (Project_Tools.Files.Read_Raw_File (Root & "/audiolib.gpr"));
   begin
      for Path of Project_Tools.Files.List_Tree (Root & "/src", "*.ad?") loop
         Weakened.Append_Vector
           (Audiolib_Checks.Weakened_Source (Project_Tools.Files.Read_Raw_File (To_String (Path)),
                                             Ada.Directories.Simple_Name (To_String (Path))));
      end loop;
      if Wanted ("M0-02 every build mode keeps -gnata -gnato -gnatVa and no source suppresses checks") then
         Report_Findings ("M0-02 every build mode keeps -gnata -gnato -gnatVa and no source suppresses checks",
                          Weakened);
      end if;
   end Check_Checks_Kept;

   --  M1-06, M2-06, M3-06, M5-06, M6-06, M7-06, M9-04 and M10-06: mutated inputs never raise.
   procedure Check_Fuzz is
   begin
      Run_Lanes
        ([Lane ("M1-06 fuzz smoke: mutated fixtures never raise", Tool ("fuzz_audio"),
                [A ("--iterations"), A ((if Release then "400" else "40"))], Stamp => "fuzz"),
          Lane ("M2-06 fuzz: mutated FLAC fixtures and testbench files never raise", Tool ("fuzz_audio"),
                [A ("--iterations"), A ((if Release then "40" else "5")), A ("--flac"),
                 A (Root & "/tests/fixtures/external/flac-test-files")], Stamp => "fuzz-flac"),
          Lane ("M3-06 fuzz: mutated Ogg Vorbis and Ogg FLAC fixtures, oracle streams and Vorbis headers never raise",
                Tool ("fuzz_audio"),
                [A ("--iterations"), A ((if Release then "200" else "20")), A ("--seed"), A ("3003"),
                 A ("--corpus"), A (Root & "/tests/fixtures/oracle")], Stamp => "fuzz-ogg"),
          Lane ("M5-06 M6-06 M7-06 M9-04 M10-06 M12-04 M13-06 fuzz: mutated packets of the other codecs never raise",
                Tool ("fuzz_audio"),
                [A ("--iterations"), A ((if Release then "200" else "20")), A ("--seed"), A ("5005"),
                 A ("--corpus"), A (Root & "/tests/fixtures/oracle")], Stamp => "fuzz-packets")],
         Print => Fuzz_Print);
   end Check_Fuzz;

   procedure Check_Coverage is
   begin
      if Release then
         if Wanted ("M0-01 library line coverage at or above the recorded minimum") then
            Report ("M0-01 library line coverage at or above the recorded minimum",
                    Run ("coverage", Root, Tool ("check_coverage"), [1 .. 0 => <>]));
         end if;
      else
         Ada.Text_IO.Put_Line ("SKIP    library line coverage (runs with --release)");
      end if;
   end Check_Coverage;

begin
   if Root = "" then
      Ada.Text_IO.Put_Line ("check_all: run inside the audiolib repository");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      return;
   elsif Release and then Project_Tools.Lanes.Filtered then
      Ada.Text_IO.Put_Line ("check_all: a release run checks every lane; leave out --only");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      return;
   end if;
   Check_Toolchain;
   Check_Builds;
   Check_Tooling;
   Check_Documentation;
   Check_Dependencies;
   if Wanted ("M0-03 support check tool agrees") then
      Report ("M0-03 support check tool agrees", Run ("check_support", Root, Tool ("check_support"), [1 .. 0 => <>]));
   end if;
   Check_Checks_Kept;
   Check_Fuzz;
   Check_Coverage;
   for Milestone of Open_Milestones loop
      Ada.Text_IO.Put_Line ("PENDING " & To_String (Milestone));
      Pending := Pending + 1;
   end loop;
   --  M4-02: the release run is complete: every lane above passed (coverage included) and nothing is pending.
   if Release then
      if Wanted ("M4-02 release qualification: every lane passed, coverage at or above the minimum, none pending") then
         Report ("M4-02 release qualification: every lane passed, coverage at or above the minimum, none pending",
                 Failures = 0 and then Pending = 0);
      end if;
   else
      Ada.Text_IO.Put_Line ("SKIP    M4-02 release qualification (runs with --release)");
   end if;
   Ada.Text_IO.Put_Line ("check_all:" & Failures'Image & " failed," & Pending'Image & " pending"
                         & (if Project_Tools.Lanes.Filtered then ", only the lanes named by --only ran" else ""));
   if Failures > 0 or else (Release and then Pending > 0) then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Check_All;
