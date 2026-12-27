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
with Audiolib.Formats;
with Audiolib.Limits;
with Audiolib.Readers;
with Audiolib.Testing.Support;
with Audiolib_Fixtures.AAC;
with Audiolib_Fixtures.AC3;
with Audiolib_Fixtures.AC3_Oracle;
with Audiolib_Fixtures.External;

package body Audiolib.Testing.Test_AC3 is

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
   package F renames Audiolib_Fixtures.AC3;
   package Oracle renames Audiolib_Fixtures.AC3_Oracle;
   package X renames Audiolib_Fixtures.External;

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M7 AC-3"));

   Frame : constant := 1_536;

   --  FFmpeg's decoder works in single precision, and the random frames reach amplitudes above 10.
   Oracle_Tolerance : constant Long_Float := 2.0 ** (-10);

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
                    Diags : out DG.Diagnostic_List; Id : String := "ac-3"; Rate, Channels : Natural := 0;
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

   --  Bytes from bits.
   function Bits (Value : Natural; Width : Positive) return String renames Audiolib_Fixtures.AAC.Bits;
   function From_Bits (Text : String) return Byte_Array renames Audiolib_Fixtures.AAC.From_Bits;

   --  Count random frames, from index 1 on.
   function Stream_Of (Item : F.Shape; Seed, Count : Positive) return Byte_Array is
      Data : constant Byte_Array := F.Random_Stream (Item, Seed, Count);
   begin
      return Result : constant Byte_Array (1 .. Data'Length) := Data;
   end Stream_Of;

   --  A dac3 payload.
   function DAC3 (Rate_Code, Mode : Natural; Low : Boolean := False; Version : Natural := 8) return Byte_Array is
     (From_Bits (Bits (Rate_Code, 2) & Bits (Version, 5) & "000" & Bits (Mode, 3) & (if Low then "1" else "0")
                 & Bits (10, 5) & "00000"));

   --  A dec3 payload; Map is chan_loc, for one dependent substream, or empty.
   function DEC3 (Rate_Code, Mode : Natural; Low : Boolean := False; Map : String := ""; Version : Natural := 16)
                  return Byte_Array is
     (From_Bits (Bits (640, 13) & "000" & Bits (Rate_Code, 2) & Bits (Version, 5) & "0" & "0" & "000" & Bits (Mode, 3)
                 & (if Low then "1" else "0") & "000" & (if Map = "" then "0000" & "0" else "0001" & Map)));

   Stereo_48 : constant F.Shape := (others => <>);
   Wide_48   : constant F.Shape := (Mode => 7, Low_Frequency => True, Switched => True, others => <>);
   Enhanced  : constant F.Shape := (Enhanced => True, Mode => 7, Low_Frequency => True, others => <>);
   Short     : constant F.Shape := (Enhanced => True, Mode => 2, Blocks => 1, Extended => True, others => <>);

   ---------------------------------------------------------------------------------------------------------------
   --  M7-01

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

      procedure Layout (Id : String; Data : Byte_Array; Want : Position_Array; Channels : Positive; What : String;
                        Rate : Positive := 48_000; Given : Natural := 0) is
         Dec : Audiolib.Decoders.Decoder;
      begin
         Setup (Dec, Data, S, Diags, Id, (if Given = 0 then 0 else Rate), Given);
         Check_Status (S, Ok, What);
         Check (Diags.Count = 0, What & ": no diagnostics");
         Check (Dec.Description.Channels = Channels and then Dec.Description.Sample_Rate = Rate
                and then Dec.Description.Kind = Float_Samples, What & ": the description");
         Check (Dec.Description.Codec = (if Id in "ac-3" | "A_AC3" then AC3 else EAC3), What & ": the codec");
         Check (Dec.Description.Positions = Want, What & ": positions");
      end Layout;

      type Positions_Of is array (0 .. 7) of Position_Array;
      Plain : constant Positions_Of :=
        [[others => Unassigned],
         [Mono, others => Unassigned],
         [Front_Left, Front_Right, others => Unassigned],
         [Front_Left, Front_Right, Front_Center, others => Unassigned],
         [Front_Left, Front_Right, Back_Center, others => Unassigned],
         [Front_Left, Front_Right, Front_Center, Back_Center, others => Unassigned],
         [Front_Left, Front_Right, Side_Left, Side_Right, others => Unassigned],
         [Front_Left, Front_Right, Front_Center, Side_Left, Side_Right, others => Unassigned]];
      Count : constant array (0 .. 7) of Positive := [2, 1, 2, 3, 3, 4, 4, 5];
      Five_One : constant Position_Array :=
        [Front_Left, Front_Right, Front_Center, Low_Frequency, Side_Left, Side_Right, others => Unassigned];
      Seven_One : constant Position_Array :=
        [Front_Left, Front_Right, Front_Center, Low_Frequency, Back_Left, Back_Right, Side_Left, Side_Right,
         others => Unassigned];
   begin
      for Mode in 0 .. 7 loop
         Layout ("ac-3", DAC3 (Mode mod 3, Mode), Plain (Mode), Count (Mode), "dac3 mode" & Mode'Image,
                 (case Mode mod 3 is when 0 => 48_000, when 1 => 44_100, when others => 32_000));
         Layout ("ec-3", DEC3 (0, Mode), Plain (Mode), Count (Mode), "dec3 mode" & Mode'Image);
         Layout ("A_AC3", F.Random_Frame ((Mode => Mode, others => <>), 1), Plain (Mode), Count (Mode),
                 "a first frame of mode" & Mode'Image);
      end loop;
      Layout ("ac-3", DAC3 (0, 7, True), Five_One, 6, "5.1 in dac3");
      Layout ("ac-3", DAC3 (0, 1, True), [Front_Center, Low_Frequency, others => Unassigned], 2, "1.1 in dac3");
      Layout ("A_EAC3", F.Random_Frame (Enhanced, 1), Five_One, 6, "a first Enhanced AC-3 frame of 5.1");
      Layout ("ec-3", DEC3 (0, 7, True, "000000010"), Seven_One, 8, "7.1 in dec3");
      Layout ("ec-3", DEC3 (0, 7, True, "000000100"),
              [Front_Left, Front_Right, Front_Center, Low_Frequency, Back_Center, Side_Left, Side_Right,
               others => Unassigned], 7, "a back centre in dec3");
      Expect ("ec-3", DEC3 (0, 7, True, "111111111"), Malformed, DG.Ac3_Bad_Configuration, "20 channels in dec3");
      --  Without a setup, from the channel count.
      Layout ("A_AC3", No_Bytes, Five_One, 6, "six channels", Given => 6);
      Layout ("A_EAC3", No_Bytes, Seven_One, 8, "eight channels", Given => 8);
      for Channels in 1 .. 5 loop
         Layout ("A_AC3", No_Bytes,
                 Plain ((case Channels is when 1 => 1, when 2 => 2, when 3 => 3, when 4 => 6, when others => 7)),
                 Channels, "no setup," & Channels'Image & " channels", 44_100, Channels);
      end loop;
      Expect ("A_AC3", No_Bytes, Invalid_Argument, DG.Config_Bad_Private, "seven channels", 48_000, 7);
      Expect ("A_AC3", No_Bytes, Invalid_Argument, DG.Config_Bad_Private, "no channel count", 48_000, 0);
      Expect ("A_AC3", No_Bytes, Invalid_Argument, DG.Config_Bad_Private, "a rate of 22050 Hz", 22_050, 2);
      --  The setup decides.
      Expect ("ac-3", DAC3 (0, 7, True), Ok, DG.Config_Mismatch, "a different channel count", 48_000, 2);
      Expect ("ac-3", DAC3 (0, 7, True), Ok, DG.Config_Mismatch, "a different rate", 44_100, 6);
      --  Invalid and unsupported ones.
      Expect ("ac-3", DAC3 (3, 2), Malformed, DG.Ac3_Bad_Configuration, "the reserved rate");
      Expect ("ac-3", DAC3 (0, 2, Version => 9), Unsupported_Feature, DG.Ac3_Unsupported, "version 9 in dac3");
      Expect ("ec-3", DEC3 (0, 2, Version => 9), Unsupported_Feature, DG.Ac3_Unsupported, "version 9 in dec3");
      Expect ("ec-3", DEC3 (0, 2, Version => 17), Unsupported_Feature, DG.Ac3_Unsupported, "version 17 in dec3");
      Expect ("ec-3", DEC3 (3, 2), Unsupported_Feature, DG.Ac3_Unsupported, "a halved rate in dec3");
      Expect ("ac-3", [16#10#, 0], Truncated, DG.Ac3_Bad_Configuration, "two bytes of dac3");
      Expect ("ec-3", [0, 0, 0, 0], Truncated, DG.Ac3_Bad_Configuration, "four bytes of dec3");
      Expect ("ec-3", DEC3 (0, 7, True, "000000010") (1 .. 5), Truncated, DG.Ac3_Bad_Configuration,
              "dec3 without its channel locations");
      declare
         Frame_Data : Byte_Array := F.Random_Frame (Stereo_48, 1);
      begin
         Frame_Data (5) := Frame_Data (5) or 16#C0#;
         Expect ("A_AC3", Frame_Data, Malformed, DG.Ac3_Bad_Configuration, "a first frame of the reserved rate");
      end;
   end Configurations;

   ---------------------------------------------------------------------------------------------------------------
   --  M7-02

   procedure Samples_Of_FFmpeg (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Ada.Numerics.Long_Elementary_Functions;
      Directory : constant String := In_Tests ("tests/fixtures/external/" & X.AC3_Directory);
      Bad       : constant String := X.Mismatches (Directory, X.AC3_Files);
      type Decibels is array (1 .. 8) of Integer;
      --  The least signal-to-noise ratio of every channel, 1 dB below the measured
      --  one. Low ones are channels that consist mostly of the noise that every decoder draws itself.
      Least : constant array (1 .. 9) of Decibels :=
        [[48, 45, 27, -4, others => 0],
         [27, 35, others => 0],
         [11, 6, 10, -1, 3, 3, others => 0],
         [62, 62, -2, -2, 38, 38, others => 0],
         [30, 27, 30, 18, 25, 25, others => 0],
         [33, 33, others => 0],
         [40, 41, others => 0],
         [3, 3, 5, 4, -5, -4, others => 0],
         [45, 43, 46, 57, 41, 41, 41, 40]];
   begin
      Check (Bad = "", "the AC-3 samples are present (run fetch_vectors): " & Bad);
      if Bad /= "" then
         return;
      end if;
      for K in Least'Range loop
         declare
            Name  : String renames X.AC3_Files (2 * K - 1).Name.all;
            PCM   : constant Byte_Array := Load (Directory & "/" & X.AC3_Files (2 * K).Name.all);
            R     : Audiolib.Readers.Reader;
            Got   : Channel_Floats;
            S     : Status_Code;
            Diags : DG.Diagnostic_List;
            Channels : Positive;
            Frames   : Natural;
         begin
            R.Open_File (Directory & "/" & Name, S);
            Check_Status (S, Ok, Name & " opens");
            Channels := R.Description.Channels;
            Diags := R.Diagnostics;
            Drain (R, Got, S, Diags);
            Check_Status (S, End_Of_Stream, Name & " decodes to its end");
            Check ((for all D in 1 .. Diags.Count => Diags.Items (D).Code = DG.Ac3_Truncated_Frame),
                   Name & " has no damaged frame");
            Frames := PCM'Length / 2 / Channels;
            --  FFmpeg decodes what there is of a cut last frame; this decoder leaves that frame out.
            for D in 1 .. Diags.Count loop
               if Diags.Items (D).Code = DG.Ac3_Truncated_Frame then
                  Frames := Frames - Frame;
               end if;
            end loop;
            Check (Count (Got (1)) = Frames, Name & " has" & Count (Got (1))'Image & " frames of" & Frames'Image);
            if Count (Got (1)) = Frames then
               for C in 1 .. Channels loop
                  declare
                     Ours          : constant Positive := Mask_Order (R.Description, C);
                     Signal, Error : Long_Float := 1.0E-30;
                     Value         : Long_Float;
                     Place         : Byte_Offset;
                     Ratio         : Long_Float;
                  begin
                     for N in 0 .. Frames - 1 loop
                        Place := PCM'First + 2 * Byte_Offset (N * Channels + C - 1);
                        Value := Long_Float (Unsigned_16 (PCM (Place)) + 256 * Unsigned_16 (PCM (Place + 1)));
                        Value := (if Value >= 32_768.0 then Value - 65_536.0 else Value) / 32_768.0;
                        Signal := Signal + Value ** 2;
                        Error := Error + (Value - Got (Ours) (N)) ** 2;
                     end loop;
                     Ratio := 10.0 * Log (Signal / Error, 10.0);
                     Check (Ratio >= Long_Float (Least (K) (C)),
                            Name & " channel" & C'Image & " has" & Integer (Ratio * 10.0)'Image & " / 10 dB");
                  end;
               end loop;
            end if;
         end;
      end loop;
   end Samples_Of_FFmpeg;

   ---------------------------------------------------------------------------------------------------------------
   --  M7-03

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
            Check (Stream = Oracle.Stream (Item), Item.Name.all & " is what the generator writes");
            Check (Audiolib.Formats.Detect (Stream (1 .. 16)) = AC3_Stream, Item.Name.all & " is detected");
            R.Open_File (Base & Oracle.Stream_Name (Item), S);
            Check_Status (S, Ok, Item.Name.all & " opens");
            Check (R.Description.Container = AC3_Stream
                   and then R.Description.Codec = (if Item.Shape.Enhanced then EAC3 else AC3)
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
               Check (Worst <= Oracle_Tolerance and then Peak > 0.1,
                      Item.Name.all & " differs from the oracle by" & Image (Worst) & " of" & Image (Peak));
            end if;
         end;
      end loop;
   end Oracle_Cases;

   --  Every coding mode, block count, rate and tool, also those that the oracle leaves out.
   procedure Every_Tool (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Block_Counts : constant array (0 .. 3) of Positive := [1, 2, 3, 6];
   begin
      for Mode in 0 .. 7 loop
         for Variant in 0 .. 7 loop
            declare
               Item  : constant F.Shape :=
                 (Enhanced => Variant < 6, Mode => Mode, Low_Frequency => Variant mod 2 = 1, Rate_Code => Variant mod 3,
                  Blocks => (if Variant < 6 then Block_Counts (Variant mod 4) else 6), Switched => Variant >= 4,
                  Extended => Variant in 3 .. 5, others => <>);
               Data  : constant Byte_Array := Stream_Of (Item, 100 + Variant, 6);
               Got   : Channel_Floats;
               S     : Status_Code;
               Diags : DG.Diagnostic_List;
               What  : constant String := "mode" & Mode'Image & " variant" & Variant'Image;
            begin
               Decode (Data, Got, S, Diags);
               Check (S = End_Of_Stream and then Diags.Count = 0, What & " decodes: " & S'Image);
               Check (Count (Got (1)) = 6 * 256 * Item.Blocks, What & " length" & Count (Got (1))'Image);
               Check ((for some V of Got (1) => abs V > 1.0E-3), What & " is not silent");
            end;
         end loop;
      end loop;
   end Every_Tool;

   --  Enhanced coupling. No encoder or file that uses it is known, so that it is compared with standard coupling,
   --  which the oracle covers: where both can say the same thing, they give the same samples.
   procedure Finer_Coupling (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      function Samples (Item : F.Shape; Seed : Positive; What : String) return Channel_Floats is
         Got   : Channel_Floats;
         S     : Status_Code;
         Diags : DG.Diagnostic_List;
      begin
         Decode (Stream_Of (Item, Seed, 8), Got, S, Diags);
         Check (S = End_Of_Stream and then Diags.Count = 0, What & " decodes: " & S'Image);
         Check (Count (Got (1)) = 8 * 256 * Item.Blocks, What & " length" & Count (Got (1))'Image);
         Check ((for some V of Got (1) => abs V > 1.0E-3), What & " is not silent");
         return Got;
      end Samples;

      Block_Counts : constant array (0 .. 3) of Positive := [6, 1, 2, 3];
      Channels     : constant array (2 .. 7) of Positive := [2, 3, 3, 4, 4, 5];
   begin
      for Mode in 2 .. 7 loop
         for Variant in 0 .. 11 loop
            declare
               What : constant String := "mode" & Mode'Image & " variant" & Variant'Image;
               Item : constant F.Shape :=
                 (Enhanced => True, Mode => Mode, Low_Frequency => Variant mod 2 = 1, Rate_Code => Variant mod 3,
                  Blocks => Block_Counts (Variant mod 4), Switched => Variant >= 6, Extended => Variant / 2 mod 2 = 1,
                  Coupling => F.Standard_Twin, others => <>);
               A    : constant Channel_Floats := Samples (Item, 200 + Variant, What & " with standard coupling");
               B    : constant Channel_Floats :=
                 Samples ((Item with delta Coupling => F.Enhanced_Twin), 200 + Variant,
                          What & " with enhanced coupling");
            begin
               Check (Same (A, B, Channels (Mode) + Boolean'Pos (Item.Low_Frequency)),
                      What & ": both kinds of coupling give the same samples");
               A_Range : declare
                  Unused : constant Channel_Floats :=
                    Samples ((Item with delta Coupling => F.Any), 300 + Variant, What & " with any range");
               begin
                  null;
               end A_Range;
            end;
         end loop;
      end loop;

      --  From the lowest sub-band on, the coupled part of the samples follows the amplitude: 1/2, 1/4 and nothing.
      for Seed in 1 .. 6 loop
         declare
            Item    : constant F.Shape := (Enhanced => True, Coupling => F.Any, Steady => True, others => <>);
            Half    : constant Channel_Floats := Samples ((Item with delta Amplitude => 4), Seed, "amplitude 1/2");
            Quarter : constant Channel_Floats := Samples ((Item with delta Amplitude => 8), Seed, "amplitude 1/4");
            Without : constant Channel_Floats := Samples ((Item with delta Amplitude => 31), Seed, "amplitude 0");
            Worst, Peak : Long_Float := 0.0;
         begin
            for C in 1 .. 2 loop
               for N in 0 .. Count (Half (C)) - 1 loop
                  Peak := Long_Float'Max (Peak, abs (Half (C) (N) - Without (C) (N)));
                  Worst := Long_Float'Max
                    (Worst, abs (Half (C) (N) - Without (C) (N) - 2.0 * (Quarter (C) (N) - Without (C) (N))));
               end loop;
            end loop;
            Check (Peak > 1.0E-2 and then Worst < 1.0E-12 * Long_Float'Max (1.0, Peak),
                   "amplitudes scale the coupling channel:" & Image (Worst) & " of" & Image (Peak));
         end;
      end loop;
   end Finer_Coupling;

   ---------------------------------------------------------------------------------------------------------------
   --  M7-04

   procedure Framing (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Stream : constant Byte_Array := Stream_Of (Stereo_48, 5, 8);
      Size   : constant Byte_Offset := Stream'Length / 8;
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
      Check (S = End_Of_Stream and then Count (Want (1)) = 8 * Frame, "the stream decodes");
      Expect (ID3 & Stream, "a stream after an ID3 tag");
      Expect (Stream & Noise (300), "a stream before other bytes", DG.Ac3_Lost_Sync);
      Expect (Stream & Stream (1 .. 1_000), "a stream with a cut last frame", DG.Ac3_Truncated_Frame);
      Expect (Stream (1 .. 4 * Size) & Noise (5_000) & Stream (4 * Size + 1 .. 8 * Size), "bytes between the frames",
              DG.Ac3_Lost_Sync);
      Expect (Stream (1 .. 4 * Size) & Byte_Array'([16#0B#, 16#77#]) & Noise (90)
              & Stream (4 * Size + 1 .. 8 * Size), "a false synchronisation word", DG.Ac3_Lost_Sync);
      Refuse (Stream (1 .. Size - 1), Truncated, DG.Ac3_Bad_Configuration, "less than one frame");
      declare
         Data : Byte_Array := F.Random_Frame (Enhanced, 3);
         R    : Audiolib.Readers.Reader;
      begin
         Data (3) := Data (3) or 2#0100_0000#;
         R.Open_Memory (Data, S);
         Check_Status (S, Unknown_Format, "a dependent substream without an independent one");
      end;
      declare
         Data : Byte_Array := F.Random_Frame (Enhanced, 3);
      begin
         Data (5) := Data (5) or 2#1100_0000#;
         Refuse (Data, Unsupported_Feature, DG.Ac3_Unsupported, "a halved sampling rate");
      end;
   end Framing;

   procedure Substreams (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      --  Dynamic range words of the last substream would change the samples of all.
      Plain : constant F.Shape := (Enhanced with delta Steady => True);
      Main, Other, Mixed : Channel_Floats;
      Got   : Channel_Floats;
      S     : Status_Code;
      Diags : DG.Diagnostic_List;
      Data  : Audiolib_Fixtures.Builder;
      Twice : Audiolib_Fixtures.Builder;
      Wide  : Audiolib_Fixtures.Builder;
   begin
      --  Another programme (independent substream 1) between the frames of the first is passed over.
      for K in 1 .. 4 loop
         declare
            Second : Byte_Array := F.Random_Frame (Plain, 50 + K);
         begin
            Second (3) := Second (3) or 2#0000_1000#;
            F.Seal (Second);
            Data.Bytes (F.Random_Frame (Plain, K));
            Data.Bytes (Second);
            Twice.Bytes (F.Random_Frame (Plain, K));
         end;
      end loop;
      Decode (Twice.To_Array, Main, S, Diags);
      Check_Status (S, End_Of_Stream, "one programme");
      Decode (Data.To_Array, Got, S, Diags);
      Check (S = End_Of_Stream and then Diags.Count = 0 and then Same (Got, Main, 6), "a second programme is ignored");
      --  A dependent substream without a channel map replaces channels of the independent one.
      Data := (others => <>);
      for K in 1 .. 4 loop
         declare
            Second : constant Byte_Array := F.Random_Frame
              ((Plain with delta Mode => 2, Low_Frequency => False, Dependent => True), 70 + K);
         begin
            Data.Bytes (F.Random_Frame (Plain, K));
            Data.Bytes (Second);
            Wide.Bytes (F.Random_Frame (Plain, K));
            Wide.Bytes (F.Random_Frame
              ((Plain with delta Mode => 2, Low_Frequency => False, Dependent => True, Map => 2 ** 9), 70 + K));
         end;
      end loop;
      Decode (Wide.To_Array, Other, S, Diags);
      Check (S = End_Of_Stream and then Diags.Count = 0 and then Count (Other (8)) = 4 * Frame,
             "a map adds two channels");
      Check ((for all N in 0 .. 4 * Frame - 1 =>
                (for all C in 1 .. 4 => Other (C) (N) = Main (C) (N))
                and then Other (7) (N) = Main (5) (N) and then Other (8) (N) = Main (6) (N)),
             "the independent substream's channels keep their samples");
      Decode (Data.To_Array, Mixed, S, Diags);
      Check (S = End_Of_Stream and then Diags.Count = 0 and then Count (Mixed (1)) = 4 * Frame,
             "a dependent substream decodes");
      Check ((for all C in 1 .. 2 => (for all N in 0 .. 4 * Frame - 1 => Mixed (C) (N) /= Main (C) (N)
                                          or else Main (C) (N) = 0.0)) or else Mixed (1) (700) /= Main (1) (700),
             "it replaces the front channels");
      Check ((for all C in 3 .. 6 => (for all N in 0 .. 4 * Frame - 1 => Mixed (C) (N) = Main (C) (N))),
             "the others stay");
   end Substreams;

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

      Samples : constant String := In_Tests ("tests/fixtures/external/" & X.AC3_Directory);
   begin
      One (Stream_Of (Wide_48, 6, 20), 6, Frame, "AC-3");
      One (Stream_Of (Short, 7, 90), 2, 256, "Enhanced AC-3 of one block");
      --  Noise, spectral extension and dependent substreams of real streams.
      One (Load (Samples & "/eac3/csi_miami_5.1_256_spx_small.eac3"), 6, Frame, "a stream with noise");
      One (Load (Samples & "/eac3/the_great_wall_7.1.eac3") (1 .. 200_000), 8, Frame, "a 7.1 stream");
      --  More units than the index holds.
      declare
         Long  : Audiolib_Fixtures.Builder;
         Piece : constant Byte_Array := Stream_Of ((Short with delta Extended => False), 8, 3);
      begin
         for K in 1 .. 1_400 loop
            Long.Bytes (Piece);
         end loop;
         One (Long.To_Array, 2, 256, "4200 units");
      end;
   end Seeks;

   ---------------------------------------------------------------------------------------------------------------
   --  M7-05

   procedure Packets (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure One (Item : F.Shape; Id : String; Config : Byte_Array; Channels : Positive; Units : Positive;
                     What : String) is
         Total : constant := 18;
         Want  : Channel_Floats;
         Got   : Channel_Floats;
         Dec   : Audiolib.Decoders.Decoder;
         B     : Audiolib.Buffers.Buffer;
         S     : Status_Code;
         Diags : DG.Diagnostic_List;
         Data  : constant Byte_Array := Stream_Of (Item, 9, Total);
         Size  : constant Byte_Offset := Data'Length / Total * Byte_Offset (Units);
         Place : Byte_Offset := Data'First;
         Block : constant Positive := Units * Item.Blocks * 256;
      begin
         Decode (Data, Want, S, Diags);
         Setup (Dec, Config, S, Diags, Id, 48_000, Channels);
         Check (S = Ok and then Diags.Count = 0, What & " is configured: " & S'Image);
         while Place < Data'Last loop
            Dec.Decode (Data (Place .. Place + Size - 1), B, S);
            Check (S = Ok and then B.Frames = Block and then Dec.Diagnostics.Count = 0, What & " packet: " & S'Image);
            Append (B, Got);
            Place := Place + Size;
         end loop;
         Check (Same (Got, Want, Channels), What & " packets decode as the stream");
         --  After a reset, one packet of history is enough.
         Dec.Reset;
         Dec.Decode (Data (Data'First + Size .. Data'First + 2 * Size - 1), B, S);
         Dec.Decode (Data (Data'First + 2 * Size .. Data'First + 3 * Size - 1), B, S);
         Check (S = Ok and then (for all N in 0 .. Block - 1 => B.Float_Sample (1, N) = Want (1) (2 * Block + N)),
                What & " resumes after a reset");
      end One;

      Dec   : Audiolib.Decoders.Decoder;
      B     : Audiolib.Buffers.Buffer;
      S     : Status_Code;
      Diags : DG.Diagnostic_List;
   begin
      One (Wide_48, "ac-3", DAC3 (0, 7, True), 6, 1, "ac-3");
      One (Wide_48, "A_AC3", No_Bytes, 6, 1, "A_AC3 without a setup");
      One (Wide_48, "A_AC3", F.Random_Frame (Wide_48, 1), 6, 2, "A_AC3 with a frame as setup, two units per packet");
      One (Enhanced, "ec-3", DEC3 (0, 7, True), 6, 1, "ec-3");
      One (Short, "ec-3", DEC3 (0, 2), 2, 6, "ec-3 with six units per packet");
      One (Short, "A_EAC3", No_Bytes, 2, 1, "A_EAC3 without a setup");
      --  An AC-3 stream under the Enhanced AC-3 identifier.
      One (Wide_48, "A_EAC3", No_Bytes, 6, 1, "AC-3 under A_EAC3");
      --  Bytes behind the unit are ignored.
      Setup (Dec, DAC3 (0, 2), S, Diags);
      Dec.Decode (F.Random_Frame (Stereo_48, 1) & Byte_Array'([1 .. 20 => 0]), B, S);
      Check (S = Ok and then B.Frames = Frame, "a packet with padding");
      --  Channels that are not the usual ones of their number.
      Setup (Dec, No_Bytes, S, Diags, "A_AC3", 48_000, 3);
      Dec.Decode (F.Random_Frame ((Stereo_48 with delta Mode => 4), 1), B, S);
      Check_Status (S, Ok, "2/1 instead of 3/0");
      Check_Diagnostic (Dec.Diagnostics, DG.Config_Mismatch, "2/1 instead of 3/0");
      --  A frame with fewer channels keeps the layout; one with others, or of another rate, is refused.
      Setup (Dec, DAC3 (0, 7, True), S, Diags);
      Dec.Decode (F.Random_Frame (Stereo_48, 1), B, S);
      Check (S = Ok and then B.Channels = 6 and then (for all N in 0 .. Frame - 1 => B.Float_Sample (3, N) = 0.0)
             and then (for some N in 0 .. Frame - 1 => B.Float_Sample (1, N) /= 0.0), "stereo inside 5.1");
      Dec.Decode (F.Random_Frame ((Stereo_48 with delta Mode => 4), 1), B, S);
      Check_Status (S, Unsupported_Feature, "a back centre inside 5.1");
      Check_Diagnostic (Dec.Diagnostics, DG.Ac3_Unsupported, "a back centre inside 5.1");
      Dec.Decode (F.Random_Frame ((Wide_48 with delta Rate_Code => 2), 1), B, S);
      Check_Status (S, Unsupported_Feature, "another rate");
      Dec.Decode (F.Random_Frame (Wide_48, 1), B, S);
      Check_Status (S, Ok, "the decoder goes on");
   end Packets;

   ---------------------------------------------------------------------------------------------------------------
   --  M7-06

   --  A frame with a reduced sampling rate, which is not supported.
   function Reduced_Frame return Byte_Array is
      Result : Byte_Array := F.Random_Frame ((Enhanced => True, others => <>), 1);
   begin
      Result (Result'First + 4) := Result (Result'First + 4) or 16#C0#;
      F.Seal (Result);
      return Result;
   end Reduced_Frame;

   procedure Damage (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Stream : Byte_Array := Stream_Of (Wide_48, 10, 12);
      Size   : constant Byte_Offset := Stream'Length / 12;
      Want, Got : Channel_Floats;
      S      : Status_Code;
      Diags  : DG.Diagnostic_List;
      Bad    : constant := 5;
      Dec    : Audiolib.Decoders.Decoder;
      B      : Audiolib.Buffers.Buffer;

      procedure Refuse (Packet : Byte_Array; Want_Status : Status_Code; What : String;
                        Code : DG.Diagnostic_Code := DG.Ac3_Bad_Frame) is
      begin
         Dec.Decode (Packet, B, S);
         Check_Status (S, Want_Status, What);
         Check_Diagnostic (Dec.Diagnostics, Code, What);
         Check (B.Frames = 0, What & " gives no samples");
      end Refuse;
   begin
      Decode (Stream, Want, S, Diags);
      Stream (Bad * Size + 700) := Stream (Bad * Size + 700) xor 16#10#;
      Decode (Stream, Got, S, Diags);
      Check_Status (S, End_Of_Stream, "a damaged frame does not stop the stream");
      Check_Diagnostic (Diags, DG.Ac3_Bad_Frame, "a damaged frame");
      Check (Count (Got (1)) = Count (Want (1)), "the length stays");
      Check ((for all N in 0 .. Bad * Frame - 1 => Got (1) (N) = Want (1) (N)), "the samples before it");
      Check ((for all N in Bad * Frame .. (Bad + 1) * Frame - 1 => Got (1) (N) = 0.0), "silence for it");
      Check ((for all N in (Bad + 1) * Frame + 256 .. Count (Want (1)) - 1 => Got (6) (N) = Want (6) (N)),
             "the samples from the second block after it");
      --  Packets.
      Setup (Dec, DAC3 (0, 7, True), S, Diags);
      Refuse (Stream (Bad * Size + 1 .. (Bad + 1) * Size), Integrity_Error, "a wrong checksum");
      Refuse (Stream (1 .. Size - 10), Truncated, "a cut frame");
      Refuse (No_Bytes, Truncated, "an empty packet");
      Refuse ([1 .. 40 => 16#55#], Malformed, "no synchronisation word");
      Setup (Dec, DEC3 (0, 2), S, Diags, "ec-3");
      Refuse (Reduced_Frame, Unsupported_Feature, "a reduced sampling rate", DG.Ac3_Unsupported);
      declare
         R : Audiolib.Readers.Reader;
      begin
         Got := [others => Float_Vectors.Empty_Vector];
         R.Open_Memory
           (F.Random_Frame ((Enhanced => True, others => <>), 1)
            & F.Random_Frame ((Enhanced => True, Mode => 3, others => <>), 1), S);
         Drain (R, Got, S, Diags);
         Check (S = Unsupported_Feature and then Count (Got (1)) = Frame, "another layout stops the reader");
         R.Read (B, 10, S);
         Check_Status (S, Unsupported_Feature, "it stays stopped");
         R.Seek (0, S);
         Check_Status (S, Unsupported_Feature, "a seek does not restart it");
      end;
   end Damage;

   procedure Bounds_And_Sources (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Stream  : constant Byte_Array := Stream_Of (Stereo_48, 11, 40);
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
         Setup (Dec, DAC3 (0, 2), S, Diags, Bounds => Bounds);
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
      Expect ((Default with delta Max_Block_Frames => 1_535), "Max_Block_Frames");
      Expect ((Default with delta Max_Decoder_Memory => 800_000), "Max_Decoder_Memory");
      Setup (Dec, DAC3 (0, 2), S, Diags, Bounds => (Default with delta Max_Packet_Bytes => 2_000));
      Dec.Decode (Stream (1 .. 2_560), B, S);
      Check_Status (S, Over_Limit, "Max_Packet_Bytes");
      Setup (Dec, DAC3 (0, 2), S, Diags, Bounds => (Default with delta Max_Block_Frames => 2_000));
      Dec.Decode (Stream (1 .. 5_120), B, S);
      Check_Status (S, Over_Limit, "two units beyond Max_Block_Frames");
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
               R.Seek (30 * Frame, S);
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
      Seed : Unsigned_64 := 16#AC3#;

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
            Stream : constant Byte_Array := Oracle.Stream (Item);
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
            --  Damage under a right checksum reaches the decoder itself. Every other frame with coupling uses the
            --  enhanced kind.
            Setup (Dec, F.Random_Frame (Item.Shape, 1), S, Diags, (if Item.Shape.Enhanced then "ec-3" else "ac-3"));
            Check_Status (S, Ok, Item.Name.all & " is configured");
            for Run in 1 .. 250 loop
               declare
                  Finer  : constant Boolean := Run mod 2 = 0 and then Item.Shape.Enhanced and then Item.Shape.Mode >= 2;
                  Packet : Byte_Array := F.Random_Frame
                    ((Item.Shape with delta Coupling => (if Finer then F.Any else F.Standard)), Run);
               begin
                  Damage_Bytes (Packet, 1 + Next (4), 400);
                  F.Seal (Packet);
                  Dec.Decode (Packet, B, S);
                  Check (S in Ok | Malformed | Truncated | Unsupported_Feature | Integrity_Error,
                         "a mutated packet: " & S'Image);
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
      Register_Routine (T, Configurations'Access, "M7-01 dac3, dec3 and first-frame configurations: rates, layouts");
      Register_Routine (T, Samples_Of_FFmpeg'Access, "M7-02 real AC-3 and Enhanced AC-3 streams match the references");
      Register_Routine (T, Oracle_Cases'Access, "M7-03 random AC-3 and Enhanced AC-3 frames equal the oracle");
      Register_Routine (T, Every_Tool'Access, "M7-03 every coding mode, block count and coding tool decodes");
      Register_Routine (T, Finer_Coupling'Access, "M7-03 enhanced coupling gives the samples of standard coupling");
      Register_Routine (T, Framing'Access, "M7-04 AC-3 framing: tags, cut frames, lost and false synchronisation");
      Register_Routine (T, Substreams'Access, "M7-04 dependent substreams extend a programme, others are ignored");
      Register_Routine (T, Seeks'Access, "M7-04 AC-3 seeks give exactly the samples of the linear decode");
      Register_Routine (T, Packets'Access, "M7-05 ac-3, ec-3, A_AC3 and A_EAC3 packets decode as the stream");
      Register_Routine (T, Damage'Access, "M7-06 a damaged AC-3 frame becomes silence of its length");
      Register_Routine (T, Bounds_And_Sources'Access, "M7-06 AC-3 limits and failing sources");
      Register_Routine (T, Mutations'Access, "M7-06 mutated AC-3 streams and packets never raise");
   end Register_Tests;

end Audiolib.Testing.Test_AC3;
