with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Numerics.Long_Elementary_Functions;
with Ada.Streams.Stream_IO;
with Ada.Strings.Fixed;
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
with Audiolib_Fixtures.AAC_Oracle;
with Audiolib_Fixtures.External;

package body Audiolib.Testing.Test_AAC is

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
   package F renames Audiolib_Fixtures.AAC;
   package AO renames Audiolib_Fixtures.AAC_Oracle;
   package X renames Audiolib_Fixtures.External;

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M6 AAC"));

   Block : constant := 1_024;

   --  The references are rounded to 24 bits: half a step of 2**-23 and the decoder's own rounding.
   Conformance_Tolerance : constant Long_Float := 2.0 ** (-22);

   --  FFmpeg's decoder works in single precision.
   Oracle_Tolerance : constant Long_Float := 2.0 ** (-15);

   package Float_Vectors is new Ada.Containers.Vectors (Natural, Long_Float);
   type Channel_Floats is array (1 .. 8) of Float_Vectors.Vector;

   function Count (Item : Float_Vectors.Vector) return Natural is (Natural (Float_Vectors.Length (Item)));

   function Image (V : Long_Float) return String is (Long_Float'Image (V));

   No_Bytes : constant Byte_Array := [1 .. 0 => 0];

   function In_Tests (Path : String) return String is
     (if Ada.Directories.Exists (Path) then Path else Path (Path'First + 6 .. Path'Last));

   function Oracle_Directory return String is (In_Tests (AO.Directory));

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

   --  An AudioSpecificConfig.
   function ASC (Rate_Index, Channels : Natural; Object_Type : Natural := 2; Tail : String := "000")
                 return Byte_Array is
     (F.From_Bits (F.Bits (Object_Type, 5) & F.Bits (Rate_Index, 4) & F.Bits (Channels, 4) & Tail));

   --  Raw data blocks from bits: an element identifier (and tag), a channel stream, the end.
   End_Bits    : constant String := "111";
   --  global_gain 100; a long sine window without bands; no pulses, shaping or gain control.
   Silent      : constant String := "01100100" & "0" & "00" & "0" & "000000" & "0" & "0" & "0" & "0";
   Long_Window : constant String := "01100100" & "0" & "00" & "0";

   function Single (Tag : Natural; Stream : String := Silent) return String is ("000" & F.Bits (Tag, 4) & Stream);
   function Pair (Tag : Natural) return String is ("001" & F.Bits (Tag, 4) & "0" & Silent & Silent);
   function Low (Tag : Natural) return String is ("011" & F.Bits (Tag, 4) & Silent);

   --  A program configuration element without its identifier, for 44.1 kHz; the lists are cpe flag and tag.
   function Program (Front, Side, Back, Low_Count : Natural; Elements : String; Coupled : Natural := 0;
                     Prefix_Bits : Natural := 0; Couplings : String := "") return String
   is
      Fixed : constant String :=
        "0000" & "01" & "0100" & F.Bits (Front, 4) & F.Bits (Side, 4) & F.Bits (Back, 4) & F.Bits (Low_Count, 2)
        & "000" & F.Bits (Coupled, 4) & "000" & Elements & Couplings;
      Pad   : constant Natural := (-(Prefix_Bits + Fixed'Length)) mod 8;
   begin
      return Fixed & [1 .. Pad => '0'] & "00000000";
   end Program;

   --  Configure Dec for packets; Status is that of the failing step.
   procedure Setup (Dec : in out Audiolib.Decoders.Decoder; Config_Data : Byte_Array; Status : out Status_Code;
                    Diags : out DG.Diagnostic_List; Id : String := "mp4a"; Rate, Channels : Natural := 0;
                    Bounds : Audiolib.Limits.Limits := Audiolib.Limits.Default)
   is
      Config : Audiolib.Decoders.Configuration;
   begin
      Audiolib.Decoders.From_Container (Id, Config_Data, Rate, Channels, 16, Config, Diags, Status);
      if Status = Ok then
         Dec.Configure (Config, Status, Bounds);
         Diags := Dec.Diagnostics;
      end if;
   end Setup;

   ---------------------------------------------------------------------------------------------------------------
   --  M6-01

   procedure Configurations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Audiolib.Descriptions;
      Rates : constant array (0 .. 12) of Positive :=
        [96_000, 88_200, 64_000, 48_000, 44_100, 32_000, 24_000, 22_050, 16_000, 12_000, 11_025, 8_000, 7_350];
      Diags : DG.Diagnostic_List;
      S     : Status_Code;

      procedure Expect (Data : Byte_Array; Want : Status_Code; Code : DG.Diagnostic_Code; What : String) is
         Dec : Audiolib.Decoders.Decoder;
      begin
         Setup (Dec, Data, S, Diags);
         Check_Status (S, Want, What);
         Check_Diagnostic (Diags, Code, What);
      end Expect;

      procedure Layout (Data : Byte_Array; Want : Position_Array; Channels : Positive; What : String) is
         Dec : Audiolib.Decoders.Decoder;
      begin
         Setup (Dec, Data, S, Diags);
         Check_Status (S, Ok, What);
         Check (Dec.Description.Channels = Channels, What & ": channels" & Dec.Description.Channels'Image);
         Check (Dec.Description.Positions = Want, What & ": positions");
      end Layout;
   begin
      for Index in Rates'Range loop
         declare
            Dec : Audiolib.Decoders.Decoder;
         begin
            Setup (Dec, ASC (Index, 2), S, Diags);
            Check (S = Ok and then Dec.Description.Sample_Rate = Rates (Index)
                   and then Dec.Description.Codec = AAC and then Dec.Description.Kind = Float_Samples,
                   "a configuration of" & Rates (Index)'Image & " Hz");
         end;
      end loop;
      --  Every fixed channel configuration.
      Layout (ASC (4, 1), [Mono, others => Unassigned], 1, "configuration 1");
      Layout (ASC (4, 2), [Front_Left, Front_Right, others => Unassigned], 2, "configuration 2");
      Layout (ASC (4, 3), [Front_Center, Front_Left, Front_Right, others => Unassigned], 3, "configuration 3");
      Layout (ASC (4, 4), [Front_Center, Front_Left, Front_Right, Back_Center, others => Unassigned], 4,
              "configuration 4");
      Layout (ASC (4, 5), [Front_Center, Front_Left, Front_Right, Back_Left, Back_Right, others => Unassigned], 5,
              "configuration 5");
      Layout (ASC (4, 6), [Front_Center, Front_Left, Front_Right, Back_Left, Back_Right, Low_Frequency,
                           others => Unassigned], 6, "configuration 6");
      Layout (ASC (4, 7), [Front_Center, Front_Left_Of_Center, Front_Right_Of_Center, Front_Left, Front_Right,
                           Back_Left, Back_Right, Low_Frequency, others => Unassigned], 8, "configuration 7");
      Layout (ASC (4, 11), [Front_Center, Front_Left, Front_Right, Back_Left, Back_Right, Back_Center, Low_Frequency,
                            others => Unassigned], 7, "configuration 11");
      Layout (ASC (4, 12), [Front_Center, Front_Left, Front_Right, Side_Left, Side_Right, Back_Left, Back_Right,
                            Low_Frequency, others => Unassigned], 8, "configuration 12");
      Layout (ASC (4, 14), [Front_Center, Front_Left, Front_Right, Back_Left, Back_Right, Low_Frequency,
                            Top_Front_Left, Top_Front_Right, others => Unassigned], 8, "configuration 14");
      --  Program configurations.
      Layout (ASC (4, 0, Tail => "000" & Program (1, 0, 0, 0, "00011", Prefix_Bits => 16)),
              [Mono, others => Unassigned], 1, "a program of one channel");
      Layout (ASC (4, 0, Tail => "000" & Program (2, 1, 1, 1, "00000" & "10000" & "10001" & "10010" & "0000",
                                                  Prefix_Bits => 16)),
              [Front_Center, Front_Left, Front_Right, Side_Left, Side_Right, Back_Left, Back_Right,
               Low_Frequency, others => Unassigned], 8, "a program with elements in every place");
      Layout (ASC (4, 0, Tail => "000" & Program (2, 0, 2, 1, "00000" & "10000" & "10001" & "10010" & "0000",
                                                  Prefix_Bits => 16)),
              [Front_Center, Front_Left, Front_Right, Side_Left, Side_Right, Back_Left, Back_Right,
               Low_Frequency, others => Unassigned], 8, "a program with two pairs in the back");
      Layout (ASC (4, 0, Tail => "000" & Program (1, 0, 1, 0, "10000" & "00000", Prefix_Bits => 16)),
              [Front_Left, Front_Right, Back_Center, others => Unassigned], 3, "a program with one back channel");
      Layout (ASC (4, 0, Tail => "000" & Program (2, 0, 0, 0, "00000" & "00001", Prefix_Bits => 16)),
              [others => Unassigned], 2, "a program of two single front elements");
      Expect (ASC (4, 0, Tail => "000" & Program (0, 0, 0, 0, "", Prefix_Bits => 16)), Malformed,
              DG.Aac_Bad_Configuration, "a program without channels");
      Expect (ASC (4, 0), Malformed, DG.Aac_Bad_Configuration, "a missing program");
      Layout (ASC (4, 0, Tail => "000" & Program (1, 0, 0, 0, "00000", Coupled => 1, Prefix_Bits => 16,
                                                  Couplings => "00000")),
              [Mono, others => Unassigned], 1, "a program with a coupling channel");
      --  An explicit rate.
      declare
         Dec : Audiolib.Decoders.Decoder;
      begin
         Setup (Dec, F.From_Bits ("00010" & "1111" & F.Bits (37_800, 24) & "0010" & "000"), S, Diags);
         Check (S = Ok and then Dec.Description.Sample_Rate = 37_800, "an explicit sampling rate");
      end;
      Expect (F.From_Bits ("00010" & "1111" & F.Bits (0, 24) & "0010" & "000"), Malformed, DG.Aac_Bad_Configuration,
              "an explicit rate of 0");
      Expect (ASC (13, 2), Malformed, DG.Aac_Bad_Configuration, "a reserved rate index");
      --  Other profiles and variants.
      for Object_Type of Positive_Array'[6, 17, 23] loop
         Expect (ASC (4, 2, Object_Type), Unsupported_Feature, DG.Aac_Unsupported,
                 "audio object type" & Object_Type'Image);
      end loop;
      for Object_Type of Positive_Array'[1, 3, 4] loop
         Layout (ASC (4, 2, Object_Type), [Front_Left, Front_Right, others => Unassigned], 2,
                 "audio object type" & Object_Type'Image);
      end loop;
      Expect (F.From_Bits ("11111" & "000111" & "0100" & "0010" & "000"), Unsupported_Feature, DG.Aac_Unsupported,
              "an escaped audio object type (AAC-ELD)");
      Expect (F.From_Bits ("11111" & "001010" & "0100" & "0010" & "000"), Malformed, DG.Aac_Bad_Configuration,
              "a cut configuration of xHE-AAC");
      Expect (ASC (4, 2, 0), Malformed, DG.Aac_Bad_Configuration, "audio object type 0");
      Layout (ASC (4, 2, Tail => "100"), [Front_Left, Front_Right, others => Unassigned], 2, "960-sample frames");
      Expect (ASC (4, 13), Unsupported_Feature, DG.Aac_Unsupported, "channel configuration 13");
      Expect ([16#12#], Malformed, DG.Aac_Bad_Configuration, "one byte");
      Expect (No_Bytes, Malformed, DG.Aac_Bad_Configuration, "no bytes");
      --  The container's values yield to the configuration.
      declare
         Dec : Audiolib.Decoders.Decoder;
      begin
         Setup (Dec, ASC (4, 2), S, Diags, Rate => 48_000, Channels => 1);
         Check (S = Ok and then Dec.Description.Sample_Rate = 44_100 and then Dec.Description.Channels = 2,
                "the configuration decides");
      end;
      --  The old Matroska identifiers without a configuration.
      for Channels in 1 .. 8 loop
         declare
            Dec : Audiolib.Decoders.Decoder;
         begin
            Setup (Dec, No_Bytes, S, Diags, "A_AAC/MPEG4/LC", 44_100, Channels);
            Check (S = (if Channels = 7 then Invalid_Argument else Ok), "A_AAC/MPEG4/LC with" & Channels'Image
                   & " channels: " & S'Image);
            Check (S /= Ok or else (Dec.Description.Channels = Channels and then Dec.Description.Sample_Rate = 44_100),
                   "the description of A_AAC/MPEG4/LC with" & Channels'Image & " channels");
         end;
      end loop;
      for Id of String_Array'[new String'("A_AAC/MPEG2/MAIN"), new String'("A_AAC/MPEG4/MAIN"),
                              new String'("A_AAC/MPEG4/LTP"), new String'("A_AAC/MPEG2/SSR"),
                              new String'("A_AAC/MPEG4/SSR")]
      loop
         declare
            Dec : Audiolib.Decoders.Decoder;
         begin
            Setup (Dec, No_Bytes, S, Diags, Id.all, 44_100, 2);
            Check (S = Ok and then Dec.Description.Channels = 2, Id.all & " without a configuration");
         end;
      end loop;
   end Configurations;

   ---------------------------------------------------------------------------------------------------------------
   --  M6-02

   --  Decode the packets of an ISO stream.
   procedure Decode_Packets (Packets : F.Packet_Vectors.Vector; Samples : out Channel_Floats; Channels : out Natural;
                             Status : out Status_Code; Diags : out DG.Diagnostic_List) is
      Dec : Audiolib.Decoders.Decoder;
      B   : Audiolib.Buffers.Buffer;
   begin
      Setup (Dec, Packets (0), Status, Diags);
      Channels := (if Status = Ok then Dec.Description.Channels else 0);
      for K in 1 .. Packets.Last_Index loop
         exit when Status /= Ok;
         Dec.Decode (Packets (K), B, Status);
         if Status = Ok then
            Append (B, Samples);
         end if;
      end loop;
      if Channels > 0 then
         Diags := Dec.Diagnostics;
      end if;
   end Decode_Packets;

   procedure Conformance (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Directory : constant String := Conformance_Directory;
      Bad       : constant String := X.Mismatches (Directory, X.AAC_Files);
      Compared  : Natural := 0;
   begin
      Check (Bad = "", "the AAC conformance streams are present (run fetch_vectors): " & Bad);
      if Bad /= "" then
         return;
      end if;
      for Item of X.AAC_Files loop
         declare
            File    : String renames Item.Name.all;
            Stream  : constant String := File (File'First .. File'First + 6);
            Number  : constant String := File (File'First + 2 .. File'First + 3);
            --  These references keep the encoder's delay of two blocks.
            Skip    : constant Natural :=
              (case File (File'First + 1) is
                  when 'l'    => (if Number in "14" | "16" then 0 else 2 * Block),
                  when 's'    => 2 * Block,
                  when others => 0);
            --  The predictors of the Main profile round to single precision, where decoders differ (FFmpeg's from
            --  ISO's by as much): for those the limits of ISO/IEC 14496-26 hold.
            Main    : constant Boolean := File (File'First + 1) = 'm';
            Got     : Channel_Floats;
            Status  : Status_Code;
            Diags   : DG.Diagnostic_List;
            Channels : Natural;

            procedure Compare (Reference : String; First_Channel : Positive) is
               Want  : Channel_Floats;
               Worst : Long_Float := 0.0;
               Power : Long_Float := 0.0;
               R     : Audiolib.Readers.Reader;
               B     : Audiolib.Buffers.Buffer;
               S     : Status_Code;
            begin
               R.Open_File (Directory & "/" & Reference, S);
               Check_Status (S, Ok, Reference & " opens");
               loop
                  R.Read (B, 4_096, S);
                  exit when S /= Ok;
                  for C in 1 .. B.Channels loop
                     for N in 0 .. B.Frames - 1 loop
                        Want (C).Append
                          (Long_Float (B.Integer_Sample (C, N)) / 2.0 ** (R.Description.Bits_Per_Sample - 1));
                     end loop;
                  end loop;
               end loop;
               Check (Count (Want (1)) > 0 and then Count (Want (1)) + Skip = Count (Got (First_Channel)),
                      Reference & " has" & Count (Want (1))'Image & " frames, decoded"
                      & Count (Got (First_Channel))'Image);
               if Count (Want (1)) + Skip = Count (Got (First_Channel)) then
                  for C in 1 .. R.Description.Channels loop
                     for N in 0 .. Count (Want (C)) - 1 loop
                        declare
                           --  The integers of the reference are clipped at full scale; decoded samples are not.
                           Heard : constant Long_Float :=
                             Long_Float'Max (-1.0, Long_Float'Min (1.0, Got (First_Channel + C - 1) (N + Skip)));
                        begin
                           Worst := Long_Float'Max (Worst, abs (Want (C) (N) - Heard));
                           Power := Power + (Want (C) (N) - Heard) ** 2;
                        end;
                     end loop;
                  end loop;
                  --  Three blocks of am01_88 differ by 2 ** (-13): FFmpeg and FAAD2 give the samples decoded here,
                  --  not those of the reference.
                  Check (Worst <= (if Reference = "am01_88.wav" then 2.0 ** (-13) * 1.01
                                   elsif Main then 2.0 ** (-14)
                                   else Conformance_Tolerance),
                         Reference & " differs by" & Image (Worst));
                  Power := Power / Long_Float (R.Description.Channels * Count (Want (1)));
                  Check (Power < 2.0 ** (-30) / 12.0, Reference & " has a mean square error of" & Image (Power));
                  Compared := Compared + 1;
               end if;
            end Compare;
         begin
            if Ada.Directories.Extension (File) = "mp4" and then Stream (1 .. 4) /= "al18" then
               Decode_Packets (F.Packets_Of_MP4 (Load (Directory & "/" & File)), Got, Channels, Status, Diags);
               Check_Status (Status, Ok, File & " decodes");
               for Reference of X.AAC_Files loop
                  if Reference.Name (1 .. 7) = Stream and then Ada.Directories.Extension (Reference.Name.all) = "wav"
                  then
                     --  NAME_f02.wav is the third channel, NAME_b00.wav the one after the front channels (three, and
                     --  five of eight) and NAME_l00.wav the last; NAME.wav holds all.
                     Compare (Reference.Name.all,
                              (if Reference.Name'Length = 15
                               then Character'Pos (Reference.Name (11)) - Character'Pos ('0')
                                    + (case Reference.Name (9) is
                                          when 'f' => 1, when 'b' => Channels - 2, when others => Channels)
                               else 1));
                  end if;
               end loop;
            end if;
         end;
      end loop;
      Check (Compared = 115, "every reference was compared:" & Compared'Image);
   end Conformance;

   procedure Noise (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Ada.Numerics.Long_Elementary_Functions;
      Directory : constant String := Conformance_Directory;
      Got       : Channel_Floats;
      Status    : Status_Code;
      Diags     : DG.Diagnostic_List;
      Channels  : Natural;
      R         : Audiolib.Readers.Reader;
      B         : Audiolib.Buffers.Buffer;
      Ours, Reference : Long_Float := 0.0;
      N         : Natural := 0;
   begin
      Check (Ada.Directories.Exists (Directory & "/al18_44.mp4"),
             "the conformance streams are present (run fetch_vectors)");
      --  Noise substitution is random by definition: the energies of long stretches must agree.
      Decode_Packets (F.Packets_Of_MP4 (Load (Directory & "/al18_44.mp4")), Got, Channels, Status, Diags);
      Check_Status (Status, Ok, "al18_44 decodes");
      R.Open_File (Directory & "/al18_44.wav", Status);
      loop
         R.Read (B, 4_096, Status);
         exit when Status /= Ok;
         for K in 0 .. B.Frames - 1 loop
            Reference := Reference + (Long_Float (B.Integer_Sample (1, K)) / 2.0 ** 23) ** 2;
            N := N + 1;
         end loop;
      end loop;
      for V of Got (1) loop
         Ours := Ours + V ** 2;
      end loop;
      Check (N > 100_000 and then Channels = 1, "al18_44 is long enough:" & N'Image);
      Check (abs (10.0 * Log (Ours / Reference, 10.0)) < 0.2,
             "the noise level of al18_44 is off by" & Image (10.0 * Log (Ours / Reference, 10.0)) & " dB");
   end Noise;

   ---------------------------------------------------------------------------------------------------------------
   --  M6-03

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

   --  Blocks of 960 sample frames: the AAC-LC part of ISO/IEC 14496-26 streams that carry band replication as well.
   procedure Compact_Frames (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Length : constant := 960;
      Bad    : constant String := X.Mismatches (Conformance_Directory, X.AAC_Files);
   begin
      Check (Bad = "", "the AAC conformance streams are present (run fetch_vectors): " & Bad);
      if Bad /= "" then
         return;
      end if;
      for Item of AO.Compact_Cases loop
         declare
            PCM      : constant Byte_Array := Load (Oracle_Directory & "/" & Item.Name.all & ".f32");
            Packets  : F.Packet_Vectors.Vector :=
              F.Packets_Of_MP4 (Load (Conformance_Directory & "/" & Item.Name.all & ".mp4"));
            Got      : Channel_Floats;
            Status   : Status_Code;
            Diags    : DG.Diagnostic_List;
            Channels : Natural;
            Worst    : Long_Float := 0.0;
         begin
            Check (GNAT.SHA256.Digest (PCM) = Item.PCM_Digest.all, Item.Name.all & " oracle digest");
            --  The coded rate from the name (half of 32, 44.1 or 48 kHz), and that there is no band replication.
            Packets.Replace_Element
              (0, ASC ((if Ada.Strings.Fixed.Index (Item.Name.all, "_44") > 0 then 7
                        elsif Ada.Strings.Fixed.Index (Item.Name.all, "_48") > 0 then 6 else 8), Item.Channels,
                       Tail => "100" & F.Bits (16#2B7#, 11) & "00101" & "0"));
            Decode_Packets (Packets, Got, Channels, Status, Diags);
            Check_Status (Status, Ok, Item.Name.all & " decodes");
            Check (Channels = Item.Channels and then Count (Got (1)) = Length * (Natural (Packets.Length) - 1),
                   Item.Name.all & " has" & Count (Got (1))'Image & " frames of" & Channels'Image & " channels");
            for N in 0 .. Length * Item.Blocks - 1 loop
               for C in 1 .. Item.Channels loop
                  Worst := Long_Float'Max
                    (Worst, abs (Got (C) (Length * Item.First + N) - F32 (PCM, N * Item.Channels + C - 1)));
               end loop;
            end loop;
            Check (Worst <= Conformance_Tolerance, Item.Name.all & " differs from the oracle by" & Image (Worst));
         end;
      end loop;
   end Compact_Frames;

   procedure Oracle_Cases (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for Item of AO.Cases loop
         declare
            Base   : constant String := Oracle_Directory & "/" & Item.Name.all;
            Stream : constant Byte_Array := Load (Base & ".aac");
            PCM    : constant Byte_Array := Load (Base & ".f32");
            Frames : constant Natural := PCM'Length / 4 / Item.Channels;
            R      : Audiolib.Readers.Reader;
            Got    : Channel_Floats;
            S      : Status_Code;
            Diags  : DG.Diagnostic_List;
            Worst  : Long_Float := 0.0;
         begin
            Check (GNAT.SHA256.Digest (Stream) = Item.AAC_Digest.all, Item.Name.all & " AAC digest");
            Check (GNAT.SHA256.Digest (PCM) = Item.PCM_Digest.all, Item.Name.all & " oracle digest");
            Check (Audiolib.Formats.Detect (Stream (1 .. 16)) = ADTS, Item.Name.all & " is detected");
            R.Open_File (Base & ".aac", S);
            Check_Status (S, Ok, Item.Name.all & " opens");
            Check (R.Description.Container = ADTS and then R.Description.Codec = AAC
                   and then R.Description.Sample_Rate = Item.Rate and then R.Description.Channels = Item.Channels
                   and then R.Description.Kind = Desc.Float_Samples and then R.Description.Seekable
                   and then R.Description.Total_Known and then R.Description.Total_Frames = Frame_Count (Frames),
                   Item.Name.all & " description");
            Drain (R, Got, S, Diags, Step => 1_000);
            Check_Status (S, End_Of_Stream, Item.Name.all & " decodes to its end");
            Check (Count (Got (1)) = Frames, Item.Name.all & " length" & Count (Got (1))'Image);
            if Count (Got (1)) = Frames then
               for N in 0 .. Frames - 1 loop
                  for K in 1 .. Item.Channels loop
                     Worst := Long_Float'Max
                       (Worst, abs (Got (Mask_Order (R.Description, K)) (N) - F32 (PCM, N * Item.Channels + K - 1)));
                  end loop;
               end loop;
               Check (Worst <= Oracle_Tolerance, Item.Name.all & " differs from the oracle by" & Image (Worst));
            end if;
            Check (Diags.Count = 0, Item.Name.all & " has no diagnostics");
         end;
      end loop;
   end Oracle_Cases;

   --  The stereo oracle stream, its blocks and its decode.
   function Stereo_Stream return Byte_Array is (Load (Oracle_Directory & "/aac_stereo_44100.aac"));

   procedure Framing (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Stream : constant Byte_Array := Stereo_Stream;
      Blocks : constant F.Packet_Vectors.Vector := F.Blocks_Of_ADTS (Stream);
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

      function Noise (Length : Byte_Offset) return Byte_Array is ([for K in 1 .. Length => Byte (K * 37 mod 251)]);
      ID3 : constant Byte_Array :=
        Byte_Array'([16#49#, 16#44#, 16#33#, 4, 0, 0, 0, 0, 0, 20]) & Byte_Array'([1 .. 20 => 0]);
   begin
      Decode (Stream, Want, S, Diags);
      Check (S = End_Of_Stream and then Count (Want (1)) = Block * Natural (Blocks.Length), "the stream decodes");
      Check (F.ADTS_Stream (Blocks, 0, 4, 2) /= No_Bytes, "the stream is rebuilt");
      Expect (F.ADTS_Stream (Blocks, 0, 4, 2), "one block per frame");
      for Per_Frame in 2 .. 4 loop
         Expect (F.ADTS_Stream (Blocks, 0, 4, 2, Per_Frame), Per_Frame'Image & " blocks per frame");
      end loop;
      Expect (F.ADTS_Stream (Blocks, 0, 4, 2, Checked => True), "frames with checksums");
      Expect (F.ADTS_Stream (Blocks, 0, 4, 2, 3, Checked => True), "three blocks per frame with checksums");
      Expect (ID3 & Stream, "a stream after an ID3 tag");
      Expect (Stream & Noise (300), "a stream before other bytes", DG.Adts_Lost_Sync);
      Expect (Stream & Stream (1 .. 100), "a stream with a cut last frame", DG.Adts_Truncated_Frame);
      declare
         Half : constant Natural := Blocks.Last_Index / 2;
         Front, Back : F.Packet_Vectors.Vector;
      begin
         for K in 0 .. Blocks.Last_Index loop
            if K <= Half then
               Front.Append (Blocks (K));
            else
               Back.Append (Blocks (K));
            end if;
         end loop;
         Expect (F.ADTS_Stream (Front, 0, 4, 2) & Noise (5_000) & F.ADTS_Stream (Back, 0, 4, 2),
                 "bytes between the frames", DG.Adts_Lost_Sync);
      end;
      --  A layout given in the first block.
      declare
         PCE : constant String := "101" & Program (1, 0, 0, 1, "10000" & "0000", Prefix_Bits => 3);
         List : F.Packet_Vectors.Vector;
         Got  : Channel_Floats;
         R    : Audiolib.Readers.Reader;
      begin
         List.Append (F.From_Bits (PCE & Pair (0) & Low (0) & End_Bits));
         List.Append (F.From_Bits (Pair (0) & Low (0) & End_Bits));
         R.Open_Memory (F.ADTS_Stream (List, 0, 4, 0), S);
         Check_Status (S, Ok, "a stream with its program in the first block opens");
         Check (R.Description.Channels = 3 and then R.Description.Positions (3) = Desc.Low_Frequency, "its layout");
         Drain (R, Got, S, Diags);
         Check (S = End_Of_Stream and then Count (Got (3)) = 2 * Block
                and then (for all V of Got (1) => V = 0.0), "its silence");
         R.Open_Memory (F.ADTS_Frame (List, 1, 1, 4, 0), S);
         Check_Status (S, Malformed, "no layout anywhere");
         Check_Diagnostic (R.Diagnostics, DG.Aac_Bad_Configuration, "no layout anywhere");
         R.Open_Memory (F.ADTS_Frame (List, 1, 1, 4, 2, Profile => 2), S);
         Check_Status (S, Ok, "the SSR profile");
         R.Open_Memory (F.ADTS_Frame (List, 1, 1, 0, 2), S);
         Check (S = Ok and then R.Description.Sample_Rate = 96_000, "96 kHz opens");
         declare
            Whole : constant Byte_Array := F.ADTS_Frame (List, 0, 0, 4, 2);
         begin
            R.Open_Memory (Whole (Whole'First .. Whole'Last - 1), S);
            Check_Status (S, Truncated, "less than one frame");
         end;
      end;
   end Framing;

   ---------------------------------------------------------------------------------------------------------------
   --  M6-04

   procedure Seeks (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure One (Data : Byte_Array; Channels : Positive; What : String) is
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
         for Trial in 1 .. 60 loop
            Seed := (Seed * 1_103 + 12_345) mod 1_000_003;
            declare
               Target : constant Natural :=
                 (case Trial is when 1 => 0, when 2 => Total - 1, when 3 => Total, when 4 => Block, when 5 => Block - 1,
                                when 6 => Total - Block, when others => Seed mod Total);
               Good   : Boolean := True;
            begin
               R.Seek (Frame_Count (Target), S);
               Check_Status (S, Ok, What & " seek to" & Target'Image);
               Check (R.Position = Frame_Count (Target), What & " position" & Target'Image);
               R.Read (B, 1_500, S);
               if Target = Total then
                  Check_Status (S, End_Of_Stream, What & " at the end");
               else
                  Check (S = Ok and then B.Frames > 0, What & " reads at" & Target'Image);
                  for C in 1 .. Channels loop
                     for N in 0 .. B.Frames - 1 loop
                        Good := Good and then B.Float_Sample (C, N) = Want (C) (Target + N);
                     end loop;
                  end loop;
                  Check (Good, What & " samples at" & Target'Image & " equal the linear decode");
                  Check (R.Position = Frame_Count (Target + B.Frames), What & " position after the read");
               end if;
            end;
         end loop;
         R.Seek (Frame_Count (Total + 1), S);
         Check_Status (S, Invalid_Argument, What & " seek past the end");
         Check_Diagnostic (R.Diagnostics, DG.Seek_Out_Of_Range, What);
      end One;

      Blocks : constant F.Packet_Vectors.Vector := F.Blocks_Of_ADTS (Stereo_Stream);
      Noisy  : F.Packet_Vectors.Vector :=
        F.Packets_Of_MP4 (Load (Conformance_Directory & "/al18_44.mp4"));
   begin
      One (Stereo_Stream, 2, "stereo");
      One (Load (Oracle_Directory & "/aac_51_48000.aac"), 6, "5.1");
      One (F.ADTS_Stream (Blocks, 0, 4, 2, 4), 2, "four blocks per frame");
      --  Noise substitution: the random samples depend on the block, not on how it was reached.
      Noisy.Set_Length (81);
      One (F.ADTS_Stream (Noisy, 1, 4, 1), 1, "noise substitution");
      --  Prediction from earlier blocks: these settle before the target.
      Noisy := F.Packets_Of_MP4 (Load (Conformance_Directory & "/ap02_48.mp4"));
      One (F.ADTS_Stream (Noisy, 1, 3, 2, Profile => 3), 2, "long term prediction");
      Noisy := F.Packets_Of_MP4 (Load (Conformance_Directory & "/as17_44.mp4"));
      One (F.ADTS_Stream (Noisy, 1, 4, 1, Profile => 2), 1, "the SSR profile");
      Noisy := F.Packets_Of_MP4 (Load (Conformance_Directory & "/am02_44.mp4"));
      One (F.ADTS_Stream (Noisy, 1, 4, 2, Profile => 0), 2, "the Main profile");
      --  More frames than the index holds: silence, with one marked block.
      declare
         Long   : F.Packet_Vectors.Vector;
         Quiet  : constant Byte_Array := F.From_Bits (Pair (0) & End_Bits);
         R      : Audiolib.Readers.Reader;
         B      : Audiolib.Buffers.Buffer;
         S      : Status_Code;
         Place  : constant := 9_001;
         Want   : Channel_Floats;
         Diags  : DG.Diagnostic_List;
      begin
         for K in 0 .. 9_999 loop
            Long.Append ((if K = Place then Blocks (20) else Quiet));
         end loop;
         Decode (F.ADTS_Stream (Long, 0, 4, 2), Want, S, Diags);
         Check (Count (Want (1)) = 10_000 * Block, "10000 frames");
         R.Open_Memory (F.ADTS_Stream (Long, 0, 4, 2), S);
         for Target of Positive_Array'[Place * Block + 300, 5, (Place - 1) * Block, 4_097 * Block, 9_999 * Block] loop
            R.Seek (Frame_Count (Target), S);
            R.Read (B, 100, S);
            Check (S = Ok and then (for all N in 0 .. B.Frames - 1 =>
                                      B.Float_Sample (2, N) = Want (2) (Target + N)),
                   "a long stream at" & Target'Image);
         end loop;
         R.Seek (Place * Block + 512, S);
         R.Read (B, 512, S);
         Check ((for some N in 0 .. B.Frames - 1 => B.Float_Sample (1, N) /= 0.0), "the marked block is there");
      end;
   end Seeks;

   ---------------------------------------------------------------------------------------------------------------
   --  M6-05

   procedure Packets (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Blocks : constant F.Packet_Vectors.Vector := F.Blocks_Of_ADTS (Stereo_Stream);
      Want   : Channel_Floats;
      S      : Status_Code;
      Diags  : DG.Diagnostic_List;
   begin
      Decode (Stereo_Stream, Want, S, Diags);
      for Id of String_Array'[new String'("mp4a"), new String'("A_AAC"), new String'("A_AAC/MPEG4/LC"),
                              new String'("A_AAC/MPEG2/LC")]
      loop
         declare
            Dec : Audiolib.Decoders.Decoder;
            B   : Audiolib.Buffers.Buffer;
            Got : Channel_Floats;
         begin
            Setup (Dec, ASC (4, 2), S, Diags, Id.all, 44_100, 2);
            Check (S = Ok and then Diags.Count = 0, Id.all & " is configured: " & S'Image);
            for K in 0 .. Blocks.Last_Index loop
               Dec.Decode (Blocks (K), B, S);
               Check (S = Ok and then B.Frames = Block, Id.all & " packet" & K'Image & ": " & S'Image);
               Append (B, Got);
            end loop;
            Check (Same (Got, Want, 2), Id.all & " packets decode as the ADTS stream");
            --  After a reset, one packet of history is enough.
            Dec.Reset;
            Dec.Decode (Blocks (9), B, S);
            Dec.Decode (Blocks (10), B, S);
            Check (S = Ok and then (for all N in 0 .. Block - 1 =>
                                      B.Float_Sample (1, N) = Want (1) (10 * Block + N)),
                   Id.all & " resumes after a reset");
         end;
      end loop;
   end Packets;

   ---------------------------------------------------------------------------------------------------------------
   --  M6-06

   procedure Bad_Blocks (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure Expect (Bits : String; Channels : Positive; Want : Status_Code; What : String;
                        Code : DG.Diagnostic_Code := DG.Aac_Bad_Block; Object_Type : Positive := 2;
                        Tail : String := "000") is
         Dec   : Audiolib.Decoders.Decoder;
         B     : Audiolib.Buffers.Buffer;
         S     : Status_Code;
         Diags : DG.Diagnostic_List;
      begin
         Setup (Dec, ASC (4, (if Tail = "000" then Channels else 0), Object_Type, Tail), S, Diags);
         Check_Status (S, Ok, What & ": the configuration");
         Dec.Decode (F.From_Bits (Bits), B, S);
         Check_Status (S, Want, What);
         if Want /= Ok then
            Check_Diagnostic (Dec.Diagnostics, Code, What);
            Check (B.Frames = 0, What & " gives no samples");
         else
            Check (B.Frames = Block, What & " gives a block");
         end if;
         --  The decoder goes on.
         Dec.Decode (F.From_Bits ((if Channels = 1 then Single (0) else Pair (0)) & End_Bits), B, S);
         Check_Status (S, Ok, What & ": the next block");
      end Expect;

      Mono_Band : constant String := Long_Window & "000001" & "0";    --  one scale factor band
   begin
      Expect (Single (0) & End_Bits, 1, Ok, "a silent block");
      Expect (Single (0) & "110" & "0011" & "1010" & "1010" & "1010" & "1010" & "1010" & "1010" & End_Bits, 1, Ok,
              "a fill element");
      Expect ("100" & "0000" & "0" & "00000010" & F.Bits (513, 16) & Single (0) & End_Bits, 1, Ok,
              "a data stream element");
      Expect (Single (0) (1 .. 12), 1, Truncated, "a cut element");
      Expect (End_Bits, 1, Malformed, "a block without channels");
      Expect (Pair (0) & End_Bits, 1, Malformed, "a pair instead of a single channel");
      Expect (Single (0) & Single (1) & End_Bits, 1, Malformed, "one channel too many");
      Expect (Single (0) & End_Bits, 2, Malformed, "a single channel instead of a pair");
      Expect (Single (0, Long_Window & "110010" & "0000") & End_Bits, 1, Malformed, "50 bands of 49");
      Expect (Single (0, Mono_Band & "1100" & "00001") & End_Bits, 1, Malformed, "the reserved codebook 12");
      Expect (Single (0, Mono_Band & "0001" & "00010") & End_Bits, 1, Malformed, "a section past the bands");
      Expect (Single (0, "01100100" & "0" & "00" & "0" & "000001" & "1") & End_Bits, 1, Unsupported_Feature,
              "prediction", DG.Aac_Unsupported);
      Expect (Single (0, Long_Window & "000000" & "0" & "0" & "0" & "1") & End_Bits, 1, Malformed, "gain control");
      --  Changes of gain in the upper three bands for each kind of window: one, two or eight parts with places of
      --  5, 4 and 2, 2, and 4 and 5 bits.
      for Sequence in 0 .. 3 loop
         declare
            Change : constant String :=
              (case Sequence is
                  when 0      => "010" & "1111" & "00000" & "0000" & "11111",
                  when 1      => "001" & "1000" & "1111" & "001" & "0001" & "11",
                  when 2      => "001" & "0110" & "10" & [1 .. 7 * 3 => '0'],
                  when others => "001" & "1111" & "1101" & "001" & "0000" & "11111");
         begin
            Expect (Single (0, "01100100" & "0" & F.Bits (Sequence, 2) & "0"
                               & (if Sequence = 2 then "0000" & "0000000" else "000000" & "0") & "0" & "0" & "1"
                               & "11" & Change & Change & Change) & End_Bits, 1, Ok,
                    "gain control in window sequence" & Sequence'Image, Object_Type => 3);
         end;
      end loop;
      --  Main profile prediction with a reset of group 1, and of the groups that do not exist; long term prediction.
      Expect (Single (0, "01100100" & "0" & "00" & "0" & "000001" & "1" & "1" & "00001" & "1" & "0000" & "00001"
                         & "000") & End_Bits, 1, Ok, "prediction in the Main profile", Object_Type => 1);
      for Group of Positive_Array'[31, 32] loop
         Expect (Single (0, "01100100" & "0" & "00" & "0" & "000001" & "1" & "1" & F.Bits (Group mod 32, 5) & "1"
                            & "0000" & "00001" & "000") & End_Bits, 1, Malformed, "a reserved predictor reset group",
                 Object_Type => 1);
      end loop;
      Expect (Single (0, "01100100" & "0" & "00" & "0" & "000001" & "1" & "1" & "11111111111" & "111" & "1" & "0000"
                         & "00001" & "000") & End_Bits, 1, Ok, "long term prediction", Object_Type => 4);
      --  A noise shaping filter of order 13 over no band.
      for Object_Type in 1 .. 2 loop
         Expect (Single (0, Long_Window & "000000" & "0" & "0" & "1" & "01" & "0" & "000000" & "01101" & "0" & "0"
                            & [1 .. 39 => '0'] & "0") & End_Bits, 1, (if Object_Type = 1 then Ok else Malformed),
                 "a filter of order 13", Object_Type => Object_Type);
      end loop;
      --  Coupling channels: only the ones of the program, to elements it has.
      Expect ("010" & "0000" & Silent & End_Bits, 1, Malformed, "a coupling channel the layout has not");
      declare
         With_One : constant String :=
           "000" & Program (1, 0, 0, 0, "00000", Coupled => 1, Prefix_Bits => 11, Couplings => "00011");
         --  Tag 3, dependent or independent, one target: single element 0 or 1.
         function Coupling (Independent, Target : String; Channel : String := Silent) return String is
           ("010" & "0011" & Independent & "000" & "0" & "000" & Target & "0" & "0" & "00" & Channel);
      begin
         for Independent of String_Array'[new String'("0"), new String'("1")] loop
            Expect (Coupling (Independent.all, "0") & Single (0) & End_Bits, 1, Ok, "a coupling channel",
                    Tail => With_One);
            Expect (Coupling (Independent.all, "1") & Single (0) & End_Bits, 1, Malformed,
                    "a coupling channel for an element that is not there", Tail => With_One);
         end loop;
         Expect (Single (0) & Coupling ("0", "0") & Coupling ("0", "0") & End_Bits, 1, Malformed,
                 "a coupling channel twice", Tail => With_One);
         Expect (Single (0) & "010" & "0100" & End_Bits, 1, Malformed, "a coupling channel of another tag",
                 Tail => With_One);
         --  Two targets need a gain: common, 60 steps of a factor of two down pass, 61 do not fit a code.
         Expect (Single (0) & "010" & "0011" & "1" & "001" & "00000" & "00000" & "0" & "0" & "00" & Silent & "0"
                 & End_Bits, 1, Ok, "two gain lists", Tail => With_One);
      end;
      Expect (Single (0, "01100100" & "0" & "10" & "0" & "0000" & "1111111" & "1" & F.Bits (0, 19))
              & End_Bits, 1, Malformed,
              "pulses with short windows");
      Expect (Single (0, Long_Window & "000000" & "0" & "1" & "00" & "111111" & "00000" & "0000" & "0" & "0")
              & End_Bits, 1, Malformed, "pulses outside the spectrum");
      declare
         Dec   : Audiolib.Decoders.Decoder;
         B     : Audiolib.Buffers.Buffer;
         S     : Status_Code;
         Diags : DG.Diagnostic_List;
      begin
         Setup (Dec, ASC (4, 1), S, Diags);
         Dec.Decode (No_Bytes, B, S);
         Check_Status (S, Truncated, "an empty packet");
      end;
   end Bad_Blocks;

   procedure Damage (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Blocks : F.Packet_Vectors.Vector := F.Blocks_Of_ADTS (Stereo_Stream);
      Want, Got : Channel_Floats;
      S      : Status_Code;
      Diags  : DG.Diagnostic_List;
      Bad    : constant := 12;
   begin
      Decode (Stereo_Stream, Want, S, Diags);
      Blocks.Replace_Element (Bad, F.From_Bits (End_Bits));
      Decode (F.ADTS_Stream (Blocks, 0, 4, 2), Got, S, Diags);
      Check_Status (S, End_Of_Stream, "a damaged block does not stop the stream");
      Check_Diagnostic (Diags, DG.Aac_Bad_Block, "a damaged block");
      Check (Count (Got (1)) = Count (Want (1)), "the length stays");
      Check ((for all N in 0 .. Bad * Block - 1 => Got (1) (N) = Want (1) (N)), "the samples before it");
      Check ((for all N in Bad * Block .. (Bad + 1) * Block - 1 => Got (1) (N) = 0.0), "silence for it");
      Check ((for all N in (Bad + 2) * Block .. Count (Want (1)) - 1 => Got (2) (N) = Want (2) (N)),
             "the samples from the second block after it");
      --  In a frame of several blocks, the ones behind the damage are lost too.
      Got := [others => Float_Vectors.Empty_Vector];
      Decode (F.ADTS_Stream (Blocks, 0, 4, 2, 4), Got, S, Diags);
      Check (S = End_Of_Stream and then Count (Got (1)) = Count (Want (1)), "four blocks per frame: the length stays");
      Check ((for all N in 12 * Block .. 16 * Block - 1 => Got (1) (N) = 0.0), "silence to the end of the frame");
      Check ((for all N in 17 * Block .. Count (Want (1)) - 1 => Got (1) (N) = Want (1) (N)), "then the samples");
      --  A block that needs an unsupported tool (prediction) stops the reader, and it stays stopped.
      Blocks.Replace_Element
        (Bad, F.From_Bits ("001" & "0000" & "0" & Long_Window & "000001" & "1" & End_Bits));
      declare
         R : Audiolib.Readers.Reader;
         B : Audiolib.Buffers.Buffer;
      begin
         Got := [others => Float_Vectors.Empty_Vector];
         R.Open_Memory (F.ADTS_Stream (Blocks, 0, 4, 2), S);
         Drain (R, Got, S, Diags);
         Check (S = Unsupported_Feature and then Count (Got (1)) = Bad * Block, "prediction stops the reader");
         Check_Diagnostic (R.Diagnostics, DG.Aac_Unsupported, "prediction");
         R.Read (B, 10, S);
         Check_Status (S, Unsupported_Feature, "it stays stopped");
         R.Seek (0, S);
         Check_Status (S, Unsupported_Feature, "a seek does not restart it");
      end;
   end Damage;

   procedure Bounds_And_Sources (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Stream : constant Byte_Array := Stereo_Stream;
      Blocks : constant F.Packet_Vectors.Vector := F.Blocks_Of_ADTS (Stream);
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
         Setup (Dec, ASC (4, 2), S, Diags, Bounds => Bounds);
         Check_Status (S, Over_Limit, What & ": the decoder");
      end Expect;
   begin
      Expect ((Default with delta Max_Channels => 1), "Max_Channels");
      Expect ((Default with delta Max_Sample_Rate => 44_099), "Max_Sample_Rate");
      Expect ((Default with delta Max_Block_Frames => 1_023), "Max_Block_Frames");
      Expect ((Default with delta Max_Decoder_Memory => 10_000), "Max_Decoder_Memory");
      declare
         Dec   : Audiolib.Decoders.Decoder;
         B     : Audiolib.Buffers.Buffer;
         S     : Status_Code;
         Diags : DG.Diagnostic_List;
      begin
         Setup (Dec, ASC (4, 2), S, Diags, Bounds => (Default with delta Max_Packet_Bytes => 50));
         Dec.Decode (Blocks (10), B, S);
         Check_Status (S, Over_Limit, "Max_Packet_Bytes");
      end;
      --  A source that fails at each of its calls.
      declare
         Failed : Natural := 0;
      begin
         for Call in 1 .. 12 loop
            declare
               Source : aliased Scripted_Source (Stream'Length);
               R      : Audiolib.Readers.Reader;
               Got    : Channel_Floats;
               S      : Status_Code;
               Diags  : DG.Diagnostic_List;
            begin
               Source.Data := Stream;
               Source.Fail_At_Call := Call;
               R.Open (Source'Unchecked_Access, S);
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
         Check (Failed >= 3, "the source failed in" & Failed'Image & " runs");
      end;
   end Bounds_And_Sources;

   procedure Mutations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Seed : Unsigned_64 := 16#AAC#;

      function Next (Limit : Positive) return Natural is
      begin
         Seed := Seed xor Shift_Left (Seed, 13);
         Seed := Seed xor Shift_Right (Seed, 7);
         Seed := Seed xor Shift_Left (Seed, 17);
         return Natural (Shift_Right (Seed, 11) mod Unsigned_64 (Limit));
      end Next;

      procedure Damage_Bytes (Data : in out Byte_Array; Times : Positive) is
      begin
         for K in 1 .. Times loop
            declare
               P : constant Byte_Offset := Data'First + Byte_Offset (Next (Data'Length));
            begin
               Data (P) := (if Next (3) = 0 then Byte (Next (256)) else Data (P) xor Byte (2 ** Next (8)));
            end;
         end loop;
      end Damage_Bytes;

      Decoded, Refused : Natural := 0;
   begin
      for Item of AO.Cases loop
         declare
            Stream : constant Byte_Array := Load (Oracle_Directory & "/" & Item.Name.all & ".aac");
            Blocks : constant F.Packet_Vectors.Vector := F.Blocks_Of_ADTS (Stream);
            Number : constant Natural := Natural (Stream (3) mod 2) * 4 + Natural (Stream (4)) / 64;
         begin
            for Run in 1 .. 25 loop
               declare
                  Data  : Byte_Array := Stream;
                  Got   : Channel_Floats;
                  S     : Status_Code;
                  Diags : DG.Diagnostic_List;
                  Last  : constant Byte_Offset :=
                    (if Run mod 5 = 0 then Byte_Offset (1 + Next (Data'Length)) else Data'Last);
               begin
                  Damage_Bytes (Data, 1 + Next (20));
                  Decode (Data (1 .. Last), Got, S, Diags);
                  Check (S not in Ok | Invalid_State | Invalid_Argument,
                         "a mutated stream ends with a status: " & S'Image);
               end;
            end loop;
            if Number /= 0 then
               declare
                  Dec   : Audiolib.Decoders.Decoder;
                  B     : Audiolib.Buffers.Buffer;
                  S     : Status_Code;
                  Diags : DG.Diagnostic_List;
               begin
                  Setup (Dec, ASC (F.Rate_Index (Item.Rate), Number), S, Diags);
                  for Run in 1 .. 1_500 loop
                     declare
                        Packet : Byte_Array := Blocks (Next (Natural (Blocks.Length)));
                     begin
                        Damage_Bytes (Packet, 1 + Next (4));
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
            end if;
         end;
      end loop;
      --  Prediction and coupling channels.
      for Name of String_Array'[new String'("am05_16"), new String'("al07_44"), new String'("am02_44"),
                                new String'("ap02_48"), new String'("as17_48")]
      loop
         declare
            Packets : constant F.Packet_Vectors.Vector :=
              F.Packets_Of_MP4 (Load (Conformance_Directory & "/" & Name.all & ".mp4"));
            Dec     : Audiolib.Decoders.Decoder;
            B       : Audiolib.Buffers.Buffer;
            S       : Status_Code;
            Diags   : DG.Diagnostic_List;
         begin
            Setup (Dec, Packets (0), S, Diags);
            Check_Status (S, Ok, Name.all & " configures");
            for Run in 1 .. 1_000 loop
               declare
                  Packet : Byte_Array := Packets (1 + Next (Natural (Packets.Length) - 1));
               begin
                  Damage_Bytes (Packet, 1 + Next (3));
                  Dec.Decode (Packet, B, S);
                  Check (S in Ok | Malformed | Truncated | Unsupported_Feature,
                         Name.all & ", a mutated packet: " & S'Image);
                  Check (S /= Ok or else (for all N in 0 .. B.Frames - 1 => B.Float_Sample (1, N)'Valid),
                         "finite samples");
               end;
            end loop;
         end;
      end loop;
      Check (Decoded > 100 and then Refused > 100, "both outcomes occur:" & Decoded'Image & Refused'Image);
   end Mutations;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Configurations'Access, "M6-01 AAC configurations: rates, layouts, profiles, variants");
      Register_Routine (T, Conformance'Access, "M6-02 ISO/IEC 14496-26 streams equal the reference waveforms");
      Register_Routine (T, Noise'Access, "M6-02 noise substitution has the reference level");
      Register_Routine (T, Oracle_Cases'Access, "M6-03 ADTS streams equal the oracle, mono to 7.1");
      Register_Routine (T, Compact_Frames'Access, "M6-02 blocks of 960 sample frames equal the oracle");
      Register_Routine (T, Framing'Access, "M6-03 ADTS framing: blocks per frame, checksums, tags, lost sync");
      Register_Routine (T, Seeks'Access, "M6-04 ADTS seeks give exactly the samples of the linear decode");
      Register_Routine (T, Packets'Access, "M6-05 mp4a and A_AAC packets decode as the ADTS stream");
      Register_Routine (T, Bad_Blocks'Access, "M6-06 malformed and unsupported AAC blocks are refused");
      Register_Routine (T, Damage'Access, "M6-06 a damaged ADTS block becomes silence of its length");
      Register_Routine (T, Bounds_And_Sources'Access, "M6-06 AAC limits and failing sources");
      Register_Routine (T, Mutations'Access, "M6-06 mutated AAC streams and packets never raise");
   end Register_Tests;

end Audiolib.Testing.Test_AAC;
