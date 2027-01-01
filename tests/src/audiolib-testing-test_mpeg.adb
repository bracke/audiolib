with Ada.Strings.Unbounded;
with Audiolib.Flac_Tags;
with Audiolib.ID3_Tags;
with Audiolib.Sources;
with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Unchecked_Conversion;
with GNAT.SHA256;
with Interfaces;
with Audiolib.Buffers;
with Audiolib.Capabilities;
with Audiolib.Decoders;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Formats;
with Audiolib.Limits;
with Audiolib.Readers;
with Audiolib.Testing.Support;
with Audiolib_Fixtures.External;
with Audiolib_Fixtures.MPEG_Oracle;

package body Audiolib.Testing.Test_MPEG is

   use Audiolib.Testing.Support;
   use Interfaces;
   use type Byte;
   use type Byte_Offset;
   use type Byte_Array;
   use type Audiolib.Capabilities.Support_Level;
   use type Audiolib.Descriptions.Position_Array;
   use type Audiolib.Descriptions.Sample_Kind;
   use type Audiolib.Diagnostics.Diagnostic_Code;

   package DG renames Audiolib.Diagnostics;
   package Desc renames Audiolib.Descriptions;
   package Oracle renames Audiolib_Fixtures.MPEG_Oracle;
   package X renames Audiolib_Fixtures.External;

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M10 MPEG audio"));

   Frame : constant := 1_152;

   --  FFmpeg's decoder works in single precision.
   Oracle_Tolerance : constant Long_Float := 2.0 ** (-14);

   type Text_Access is access constant String;
   type Byte_Array_Sizes is array (Positive range <>) of Byte_Offset;

   package Float_Vectors is new Ada.Containers.Vectors (Natural, Long_Float);
   type Channel_Floats is array (1 .. 8) of Float_Vectors.Vector;

   function Count (Item : Float_Vectors.Vector) return Natural is (Natural (Float_Vectors.Length (Item)));

   function Image (V : Long_Float) return String is (Long_Float'Image (V));

   No_Bytes : constant Byte_Array := [1 .. 0 => 0];

   function In_Tests (Path : String) return String is
     (if Ada.Directories.Exists (Path) then Path else Path (Path'First + 6 .. Path'Last));

   function Oracle_Directory return String is (In_Tests (Oracle.Directory));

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

   function To_Float is new Ada.Unchecked_Conversion (Unsigned_32, IEEE_Float_32);

   --  Little-endian 32-bit float number Index of Data.
   function F32 (Data : Byte_Array; Index : Natural) return Long_Float is
     (declare
        P : constant Byte_Offset := Data'First + Byte_Offset (4 * Index);
      begin
        Long_Float (To_Float (Unsigned_32 (Data (P)) or Shift_Left (Unsigned_32 (Data (P + 1)), 8)
                              or Shift_Left (Unsigned_32 (Data (P + 2)), 16)
                              or Shift_Left (Unsigned_32 (Data (P + 3)), 24))));

   procedure Append (B : Audiolib.Buffers.Buffer; To : in out Channel_Floats) is
   begin
      for C in 1 .. B.Channels loop
         for N in 0 .. B.Frames - 1 loop
            To (C).Append (B.Float_Sample (C, N));
         end loop;
      end loop;
   end Append;

   --  Add the diagnostics of the last operation to To.
   procedure Collect (List : DG.Diagnostic_List; To : in out DG.Diagnostic_List) is
   begin
      for K in 1 .. List.Count loop
         DG.Add (To, List.Items (K).Code, List.Items (K).Severity, DG.Detail_Text (List.Items (K)));
      end loop;
   end Collect;

   --  Read R to its end; Diags gets the diagnostics of every read.
   procedure Drain (R : in out Audiolib.Readers.Reader; Samples : in out Channel_Floats; Status : out Status_Code;
                    Diags : in out DG.Diagnostic_List; Step : Positive := 4_096) is
      B : Audiolib.Buffers.Buffer;
   begin
      loop
         R.Read (B, Step, Status);
         Collect (R.Diagnostics, Diags);
         exit when Status /= Ok;
         Append (B, Samples);
      end loop;
   end Drain;

   --  Read Data to its end.
   procedure Decode (Data : Byte_Array; Samples : out Channel_Floats; Status : out Status_Code;
                     Diags : out DG.Diagnostic_List; Step : Positive := 4_096) is
      R : Audiolib.Readers.Reader;
   begin
      Samples := [others => Float_Vectors.Empty_Vector];
      R.Open_Memory (Data, Status);
      Diags := R.Diagnostics;
      if Status = Ok then
         Drain (R, Samples, Status, Diags, Step);
      end if;
   end Decode;

   function Same (A, B : Channel_Floats; Channels : Positive; Skip : Natural := 0) return Boolean is
     (Count (A (1)) + Skip = Count (B (1))
      and then (for all C in 1 .. Channels =>
                  (for all N in 0 .. Count (A (C)) - 1 => A (C) (N) = B (C) (N + Skip))));

   --  Configure Dec for packets; Status is that of the failing step.
   procedure Setup (Dec : in out Audiolib.Decoders.Decoder; Config_Data : Byte_Array; Status : out Status_Code;
                    Diags : out DG.Diagnostic_List; Id : String := "A_MPEG/L3"; Rate : Natural := 44_100;
                    Channels : Natural := 2;
                    Bounds : Audiolib.Limits.Limits := Audiolib.Limits.Default)
   is
      Config : Audiolib.Decoders.Configuration;
   begin
      Audiolib.Decoders.From_Container (Id, Config_Data, Rate, Channels, 16, Config, Diags, Status);
      if Status = Ok then
         Dec.Configure (Config, Status, Bounds);
         if Diags.Count = 0 then
            Diags := Dec.Diagnostics;
         end if;
      end if;
   end Setup;

   ---------------------------------------------------------------------------------------------------------------
   --  Frames

   type Rate_List is array (1 .. 14) of Positive;
   MPEG_1_L2 : constant Rate_List := [32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384];
   MPEG_1_L3 : constant Rate_List := [32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320];
   MPEG_2    : constant Rate_List := [8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160];

   --  The size of the frame of Layer II or III at Data (From).
   function Frame_Size (Data : Byte_Array; From : Byte_Offset) return Byte_Offset is
      B1    : constant Natural := Natural (Data (From + 1));
      B2    : constant Natural := Natural (Data (From + 2));
      One   : constant Boolean := B1 / 8 mod 4 = 3;
      Three : constant Boolean := B1 / 2 mod 4 = 1;
      Kbps  : constant Positive :=
        (if not One then MPEG_2 (B2 / 16) elsif Three then MPEG_1_L3 (B2 / 16) else MPEG_1_L2 (B2 / 16));
      Hertz : constant Positive :=
        (case B2 / 4 mod 4 is when 0 => 44_100, when 1 => 48_000, when others => 32_000)
        / (case B1 / 8 mod 4 is when 3 => 1, when 2 => 2, when others => 4);
   begin
      return Byte_Offset ((if Three and then not One then 72 else 144) * Kbps * 1_000 / Hertz + B2 / 2 mod 2);
   end Frame_Size;

   package Offset_Vectors is new Ada.Containers.Vectors (Natural, Byte_Offset);

   --  Where the frames of Data start, and the end of the last one.
   function Frames_Of (Data : Byte_Array) return Offset_Vectors.Vector is
      Place : Byte_Offset := Data'First;
   begin
      return Result : Offset_Vectors.Vector do
         loop
            Result.Append (Place);
            exit when Place + 3 > Data'Last;
            Place := Place + Frame_Size (Data, Place);
         end loop;
      end return;
   end Frames_Of;

   function Case_Of (Name : String) return Oracle.Case_Info is
   begin
      for Item of Oracle.Cases loop
         if Item.Name.all = Name then
            return Item;
         end if;
      end loop;
      raise Program_Error with "no case " & Name;
   end Case_Of;

   --  An oracle stream, from index 1 on.
   function Stream_Of (Name : String) return Byte_Array is
     (Load (Oracle_Directory & "/" & Oracle.Stream_Name (Case_Of (Name))));

   --  An oracle stream of LAME without its first frame, which tells what to leave out.
   function Plain_Of (Name : String) return Byte_Array is
      Data : constant Byte_Array := Stream_Of (Name);
      Skip : constant Byte_Offset := Frame_Size (Data, 1);
   begin
      return Result : constant Byte_Array (1 .. Data'Length - Skip) := Data (1 + Skip .. Data'Last);
   end Plain_Of;

   ---------------------------------------------------------------------------------------------------------------
   --  M10-01

   procedure Configurations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S     : Status_Code;
      Diags : DG.Diagnostic_List;
      type Rates is array (Positive range <>) of Positive;
      type Text_Access is access constant String;
      Identifiers : constant array (1 .. 4) of Text_Access :=
        [new String'("A_MPEG/L1"), new String'("A_MPEG/L2"), new String'("A_MPEG/L3"), new String'(".mp3")];
   begin
      for Id of Identifiers loop
         for Rate of Rates'[8_000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000] loop
            for Channels in 1 .. 2 loop
               declare
                  Dec : Audiolib.Decoders.Decoder;
               begin
                  Setup (Dec, No_Bytes, S, Diags, Id.all, Rate, Channels);
                  Check (S = Ok and then Diags.Count = 0, Id.all & Rate'Image & ": " & S'Image);
                  Check (Dec.Description.Codec = MPEG_Audio and then Dec.Description.Sample_Rate = Rate
                         and then Dec.Description.Channels = Channels
                         and then Dec.Description.Kind = Desc.Float_Samples
                         and then Dec.Description.Positions =
                           (if Channels = 1 then Desc.Position_Array'[Desc.Front_Center, others => Desc.Unassigned]
                            else Desc.Position_Array'[Desc.Front_Left, Desc.Front_Right, others => Desc.Unassigned]),
                         Id.all & Rate'Image & " description");
               end;
            end loop;
         end loop;
         for K in 1 .. 4 loop
            declare
               Dec : Audiolib.Decoders.Decoder;
            begin
               Setup (Dec, No_Bytes, S, Diags, Id.all, (case K is when 1 => 0, when 2 => 96_000, when others => 48_000),
                      (case K is when 3 => 0, when 4 => 3, when others => 2));
               Check_Status (S, Invalid_Argument, Id.all & " case" & K'Image);
               Check_Diagnostic (Diags, DG.Mpeg_Bad_Configuration, Id.all & " case" & K'Image);
            end;
         end loop;
      end loop;
      Check (Audiolib.Capabilities.Container_Support (MP3_Stream) = Audiolib.Capabilities.Verified
             and then (for all Kind in Unknown_Container .. MP3_Stream =>
                         Audiolib.Capabilities.Binding_Support (Kind, MPEG_Audio)
                         = (if Kind in Unknown_Container | WAV | MP3_Stream then Audiolib.Capabilities.Verified
                            else Audiolib.Capabilities.Unsupported)), "the capability table");
   end Configurations;

   ---------------------------------------------------------------------------------------------------------------
   --  M10-02

   procedure Vectors (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Directory : constant String := In_Tests ("tests/fixtures/external/" & X.MPEG_Directory);
      Bad       : constant String := X.Mismatches (Directory, X.MPEG_Files);
   begin
      Check (Bad = "", "the MPEG audio vectors are present (run fetch_vectors): " & Bad);
      if Bad /= "" then
         return;
      end if;
      for K in 1 .. X.MPEG_Files'Length / 2 loop
         declare
            Name  : String renames X.MPEG_Files (2 * K - 1).Name.all;
            --  The channels of its frames alternate; the reference has one or two samples accordingly.
            Mixed : constant Boolean := Name = "l3-he_mode.bit";
            --  The reference leaves out the first four frames, whose data the stream does not have.
            Skip  : constant Natural := (if Name = "l3-sin1k0db.bit" then 2 * Frame else 0);
            --  Units of 16 bits: the rounding of the reference and the single precision of its decoder. The peak of
            --  one stream is eight times full scale.
            Tolerance : constant Long_Float := (if Name = "l3-si_huff.bit" then 8.0 else 1.6);
            PCM   : constant Byte_Array := Load (Directory & "/" & X.MPEG_Files (2 * K).Name.all);
            Data  : constant Byte_Array := Load (Directory & "/" & Name);
            R     : Audiolib.Readers.Reader;
            Got   : Channel_Floats;
            S     : Status_Code;
            Diags : DG.Diagnostic_List;
            Channels : Positive;
            Worst    : Long_Float := 0.0;
            Place    : Natural := 0;       --  samples of PCM compared
            Starts   : Offset_Vectors.Vector;

            function Reference (Index : Natural) return Long_Float is
               P : constant Byte_Offset := PCM'First + 2 * Byte_Offset (Index);
               V : constant Long_Float := Long_Float (Unsigned_16 (PCM (P)) + 256 * Unsigned_16 (PCM (P + 1)));
            begin
               return (if V >= 32_768.0 then V - 65_536.0 else V);
            end Reference;

            procedure Compare (Value, Want : Long_Float) is
            begin
               Worst := Long_Float'Max
                 (Worst, abs (Long_Float'Max (-32_768.0, Long_Float'Min (32_767.0, Value * 32_768.0)) - Want));
            end Compare;
         begin
            R.Open_File (Directory & "/" & Name, S);
            Check_Status (S, Ok, Name & " opens");
            Channels := R.Description.Channels;
            Drain (R, Got, S, Diags);
            Check_Status (S, End_Of_Stream, Name & " decodes to its end");
            Check (Diags.Count = (if Skip > 0 then 1 else 0), Name & " has" & Diags.Count'Image & " diagnostics");
            Check (Frame_Count (Count (Got (1))) = R.Description.Total_Frames, Name & " has its length");
            if Mixed then
               Starts := Frames_Of (Data);
               for F in 0 .. Natural (Offset_Vectors.Length (Starts)) - 2 loop
                  for N in 0 .. Frame - 1 loop
                     if Data (Starts (F) + 3) / 64 = 3 then
                        Compare (Got (1) (F * Frame + N), Reference (Place));
                        Place := Place + 1;
                     else
                        Compare (Got (1) (F * Frame + N), (Reference (Place) + Reference (Place + 1)) / 2.0);
                        Place := Place + 2;
                     end if;
                  end loop;
               end loop;
               Check (Place = PCM'Length / 2, Name & " is compared whole");
            else
               for N in Skip .. Natural'Min (Count (Got (1)), Skip + PCM'Length / 2 / Channels) - 1 loop
                  for C in 1 .. Channels loop
                     Compare (Got (C) (N), Reference (Place));
                     Place := Place + 1;
                  end loop;
               end loop;
               --  Some references end one frame early, others are filled up with zeros.
               Check (Place >= (Count (Got (1)) - Skip - 2 * Frame) * Channels, Name & " is compared nearly whole");
            end if;
            Check (Worst <= Tolerance, Name & " differs from its reference by" & Image (Worst));
         end;
      end loop;
   end Vectors;

   ---------------------------------------------------------------------------------------------------------------
   --  M10-03

   procedure Oracle_Cases (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for Item of Oracle.Cases loop
         declare
            Path   : constant String := Oracle_Directory & "/" & Oracle.Stream_Name (Item);
            Stream : constant Byte_Array := Load (Path);
            PCM    : constant Byte_Array := Load (Oracle_Directory & "/" & Item.Name.all & ".f32");
            Frames : constant Natural := PCM'Length / 4 / Item.Channels;
            R      : Audiolib.Readers.Reader;
            Got    : Channel_Floats;
            S      : Status_Code;
            Diags  : DG.Diagnostic_List;
            Worst  : Long_Float := 0.0;
            Peak   : Long_Float := 0.0;
         begin
            Check (GNAT.SHA256.Digest (Stream) = Item.Stream_Digest.all, Item.Name.all & " stream digest");
            Check (GNAT.SHA256.Digest (PCM) = Item.PCM_Digest.all, Item.Name.all & " oracle digest");
            Check (Audiolib.Formats.Detect (Stream (1 .. 16)) = MP3_Stream, Item.Name.all & " is detected");
            Check (Frames = Item.Frames, Item.Name.all & " has the length of the signal:" & Frames'Image);
            R.Open_File (Path, S);
            Check_Status (S, Ok, Item.Name.all & " opens");
            Check (R.Description.Container = MP3_Stream and then R.Description.Codec = MPEG_Audio
                   and then R.Description.Sample_Rate = Item.Rate and then R.Description.Channels = Item.Channels
                   and then R.Description.Kind = Desc.Float_Samples and then R.Description.Seekable
                   and then R.Description.Total_Known and then R.Description.Total_Frames = Frame_Count (Frames),
                   Item.Name.all & " description");
            Drain (R, Got, S, Diags, Step => 1_000);
            Check_Status (S, End_Of_Stream, Item.Name.all & " decodes to its end");
            Check (Diags.Count = 0, Item.Name.all & " has no diagnostics");
            Check (Count (Got (1)) = Frames, Item.Name.all & " length" & Count (Got (1))'Image);
            if Count (Got (1)) = Frames then
               for N in 0 .. Frames - 1 loop
                  for C in 1 .. Item.Channels loop
                     Peak := Long_Float'Max (Peak, abs F32 (PCM, N * Item.Channels + C - 1));
                     Worst := Long_Float'Max (Worst, abs (Got (C) (N) - F32 (PCM, N * Item.Channels + C - 1)));
                  end loop;
               end loop;
               Check (Worst <= Oracle_Tolerance and then Peak > 0.1,
                      Item.Name.all & " differs from the oracle by" & Image (Worst) & " of" & Image (Peak));
            end if;
         end;
      end loop;
   end Oracle_Cases;

   ---------------------------------------------------------------------------------------------------------------
   --  M10-04

   procedure Framing (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Stream : constant Byte_Array := Stream_Of ("mp2_stereo_48000");
      Size   : constant Byte_Offset := Frame_Size (Stream, 1);
      Whole  : constant Byte_Offset := Stream'Length;
      Want   : Channel_Floats;
      S      : Status_Code;
      Diags  : DG.Diagnostic_List;

      procedure Expect (Data : Byte_Array; What : String; Code : DG.Diagnostic_Code := DG.No_Diagnostic;
                        Skip : Natural := 0) is
         Got : Channel_Floats;
      begin
         Decode (Data, Got, S, Diags);
         Check_Status (S, End_Of_Stream, What);
         Check (Same (Got, Want, 2, Skip), What & " gives the same samples");
         if Code = DG.No_Diagnostic then
            Check (Diags.Count = 0, What & " has no diagnostics");
         else
            Check_Diagnostic (Diags, Code, What);
         end if;
      end Expect;

      procedure Refuse (Data : Byte_Array; Want_Status : Status_Code; What : String) is
         R : Audiolib.Readers.Reader;
      begin
         R.Open_Memory (Data, S);
         Check_Status (S, Want_Status, What);
      end Refuse;

      function Noise (Length : Byte_Offset) return Byte_Array is ([for K in 1 .. Length => Byte (K * 37 mod 251)]);
      function Bytes (Value : String) return Byte_Array is
         Result : Byte_Array (1 .. Value'Length);
      begin
         for K in Result'Range loop
            Result (K) := Character'Pos (Value (Value'First + Natural (K) - 1));
         end loop;
         return Result;
      end Bytes;

      Zeros : constant Byte_Array (1 .. 200) := [others => 0];
      ID3v2 : constant Byte_Array := Bytes ("ID3") & Byte_Array'([4, 0, 0, 0, 0, 1, 72]) & Zeros;
      ID3v1 : constant Byte_Array := Bytes ("TAG") & Zeros (1 .. 125);
      APE   : constant Byte_Array := Bytes ("APETAGEX") & Zeros;
      Songs : constant Byte_Array := Bytes ("LYRICSBEGIN") & Zeros;
   begin
      Decode (Stream, Want, S, Diags);
      Check (S = End_Of_Stream and then Whole mod Size = 0
             and then Count (Want (1)) = Natural (Whole / Size) * Frame, "the stream decodes");
      Expect (ID3v2 & Stream, "a stream after an ID3v2 tag");
      declare
         use Ada.Strings.Unbounded;
         Raw : String (1 .. Stream'Length) with Import, Address => Stream'Address;
         Header : Unbounded_String;
         Used : Natural;
         R : Readers.Reader;
      begin
         ID3_Tags.Rewrite (Raw, Flac_Tags.Title, "Test", Header, Used, S, Diags);
         Check (S = Ok and Used = 0, "insert ID3 before frames");
         R.Open_Memory (Bytes (To_String (Header)) & Stream, S);
         Check (S = Ok and then (for some Item of R.Description.Tags => Desc.Value (Item) = "Test"),
                "reader returns inserted title");
         Expect (Bytes (To_String (Header)) & Stream, "MPEG frames after metadata editing");
         R.Close;
         if Patented then
            declare
               AAC : constant Byte_Array := Load (Oracle_Directory & "/aac_stereo_44100.aac");
               With_Tag : constant Byte_Array := Bytes (To_String (Header)) & AAC;
               Plain, Edited : Channel_Floats;
            begin
               R.Open_Memory (With_Tag, S);
               Check (S = Ok and then R.Description.Container = ADTS
                      and then (for some Item of R.Description.Tags => Desc.Value (Item) = "Test"),
                      "ADTS exposes its leading ID3 title");
               Decode (AAC, Plain, S, Diags);
               Check (S = End_Of_Stream, "original ADTS frames");
               Decode (With_Tag, Edited, S, Diags);
               Check (S = End_Of_Stream and then Same (Plain, Edited, 2), "ID3 preserves ADTS samples");
            end;
         end if;
      end;
      Expect (ID3v2 & Noise (300) & Stream, "a stream after an ID3v2 tag and other bytes", DG.Mpeg_Lost_Sync);
      Expect (Noise (700) & Stream, "a stream after other bytes");
      Expect (Stream & ID3v1, "a stream before an ID3v1 tag");
      Expect (Stream & APE & ID3v1, "a stream before an APE and an ID3v1 tag");
      Expect (Stream & Songs & ID3v1, "a stream before lyrics");
      Expect (Stream & Noise (300), "a stream before other bytes", DG.Mpeg_Lost_Sync);
      Expect (Stream & Stream (1 .. 100), "a stream with a cut last frame", DG.Mpeg_Truncated_Frame);
      Expect (Stream (1 .. 4 * Size) & Noise (5_000) & Stream (4 * Size + 1 .. Whole), "bytes between the frames",
              DG.Mpeg_Lost_Sync);
      Expect (Stream (1 .. 4 * Size) & Stream (1 .. 4) & Noise (90) & Stream (4 * Size + 1 .. Whole),
              "a false header", DG.Mpeg_Lost_Sync);
      Refuse (Stream (1 .. Size - 1), Truncated, "less than one frame");
      Refuse (ID3v2, Truncated, "a tag alone");
      Refuse ([16#FF#, 16#E5#, 16#90#, 0] & Zeros, Unknown_Format, "MPEG-2.5 of Layer II");
      Decode (Stream (1 .. Size), Want, S, Diags);
      Check (S = End_Of_Stream and then Count (Want (1)) = Frame, "a single frame");
      Expect (Stream (1 .. Size) & ID3v1, "a single frame before a tag");
      --  A stream of Layer III that starts in the middle: the first frames may need data that is not there, and
      --  the filters forget what it was after some frames.
      declare
         Plain : constant Byte_Array := Plain_Of ("mp3_stereo_vbr_48000");
         Ends  : constant Offset_Vectors.Vector := Frames_Of (Plain);
         Got   : Channel_Floats;
         Lost  : constant := 6;
      begin
         Decode (Plain, Want, S, Diags);
         Check (S = End_Of_Stream and then Diags.Count = 0, "a stream without the frame of its encoder");
         Decode (Plain (Ends (Lost) + 9 .. Plain'Last), Got, S, Diags);
         Check_Status (S, End_Of_Stream, "a stream from inside of a frame");
         Check (Count (Got (1)) = Count (Want (1)) - (Lost + 1) * Frame, "it lacks the frames before");
         Check ((for all C in 1 .. 2 =>
                   (for all N in 12 * Frame .. Count (Got (1)) - 1 => Got (C) (N) = Want (C) (N + (Lost + 1) * Frame))),
                "its later samples are the same");
      end;
   end Framing;

   procedure Encoder_Delay (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Delay_Of_LAME : constant := 1_105;
      Item  : constant Oracle.Case_Info := Case_Of ("mp3_stereo_44100");
      Data  : Byte_Array := Stream_Of ("mp3_stereo_44100");
      Full  : Channel_Floats;
      Got   : Channel_Floats;
      S     : Status_Code;
      Diags : DG.Diagnostic_List;
      Info  : Byte_Offset := 0;

      function Total return Natural is
         R : Audiolib.Readers.Reader;
      begin
         R.Open_Memory (Data, S);
         Check_Status (S, Ok, "the changed stream opens");
         return Natural (R.Description.Total_Frames);
      end Total;
   begin
      Decode (Plain_Of ("mp3_stereo_44100"), Full, S, Diags);
      Decode (Data, Got, S, Diags);
      Check (Count (Got (1)) = Item.Frames, "the length of the signal");
      Check ((for all C in 1 .. 2 =>
                (for all N in 0 .. Item.Frames - 1 => Got (C) (N) = Full (C) (N + Delay_Of_LAME))),
             "the samples without those that the encoder added");
      for K in Data'First .. Data'First + 100 loop
         if Data (K .. K + 3) in [16#49#, 16#6E#, 16#66#, 16#6F#] | [16#58#, 16#69#, 16#6E#, 16#67#] then
            Info := K;
            exit;
         end if;
      end loop;
      Check (Info > 0, "the header of the encoder is there");
      if Info > 0 then
         declare
            LAME : constant Byte_Offset := Info + 8 + 4 + 4 + 100 + 4;
         begin
            Data (LAME + 21 .. LAME + 23) := [0, 0, 0];
            Check (Total = Count (Full (1)) - 529, "without a delay, that of the decoder is left out");
            Data (LAME + 21 .. LAME + 23) := [16#FF#, 16#FF#, 16#FF#];
            Check (Total = Count (Full (1)) - (4_095 + 529) - (4_095 - 529), "the largest delay");
            Data (LAME .. LAME + 23) := [others => 0];
            Check (Total = Count (Full (1)), "without the name of an encoder all samples stay");
            Data (Info + 7) := 0;
            Check (Total = Count (Full (1)), "a header without fields");
         end;
      end if;
   end Encoder_Delay;

   procedure Seeks (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure One (Data : Byte_Array; Channels, Unit : Positive; What : String) is
         Want  : Channel_Floats;
         R     : Audiolib.Readers.Reader;
         B     : Audiolib.Buffers.Buffer;
         S     : Status_Code;
         Diags : DG.Diagnostic_List;
         Total : Natural;
         Seed  : Natural := 17;
      begin
         Decode (Data, Want, S, Diags);
         Total := Count (Want (1));
         R.Open_Memory (Data, S);
         Check_Status (S, Ok, What & " opens");
         for Trial in 1 .. 40 loop
            Seed := (Seed * 1_103 + 12_345) mod 1_000_003;
            declare
               Target : constant Natural :=
                 (case Trial is when 1 => 0, when 2 => Total - 1, when 3 => Total, when 4 => Unit, when 5 => Unit - 1,
                                when 6 => Total - Unit, when others => Seed mod Total);
            begin
               R.Seek (Frame_Count (Target), S);
               Check_Status (S, Ok, What & " seek to" & Target'Image);
               Check (R.Position = Frame_Count (Target), What & " position" & Target'Image);
               R.Read (B, 1_700, S);
               if Target = Total then
                  Check_Status (S, End_Of_Stream, What & " at the end");
               else
                  Check (S = Ok and then B.Frames > 0
                         and then (for all C in 1 .. Channels =>
                                     (for all N in 0 .. B.Frames - 1 => B.Float_Sample (C, N) = Want (C) (Target + N))),
                         What & " samples at" & Target'Image & " equal the linear decode");
                  Check (R.Position = Frame_Count (Target + B.Frames), What & " position after the read");
               end if;
            end;
         end loop;
         R.Seek (Frame_Count (Total + 1), S);
         Check_Status (S, Invalid_Argument, What & " seek past the end");
         Check_Diagnostic (R.Diagnostics, DG.Seek_Out_Of_Range, What);
      end One;

      Vectors : constant String := In_Tests ("tests/fixtures/external/" & X.MPEG_Directory) & "/";
   begin
      for Item of Oracle.Cases loop
         One (Stream_Of (Item.Name.all), Item.Channels,
              (if Item.Rate < 32_000 and then Item.Layer = 3 then 576 else Frame),
              Item.Name.all);
      end loop;
      One (Load (Vectors & "l1-fl5.bit"), 2, 384, "Layer I");
      One (Load (Vectors & "l2-nonstandard-free_format.bit"), 2, Frame, "Layer II in free format");
      One (Load (Vectors & "l3-he_free.bit"), 2, Frame, "Layer III in free format");
      One (Load (Vectors & "l3-he_mode.bit"), 1, Frame, "a stream whose channels change");
      One (Load (Vectors & "l3-test46.bit"), 2, Frame, "a stream with intensity stereo");
      --  More frames than the index holds.
      declare
         Long  : Audiolib_Fixtures.Builder;
         Piece : constant Byte_Array := Stream_Of ("mp2_mono_24000");
      begin
         for K in 1 .. 270 loop
            Long.Bytes (Piece);
         end loop;
         One (Long.To_Array, 1, Frame, "4320 frames");
      end;
   end Seeks;

   ---------------------------------------------------------------------------------------------------------------
   --  M10-05

   procedure Packets (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure One (Data : Byte_Array; Id : String; Rate, Channels, Per_Packet : Positive; What : String) is
         Ends  : constant Offset_Vectors.Vector := Frames_Of (Data);
         Total : constant Natural := Natural (Offset_Vectors.Length (Ends)) - 1;
         Unit  : constant Positive := (if Rate < 32_000 and then Id /= "A_MPEG/L2" then 576 else Frame);
         Want  : Channel_Floats;
         Got   : Channel_Floats;
         Dec   : Audiolib.Decoders.Decoder;
         B     : Audiolib.Buffers.Buffer;
         S     : Status_Code;
         Diags : DG.Diagnostic_List;
         Place : Natural := 0;
         Next  : Natural;
         Later : constant := 14;
      begin
         Decode (Data, Want, S, Diags);
         Setup (Dec, No_Bytes, S, Diags, Id, Rate, Channels);
         Check (S = Ok and then Diags.Count = 0, What & " is configured: " & S'Image);
         while Place < Total loop
            Next := Natural'Min (Total, Place + Per_Packet);
            Dec.Decode (Data (Ends (Place) .. Ends (Next) - 1), B, S);
            Check (S = Ok and then B.Frames = (Next - Place) * Unit and then Dec.Diagnostics.Count = 0,
                   What & " packet: " & S'Image);
            Append (B, Got);
            Place := Next;
         end loop;
         Check (Same (Got, Want, Channels), What & " packets decode as the stream");
         --  After a reset, some packets of history are enough.
         Dec.Reset;
         for K in 2 .. Later loop
            Dec.Decode (Data (Ends (K) .. Ends (K + 1) - 1), B, S);
            Check_Status (S, Ok, What & " after a reset");
         end loop;
         Check ((for all N in 0 .. Unit - 1 => B.Float_Sample (Channels, N) = Want (Channels) (Later * Unit + N)),
                What & " resumes after a reset");
      end One;

      Dec    : Audiolib.Decoders.Decoder;
      B, One_Channel : Audiolib.Buffers.Buffer;
      S      : Status_Code;
      Diags  : DG.Diagnostic_List;
      Stereo : constant Byte_Array := Stream_Of ("mp2_stereo_48000");
      Size   : constant Byte_Offset := Frame_Size (Stereo, 1);
      Free   : constant Byte_Array := Load
        (In_Tests ("tests/fixtures/external/" & X.MPEG_Directory) & "/l2-nonstandard-free_format.bit");
   begin
      One (Plain_Of ("mp3_stereo_44100"), ".mp3", 44_100, 2, 1, ".mp3");
      One (Plain_Of ("mp3_stereo_vbr_48000"), "A_MPEG/L3", 48_000, 2, 3, "A_MPEG/L3 with three frames per packet");
      One (Plain_Of ("mp3_mono_22050"), "A_MPEG/L3", 22_050, 1, 1, "MPEG-2 of Layer III");
      One (Plain_Of ("mp3_stereo_8000"), "A_MPEG/L3", 8_000, 2, 2, "MPEG-2.5");
      One (Stereo, "A_MPEG/L2", 48_000, 2, 1, "A_MPEG/L2");
      One (Stream_Of ("mp2_mono_24000"), "A_MPEG/L2", 24_000, 1, 1, "MPEG-2 of Layer II");
      --  The frames decide on the layer. Bytes behind them are ignored.
      Setup (Dec, No_Bytes, S, Diags, "A_MPEG/L3", 48_000);
      Dec.Decode (Stereo (1 .. Size) & Byte_Array'([1 .. 20 => 0]), B, S);
      Check (S = Ok and then B.Frames = Frame, "Layer II under A_MPEG/L3, with padding");
      --  Two channels for a stream of one are averaged; one channel serves both of two.
      Setup (Dec, No_Bytes, S, Diags, "A_MPEG/L2", 48_000, 1);
      Dec.Decode (Stereo (1 .. Size), One_Channel, S);
      Check (S = Ok and then One_Channel.Channels = 1
             and then (for all N in 0 .. Frame - 1 => One_Channel.Float_Sample (1, N)
                       = (B.Float_Sample (1, N) + B.Float_Sample (2, N)) / 2.0), "a stereo frame in a mono stream");
      declare
         Mono : constant Byte_Array := Stream_Of ("mp2_mono_24000");
      begin
         Setup (Dec, No_Bytes, S, Diags, "A_MPEG/L2", 24_000, 2);
         Dec.Decode (Mono (1 .. Frame_Size (Mono, 1)), B, S);
         Check (S = Ok and then B.Channels = 2
                and then (for all N in 0 .. Frame - 1 => B.Float_Sample (1, N) = B.Float_Sample (2, N)),
                "a mono frame in a stereo stream");
         Dec.Decode (Stereo (1 .. Size), B, S);
         Check_Status (S, Unsupported_Feature, "another sampling rate");
         Check_Diagnostic (Dec.Diagnostics, DG.Mpeg_Unsupported, "another sampling rate");
      end;
      --  A packet in free format is one frame.
      declare
         Next : Byte_Offset := 5;
      begin
         while Free (Next .. Next + 1) /= Free (1 .. 2) or else Free (Next + 2) / 4 /= Free (3) / 4 loop
            Next := Next + 1;
         end loop;
         Setup (Dec, No_Bytes, S, Diags, "A_MPEG/L2", 32_000);
         Dec.Decode (Free (1 .. Next - 1), B, S);
         Check (S = Ok and then B.Frames = Frame, "a packet in free format: " & S'Image);
         Dec.Decode (Free (1 .. 9_000), B, S);
         Check_Status (S, Malformed, "a free-format packet that is too long");
      end;
   end Packets;

   ---------------------------------------------------------------------------------------------------------------
   --  M10-06

   procedure Damage (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Stream : Byte_Array := Plain_Of ("mp3_stereo_44100");
      Ends   : constant Offset_Vectors.Vector := Frames_Of (Stream);
      Want, Got : Channel_Floats;
      S      : Status_Code;
      Diags  : DG.Diagnostic_List;
      Bad    : constant := 5;
      Dec    : Audiolib.Decoders.Decoder;
      B      : Audiolib.Buffers.Buffer;

      procedure Refuse (Packet : Byte_Array; Want_Status : Status_Code; What : String) is
      begin
         Dec.Decode (Packet, B, S);
         Check_Status (S, Want_Status, What);
         Check_Diagnostic (Dec.Diagnostics, DG.Mpeg_Bad_Frame, What);
         Check (B.Frames = 0, What & " gives no samples");
      end Refuse;
   begin
      Decode (Stream, Want, S, Diags);
      --  Side information of ones asks for more lines than there are.
      Stream (Ends (Bad) + 6 .. Ends (Bad) + 35) := [others => 16#FF#];
      Decode (Stream, Got, S, Diags);
      Check_Status (S, End_Of_Stream, "a damaged frame does not stop the stream");
      Check_Diagnostic (Diags, DG.Mpeg_Bad_Frame, "a damaged frame");
      Check (Count (Got (1)) = Count (Want (1)), "the length stays");
      Check ((for all N in 0 .. Bad * Frame - 1 => Got (1) (N) = Want (1) (N)), "the samples before it");
      Check ((for all N in Bad * Frame .. (Bad + 1) * Frame - 1 => Got (1) (N) = 0.0), "silence for it");
      Check ((for all N in (Bad + 12) * Frame .. Count (Want (1)) - 1 => Got (2) (N) = Want (2) (N)),
             "the samples from some frames after it");
      --  Packets.
      Setup (Dec, No_Bytes, S, Diags);
      Refuse (Stream (Ends (Bad) .. Ends (Bad + 1) - 1), Malformed, "invalid side information");
      Refuse (Stream (1 .. 20), Truncated, "a cut frame");
      Refuse (No_Bytes, Truncated, "an empty packet");
      Refuse ([1 .. 40 => 16#55#], Malformed, "no header");
      --  A frame whose data started in one that is not given.
      declare
         Later : Natural := Bad + 1;
      begin
         while Stream (Ends (Later) + 4) = 0 loop
            Later := Later + 1;
         end loop;
         Setup (Dec, No_Bytes, S, Diags);
         Dec.Decode (Stream (Ends (Later) .. Ends (Later + 1) - 1), B, S);
         Check (S = Ok and then B.Frames = Frame
                and then (for all N in 0 .. Frame - 1 => B.Float_Sample (1, N) = 0.0), "a frame without its data");
         Check_Diagnostic (Dec.Diagnostics, DG.Mpeg_Missing_Data, "a frame without its data");
      end;
      --  Layer II.
      declare
         Data : constant Byte_Array := Stream_Of ("mp2_stereo_48000");
      begin
         Setup (Dec, No_Bytes, S, Diags, "A_MPEG/L2", 48_000);
         Refuse (Data (1 .. 60), Truncated, "a cut frame of Layer II");
         Refuse (Data (1 .. 4), Truncated, "a header alone");
         Refuse (Byte_Array'([16#FF#, 16#FF#, 16#94#, 0]) & Byte_Array'([1 .. 408 => 16#FF#]), Malformed,
                 "the reserved allocation of Layer I");
      end;
   end Damage;

   procedure Bounds_And_Sources (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Stream  : constant Byte_Array := Stream_Of ("mp3_stereo_44100");
      Default : Audiolib.Limits.Limits renames Audiolib.Limits.Default;

      procedure Expect (Bounds : Audiolib.Limits.Limits; What : String) is
         R     : Audiolib.Readers.Reader;
         Dec   : Audiolib.Decoders.Decoder;
         S     : Status_Code;
         Diags : DG.Diagnostic_List;
      begin
         R.Open_Memory (Stream, S, Bounds);
         Check_Status (S, Over_Limit, What & ": the reader");
         Check_Diagnostic (R.Diagnostics, DG.Generic_Limit, What);
         Setup (Dec, No_Bytes, S, Diags, Bounds => Bounds);
         Check_Status (S, Over_Limit, What & ": the decoder");
      end Expect;

      Two    : constant Byte_Array := Stream_Of ("mp2_stereo_48000") (1 .. 1_152);
      Dec    : Audiolib.Decoders.Decoder;
      B      : Audiolib.Buffers.Buffer;
      S      : Status_Code;
      Diags  : DG.Diagnostic_List;
      Failed : Natural := 0;
   begin
      Expect ((Default with delta Max_Channels => 1), "Max_Channels");
      Expect ((Default with delta Max_Sample_Rate => 44_099), "Max_Sample_Rate");
      Expect ((Default with delta Max_Block_Frames => 1_151), "Max_Block_Frames");
      Expect ((Default with delta Max_Decoder_Memory => 30_000), "Max_Decoder_Memory");
      Setup (Dec, No_Bytes, S, Diags, "A_MPEG/L2", 48_000, Bounds => (Default with delta Max_Packet_Bytes => 500));
      Dec.Decode (Two, B, S);
      Check_Status (S, Over_Limit, "Max_Packet_Bytes");
      Setup (Dec, No_Bytes, S, Diags, "A_MPEG/L2", 48_000, Bounds => (Default with delta Max_Block_Frames => 2_000));
      Dec.Decode (Two, B, S);
      Check_Status (S, Over_Limit, "two frames beyond Max_Block_Frames");
      --  A source that fails at each of its calls, while reading and while seeking.
      for Call in 1 .. 14 loop
         declare
            Source : aliased Scripted_Source (Stream'Length);
            R      : Audiolib.Readers.Reader;
            Got    : Channel_Floats;
         begin
            Source.Data := Stream;
            Source.Fail_At_Call := Call;
            R.Open (Source'Unchecked_Access, S);
            if S = Ok then
               R.Seek (17 * Frame, S);
            end if;
            if S = Ok then
               R.Seek (0, S);
            end if;
            if S = Ok then
               Drain (R, Got, S, Diags);
            end if;
            if Source.Calls >= Call then
               Failed := Failed + 1;
               Check (S not in Ok | End_Of_Stream, "a source failing at call" & Call'Image & ": " & S'Image);
            else
               Check_Status (S, End_Of_Stream, "no failure before call" & Call'Image);
            end if;
         end;
      end loop;
      Check (Failed >= 4, "the source failed in" & Failed'Image & " runs");
   end Bounds_And_Sources;

   procedure Mutations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Seed : Unsigned_64 := 16#3A3#;

      function Next (Limit : Positive) return Natural is
      begin
         Seed := Seed xor Shift_Left (Seed, 13);
         Seed := Seed xor Shift_Right (Seed, 7);
         Seed := Seed xor Shift_Left (Seed, 17);
         return Natural (Shift_Right (Seed, 11) mod Unsigned_64 (Limit));
      end Next;

      procedure Damage_Bytes (Data : in out Byte_Array; Times : Positive; Reach : Positive) is
      begin
         for K in 1 .. Times loop
            declare
               P : constant Byte_Offset := Data'First + Byte_Offset (Next (Natural'Min (Reach, Data'Length)));
            begin
               Data (P) := (if Next (3) = 0 then Byte (Next (256)) else Data (P) xor Byte (2 ** Next (8)));
            end;
         end loop;
      end Damage_Bytes;

      Decoded, Refused : Natural := 0;
   begin
      for Item of Oracle.Cases loop
         declare
            Stream : constant Byte_Array := Stream_Of (Item.Name.all);
            Ends   : constant Offset_Vectors.Vector := Frames_Of (Stream);
            Dec    : Audiolib.Decoders.Decoder;
            B      : Audiolib.Buffers.Buffer;
            S      : Status_Code;
            Diags  : DG.Diagnostic_List;
         begin
            for Run in 1 .. 15 loop
               declare
                  Data : Byte_Array := Stream;
                  Got  : Channel_Floats;
                  Last : constant Byte_Offset :=
                    (if Run mod 5 = 0 then Byte_Offset (1 + Next (Data'Length)) else Data'Last);
               begin
                  Damage_Bytes (Data, 1 + Next (20), Data'Length);
                  Decode (Data (1 .. Last), Got, S, Diags);
                  Check (S not in Ok | Invalid_State | Invalid_Argument,
                         "a mutated stream ends with a status: " & S'Image);
               end;
            end loop;
            --  Damage behind the header, mostly in the side information or the bit allocation.
            Setup (Dec, No_Bytes, S, Diags, Rate => Item.Rate, Channels => Item.Channels);
            Check_Status (S, Ok, Item.Name.all & " is configured");
            for Run in 1 .. 300 loop
               declare
                  Pick   : constant Natural := 1 + Next (Natural (Offset_Vectors.Length (Ends)) - 2);
                  Packet : Byte_Array := Stream (Ends (Pick) .. Ends (Pick + 1) - 1);
               begin
                  Damage_Bytes (Packet (Packet'First + 4 .. Packet'Last), 1 + Next (4), 60);
                  Dec.Decode (Packet, B, S);
                  Check (S in Ok | Malformed | Truncated, "a mutated packet: " & S'Image);
                  if S = Ok then
                     Decoded := Decoded + 1;
                     Check ((for all N in 0 .. B.Frames - 1 => B.Float_Sample (1, N)'Valid), "finite samples");
                  else
                     Refused := Refused + 1;
                  end if;
               end;
            end loop;
         end;
      end loop;
      Check (Decoded > 500 and then Refused > 20,
             Decoded'Image & " mutated packets decoded and" & Refused'Image & " refused");
   end Mutations;

   --  M10-05: the data of AVI and WAVE files, cut anywhere.

   function Little (Value : Natural; Bytes : Positive) return Byte_Array is
      Result : Byte_Array (1 .. Byte_Offset (Bytes));
      Left   : Natural := Value;
   begin
      for B of Result loop
         B := Byte (Left mod 256);
         Left := Left / 256;
      end loop;
      return Result;
   end Little;

   --  A WAVEFORMATEX with the extension Extra.
   function Wave_Format (Tag, Channels, Rate : Natural; Extra : Byte_Array := No_Bytes) return Byte_Array is
     (Little (Tag, 2) & Little (Channels, 2) & Little (Rate, 4) & Little (16_000, 4) & Little (1, 2) & Little (0, 2)
      & Little (Extra'Length, 2) & Extra);

   function Text (Item : String) return Byte_Array is
     ([for C of Item => Byte (Character'Pos (C))]);

   --  A WAVE file with a chunk before and one behind the data.
   function Wave_File (Format, Data : Byte_Array) return Byte_Array is
      Pad    : constant Byte_Array (1 .. Data'Length mod 2) := [others => 0];
      Inside : constant Byte_Array :=
        Text ("WAVEfmt ") & Little (Format'Length, 4) & Format & Text ("fact") & Little (4, 4) & Little (0, 4)
        & Text ("data") & Little (Data'Length, 4) & Data & Pad
        & Text ("LIST") & Little (16, 4) & Text ("INFOINAM") & Little (4, 4) & Text ("song");
   begin
      return Text ("RIFF") & Little (Inside'Length, 4) & Inside;
   end Wave_File;

   type Stream_Case is record
      Name     : Text_Access;
      Tag      : Positive;
      Channels : Positive;
      Rate     : Positive;
   end record;

   --  AC-3, DTS and AAC streams have no header frame to leave out.
   function Data_Of (Item : Stream_Case) return Byte_Array is
     (if Item.Tag = 16#55# then Plain_Of (Item.Name.all)
      elsif Item.Tag = 16#50# then Stream_Of (Item.Name.all)
      else Load (Oracle_Directory & "/" & Item.Name.all
                 & (case Item.Tag is when 16#2000# => ".ac3", when 16#2001# => ".dts", when others => ".aac")));

   Stream_Cases : constant array (Positive range <>) of Stream_Case :=
     [(new String'("mp3_stereo_44100"), 16#55#, 2, 44_100), (new String'("mp3_stereo_vbr_48000"), 16#55#, 2, 48_000),
      (new String'("mp3_mono_22050"), 16#55#, 1, 22_050), (new String'("mp2_stereo_48000"), 16#50#, 2, 48_000),
      (new String'("ac3_51_48000"), 16#2000#, 6, 48_000), (new String'("ac3_stereo_44100"), 16#2000#, 2, 44_100),
      (new String'("dts_22_32000"), 16#2001#, 4, 32_000), (new String'("dts_low_words"), 16#2001#, 2, 48_000),
      (new String'("aac_stereo_44100"), 16#FF#, 2, 44_100), (new String'("aac_51_48000"), 16#1600#, 6, 48_000)];

   procedure Cut_Streams (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Dec   : Audiolib.Decoders.Decoder;
      B     : Audiolib.Buffers.Buffer;
      S     : Status_Code;
      Diags : DG.Diagnostic_List;

      procedure Set_Up (Format : Byte_Array; What : String) is
         Config : Audiolib.Decoders.Configuration;
      begin
         Audiolib.Decoders.From_Container ("A_MS/ACM", Format, 0, 0, 0, Config, Diags, S);
         Check (S = Ok and then Config.Byte_Stream, What & ": " & S'Image);
         Dec.Configure (Config, S);
         Check_Status (S, Ok, What & ": configure");
      end Set_Up;
   begin
      for Item of Stream_Cases when Patented or else Item.Tag not in 16#FF# | 16#1600# loop
         declare
            Data : constant Byte_Array := Data_Of (Item);
            Want : Channel_Floats;
         begin
            Decode (Data, Want, S, Diags);
            for Piece of Byte_Array_Sizes'[1, 100, 417, 1_000, 5_000, 1_000_000] loop
               declare
                  What : constant String := Item.Name.all & " in pieces of" & Piece'Image;
                  Got  : Channel_Floats;
                  From : Byte_Offset := Data'First;
                  Last : Byte_Offset;
               begin
                  Set_Up (Wave_Format (Item.Tag, Item.Channels, Item.Rate), What);
                  while From <= Data'Last loop
                     Last := Byte_Offset'Min (Data'Last, From + Piece - 1);
                     Dec.Decode (Data (From .. Last), B, S);
                     Check (S = Ok and then Dec.Diagnostics.Count = 0, What & " at" & From'Image & ": " & S'Image);
                     if B.Frames > 0 then
                        declare
                           Start : constant Byte_Offset := From + Byte_Offset (Dec.Last_Placement.First_Byte);
                        begin
                           Check (Data (Start) = Data (Data'First) and then Data (Start + 1) = Data (Data'First + 1),
                                  What & ": the first frame of a piece starts where it says");
                        end;
                     end if;
                     Append (B, Got);
                     From := Last + 1;
                  end loop;
                  Check (Same (Got, Want, Item.Channels), What & " decodes as the stream");
               end;
            end loop;

            --  From the middle of a frame on, the settled samples are those of the stream.
            declare
               Got    : Channel_Floats;
               From   : Byte_Offset := Data'First + Data'Length / 4 - 7;
               Last   : Byte_Offset;
               Behind : Natural;
            begin
               Dec.Reset;
               while From <= Data'Last loop
                  Last := Byte_Offset'Min (Data'Last, From + 299);
                  Dec.Decode (Data (From .. Last), B, S);
                  Check_Status (S, Ok, Item.Name.all & " from inside");
                  for N in Dec.Last_Placement.Unsettled .. B.Frames - 1 loop
                     Got (1).Append (B.Float_Sample (1, N));
                  end loop;
                  From := Last + 1;
               end loop;
               Behind := Count (Want (1)) - Count (Got (1));
               --  Three quarters of the stream, less the frame it starts in and the one that settles.
               Check (Count (Got (1)) >= Count (Want (1)) / 4 * 3 - 3 * 1_536,
                      Item.Name.all & " from inside: enough samples:" & Count (Got (1))'Image & " of"
                      & Count (Want (1))'Image);
               Check (Count (Got (1)) > 0, Item.Name.all & " from inside: some samples");
               Check ((for all N in 0 .. Count (Got (1)) - 1 =>
                         abs (Got (1) (N) - Want (1) (Behind + N)) <= (if Item.Tag = 16#2000# then 1.0E-2 else 0.0)),
                      Item.Name.all & " from inside: the samples of the stream");
            end;

            --  The same data in a WAVE file.
            declare
               Got : Channel_Floats;
            begin
               Decode (Wave_File (Wave_Format (Item.Tag, Item.Channels, Item.Rate), Data), Got, S, Diags);
               Check (Same (Got, Want, Item.Channels), Item.Name.all & " in a WAVE file: " & S'Image);
            end;
         end;
      end loop;

      --  A damaged header costs its frame.
      declare
         Data  : Byte_Array := Plain_Of ("mp2_stereo_48000");
         Size  : constant Byte_Offset := Frame_Size (Data, Data'First);
      begin
         Set_Up (Wave_Format (16#50#, 2, 48_000), "MP2");
         Data (Data'First + 2 * Size) := 0;
         Dec.Decode (Data (Data'First .. Data'First + 6 * Size - 1), B, S);
         Check (S = Ok and then B.Frames = 5 * Frame and then Dec.Diagnostics.Count > 0, "a lost header: " & S'Image
                & B.Frames'Image);
         Dec.Reset;
         Dec.Decode ([1 .. 3_000 => 16#55#], B, S);
         Check (S = Ok and then B.Frames = 0, "maybe the inside of a frame: " & S'Image);
         Dec.Decode ([1 .. 20_000 => 16#55#], B, S);
         Check (S = Malformed and then B.Frames = 0, "no frame at all: " & S'Image);
         Dec.Decode (No_Bytes, B, S);
         Check (S = Ok and then B.Frames = 0, "an empty piece");
      end;

      --  Raw AAC blocks, one in each piece, with their configuration in the format.
      if Patented then
         declare
            Data   : constant Byte_Array := Load (Oracle_Directory & "/aac_stereo_44100.aac");
            Want   : Channel_Floats;
            Got    : Channel_Floats;
            From   : Byte_Offset := Data'First;
            Length : Byte_Offset;
         begin
            Decode (Data, Want, S, Diags);
            Set_Up (Wave_Format (16#FF#, 2, 44_100, [16#12#, 16#10#]), "raw AAC");
            while From + 6 <= Data'Last loop
               Length := Byte_Offset (Data (From + 3) mod 4) * 2_048 + Byte_Offset (Data (From + 4)) * 8
                 + Byte_Offset (Data (From + 5) / 32);
               Dec.Decode (Data (From + (if Data (From + 1) mod 2 = 1 then 7 else 9) .. From + Length - 1), B, S);
               Check_Status (S, Ok, "raw AAC");
               Append (B, Got);
               From := From + Length;
            end loop;
            Check (Same (Got, Want, 2), "raw AAC blocks decode as the stream");
         end;
      end if;
   end Cut_Streams;

   procedure ID3_Edits (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Ada.Strings.Unbounded;
      use Audiolib.Flac_Tags;
      Z : constant Character := ASCII.NUL;
      Sound : constant String := Character'Val (255) & Character'Val (251) & "payload";
      Private_Frame : constant String := "PRIV" & Z & Z & Z & ASCII.ETX & Z & Z & "x" & Z & "z";
      A, B : Unbounded_String;
      St : Status_Code;
      D : DG.Diagnostic_List;
      N : Natural;
      procedure Inspect (Header : Unbounded_String; Name, Value : String) is
         Source : Sources.Memory_Source;
         Tags : Desc.Tag_Vectors.Vector;
      begin
         Source.Set (Byte_Array'[for C of To_String (Header) => Character'Pos (C)]);
         ID3_Tags.Read (Source, Source.Size, (others => <>), Tags, D);
         Check ((for some Item of Tags => Desc.Name (Item) = Name and then Desc.Value (Item) = Value), Name);
      end Inspect;
   begin
      for Major in 3 .. 4 loop
         declare
            Prefix : constant String := "ID3" & Character'Val (Major) & String'(1 .. 5 => Z) &
              Character'Val (Private_Frame'Length) & Private_Frame;
            Text : constant String := "Blå" & String'(1 .. 155 => 'x');
         begin
            ID3_Tags.Rewrite (Prefix & Sound, Title, Text, A, N, St, D);
            Check (St = Ok and N = Prefix'Length and Index (A, Private_Frame) > 0, "keep private frame");
            Inspect (A, "TITLE", Text);
            ID3_Tags.Rewrite (To_String (A) & Sound, Comment, "note", B, N, St, D);
            Check (St = Ok and N = Length (A), "comment insertion");
            Inspect (B, "COMMENT", "note");
            ID3_Tags.Rewrite (To_String (B) & Sound, Date, "2024", A, N, St, D);
            Check (St = Ok and Index (A, (if Major = 3 then "TYER" else "TDRC")) > 0, "date frame");
            Inspect (A, "DATE", "2024");
            ID3_Tags.Rewrite (To_String (A) & Sound, Title, "", B, N, St, D);
            Check (St = Ok and Index (B, "TIT2") = 0 and Index (B, Private_Frame) > 0, "remove");
            for I in 1 .. Prefix'Last loop
               ID3_Tags.Rewrite (Prefix (1 .. I), Title, "new", A, N, St, D);
               Check (St /= Ok and N = 0 and Length (A) = 0, "truncated tag");
            end loop;
         end;
      end loop;
      ID3_Tags.Rewrite (Sound, Artist, "A", A, N, St, D);
      Check (St = Ok and N = 0, "fresh ID3v2.4");
      Replace_Element (A, 6, Character'Val (128));
      ID3_Tags.Rewrite (To_String (A) & Sound, Artist, "B", B, N, St, D);
      Check (St = Unsupported_Feature and N = 0, "refuse unsynchronised tag");
   end ID3_Edits;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, ID3_Edits'Access, "ID3 text round trips and preservation");
      Register_Routine (T, Configurations'Access, "M10-01 identifiers, rates and channels");
      Register_Routine (T, Vectors'Access, "M10-02 the test vectors of minimp3 match their references");
      Register_Routine (T, Oracle_Cases'Access, "M10-03 streams of LAME and FFmpeg match FFmpeg's decoder");
      Register_Routine (T, Framing'Access, "M10-04 tags, lost synchronisation and cut streams");
      Register_Routine (T, Encoder_Delay'Access, "M10-04 the encoder's delay is left out");
      Register_Routine (T, Seeks'Access, "M10-04 seeks give the samples of the linear decode");
      Register_Routine (T, Packets'Access, "M10-05 packets, resets and changing channels");
      Register_Routine (T, Cut_Streams'Access, "M10-05 streams cut anywhere, as in AVI, and WAVE files");
      Register_Routine (T, Damage'Access, "M10-06 damaged and incomplete frames");
      Register_Routine (T, Bounds_And_Sources'Access, "M10-06 limits and failing sources");
      Register_Routine (T, Mutations'Access, "M10-06 mutated streams and packets never raise");
   end Register_Tests;

end Audiolib.Testing.Test_MPEG;
