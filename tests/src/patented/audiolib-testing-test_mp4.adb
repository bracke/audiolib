with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Audiolib.Container_Tags;
with Audiolib.Sources;
with Audiolib.Descriptions;
with Audiolib.Flac_Tags;
with Interfaces;
with Audiolib.Buffers;
with Audiolib.Decoders;
with Audiolib.Diagnostics;
with Audiolib.Limits;
with Audiolib.Readers;
with Audiolib.Testing.Support;
with Audiolib_Fixtures;
with Audiolib_Fixtures.AAC;
with Audiolib_Fixtures.External;

package body Audiolib.Testing.Test_MP4 is

   use Audiolib.Testing.Support;
   use Interfaces;
   use type Byte_Offset;
   use type Byte_Array;

   package DG renames Audiolib.Diagnostics;
   package F renames Audiolib_Fixtures;
   package FA renames Audiolib_Fixtures.AAC;
   package X renames Audiolib_Fixtures.External;

   Default : Audiolib.Limits.Limits renames Audiolib.Limits.Default;

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M14 MP4"));

   package Float_Vectors is new Ada.Containers.Vectors (Natural, Long_Float);
   type Channel_Floats is array (1 .. 8) of Float_Vectors.Vector;
   type Natural_Array is array (Positive range <>) of Natural;

   No_Bytes : constant Byte_Array := [1 .. 0 => 0];

   function In_Tests (Path : String) return String is
     (if Ada.Directories.Exists (Path) then Path else Path (Path'First + 6 .. Path'Last));

   function Conformance_Directory return String is (In_Tests ("tests/fixtures/external/" & X.AAC_Directory));

   function Load (Path : String) return Byte_Array is
      use Ada.Streams.Stream_IO;
      File : File_Type;
   begin
      Open (File, In_File, Path);
      declare
         Result : Byte_Array (1 .. Byte_Offset (Size (File)));
         Last   : Byte_Offset;
      begin
         Read (File, Result, Last);
         Close (File);
         return Result (1 .. Last);
      end;
   end Load;

   function Number (Value : Unsigned_64; Bytes : Positive) return Byte_Array is
      B : F.Builder;
   begin
      B.Word (Value, Bytes, True);
      return B.To_Array;
   end Number;

   function N4 (Value : Natural) return Byte_Array is (Number (Unsigned_64 (Value), 4));

   function Text (Value : String) return Byte_Array is
      Result : Byte_Array (1 .. Value'Length);
   begin
      for K in Result'Range loop
         Result (K) := Character'Pos (Value (Value'First + Integer (K) - 1));
      end loop;
      return Result;
   end Text;

   function Zeros (Count : Natural) return Byte_Array is [1 .. Byte_Offset (Count) => 0];

   function Box (Kind : String; Data : Byte_Array) return Byte_Array is (N4 (Data'Length + 8) & Text (Kind) & Data);

   function Full (Kind : String; Data : Byte_Array; Version : Byte := 0) return Byte_Array is
     (Box (Kind, Byte_Array'[Version, 0, 0, 0] & Data));

   --  An MPEG-4 descriptor, its length in one byte or in the four a writer may use.
   function Descriptor (Tag : Byte; Data : Byte_Array; Long : Boolean) return Byte_Array is
     (if Long then Byte_Array'[Tag, 16#80#, 16#80#, 16#80#, Byte (Data'Length)] & Data
      else Byte_Array'[Tag, Byte (Data'Length)] & Data)
     with Pre => Data'Length < 128;

   --  The rate and movie time scale of the files built from al00_44.
   Rate        : constant := 44_100;
   Movie_Scale : constant := 600;

   --  How a file is built from the packets of a conformance stream.
   type Shape is record
      Format       : String (1 .. 4) := "mp4a";
      Object_Type  : Byte := 16#40#;
      Version      : Natural := 0;        --  of the sound description
      In_Wave      : Boolean := False;    --  the esds box in a QuickTime wave box
      Long_Lengths : Boolean := False;    --  descriptor lengths in four bytes
      Sound        : Boolean := True;     --  a sound track
      Video_First  : Boolean := False;    --  a video track before it
      Movie_Last   : Boolean := False;    --  the movie box behind the media data
      Wide         : Boolean := False;    --  co64 and not stco
      Large_Data   : Boolean := False;    --  a 64-bit size for the media data
      Edit         : Boolean := False;    --  an edit list
      Delay_Edit   : Boolean := False;    --  an empty edit before it
      Second_Edit  : Boolean := False;    --  and another edit behind it
      Skip         : Natural := 0;        --  the media time of the edit
      Segment      : Natural := 0;        --  its duration in the movie time scale
      Sizes_Box    : String (1 .. 4) := "stsz";
      Fragments    : Boolean := False;    --  an mvex box
      Cut          : Natural := 0;        --  bytes cut off the end
      Bad_Packet   : Natural := 0;        --  a packet whose bytes are overwritten
   end record;

   type Shape_List is array (Positive range <>) of Shape;

   --  An MP4 file of the packets (1 .. Last_Index) of Packets, whose element 0 is the AudioSpecificConfig: three
   --  packets in each of the first four chunks, seven in each one after.
   function File_Of (Item : Shape; Packets : FA.Packet_Vectors.Vector) return Byte_Array is
      Count  : constant Natural := Packets.Last_Index;
      Before : array (1 .. Count + 1) of Natural := [others => 0];
      Chunks : constant Natural := (if Count <= 12 then (Count + 2) / 3 else 4 + (Count - 12 + 6) / 7);
   begin
      for K in 1 .. Count loop
         Before (K + 1) := Before (K) + Packets.Element (K)'Length;
      end loop;
      declare
         Data : Byte_Array (1 .. Byte_Offset (Before (Count + 1)));

         function First_Of (Chunk : Positive) return Positive is
           (if Chunk <= 4 then 3 * (Chunk - 1) + 1 else 13 + 7 * (Chunk - 5));

         function Offsets (Base : Natural) return Byte_Array is
            B : F.Builder;
         begin
            for C in 1 .. Chunks loop
               B.Word (Unsigned_64 (Base + Before (First_Of (C))), (if Item.Wide then 8 else 4), True);
            end loop;
            return B.To_Array;
         end Offsets;

         function Sizes return Byte_Array is
            B : F.Builder;
         begin
            for K in 1 .. Count loop
               B.Word (Unsigned_64 (Packets.Element (K)'Length), 4, True);
            end loop;
            return B.To_Array;
         end Sizes;

         L    : constant Boolean := Item.Long_Lengths;
         Esds : constant Byte_Array :=
           Full ("esds", Descriptor (3, Byte_Array'[0, 1, 0]
                                     & Descriptor (4, Byte_Array'[Item.Object_Type, 16#15#] & Zeros (11)
                                                   & Descriptor (5, Packets (0), L), L)
                                     & Descriptor (6, [2], L), L));
         Sample_Entry : constant Byte_Array :=
           Box (Item.Format, Zeros (6) & Number (1, 2) & Number (Unsigned_64 (Item.Version), 2) & Zeros (6)
                & Number (1, 2) & Number (16, 2) & Zeros (4) & Number (Rate * 65_536, 4)
                & Zeros (case Item.Version is when 1 => 16, when 2 => 36, when others => 0)
                & (if Item.In_Wave then Box ("wave", Box ("frma", Text ("mp4a")) & Esds) else Esds));

         function Edits return Byte_Array is
           (if not Item.Edit then No_Bytes
            else Box ("edts", Full ("elst", N4 ((if Item.Delay_Edit then 1 else 0) + 1
                                                + (if Item.Second_Edit then 1 else 0))
                                    & (if Item.Delay_Edit then N4 (60) & Number (16#FFFF_FFFF#, 4) & N4 (16#1_0000#)
                                       else No_Bytes)
                                    & N4 (Item.Segment) & N4 (Item.Skip) & N4 (16#1_0000#)
                                    & (if Item.Second_Edit then N4 (60) & N4 (0) & N4 (16#1_0000#) else No_Bytes))));

         function Table (Base : Natural) return Byte_Array is
           (Full ("stsd", N4 (1) & Sample_Entry) & Full ("stts", N4 (1) & N4 (Count) & N4 (1_024))
            & Full ("stsc", N4 (2) & N4 (1) & N4 (3) & N4 (1) & N4 (5) & N4 (7) & N4 (1))
            & Full (Item.Sizes_Box, N4 (0) & N4 (Count) & Sizes)
            & Full ((if Item.Wide then "co64" else "stco"), N4 (Chunks) & Offsets (Base)));

         function Media (Handler : String; Scale : Natural; Inside : Byte_Array) return Byte_Array is
           (Box ("mdia", Full ("mdhd", Zeros (8) & N4 (Scale) & N4 (Count * 1_024) & Zeros (4))
                 & Full ("hdlr", Zeros (4) & Text (Handler) & Zeros (13)) & Box ("minf", Box ("stbl", Inside))));

         function Movie (Base : Natural) return Byte_Array is
           (Box ("moov", Full ("mvhd", Zeros (8) & N4 (Movie_Scale) & N4 (0) & Zeros (80))
                 & (if Item.Fragments then Box ("mvex", No_Bytes) else No_Bytes)
                 & (if Item.Video_First then Box ("trak", Media ("vide", 90_000, No_Bytes)) else No_Bytes)
                 & (if Item.Sound then Box ("trak", Edits & Media ("soun", Rate, Table (Base))) else No_Bytes)));

         Head : constant Byte_Array := Box ("ftyp", Text ("M4A ") & N4 (0) & Text ("isomM4A "));
      begin
         for K in 1 .. Count loop
            Data (Byte_Offset (Before (K) + 1) .. Byte_Offset (Before (K + 1))) :=
              (if K = Item.Bad_Packet then [Packets.Element (K)'Range => 16#FF#] else Packets (K));
         end loop;
         declare
            Header_Bytes : constant Natural := (if Item.Large_Data then 16 else 8);
            Media_Data   : constant Byte_Array :=
              (if Item.Large_Data then N4 (1) & Text ("mdat") & Number (Unsigned_64 (Data'Length + 16), 8) & Data
               else Box ("mdat", Data));
            Whole : constant Byte_Array :=
              (if Item.Movie_Last then Head & Media_Data & Movie (Head'Length + Header_Bytes)
               else Head & Movie (Head'Length + Movie (0)'Length + Header_Bytes) & Media_Data);
         begin
            return Whole (Whole'First .. Whole'Last - Byte_Offset (Item.Cut));
         end;
      end;
   end File_Of;

   --  Decode the packets of a stream as packets: the samples a reader of a file of them must give, behind the first
   --  Latency, which belong before the first packet.
   procedure Decode_Packets
     (Packets : FA.Packet_Vectors.Vector; Samples : out Channel_Floats; Channels : out Natural;
      Latency : out Natural; Status : out Status_Code)
   is
      Dec    : Audiolib.Decoders.Decoder;
      B      : Audiolib.Buffers.Buffer;
      Config : Audiolib.Decoders.Configuration;
      Diags  : DG.Diagnostic_List;
   begin
      Channels := 0;
      Latency := 0;
      Audiolib.Decoders.From_Container ("mp4a", Packets (0), 0, 0, 16, Config, Diags, Status);
      if Status = Ok then
         Audiolib.Decoders.Examine (Config, Packets (1));
         Dec.Configure (Config, Status);
      end if;
      if Status /= Ok then
         return;
      end if;
      Channels := Dec.Description.Channels;
      Latency := Audiolib.Decoders.Latency (Config);
      for K in 1 .. Packets.Last_Index loop
         Dec.Decode (Packets (K), B, Status);
         exit when Status /= Ok;
         for C in 1 .. B.Channels loop
            for N in 0 .. B.Frames - 1 loop
               Samples (C).Append (B.Float_Sample (C, N));
            end loop;
         end loop;
      end loop;
   end Decode_Packets;

   --  Read the open file from the start and, if Seeks, after seeks: frames Skip .. Skip + Frames - 1 of Want.
   procedure Compare
     (R : in out Audiolib.Readers.Reader; Want : Channel_Floats; Channels : Positive; What : String;
      Skip, Frames : Natural; Seeks : Boolean := True)
   is
      B     : Audiolib.Buffers.Buffer;
      S     : Status_Code;
      Place : Natural := 0;

      function Same return Boolean is
        (B.Channels = Channels
         and then (for all C in 1 .. Channels =>
                     (for all N in 0 .. B.Frames - 1 => B.Float_Sample (C, N) = Want (C) (Skip + Place + N))));
   begin
      Check (R.Is_Open and then R.Description.Container = MP4_File and then R.Description.Codec = AAC
             and then R.Description.Total_Known and then R.Description.Total_Frames = Frame_Count (Frames)
             and then R.Description.Seekable,
             What & ": the description, of" & R.Description.Total_Frames'Image & " frames");
      if not R.Is_Open then
         return;
      end if;
      loop
         R.Read (B, 1_000, S);
         exit when S /= Ok;
         if not Same then
            Check (False, What & ": the samples at" & Place'Image);
            return;
         end if;
         Place := Place + B.Frames;
      end loop;
      Check (S = End_Of_Stream and then Place = Frames, What & ": the length:" & Place'Image & " " & S'Image);
      for Target of Natural_Array'[Frames - 1, 0, Frames / 2, Frames / 3 + 1, Frames] loop
         exit when not Seeks;
         R.Seek (Frame_Count (Target), S);
         Check (S = Ok and then R.Position = Frame_Count (Target), What & ": a seek to" & Target'Image);
         Place := Target;
         R.Read (B, 50, S);
         if Target = Frames then
            Check_Status (S, End_Of_Stream, What & ": the end");
         else
            Check (S = Ok and then B.Frames > 0 and then Same, What & ": after a seek to" & Target'Image);
         end if;
      end loop;
      R.Seek (Frame_Count (Frames) + 1, S);
      Check_Status (S, Invalid_Argument, What & ": beyond the end");
   end Compare;

   function Plain return FA.Packet_Vectors.Vector is
     (FA.Packets_Of_MP4 (Load (Conformance_Directory & "/al00_44.mp4")));

   ------------------------------------------------------------------------------------------------------------
   --  M14-01

   procedure Conformance (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Ada.Directories;
      Found    : Search_Type;
      Next     : Directory_Entry_Type;
      Compared : Natural := 0;
      Refused  : Natural := 0;
   begin
      Start_Search (Found, Conformance_Directory, "*.mp4", [Ordinary_File => True, others => False]);
      while More_Entries (Found) loop
         Get_Next_Entry (Found, Next);
         declare
            Path     : constant String := Full_Name (Next);
            Want     : Channel_Floats;
            Channels : Natural;
            Latency  : Natural;
            S, Opened : Status_Code;
            R        : Audiolib.Readers.Reader;
         begin
            Decode_Packets (FA.Packets_Of_MP4 (Load (Path)), Want, Channels, Latency, S);
            R.Open_File (Path, Opened);
            if Channels = 0 then
               --  A stream the packet decoder refuses is refused by the reader too.
               Check (Opened = S, Simple_Name (Next) & " is refused as its packets are: " & Opened'Image);
               Refused := Refused + 1;
            elsif S = Ok then
               Check_Status (Opened, Ok, Simple_Name (Next) & " opens");
               --  Seeks with band replication are tested in M15-03: the noise it adds need not be the same.
               Compare (R, Want, Channels, Simple_Name (Next), Latency, Natural (Want (1).Length) - Latency,
                        Seeks => Ada.Strings.Fixed.Index (Simple_Name (Next), "_sbr_") = 0);
               Compared := Compared + 1;
            end if;
         end;
      end loop;
      End_Search (Found);
      Check (Compared = 79 + X.HE_AAC_Files'Length and then Refused = 0,
             "every conformance MP4 file was compared (run fetch_vectors):"
             & Compared'Image & ", refused" & Refused'Image);
   end Conformance;

   procedure Layouts (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Packets  : constant FA.Packet_Vectors.Vector := Plain;
      Want     : Channel_Floats;
      Channels : Natural;
      Latency  : Natural;
      S        : Status_Code;
      R        : Audiolib.Readers.Reader;
      All_Frames : constant Natural := 1_024 * Packets.Last_Index;

      procedure Try (Item : Shape; What : String; Skip : Natural := 0; Frames : Natural := All_Frames) is
      begin
         R.Open_Memory (File_Of (Item, Packets), S);
         Check_Status (S, Ok, What & " opens");
         Compare (R, Want, 1, What, Skip, Frames);
      end Try;
   begin
      Decode_Packets (Packets, Want, Channels, Latency, S);
      Check (S = Ok and then Channels = 1 and then Latency = 0, "al00_44 decodes as packets");
      Try ((others => <>), "the movie box first");
      Try ((Movie_Last | Wide | Large_Data | Long_Lengths | Video_First => True, Version => 1, others => <>),
           "the movie box last, 64-bit offsets and sizes, a video track first");
      Try ((Version => 2, In_Wave => True, others => <>), "a QuickTime version 2 description, esds in wave");
      --  The edit list leaves out the encoder's priming frames and the padding.
      Try ((Edit => True, Skip => 2_112, Segment => 4_081, others => <>), "an edit list", 2_112,
           4_081 * Rate / Movie_Scale);
      Try ((Edit => True, Skip => 2_112, others => <>), "an edit to the end", 2_112, All_Frames - 2_112);
      R.Open_Memory (File_Of ((Edit | Delay_Edit | Second_Edit => True, Skip => 1_024, others => <>), Packets), S);
      Check (S = Ok and then DG.Contains (R.Diagnostics, DG.Generic_Unsupported), "the edits not applied are told");
      Try ((Edit | Delay_Edit | Second_Edit => True, Skip => 1_024, others => <>), "an empty edit and a second one",
           1_024, All_Frames - 1_024);
   end Layouts;

   ------------------------------------------------------------------------------------------------------------
   --  M14-02

   procedure Damage (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Packets : constant FA.Packet_Vectors.Vector := Plain;
      Good    : constant Byte_Array := File_Of ((others => <>), Packets);
      Head    : constant Byte_Array := Box ("ftyp", Text ("M4A ") & N4 (0));
      R       : Audiolib.Readers.Reader;
      B       : Audiolib.Buffers.Buffer;
      S       : Status_Code;

      procedure Expect (Data : Byte_Array; Want : Status_Code; Code : DG.Diagnostic_Code; What : String;
                        Bounds : Audiolib.Limits.Limits := Default) is
      begin
         R.Open_Memory (Data, S, Bounds);
         Check_Status (S, Want, What);
         Check_Diagnostic (R.Diagnostics, Code, What);
      end Expect;

      procedure Expect (Item : Shape; Want : Status_Code; Code : DG.Diagnostic_Code; What : String;
                        Bounds : Audiolib.Limits.Limits := Default) is
      begin
         Expect (File_Of (Item, Packets), Want, Code, What, Bounds);
      end Expect;

      --  Good with the four bytes at the first place of Kind after its first Skip places replaced by Value.
      function Patched (Kind : String; Value : Byte_Array; Before : Integer := 0) return Byte_Array is
         Result : Byte_Array := Good;
      begin
         for P in Result'First .. Result'Last - 3 loop
            if Result (P .. P + 3) = Text (Kind) then
               Result (P - Byte_Offset (Before) .. P - Byte_Offset (Before) + Byte_Offset (Value'Length) - 1) := Value;
               return Result;
            end if;
         end loop;
         raise Program_Error with "no " & Kind;
      end Patched;
   begin
      Expect (Head & Box ("mdat", Zeros (100)), Malformed, DG.Generic_Malformed, "no movie box");
      Expect (Head & Box ("free", Zeros (10)) & N4 (100) & Text ("moov"), Malformed, DG.Generic_Malformed,
              "a box beyond the end");
      Expect (Head & N4 (4) & Text ("free"), Malformed, DG.Generic_Malformed, "a box smaller than its header");
      Expect (Head & N4 (1) & Text ("free") & N4 (0), Malformed, DG.Generic_Malformed, "a cut 64-bit size");
      Expect (Shape'(Fragments => True, others => <>), Unsupported_Feature, DG.Generic_Unsupported, "movie fragments");
      Expect (Shape'(Format => "alac", others => <>), Unsupported_Codec, DG.Generic_Unsupported, "ALAC");
      Expect (Shape'(Format => "enca", others => <>), Unsupported_Feature, DG.Generic_Unsupported, "encrypted sound");
      Expect (Shape'(Object_Type => 16#6B#, others => <>), Unsupported_Codec, DG.Generic_Unsupported, "MP3 in mp4a");
      Expect (Shape'(Version => 3, others => <>), Unsupported_Feature, DG.Generic_Unsupported,
              "a description version 3");
      Expect (Shape'(Sizes_Box => "stz2", others => <>), Unsupported_Feature, DG.Generic_Unsupported, "compact sizes");
      Expect (Shape'(Sizes_Box => "free", others => <>), Malformed, DG.Generic_Malformed, "no sample sizes");
      Expect (Shape'(Sound => False, Video_First => True, others => <>), Unsupported_Codec, DG.Generic_Unsupported,
              "no sound track");
      Expect (Patched ("mvhd", N4 (16#7FFF_FFFF#), 4), Malformed, DG.Generic_Malformed, "a box beyond its parent");
      Expect (Patched ("esds", Byte_Array'[0, 0, 0, 0, 9], -4), Malformed, DG.Generic_Malformed,
              "no elementary stream descriptor");
      Expect (Patched ("mdhd", Zeros (24), -4), Malformed, DG.Generic_Malformed, "no media time scale");
      Expect (Patched ("stsc", N4 (1) & N4 (2), -8), Malformed, DG.Generic_Malformed, "a run not for chunk 1");
      Expect (Patched ("stsc", N4 (1) & N4 (3) & N4 (2), -16), Unsupported_Feature, DG.Generic_Unsupported,
              "a second sample description");
      Expect (Patched ("stsz", N4 (0), -12), Malformed, DG.Generic_Malformed, "no samples");
      --  Headers without contents.
      Expect (Head & Box ("moov", Box ("mvhd", No_Bytes) & Box ("trak", Box ("mdia", Box ("mdhd", No_Bytes)))),
              Unsupported_Codec, DG.Generic_Unsupported, "empty movie and media headers");
      --  Lengths whose product is beyond any number.
      R.Open_Memory (Patched ("stts", N4 (0) & N4 (1) & Number (16#FFFF_FFFF#, 4) & Number (16#FFFF_FFFF#, 4), -4), S);
      Check (S in Ok | Malformed, "the longest table of times: " & S'Image);
      Expect (Shape'(Movie_Last => True, Cut => 1, others => <>), Malformed, DG.Generic_Malformed, "a cut movie box");
      --  Limits.
      Expect (Good, Over_Limit, DG.Generic_Limit, "Max_Metadata_Bytes", (Default with delta Max_Metadata_Bytes => 100));
      Expect (Good, Over_Limit, DG.Generic_Limit, "Max_Packet_Bytes", (Default with delta Max_Packet_Bytes => 50));
      Expect (Good, Over_Limit, DG.Generic_Limit, "Max_Decoder_Memory",
              (Default with delta Max_Decoder_Memory => 1_000));
      Expect (Good, Over_Limit, DG.Generic_Limit, "Max_Setup_Bytes", (Default with delta Max_Setup_Bytes => 1));
      Expect (Good, Over_Limit, DG.Source_Too_Large, "Max_Input_Bytes", (Default with delta Max_Input_Bytes => 99));
      --  A cut file gives the packets within it; an edit beyond the sound is not applied.
      Expect (Shape'(Cut => 500, others => <>), Ok, DG.Generic_Truncated, "a cut file");
      Check (R.Description.Total_Frames < Frame_Count (1_024 * Packets.Last_Index)
             and then R.Description.Total_Frames > 0, "the packets of a cut file");
      Expect (Shape'(Edit => True, Skip => 10_000_000, others => <>), Ok, DG.Generic_Malformed,
              "an edit beyond the sound");
      Check (R.Description.Total_Frames = Frame_Count (1_024 * Packets.Last_Index), "the edit is not applied");
      --  A damaged packet becomes silence of its length.
      R.Open_Memory (File_Of ((Bad_Packet => 3, others => <>), Packets), S);
      Check_Status (S, Ok, "a damaged packet opens");
      declare
         Read : Natural := 0;
         Told : Boolean := False;
      begin
         loop
            R.Read (B, 1_024, S);
            exit when S /= Ok;
            if Read = 2_048 then
               Check ((for all N in 0 .. B.Frames - 1 => B.Float_Sample (1, N) = 0.0), "the damaged packet is silent");
            end if;
            Told := Told or else DG.Contains (R.Diagnostics, DG.Aac_Bad_Block);
            Read := Read + B.Frames;
         end loop;
         Check (S = End_Of_Stream and then Read = 1_024 * Packets.Last_Index, "the packets behind it:" & Read'Image);
         Check (Told, "the damaged packet is told");
      end;
   end Damage;

   ------------------------------------------------------------------------------------------------------------
   --  M14-03

   procedure Mutations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R     : Audiolib.Readers.Reader;
      B     : Audiolib.Buffers.Buffer;
      S     : Status_Code;
      State : Unsigned_64 := 13;

      function Next (Bound : Positive) return Natural is
      begin
         State := State xor Shift_Left (State, 13);
         State := State xor Shift_Right (State, 7);
         State := State xor Shift_Left (State, 17);
         return Natural (State mod Unsigned_64 (Bound));
      end Next;

      procedure Run (Data : Byte_Array) is
      begin
         R.Open_Memory (Data, S);
         if S = Ok then
            for K in 1 .. 12 loop
               R.Read (B, 1 + Next (2_000), S);
               exit when S = End_Of_Stream;
               if K mod 4 = 0 then
                  R.Seek (Frame_Count (Next (20_000)), S);
               end if;
            end loop;
         end if;
      end Run;

      Packets : FA.Packet_Vectors.Vector := Plain;
   begin
      --  A short stream keeps every round quick.
      while Packets.Last_Index > 24 loop
         Packets.Delete_Last;
      end loop;
      for Item of Shape_List'[(others => <>), (Edit => True, Skip => 2_112, Segment => 100, Version => 1,
                                               Movie_Last => True, Wide => True, others => <>)]
      loop
         declare
            Good : constant Byte_Array := File_Of (Item, Packets);
         begin
            for Round in 1 .. 3_000 loop
               declare
                  Data : Byte_Array := Good;
               begin
                  for K in 0 .. Next (4) loop
                     Data (Data'First + Byte_Offset (Next (Data'Length))) := Byte (Next (256));
                  end loop;
                  Run (Data);
               end;
            end loop;
            for Last in Good'First - 1 .. Good'Last loop
               if Last mod 7 = 0 or else Last < Good'First + 300 then
                  Run (Good (Good'First .. Last));
               end if;
            end loop;
         end;
      end loop;
      Check (True, "no exception");
   end Mutations;

   procedure Editing (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Ada.Strings.Unbounded;
      Packets : constant FA.Packet_Vectors.Vector := Plain;
      Head, Tail : Unbounded_String;
      Skip, Size : Natural;
      Status : Status_Code;
      Diags : DG.Diagnostic_List;
      R : Readers.Reader;
   begin
      for Last in Boolean loop
         declare
            Data : constant Byte_Array := File_Of ((Movie_Last => Last, others => <>), Packets);
            Raw : String (1 .. Data'Length) with Import, Address => Data'Address;
         begin
            Container_Tags.Rewrite (Raw, Flac_Tags.Title, "Test", Head, Tail, Skip, Size, Status, Diags);
            Check (Status = Ok and then Size > 8 and then Length (Head) = Skip, "MP4 media position");
            R.Open_Memory (Text (To_String (Head) & Raw (Skip + 1 .. Skip + Size) & To_String (Tail)), Status);
            Check (Status = Ok and then (for some V of R.Description.Tags => Descriptions.Value (V) = "Test"),
                   "MP4 title readback");
            R.Close;
            declare
               Image : constant String := Character'Val (137) & "PNG" & ASCII.CR & ASCII.LF &
                 Character'Val (26) & ASCII.LF & "test";
               Changed : constant String := To_String (Head) & Raw (Skip + 1 .. Skip + Size) & To_String (Tail);
               File : Sources.Memory_Source;
               Tags : Descriptions.Tag_Vectors.Vector;
            begin
               Container_Tags.Rewrite (Changed, Flac_Tags.Front_Cover, Image, Head, Tail, Skip, Size, Status, Diags);
               Check (Status = Ok and then Length (Head) = Skip, "MP4 artwork keeps media position");
               File.Set (Text (To_String (Head) & Changed (Skip + 1 .. Skip + Size) & To_String (Tail)));
               Container_Tags.Read_Source (File, Limits.Default, Tags, Diags);
               Check ((for some V of Tags => Descriptions.Value (V) = "Test"), "MP4 cover preserves text");
               Container_Tags.Rewrite (Changed, Flac_Tags.Front_Cover, "bad", Head, Tail, Skip, Size, Status, Diags);
               Check (Status = Invalid_Argument and Size = 0, "invalid cover signature");
            end;
            Container_Tags.Rewrite (Raw (1 .. Raw'Last - 1), Flac_Tags.Title, "", Head, Tail, Skip,
                                    Size, Status, Diags);
            Check (Status /= Ok and Size = 0, "reject truncated MP4");
         end;
      end loop;
   end Editing;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Conformance'Access, "M14-01 the AAC conformance MP4 files read as their packets decode");
      Register_Routine (T, Layouts'Access, "M14-01 MP4 layouts and edit lists give the samples they present");
      Register_Routine (T, Damage'Access, "M14-02 damaged, cut and unsupported MP4 files give their status");
      Register_Routine (T, Mutations'Access, "M14-03 mutated MP4 files never raise");
      Register_Routine (T, Editing'Access, "M14 MPEG-4 text replacement");
   end Register_Tests;

end Audiolib.Testing.Test_MP4;
