with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Numerics.Long_Elementary_Functions;
with Ada.Streams.Stream_IO;
with Ada.Unchecked_Conversion;
with GNAT.SHA256;
with Interfaces;
with Audiolib.Buffers;
with Audiolib.Decoders;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Fixture_Codes;
with Audiolib.Formats;
with Audiolib.Limits;
with Audiolib.Readers;
with Audiolib.Testing.Support;
with Audiolib_Fixtures.DTS;
with Audiolib_Fixtures.DTS_Oracle;
with Audiolib_Fixtures.External;

package body Audiolib.Testing.Test_DTS is

   use Audiolib.Testing.Support;
   use Interfaces;
   use type Byte;
   use type Byte_Offset;
   use type Byte_Array;
   use type Audiolib.Descriptions.Speaker_Position;
   use type Audiolib.Descriptions.Position_Array;
   use type Audiolib.Descriptions.Sample_Kind;
   use type Audiolib.Diagnostics.Diagnostic_Code;

   package DG renames Audiolib.Diagnostics;
   package Desc renames Audiolib.Descriptions;
   package F renames Audiolib_Fixtures.DTS;
   package Oracle renames Audiolib_Fixtures.DTS_Oracle;
   package X renames Audiolib_Fixtures.External;

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M13 DTS"));

   --  FFmpeg's decoder rounds its subband samples to 24 bits.
   Oracle_Tolerance : constant Long_Float := 2.0 ** (-14);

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
                    Diags : out DG.Diagnostic_List; Id : String := "A_DTS"; Rate, Channels : Natural := 0;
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

   --  The channel of the description written K-th in channel mask order (FFmpeg's order), or K.
   function Mask_Order (Info : Desc.Description; K : Positive) return Positive is
      Seen : Natural := 0;
   begin
      if Info.Positions (1) = Desc.Unassigned then
         return K;       --  two programmes, and the low frequency channel last
      end if;
      for Position in Desc.Speaker_Position range Desc.Front_Left .. Desc.Top_Back_Right loop
         for C in 1 .. Info.Channels loop
            if Info.Positions (C) = Position then
               Seen := Seen + 1;
               if Seen = K then
                  return C;
               end if;
            end if;
         end loop;
      end loop;
      return K;
   end Mask_Order;

   --  Count random frames, from index 1 on.
   function Stream_Of (Item : F.Shape; Seed, Count : Positive) return Byte_Array is
      Data : constant Byte_Array := F.Random_Stream (Item, Seed, Count, Audiolib.Fixture_Codes.DTS_Code'Access);
   begin
      return Result : constant Byte_Array (1 .. Data'Length) := Data;
   end Stream_Of;

   --  The offset of frame Index (from 1 on) of random frames.
   function Offset_Of (Item : F.Shape; Seed, Index : Positive) return Byte_Offset is
     (if Index = 1 then 1 else 1 + Stream_Of (Item, Seed, Index - 1)'Length);

   --  A RIFF/WAVE file of format tag 0x2001 with Data.
   function Wave (Data : Byte_Array; Channels : Positive; Rate : Positive) return Byte_Array is
      function LE (Value : Natural; Bytes : Positive) return Byte_Array is
        ([for K in 1 .. Byte_Offset (Bytes) => Byte (Value / 256 ** Natural (K - 1) mod 256)]);
      function Tag (Text : String) return Byte_Array is
        ([for K in 1 .. Byte_Offset (Text'Length) => Character'Pos (Text (Text'First + Natural (K) - 1))]);
      Format : constant Byte_Array :=
        LE (16#2001#, 2) & LE (Channels, 2) & LE (Rate, 4) & LE (96_000, 4) & LE (1, 2) & LE (0, 2) & LE (0, 2);
   begin
      return Tag ("RIFF") & LE (4 + 8 + 18 + 8 + Data'Length, 4) & Tag ("WAVE") & Tag ("fmt ") & LE (18, 4) & Format
        & Tag ("data") & LE (Data'Length, 4) & Data;
   end Wave;

   --  A DTS-HD file with Data in its stream chunk.
   function DTS_HD (Data : Byte_Array; Named : String := "STRMDATA") return Byte_Array is
      function Tag (Text : String) return Byte_Array is
        ([for K in 1 .. Byte_Offset (Text'Length) => Character'Pos (Text (Text'First + Natural (K) - 1))]);
      function Size (Value : Natural) return Byte_Array is
        ([0, 0, 0, 0, Byte (Value / 2 ** 24), Byte (Value / 2 ** 16 mod 256), Byte (Value / 256 mod 256),
          Byte (Value mod 256)]);
   begin
      return Tag ("DTSHDHDR") & Size (30) & Byte_Array'([1 .. 30 => 1]) & Tag (Named) & Size (Data'Length) & Data
        & Tag ("BLACKOUT") & Size (500) & Byte_Array'([1 .. 500 => 16#7F#]);
   end DTS_HD;

   Stereo : constant F.Shape := (others => <>);
   Wide   : constant F.Shape :=
     (Mode => 9, Low_Frequency => 2, Joined => True, Vectors => True, Predicted => True, others => <>);

   ---------------------------------------------------------------------------------------------------------------
   --  M13-01

   procedure Configurations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Audiolib.Descriptions;
      Diags : DG.Diagnostic_List;
      S     : Status_Code;

      procedure Expect (Id : String; Data : Byte_Array; Want : Status_Code; Code : DG.Diagnostic_Code; What : String;
                        Rate, Channels : Natural := 0) is
         Dec : Audiolib.Decoders.Decoder;
      begin
         Setup (Dec, Data, S, Diags, Id, Rate, Channels);
         Check_Status (S, Want, What);
         Check_Diagnostic (Diags, Code, What);
      end Expect;

      procedure Layout (Data : Byte_Array; Want : Position_Array; Channels : Positive; What : String;
                        Rate : Positive := 48_000; Given : Natural := 0; Id : String := "A_DTS") is
         Dec : Audiolib.Decoders.Decoder;
      begin
         Setup (Dec, Data, S, Diags, Id, (if Given = 0 then 0 else Rate), Given);
         Check_Status (S, Ok, What);
         Check (Diags.Count = 0, What & ": no diagnostics");
         Check (Dec.Description.Channels = Channels and then Dec.Description.Sample_Rate = Rate
                and then Dec.Description.Kind = Float_Samples and then Dec.Description.Codec = DTS,
                What & ": the description");
         Check (Dec.Description.Positions = Want, What & ": positions");
      end Layout;

      type Positions_Of is array (0 .. 9) of Position_Array;
      Plain : constant Positions_Of :=
        [[Mono, others => Unassigned],
         [others => Unassigned],
         [Front_Left, Front_Right, others => Unassigned],
         [Front_Left, Front_Right, others => Unassigned],
         [Front_Left, Front_Right, others => Unassigned],
         [Front_Left, Front_Right, Front_Center, others => Unassigned],
         [Front_Left, Front_Right, Back_Center, others => Unassigned],
         [Front_Left, Front_Right, Front_Center, Back_Center, others => Unassigned],
         [Front_Left, Front_Right, Side_Left, Side_Right, others => Unassigned],
         [Front_Left, Front_Right, Front_Center, Side_Left, Side_Right, others => Unassigned]];
      Count : constant array (0 .. 9) of Positive := [1, 2, 2, 2, 2, 3, 3, 4, 4, 5];
      Five_One : constant Position_Array :=
        [Front_Left, Front_Right, Front_Center, Low_Frequency, Side_Left, Side_Right, others => Unassigned];
      type Rate_Table is array (1 .. 13) of Natural;
      Rates : constant Rate_Table :=
        [8_000, 16_000, 32_000, 0, 0, 11_025, 22_050, 44_100, 0, 0, 12_000, 24_000, 48_000];
   begin
      for Mode in 0 .. 9 loop
         for Stored in F.Storage loop
            Layout (Stream_Of ((Mode => Mode, Stored_As => Stored, others => <>), 1, 1), Plain (Mode), Count (Mode),
                    "a first frame of mode" & Mode'Image & " " & Stored'Image);
         end loop;
      end loop;
      for Code in Rates'Range loop
         if Rates (Code) > 0 then
            Layout (Stream_Of ((Rate_Code => Code, others => <>), 1, 1), Plain (2), 2, "rate" & Code'Image,
                    Rates (Code));
         end if;
      end loop;
      Layout (Stream_Of (Wide, 1, 1), Five_One, 6, "a first frame of 5.1");
      Layout (Stream_Of ((Mode => 1, Low_Frequency => 1, others => <>), 1, 1),
              [Unassigned, Unassigned, Low_Frequency, others => Unassigned], 3, "two programmes and a low channel");
      --  Without a setup, from the channel count; a ddts payload is passed over.
      for Channels in 1 .. 5 loop
         Layout (No_Bytes, Plain ((case Channels is when 1 => 0, when 2 => 2, when 3 => 5, when 4 => 8,
                                                    when others => 9)), Channels,
                 "no setup," & Channels'Image & " channels", 44_100, Channels, "dtsc");
      end loop;
      for Channels in 6 .. 8 loop
         Layout ([0, 0, 16#BB#, 16#80#, 0, 23, 6, 1], Five_One, 6, "a ddts payload," & Channels'Image & " channels",
                 Given => Channels, Id => "dtsh");
      end loop;
      Expect ("dtsc", No_Bytes, Invalid_Argument, DG.Config_Bad_Private, "nine channels", 48_000, 9);
      Expect ("dtsc", No_Bytes, Invalid_Argument, DG.Config_Bad_Private, "no channel count", 48_000, 0);
      Expect ("dtsc", No_Bytes, Invalid_Argument, DG.Config_Bad_Private, "96001 Hz without a frame", 96_001, 6);
      Expect ("dtse", No_Bytes, Unsupported_Feature, DG.Dts_Unsupported, "DTS Express", 48_000, 2);
      Expect ("A_DTS/EXPRESS", No_Bytes, Unsupported_Feature, DG.Dts_Unsupported, "DTS Express", 48_000, 2);
      --  The rate of a whole DTS-HD stream stands for that of its core.
      for K in Positive range 1 .. 6 loop
         declare
            Whole : constant array (Positive range 1 .. 6) of Positive :=
              [64_000, 128_000, 88_200, 176_400, 96_000, 192_000];
            Core  : constant array (Positive range 1 .. 6) of Positive :=
              [32_000, 32_000, 44_100, 44_100, 48_000, 48_000];
            Dec   : Audiolib.Decoders.Decoder;
            S     : Status_Code;
            Diags : DG.Diagnostic_List;
         begin
            Setup (Dec, No_Bytes, S, Diags, "dtsh", Whole (K), 8);
            Check (S = Ok and then Dec.Description.Sample_Rate = Core (K) and then Dec.Description.Channels = 6,
                   "dtsh of" & Whole (K)'Image & " Hz: " & S'Image);
         end;
      end loop;
      --  The frame decides.
      Expect ("A_DTS", Stream_Of (Wide, 1, 1), Ok, DG.Config_Mismatch, "a container of eight channels", 48_000, 8);
      Expect ("A_DTS", Stream_Of (Wide, 1, 1), Ok, DG.Config_Mismatch, "a container of 96 kHz", 96_000, 6);
      --  Invalid and unsupported ones.
      Expect ("A_DTS", F.Extension (200), Unsupported_Feature, DG.Dts_Unsupported, "a stream without a core");
      Expect ("A_DTS", Stream_Of (Stereo, 1, 1) (1 .. 12), Truncated, DG.Dts_Bad_Configuration, "12 bytes");
      declare
         Data : Byte_Array := Stream_Of (Stereo, 1, 1);
      begin
         Data (9) := Data (9) and 16#C3#;          --  sampling rate code 0
         Expect ("A_DTS", Data, Malformed, DG.Dts_Bad_Configuration, "a reserved rate");
      end;
      declare
         Data : Byte_Array := Stream_Of (Stereo, 1, 1);
      begin
         Data (8) := Data (8) or 16#0F#;           --  channel arrangement above 9
         Data (9) := Data (9) or 16#C0#;
         Expect ("A_DTS", Data, Unsupported_Feature, DG.Dts_Unsupported, "a user defined arrangement");
      end;
   end Configurations;

   ---------------------------------------------------------------------------------------------------------------
   --  M13-02

   procedure Published_Streams (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Ada.Numerics.Long_Elementary_Functions;
      Directory : constant String := In_Tests ("tests/fixtures/external/" & X.DTS_Directory);
      Bad       : constant String := X.Mismatches (Directory, X.DTS_Files);
      Columns   : constant := 7;
      S         : Status_Code;
      Diags     : DG.Diagnostic_List;
   begin
      Check (Bad = "", "the DTS samples are present (run fetch_vectors): " & Bad);
      if Bad /= "" then
         return;
      end if;
      declare
         PCM    : constant Byte_Array := Load (Directory & "/" & X.DTS_Files (2).Name.all);
         Frames : constant Natural := PCM'Length / 2 / Columns;
         R      : Audiolib.Readers.Reader;
         Got    : Channel_Floats;
      begin
         R.Open_File (Directory & "/" & X.DTS_Files (1).Name.all, S);
         Check_Status (S, Ok, "the DTS-ES stream opens");
         Diags := R.Diagnostics;
         Drain (R, Got, S, Diags);
         Check (S = End_Of_Stream and then Diags.Count = 0, "the DTS-ES stream decodes without a diagnostic");
         Check (Count (Got (1)) = Frames, "it has" & Count (Got (1))'Image & " frames of" & Frames'Image);
         --  Left, right, centre and low frequency.
         for C in 1 .. 4 loop
            declare
               Signal, Error : Long_Float := 1.0E-30;
               Value         : Long_Float;
               Place         : Byte_Offset;
            begin
               for N in 0 .. Natural'Min (Frames, Count (Got (1))) - 1 loop
                  Place := PCM'First + 2 * Byte_Offset (N * Columns + C - 1);
                  Value := Long_Float (Unsigned_16 (PCM (Place)) + 256 * Unsigned_16 (PCM (Place + 1)));
                  Value := (if Value >= 32_768.0 then Value - 65_536.0 else Value) / 32_768.0;
                  Signal := Signal + Value ** 2;
                  Error := Error + (Value - Got (C) (N)) ** 2;
               end loop;
               Check (10.0 * Log (Signal / Error, 10.0) >= 40.0,
                      "channel" & C'Image & " has" & Integer (100.0 * Log (Signal / Error, 10.0))'Image & " / 10 dB");
            end;
         end loop;
      end;
      for K in 3 .. X.DTS_Files'Last loop
         declare
            Name : String renames X.DTS_Files (K).Name.all;
            R    : Audiolib.Readers.Reader;
            Got  : Channel_Floats;
         begin
            R.Open_File (Directory & "/" & Name, S);
            Diags := R.Diagnostics;
            if Name (Name'Last - 9 .. Name'Last) = "none.dtshd" then
               Check_Status (S, Unsupported_Feature, Name & " has no core");
               Check_Diagnostic (Diags, DG.Dts_Unsupported, Name);
            else
               Check_Status (S, Ok, Name & " opens");
               Drain (R, Got, S, Diags);
               Check (S = End_Of_Stream and then Diags.Count = 0 and then R.Description.Channels = 6
                      and then R.Description.Sample_Rate = 48_000 and then Count (Got (6)) = 3_072
                      and then (for some N in 0 .. 3_071 => Got (1) (N) /= 0.0), Name & " decodes");
            end if;
         end;
      end loop;
   end Published_Streams;

   ---------------------------------------------------------------------------------------------------------------
   --  M13-03

   procedure Oracle_Cases (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for Item of Oracle.Cases loop
         declare
            Base   : constant String := Oracle_Directory & "/";
            Stream : constant Byte_Array := Load (Base & Oracle.Stream_Name (Item));
            PCM    : constant Byte_Array := Load (Base & Item.Name.all & ".f32");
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
            Check (Stream = Oracle.Stream (Item, Audiolib.Fixture_Codes.DTS_Code'Access),
               Item.Name.all & " is what the generator writes");
            Check (Audiolib.Formats.Detect (Stream (1 .. 20)) = DTS_Stream, Item.Name.all & " is detected");
            R.Open_File (Base & Oracle.Stream_Name (Item), S);
            Check_Status (S, Ok, Item.Name.all & " opens");
            Check (R.Description.Container = DTS_Stream
                   and then R.Description.Codec = DTS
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
                  for K in 1 .. Item.Channels loop
                     Peak := Long_Float'Max (Peak, abs F32 (PCM, N * Item.Channels + K - 1));
                     Worst := Long_Float'Max
                       (Worst, abs (Got (Mask_Order (R.Description, K)) (N) - F32 (PCM, N * Item.Channels + K - 1)));
                  end loop;
               end loop;
               Check (Worst <= Oracle_Tolerance and then Peak > 0.002,
                      Item.Name.all & " differs from the oracle by" & Image (Worst) & " of" & Image (Peak));
            end if;
         end;
      end loop;
   end Oracle_Cases;

   --  Every arrangement with every low frequency filter, frame length and tool; the four ways to store a frame and an
   --  extension behind it do not change the samples.
   procedure Every_Tool (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      type Length_List is array (0 .. 4) of Positive;
      Lengths : constant Length_List := [8, 16, 32, 64, 128];
      Count_Of : constant array (0 .. 9) of Positive := [1, 2, 2, 2, 2, 3, 3, 4, 4, 5];
      S       : Status_Code;
      Diags   : DG.Diagnostic_List;
      Seed    : Positive := 1;
   begin
      for Mode in 0 .. 9 loop
         for Low in 0 .. 2 loop
            for Kind in 0 .. 3 loop
               declare
                  Shape : constant F.Shape :=
                    (Mode => Mode, Low_Frequency => Low, Blocks => Lengths (Seed mod 5), Perfect => Kind mod 2 = 1,
                     Front_Sums => Mode > 0 and then Kind = 2, Side_Sums => Mode > 7 and then Kind > 1,
                     Checked => Seed mod 3 = 0, Every_Sync => Seed mod 4 = 0, Keep_History => Kind = 1,
                     Lossless => Kind = 3, Predicted => Kind > 0, Vectors => Kind mod 2 = 0, Joined => Kind > 1,
                     Gains => Seed mod 7 = 0, others => <>);
                  Plain : constant Byte_Array := Stream_Of (Shape, Seed, 2);
                  First : constant Byte_Offset := Offset_Of (Shape, Seed, 2) - 1;
                  Want  : Channel_Floats;
                  Got   : Channel_Floats;
                  Total : constant Positive := Count_Of (Mode) + Boolean'Pos (Low > 0);
                  What  : constant String := "mode" & Mode'Image & " low" & Low'Image & " kind" & Kind'Image;
               begin
                  Decode (Plain, Want, S, Diags);
                  Check (S = End_Of_Stream and then Diags.Count = 0
                         and then Count (Want (Total)) = 64 * Shape.Blocks, What & " decodes: " & S'Image);
                  for Stored in F.Words_Low .. F.Short_Low loop
                     Decode (F.Store (Plain (1 .. First), Stored)
                             & F.Store (Plain (First + 1 .. Plain'Last), Stored), Got, S, Diags);
                     Check (S = End_Of_Stream and then Diags.Count = 0 and then Same (Got, Want, Total),
                            What & " as " & Stored'Image & " gives "
                            & S'Image & Diags.Count'Image & Count (Got (1))'Image);
                  end loop;
                  Decode (Plain (1 .. First) & F.Extension (10 + 7 * Seed) & F.Extension (60)
                          & Plain (First + 1 .. Plain'Last) & F.Extension (3_000), Got, S, Diags);
                  Check (S = End_Of_Stream and then Diags.Count = 0 and then Same (Got, Want, Total),
                         What & " with extensions");
               end;
               Seed := Seed + 1;
            end loop;
         end loop;
      end loop;
   end Every_Tool;

   ---------------------------------------------------------------------------------------------------------------
   --  M13-04

   procedure Framing (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Stream : constant Byte_Array := Stream_Of (Stereo, 5, 8);
      Middle : constant Byte_Offset := Offset_Of (Stereo, 5, 5) - 1;
      Want   : Channel_Floats;
      S      : Status_Code;
      Diags  : DG.Diagnostic_List;

      procedure Expect (Data : Byte_Array; What : String; Code : DG.Diagnostic_Code := DG.No_Diagnostic) is
         Got : Channel_Floats;
      begin
         Decode (Data, Got, S, Diags);
         Check_Status (S, End_Of_Stream, What);
         Check (Same (Got, Want, 2), What & " gives the same samples");
         if Code = DG.No_Diagnostic then
            Check (Diags.Count = 0, What & " has no diagnostics");
         else
            Check_Diagnostic (Diags, Code, What);
         end if;
      end Expect;

      procedure Refuse (Data : Byte_Array; Want_Status : Status_Code; Code : DG.Diagnostic_Code; What : String) is
         R : Audiolib.Readers.Reader;
      begin
         R.Open_Memory (Data, S);
         Check_Status (S, Want_Status, What);
         Check_Diagnostic (R.Diagnostics, Code, What);
      end Refuse;

      function Noise (Length : Byte_Offset) return Byte_Array is ([for K in 1 .. Length => Byte (K * 37 mod 251)]);
      ID3 : constant Byte_Array :=
        Byte_Array'([16#49#, 16#44#, 16#33#, 4, 0, 0, 0, 0, 0, 20]) & Byte_Array'([1 .. 20 => 0]);
   begin
      Decode (Stream, Want, S, Diags);
      Check (S = End_Of_Stream and then Count (Want (1)) = 8 * 512, "the stream decodes");
      Expect (ID3 & Stream, "a stream after an ID3 tag");
      Expect (DTS_HD (Stream), "a DTS-HD file");
      Expect (Wave (Stream, 2, 48_000), "a WAV file");
      Expect (Stream & Noise (300), "a stream before other bytes", DG.Dts_Lost_Sync);
      Expect (Stream & Stream (1 .. 90), "a stream with a cut last frame", DG.Dts_Truncated_Frame);
      Expect (Stream (1 .. Middle) & Noise (5_000) & Stream (Middle + 1 .. Stream'Last), "bytes between the frames",
              DG.Dts_Lost_Sync);
      Expect (Stream (1 .. Middle) & Byte_Array'([1, 16#7F#, 16#FE#, 16#80#, 1]) & Noise (90)
              & Stream (Middle + 1 .. Stream'Last), "a false synchronisation word", DG.Dts_Lost_Sync);
      Refuse (Stream (1 .. 90), Truncated, DG.Dts_Bad_Configuration, "less than one frame");
      Refuse (DTS_HD (Stream, "STRMOTHR"), Malformed, DG.Dts_Bad_Configuration, "a DTS-HD file without a stream");
      Refuse (F.Extension (500), Unsupported_Feature, DG.Dts_Unsupported, "a stream without a core");
   end Framing;

   procedure Seeks (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure One (Data : Byte_Array; Channels, Unit : Positive; What : String; Within : Long_Float := 0.0) is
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
                                     (for all N in 0 .. B.Frames - 1 =>
                                        abs (B.Float_Sample (C, N) - Want (C) (Target + N)) <= Within)),
                         What & " samples at" & Target'Image & " equal the linear decode");
                  Check (R.Position = Frame_Count (Target + B.Frames), What & " position after the read");
               end if;
            end;
         end loop;
         R.Seek (Frame_Count (Total + 1), S);
         Check_Status (S, Invalid_Argument, What & " seek past the end");
         Check_Diagnostic (R.Diagnostics, DG.Seek_Out_Of_Range, What);
      end One;

      Samples : constant String := In_Tests ("tests/fixtures/external/" & X.DTS_Directory);
      Plain   : constant F.Shape := (Mode => 9, Low_Frequency => 1, Joined => True, Predicted => True, others => <>);
   begin
      One (Stream_Of (Plain, 6, 40), 6, 512, "5.1");
      One (Stream_Of ((Blocks => 8, Stored_As => F.Short_Low, others => <>), 7, 90), 2, 256, "frames of 256 samples");
      One (DTS_HD (Stream_Of (Stereo, 8, 40)), 2, 512, "a DTS-HD file");
      One (Wave (Stream_Of (Stereo, 9, 40), 2, 48_000), 2, 512, "a WAV file");
      --  Predictors that go on from frame to frame remember more than the lead-in, but fade.
      One (Load (Samples & "/dts_es.dts"), 6, 512, "a stream that keeps its history", 2.0 ** (-20));
      --  More frames than the index holds.
      declare
         Long  : Audiolib_Fixtures.Builder;
         Piece : constant Byte_Array := Stream_Of ((Mode => 0, Blocks => 8, others => <>), 10, 3);
      begin
         for K in 1 .. 1_400 loop
            Long.Bytes (Piece);
         end loop;
         One (Long.To_Array, 1, 256, "4200 frames");
      end;
   end Seeks;

   ---------------------------------------------------------------------------------------------------------------
   --  M13-05

   procedure Packets (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Dec   : Audiolib.Decoders.Decoder;
      B     : Audiolib.Buffers.Buffer;
      S     : Status_Code;
      Diags : DG.Diagnostic_List;

      procedure One (Item : F.Shape; Id : String; Config : Byte_Array; Channels, Units : Positive; What : String;
                     Tail : Byte_Array := No_Bytes) is
         Total : constant := 12;
         Want  : Channel_Floats;
         Got   : Channel_Floats;
         Data  : constant Byte_Array := Stream_Of (Item, 9, Total);
         From, Next : Byte_Offset;
      begin
         Decode (Data, Want, S, Diags);
         Setup (Dec, Config, S, Diags, Id, 48_000, Channels);
         Check (S = Ok and then Diags.Count = 0, What & " is configured: " & S'Image);
         for K in 0 .. Total / Units - 1 loop
            From := Offset_Of (Item, 9, K * Units + 1);
            Next := Offset_Of (Item, 9, (K + 1) * Units + 1);
            Dec.Decode (Data (From .. Next - 1) & Tail, B, S);
            Check (S = Ok and then B.Frames = Units * Item.Blocks * 32 and then Dec.Diagnostics.Count = 0,
                   What & " packet: " & S'Image);
            Append (B, Got);
         end loop;
         Check (Same (Got, Want, Channels), What & " packets decode as the stream");
         --  After a reset, a packet of history is enough for the filters.
         Dec.Reset;
         if Units = 1 then
            Dec.Decode (Data (Offset_Of (Item, 9, 5) .. Offset_Of (Item, 9, 6) - 1), B, S);
            Dec.Decode (Data (Offset_Of (Item, 9, 6) .. Offset_Of (Item, 9, 7) - 1), B, S);
            Check (S = Ok and then (for all N in 0 .. B.Frames - 1 =>
                                      B.Float_Sample (1, N) = Want (1) (5 * B.Frames + N)),
                   What & " resumes after a reset");
         end if;
      end One;
   begin
      One (Wide, "A_DTS", Stream_Of (Wide, 1, 1), 6, 1, "A_DTS with a frame as setup");
      One (Wide, "A_DTS", No_Bytes, 6, 1, "A_DTS without a setup");
      One (Stereo, "dtsc", No_Bytes, 2, 3, "dtsc with three frames per packet");
      One (Wide, "dtsh", No_Bytes, 6, 1, "dtsh with an extension", F.Extension (4_000));
      One (Wide, "dtsl", No_Bytes, 6, 1, "dtsl with two extensions", F.Extension (4_000) & F.Extension (77));
      One ((Stored_As => F.Short_High, others => <>), "A_DTS", No_Bytes, 2, 1, "words of 14 bits");
      One (Stereo, "A_DTS", No_Bytes, 2, 1, "a packet with padding", [1 .. 30 => 0]);
      One (Stereo, "A_DTS", No_Bytes, 2, 1, "a packet with a cut extension", F.Extension (400) (1 .. 100));
      --  Channels that are not the usual ones of their number.
      Setup (Dec, No_Bytes, S, Diags, "A_DTS", 48_000, 3);
      Dec.Decode (Stream_Of ((Mode => 6, others => <>), 1, 1), B, S);
      Check_Status (S, Ok, "2/1 instead of 3/0");
      Check_Diagnostic (Dec.Diagnostics, DG.Config_Mismatch, "2/1 instead of 3/0");
      --  A frame with fewer channels keeps the layout; one with others, or of another rate, is refused.
      Setup (Dec, Stream_Of (Wide, 1, 1), S, Diags);
      Dec.Decode (Stream_Of (Stereo, 1, 1), B, S);
      Check (S = Ok and then B.Channels = 6 and then (for all N in 0 .. 511 => B.Float_Sample (3, N) = 0.0)
             and then (for some N in 0 .. 511 => B.Float_Sample (1, N) /= 0.0), "stereo inside 5.1");
      Dec.Decode (Stream_Of ((Mode => 6, others => <>), 1, 1), B, S);
      Check_Status (S, Unsupported_Feature, "a back centre inside 5.1");
      Check_Diagnostic (Dec.Diagnostics, DG.Dts_Unsupported, "a back centre inside 5.1");
      Dec.Decode (Stream_Of ((Wide with delta Rate_Code => 3), 1, 1), B, S);
      Check_Status (S, Unsupported_Feature, "another rate");
      Dec.Decode (F.Extension (100), B, S);
      Check_Status (S, Unsupported_Feature, "a packet without a core");
      Dec.Decode (Stream_Of (Wide, 1, 1), B, S);
      Check_Status (S, Ok, "the decoder goes on");
   end Packets;

   ---------------------------------------------------------------------------------------------------------------
   --  M13-06

   procedure Damage (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Stream    : Byte_Array := Stream_Of (Wide, 10, 30);
      From      : constant Byte_Offset := Offset_Of (Wide, 10, 6);
      Next      : constant Byte_Offset := Offset_Of (Wide, 10, 7);
      Want, Got : Channel_Floats;
      S         : Status_Code;
      Diags     : DG.Diagnostic_List;
      Dec       : Audiolib.Decoders.Decoder;
      B         : Audiolib.Buffers.Buffer;

      procedure Refuse (Packet : Byte_Array; Want_Status : Status_Code; What : String) is
      begin
         Dec.Decode (Packet, B, S);
         Check_Status (S, Want_Status, What);
         Check_Diagnostic (Dec.Diagnostics, DG.Dts_Bad_Frame, What);
         Check (B.Frames = 0, What & " gives no samples");
      end Refuse;
   begin
      Decode (Stream, Want, S, Diags);
      Stream (From + 13) := Stream (From + 13) or 16#E0#;    --  the wrong number of channels
      Stream (From + 12) := Stream (From + 12) or 16#01#;
      Decode (Stream, Got, S, Diags);
      Check_Status (S, End_Of_Stream, "a damaged frame does not stop the stream");
      Check (Count (Got (1)) = Count (Want (1)), "the length stays");
      Check ((for all N in 0 .. 5 * 512 - 1 => Got (1) (N) = Want (1) (N)), "the samples before it");
      Check ((for all N in 5 * 512 .. 6 * 512 - 1 => Got (1) (N) = 0.0), "silence for it");
      Check ((for all N in 7 * 512 .. Count (Want (1)) - 1 => Got (6) (N) = Want (6) (N)),
             "the samples from the second frame after it");
      Setup (Dec, No_Bytes, S, Diags, "A_DTS", 48_000, 6);
      Dec.Decode (Stream (From .. Next - 1), B, S);
      Check (S in Malformed | Unsupported_Feature and then B.Frames = 0, "the damaged frame as a packet: " & S'Image);
      Refuse (Stream (1 .. 200), Truncated, "a cut frame");
      Refuse ([1 .. 40 => 16#55#], Malformed, "no synchronisation word");
      Refuse (No_Bytes, Truncated, "an empty packet");
      Got := [others => Float_Vectors.Empty_Vector];
      declare
         R : Audiolib.Readers.Reader;
      begin
         R.Open_Memory (Stream_Of (Stereo, 1, 1) & Stream_Of ((Mode => 6, others => <>), 1, 1), S);
         Drain (R, Got, S, Diags);
         Check (S = Unsupported_Feature and then Count (Got (1)) = 512, "another layout stops the reader");
         R.Read (B, 10, S);
         Check_Status (S, Unsupported_Feature, "it stays stopped");
         R.Seek (0, S);
         Check_Status (S, Unsupported_Feature, "a seek does not restart it");
      end;
   end Damage;

   procedure Bounds_And_Sources (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Stream  : constant Byte_Array := Stream_Of (Stereo, 11, 40);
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
         Setup (Dec, Stream, S, Diags, Bounds => Bounds);
         Check_Status (S, Over_Limit, What & ": the decoder");
      end Expect;

      Dec    : Audiolib.Decoders.Decoder;
      B      : Audiolib.Buffers.Buffer;
      S      : Status_Code;
      Diags  : DG.Diagnostic_List;
      Failed : Natural := 0;
   begin
      Expect ((Default with delta Max_Channels => 1), "Max_Channels");
      Expect ((Default with delta Max_Sample_Rate => 47_999), "Max_Sample_Rate");
      Expect ((Default with delta Max_Decoder_Memory => 200_000), "Max_Decoder_Memory");
      Setup (Dec, Stream, S, Diags, Bounds => (Default with delta Max_Packet_Bytes => 600));
      Dec.Decode (Stream (1 .. 1_200), B, S);
      Check_Status (S, Over_Limit, "Max_Packet_Bytes");
      Setup (Dec, Stream, S, Diags, Bounds => (Default with delta Max_Block_Frames => 1_000));
      Dec.Decode (Stream (1 .. Offset_Of (Stereo, 11, 3) - 1), B, S);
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
               R.Seek (30 * 512, S);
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
      Seed : Unsigned_64 := 16#D75#;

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
            Stream : constant Byte_Array := Stream_Of (Item.Shape, Item.Seed, Item.Frames);
            Dec    : Audiolib.Decoders.Decoder;
            B      : Audiolib.Buffers.Buffer;
            S      : Status_Code;
            Diags  : DG.Diagnostic_List;
         begin
            for Run in 1 .. 25 loop
               declare
                  Data : Byte_Array := (if Run mod 3 = 0 then DTS_HD (Stream) else Stream);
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
            Setup (Dec, Stream, S, Diags);
            Check_Status (S, Ok, Item.Name.all & " is configured");
            for Run in 1 .. 250 loop
               declare
                  Packet : Byte_Array := Stream_Of (Item.Shape, Run, 1);
               begin
                  Damage_Bytes (Packet, 1 + Next (4), (if Run mod 2 = 0 then 120 else Packet'Length));
                  Dec.Decode (Packet, B, S);
                  Check (S in Ok | Malformed | Truncated | Unsupported_Feature, "a mutated packet: " & S'Image);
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
      Check (Decoded > 100 and then Refused > 100, "both outcomes occur:" & Decoded'Image & Refused'Image);
   end Mutations;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Configurations'Access, "M13-01 DTS configurations: rates, layouts, first frames");
      Register_Routine (T, Published_Streams'Access, "M13-02 DTS-ES and DTS-HD streams decode as their references");
      Register_Routine (T, Oracle_Cases'Access, "M13-03 random DTS frames equal the oracle");
      Register_Routine (T, Every_Tool'Access, "M13-03 every DTS arrangement, frame length, tool and storage decodes");
      Register_Routine (T, Framing'Access, "M13-04 DTS framing: tags, cut frames, lost and false synchronisation");
      Register_Routine (T, Seeks'Access, "M13-04 DTS seeks give the samples of the linear decode");
      Register_Routine (T, Packets'Access, "M13-05 A_DTS, dtsc, dtsh and dtsl packets decode as the stream");
      Register_Routine (T, Damage'Access, "M13-06 a damaged DTS frame becomes silence of its length");
      Register_Routine (T, Bounds_And_Sources'Access, "M13-06 DTS limits and failing sources");
      Register_Routine (T, Mutations'Access, "M13-06 mutated DTS streams and packets never raise");
   end Register_Tests;

end Audiolib.Testing.Test_DTS;
