with Ada.Command_Line;
with Ada.Directories;
with Ada.Streams;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with GNAT.SHA256;
with Project_Tools.Processes;
with Audiolib_Fixtures.AAC_Oracle;
with Audiolib_Tool_Support;

--  The AAC offline oracle (docs/TESTING.md). For each case of Audiolib_Fixtures.AAC_Oracle this writes the signal
--  as a float WAV, encodes it with FFmpeg's AAC encoder into ADTS, and decodes that with FFmpeg's AAC decoder to
--  32-bit float samples under tests/fixtures/oracle/, printing each file's size and SHA-256 for the case table.
--  From the streams of 960-sample frames and of High Efficiency AAC of ISO/IEC 14496-26 it keeps blocks of FFmpeg's
--  output; the latter need FFmpeg 9.1, as earlier versions do not replicate the bands of 960-sample frames.
--  With --check it only verifies the committed files against the table. It is run by hand when the cases change,
--  never by the tests; FFmpeg is not needed otherwise.
procedure Make_AAC_Oracle is
   use Ada.Strings.Unbounded;
   package Processes renames Project_Tools.Processes;
   package Oracle renames Audiolib_Fixtures.AAC_Oracle;
   function A (Value : String) return Unbounded_String renames Processes.Argument;

   Target   : constant String := Audiolib_Tool_Support.Root & "/" & Oracle.Directory;
   Check    : constant Boolean :=
     Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--check";
   Failures : Natural := 0;

   subtype Box_Name is String (1 .. 4);
   type Name_List is array (Positive range <>) of Box_Name;
   type Argument_List is array (Positive range <>) of Unbounded_String;

   function Image (N : Integer) return String is (Audiolib_Tool_Support.Image (Long_Long_Integer (N)));

   function FFmpeg (Step : String; Items : Processes.Argument_Vectors.Vector) return Boolean is
     (Processes.Run_Status (Step, Target, Processes.Locate_Command ("ffmpeg"), Items) = 0);

   procedure Produce (Item : Oracle.Case_Info) is
      Stream : constant String := Target & "/" & Item.Name.all & ".aac";
      PCM    : constant String := Target & "/" & Item.Name.all & ".f32";
      Input  : constant String := Target & "/input.wav";
      Args   : Processes.Argument_Vectors.Vector;

      procedure Add (Value : String) is
      begin
         Args.Append (A (Value));
      end Add;
   begin
      Audiolib_Tool_Support.Write_Bytes (Input, Oracle.Signal_WAV (Item));
      Add ("-hide_banner"); Add ("-loglevel"); Add ("error"); Add ("-y"); Add ("-i"); Add (Input);
      Add ("-c:a"); Add ("aac"); Add ("-aac_pns"); Add ("0"); Add ("-b:a"); Add (Image (Item.Bitrate) & "k");
      Add ("-map_metadata"); Add ("-1"); Add ("-fflags"); Add ("+bitexact"); Add ("-flags:a"); Add ("+bitexact");
      Add ("-f"); Add ("adts"); Add (Stream);
      if not FFmpeg ("encode " & Item.Name.all, Args) then
         Ada.Text_IO.Put_Line ("make_aac_oracle: FFmpeg could not encode " & Item.Name.all);
         Failures := Failures + 1;
      end if;
      Ada.Directories.Delete_File (Input);
      Args.Clear;
      Add ("-hide_banner"); Add ("-loglevel"); Add ("error"); Add ("-y");
      --  Without -strict 1, FFmpeg takes channel configuration 7 for mislabelled 7.1 with side channels.
      Add ("-strict"); Add ("1"); Add ("-c:a"); Add ("aac"); Add ("-i"); Add (Stream);
      Add ("-f"); Add ("f32le"); Add ("-c:a"); Add ("pcm_f32le"); Add (PCM);
      if not FFmpeg ("decode " & Item.Name.all, Args) then
         Ada.Text_IO.Put_Line ("make_aac_oracle: FFmpeg could not decode " & Item.Name.all);
         Failures := Failures + 1;
      end if;
   end Produce;

   --  An MP4 file whose AudioSpecificConfig, of two bytes, also says that there is no spectral band replication.
   --  FFmpeg otherwise finds it in the blocks and decodes it too.
   function Plain (Data : Audiolib_Fixtures.Byte_Array) return Audiolib_Fixtures.Byte_Array is
      use Ada.Streams;
      Added  : constant := 3;
      Old    : Stream_Element_Array := Data;
      Place  : Stream_Element_Offset := Old'First;
      Movie  : Stream_Element_Offset;

      --  Move Place to the next box or tag Name; its size is in the four bytes before.
      procedure Find (Name : String) is
      begin
         while (for some K in 0 .. 3 =>
                  Old (Place + Stream_Element_Offset (K)) /= Character'Pos (Name (Name'First + K)))
         loop
            Place := Place + 1;
         end loop;
      end Find;

      --  Add Added to the big-endian number of four bytes at From.
      procedure Grow (From : Stream_Element_Offset) is
         Value : Long_Long_Integer := Added;
      begin
         for K in Stream_Element_Offset range 0 .. 3 loop
            Value := Value + Long_Long_Integer (Old (From + K)) * 256 ** Natural (3 - K);
         end loop;
         for K in reverse Stream_Element_Offset range 0 .. 3 loop
            Old (From + K) := Stream_Element (Value mod 256);
            Value := Value / 256;
         end loop;
      end Grow;

      --  Add Added to the length of the descriptor at Place and move to its content.
      procedure Grow_Descriptor is
      begin
         loop
            Place := Place + 1;
            exit when Old (Place) < 128;
         end loop;
         Old (Place) := Old (Place) + Added;
         Place := Place + 1;
      end Grow_Descriptor;
   begin
      Find ("moov");
      Movie := Place;
      Grow (Place - 4);
      for Name of Name_List'["trak", "mdia", "minf", "stbl", "stsd", "mp4a", "esds"] loop
         Find (Name);
         Grow (Place - 4);
      end loop;
      Place := Place + 8;
      Grow_Descriptor;
      Place := Place + 3;
      Grow_Descriptor;
      Place := Place + 13;
      Grow_Descriptor;
      declare
         --  After the two bytes: the sync word 16#2B7#, object type 5 and a zero flag.
         Config : constant Stream_Element_Offset := Place;
         Extra  : constant Stream_Element_Array := [2#0101_0110#, 2#1110_0101#, 2#0000_0000#];
      begin
         Place := Old'First;
         Find ("mdat");
         if Place > Movie then
            --  The samples move with the end of the movie box.
            Place := Movie;
            Find ("stco");
            for K in 1 .. Stream_Element_Offset (Old (Place + 11)) + 256 * Stream_Element_Offset (Old (Place + 10)) loop
               Grow (Place + 8 + 4 * K);
            end loop;
         end if;
         return Old (Old'First .. Config + 1) & Extra & Old (Config + 2 .. Old'Last);
      end;
   end Plain;

   procedure Produce (Item : Oracle.Compact_Case) is
      Input   : constant String := Target & "/input.mp4";
      Decoded : constant String := Target & "/decoded.f32";
      Size    : constant := 960 * 4;
      Args    : Processes.Argument_Vectors.Vector;
   begin
      Audiolib_Tool_Support.Write_Bytes
        (Input, Plain (Audiolib_Tool_Support.Read_Bytes
                         (Audiolib_Tool_Support.Root & "/tests/fixtures/external/aac-conformance/"
                          & Item.Name.all & ".mp4")));
      for Value of Argument_List'
        [A ("-hide_banner"), A ("-loglevel"), A ("error"), A ("-y"), A ("-c:a"), A ("aac"), A ("-i"), A (Input),
         A ("-f"), A ("f32le"), A ("-c:a"), A ("pcm_f32le"), A (Decoded)]
      loop
         Args.Append (Value);
      end loop;
      if FFmpeg ("decode " & Item.Name.all, Args) then
         declare
            use Ada.Streams;
            Samples : constant Audiolib_Fixtures.Byte_Array := Audiolib_Tool_Support.Read_Bytes (Decoded);
            Block   : constant Stream_Element_Offset := Stream_Element_Offset (Size * Item.Channels);
            First   : constant Stream_Element_Offset := Samples'First + Stream_Element_Offset (Item.First) * Block;
         begin
            Audiolib_Tool_Support.Write_Bytes
              (Target & "/" & Item.Name.all & ".f32",
               Samples (First .. First + Stream_Element_Offset (Item.Blocks) * Block - 1));
         end;
         Ada.Directories.Delete_File (Decoded);
      else
         Ada.Text_IO.Put_Line ("make_aac_oracle: FFmpeg could not decode " & Item.Name.all);
         Failures := Failures + 1;
      end if;
      Ada.Directories.Delete_File (Input);
   end Produce;

   procedure Produce (Item : Oracle.Extended_Case) is
      Decoded : constant String := Target & "/decoded.f32";
      Args    : Processes.Argument_Vectors.Vector;
   begin
      for Value of Argument_List'
        [A ("-hide_banner"), A ("-loglevel"), A ("error"), A ("-y"), A ("-ignore_editlist"), A ("1"),
         A ("-c:a"), A ("aac"), A ("-i"),
         A (Audiolib_Tool_Support.Root & "/tests/fixtures/external/aac-conformance/" & Item.Name.all & ".mp4")]
      loop
         Args.Append (Value);
      end loop;
      if Item.Channels = 1 then
         Args.Append (A ("-af"));
         Args.Append (A ("pan=mono|c0=c0"));
      end if;
      for Value of Argument_List'[A ("-f"), A ("f32le"), A ("-c:a"), A ("pcm_f32le"), A (Decoded)] loop
         Args.Append (Value);
      end loop;
      if FFmpeg ("decode " & Item.Name.all, Args) then
         declare
            use Ada.Streams;
            Samples : constant Audiolib_Fixtures.Byte_Array := Audiolib_Tool_Support.Read_Bytes (Decoded);
            Block   : constant Stream_Element_Offset := Stream_Element_Offset (4 * Item.Length * Item.Channels);
            First   : constant Stream_Element_Offset := Samples'First + Stream_Element_Offset (Item.First) * Block;
         begin
            Audiolib_Tool_Support.Write_Bytes
              (Target & "/" & Item.Name.all & ".he.f32",
               Samples (First .. First + Stream_Element_Offset (Item.Blocks) * Block - 1));
         end;
         Ada.Directories.Delete_File (Decoded);
      else
         Ada.Text_IO.Put_Line ("make_aac_oracle: FFmpeg could not decode " & Item.Name.all);
         Failures := Failures + 1;
      end if;
   end Produce;

   procedure Verify_File (Label : String; Path : String; Size : Natural; Digest : String) is
   begin
      if not Ada.Directories.Exists (Path) then
         Ada.Text_IO.Put_Line ("make_aac_oracle: missing " & Label);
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
      Verify_File (Item.Name.all & ".aac", Target & "/" & Item.Name.all & ".aac", Item.AAC_Size,
                   Item.AAC_Digest.all);
      Verify_File (Item.Name.all & ".f32", Target & "/" & Item.Name.all & ".f32", Item.PCM_Size,
                   Item.PCM_Digest.all);
   end loop;
   for Item of Oracle.Compact_Cases loop
      if not Check then
         Produce (Item);
      end if;
      Verify_File (Item.Name.all & ".f32", Target & "/" & Item.Name.all & ".f32",
                   960 * 4 * Item.Channels * Item.Blocks, Item.PCM_Digest.all);
   end loop;
   for Item of Oracle.Extended_Cases loop
      if not Check then
         Produce (Item);
      end if;
      Verify_File (Item.Name.all & ".he.f32", Target & "/" & Item.Name.all & ".he.f32",
                   4 * Item.Length * Item.Channels * Item.Blocks, Item.PCM_Digest.all);
   end loop;
   if Failures > 0 then
      Ada.Text_IO.Put_Line ("make_aac_oracle:" & Failures'Image & " failures");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Make_AAC_Oracle;
