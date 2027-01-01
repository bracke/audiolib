with Ada.Directories;
with GNAT.SHA256;
with Interfaces;
with Audiolib.Buffers;
with Audiolib.Decoders;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Limits;
with Audiolib.Readers;
with Audiolib.Testing.Support;
with Audiolib_Fixtures.External;
with Audiolib_Fixtures.MLP;

package body Audiolib.Testing.Test_MLP is

   use Audiolib.Testing.Support;
   use Interfaces;
   use type Audiolib.Descriptions.Speaker_Position;
   use type Audiolib.Descriptions.Sample_Kind;
   use type Byte;
   use type Byte_Array;
   use type Byte_Offset;

   package Coded renames Audiolib_Fixtures.MLP;
   package DG renames Audiolib.Diagnostics;
   package X renames Audiolib_Fixtures.External;

   Default : Audiolib.Limits.Limits renames Audiolib.Limits.Default;

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M20 MLP and Dolby TrueHD"));

   function In_Tests (Path : String) return String is
     (if Ada.Directories.Exists (Path) then Path else Path (Path'First + 6 .. Path'Last));

   function Directory return String is (In_Tests ("tests/fixtures/external/" & X.Lossless_Directory));

   --  The bytes of the unit at First, as its header says.
   function Unit_Bytes (Data : Byte_Array; First : Byte_Offset) return Byte_Offset is
     (2 * (Byte_Offset (Data (First) and 15) * 256 + Byte_Offset (Data (First + 1))));

   --  Whether the unit at First begins with a major sync.
   function Is_Major (Data : Byte_Array; First : Byte_Offset) return Boolean is
     (Data (First + 4) = 16#F8# and then Data (First + 5) = 16#72# and then Data (First + 6) = 16#6F#);

   --  The place of unit Number (0 ..) of a stream.
   function Place (Data : Byte_Array; Number : Natural) return Byte_Offset is
   begin
      return Result : Byte_Offset := Data'First do
         for K in 1 .. Number loop
            Result := Result + Unit_Bytes (Data, Result);
         end loop;
      end return;
   end Place;

   --  The whole sound, so that parts of it can be compared: the samples of frame F are at Channels * F.
   type Sample_Array is array (Natural range <>) of Integer_32;
   type Sound_Access is access Sample_Array;

   procedure Add (Sound : Sound_Access; Done : in out Natural; B : Audiolib.Buffers.Buffer) is
   begin
      for N in 0 .. B.Frames - 1 loop
         for C in 1 .. B.Channels loop
            Sound (Done) := Integer_32 (B.Integer_Sample (C, N));
            Done := Done + 1;
         end loop;
      end loop;
   end Add;

   --  Whether the frames of B are those of Sound from First on.
   function Same (B : Audiolib.Buffers.Buffer; Sound : Sound_Access; First : Natural) return Boolean is
     (B.Channels * (First + B.Frames) <= Sound'Length
      and then (for all N in 0 .. B.Frames - 1 =>
                  (for all C in 1 .. B.Channels =>
                     Integer_32 (B.Integer_Sample (C, N)) = Sound (B.Channels * (First + N) + C - 1))));

   function Silent (B : Audiolib.Buffers.Buffer) return Boolean is
     (for all N in 0 .. B.Frames - 1 =>
        (for all C in 1 .. B.Channels => Integer (B.Integer_Sample (C, N)) = 0));

   --  The digest of a sound as signed 32-bit little-endian numbers.
   function Digest (Sound : Sound_Access; Bits : Positive) return String is
      Context : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
      Data    : Byte_Array (0 .. 4_095);
      Last    : Byte_Offset := -1;
      Word    : Unsigned_32;
   begin
      for Value of Sound.all loop
         Word := Shift_Left (Unsigned_32'Mod (Value), 32 - Bits);
         for K in 0 .. 3 loop
            Last := Last + 1;
            Data (Last) := Byte (Shift_Right (Word, 8 * K) and 255);
         end loop;
         if Last = Data'Last then
            GNAT.SHA256.Update (Context, Data);
            Last := -1;
         end if;
      end loop;
      GNAT.SHA256.Update (Context, Data (0 .. Last));
      return GNAT.SHA256.Digest (Context);
   end Digest;

   ------------------------------------------------------------------------------------------------------------
   --  M20-01

   procedure Random_Streams (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S      : Status_Code;
      B      : Audiolib.Buffers.Buffer;
      R      : Audiolib.Readers.Reader;
      D      : Audiolib.Decoders.Decoder;
      Config : Audiolib.Decoders.Configuration;
      Diags  : DG.Diagnostic_List;
   begin
      for Item of Coded.Cases when Patented or else not Item.Item.TrueHD loop
         declare
            Shape  : Coded.Shape renames Item.Item;
            File   : constant Byte_Array := Coded.Stream (Shape, Item.Seed, Item.Units);
            Frames : constant Positive := Coded.Frames (Shape, Item.Units);
            Unit   : constant Positive := Coded.Unit_Frames (Shape);
            Codec  : constant Codec_Id := (if Shape.TrueHD then TrueHD else MLP);
            Sound  : constant Sound_Access := new Sample_Array (0 .. Frames * Shape.Channels - 1);
            Done   : Natural := 0;
            Step   : Positive := 1;
            From   : Byte_Offset;
            First  : Natural;
            Many   : Positive;
            Until_Byte : Byte_Offset;
         begin
            Check (GNAT.SHA256.Digest (File) = Item.Digest.all, Item.Name.all & ": the file FFmpeg decoded, not "
                   & GNAT.SHA256.Digest (File));
            R.Open_Memory (File, S);
            Check_Status (S, Ok, Item.Name.all);
            Check (R.Description.Container = MLP_Stream and then R.Description.Codec = Codec
                   and then R.Description.Total_Known and then R.Description.Seekable
                   and then R.Description.Total_Frames = Frame_Count (Frames)
                   and then R.Description.Sample_Rate = Coded.Rate (Shape)
                   and then R.Description.Channels = Shape.Channels
                   and then R.Description.Kind = Audiolib.Descriptions.Integer_Samples
                   and then R.Description.Bits_Per_Sample = Coded.Bits (Shape),
                   Item.Name.all & ": the description," & R.Description.Total_Frames'Image);
            loop
               R.Read (B, Step, S);
               exit when S = End_Of_Stream;
               Check (S = Ok and then B.Frames in 1 .. Step, Item.Name.all & ": reads " & S'Image);
               Add (Sound, Done, B);
               Step := Step mod 300 + 7;
            end loop;
            Check (Done = Sound'Length, Item.Name.all & ": the length");
            Check (Digest (Sound, Coded.Bits (Shape)) = Item.Sound.all, Item.Name.all & ": the samples of FFmpeg");
            --  Every seek gives what reading gave.
            for K in 0 .. 25 loop
               First := (K * 7_919) mod Frames;
               R.Seek (Frame_Count (First), S);
               Check (S = Ok and then R.Position = Frame_Count (First), Item.Name.all & ": a seek");
               R.Read (B, 90, S);
               Check (S = Ok and then Same (B, Sound, First), Item.Name.all & ": after a seek to" & First'Image);
            end loop;
            R.Seek (Frame_Count (Frames), S);
            R.Read (B, 1, S);
            Check_Status (S, End_Of_Stream, Item.Name.all & ": the end");
            R.Seek (Frame_Count (Frames) + 1, S);
            Check_Status (S, Invalid_Argument, Item.Name.all & ": behind the end");

            --  The units as the packets of a container, one or several at a time, first with and then without the
            --  first unit as the setup.
            for Round in 1 .. 2 loop
               Audiolib.Decoders.From_Container
                 ((if Shape.TrueHD then "A_TRUEHD" else "A_MLP"),
                  (if Round = 1 then File (0 .. Unit_Bytes (File, 0) - 1) else [1 .. 0 => 0]), Coded.Rate (Shape),
                  Shape.Channels, Coded.Bits (Shape), Config, Diags, S);
               Check (S = Ok and then Config.Codec = Codec, Item.Name.all & ": the identifier");
               D.Configure (Config, S);
               Check (S = Ok and then D.Description.Bits_Per_Sample = Coded.Bits (Shape)
                      and then D.Description.Channels = Shape.Channels
                      and then D.Description.Sample_Rate = Coded.Rate (Shape), Item.Name.all & ": packets");
               From := 0;
               First := 0;
               Many := 1;
               while From < File'Length loop
                  Until_Byte := From;
                  for K in 1 .. Many loop
                     exit when Until_Byte >= File'Length;
                     Until_Byte := Until_Byte + Unit_Bytes (File, Until_Byte);
                  end loop;
                  D.Decode (File (From .. Until_Byte - 1), B, S);
                  Check (S = Ok and then Same (B, Sound, First), Item.Name.all & ": packets from" & First'Image);
                  First := First + B.Frames;
                  From := Until_Byte;
                  Many := Many mod 5 + 1;
               end loop;
               Check (First = Frames, Item.Name.all & ": the length of the packets");
            end loop;
            --  After a reset there is silence up to the next major sync, unit for unit.
            D.Reset;
            for K in 3 .. Coded.Interval loop
               From := Place (File, K);
               D.Decode (File (From .. From + Unit_Bytes (File, From) - 1), B, S);
               Check (S = Ok and then B.Frames = (if K = Item.Units - 1 then B.Frames else Unit)
                      and then (if Is_Major (File, From) then Same (B, Sound, K * Unit) else Silent (B)),
                      Item.Name.all & ": after a reset," & K'Image);
            end loop;
         end;
      end loop;
   end Random_Streams;

   ------------------------------------------------------------------------------------------------------------
   --  M20-02

   type Sample_Info is record
      Name     : String_Access;
      Codec    : Codec_Id;
      Rate     : Positive;
      Channels : Positive;
      Bits     : Positive;
      Frames   : Positive;
      Digest   : String_Access;
   end record;

   Samples : constant array (Positive range <>) of Sample_Info :=
     [(new String'("lossless-audio/luckynight-partial.mlp"), MLP, 44_100, 2, 16, 358_680,
       new String'("0431efca4ee34f49edab1aacb1439d271b3921faeb54d9c71d589b89a0b10f16")),
      (new String'("lossless-audio/truehd_5.1.raw"), TrueHD, 48_000, 6, 24, 136_400,
       new String'("45f9d18a64d882b85be47a353dc7089fd5443839d2f32adaadcac2f653788108")),
      (new String'("truehd/atmos.thd"), TrueHD, 48_000, 8, 24, 5_120,
       new String'("6e5a86928e5ed38cf1fa32227eb7aa21c68a03e9d9ae0cb6dafe2f15812631a7")),
      (new String'("truehd/ticket-1726-monocut.thd"), TrueHD, 48_000, 1, 24, 32_200,
       new String'("a6132f56533d3c1275d1f4aeea45bc3fc252f47fd7a840991576b4c382024087")),
      (new String'("truehd/spdifenc-branch-padding.thd"), TrueHD, 48_000, 2, 24, 1_600,
       new String'("59ec91dcb7dc65b5f928091cb0e25c26729a0a4453ebe7d8244fc1ceae7d9712"))];

   procedure Public_Samples (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S   : Status_Code;
      B   : Audiolib.Buffers.Buffer;
      R   : Audiolib.Readers.Reader;
      Bad : constant String := X.Mismatches (Directory, X.Lossless_Files);
   begin
      Check (Bad = "", "the samples, fetched by fetch_vectors, are missing or differ: " & Bad);
      for Item of Samples when Patented or else Item.Codec = MLP loop
         declare
            Sound : constant Sound_Access := new Sample_Array (0 .. Item.Frames * Item.Channels - 1);
            Done  : Natural := 0;
            First : Natural;
         begin
            R.Open_File (Directory & "/" & Item.Name.all, S);
            Check_Status (S, Ok, Item.Name.all);
            Check (R.Description.Codec = Item.Codec and then R.Description.Channels = Item.Channels
                   and then R.Description.Bits_Per_Sample = Item.Bits
                   and then R.Description.Sample_Rate = Item.Rate
                   and then R.Description.Total_Frames = Frame_Count (Item.Frames),
                   Item.Name.all & ": the description," & R.Description.Total_Frames'Image);
            loop
               R.Read (B, 4_096, S);
               exit when S /= Ok;
               Add (Sound, Done, B);
               Check (not DG.Contains (R.Diagnostics, DG.Mlp_Check_Failed)
                      and then not DG.Contains (R.Diagnostics, DG.Mlp_Bad_Unit),
                      Item.Name.all & ": the encoder's checksums agree");
            end loop;
            Check (S = End_Of_Stream and then Done = Sound'Length, Item.Name.all & ": the length " & S'Image);
            Check (Digest (Sound, Item.Bits) = Item.Digest.all, Item.Name.all & ": the samples of FFmpeg");
            for K in 1 .. 12 loop
               First := (K * 104_729) mod Item.Frames;
               R.Seek (Frame_Count (First), S);
               R.Read (B, 200, S);
               Check (S = Ok and then Same (B, Sound, First), Item.Name.all & ": after a seek to" & First'Image);
            end loop;
         end;
      end loop;
      if not Patented then
         return;
      end if;
      R.Open_File (Directory & "/truehd/atmos.thd", S);
      Check (S = Ok and then R.Description.Positions (1) = Audiolib.Descriptions.Front_Left
             and then R.Description.Positions (4) = Audiolib.Descriptions.Low_Frequency
             and then (for all K in 1 .. 8 => R.Description.Positions (K) /= Audiolib.Descriptions.Unassigned),
             "the loudspeakers of 7.1");
   end Public_Samples;

   ------------------------------------------------------------------------------------------------------------
   --  M20-03

   function Changed (Data : Byte_Array; Offset : Byte_Offset; Mask : Byte) return Byte_Array is
      Result : Byte_Array := Data;
   begin
      Result (Result'First + Offset) := Result (Result'First + Offset) xor Mask;
      return Result;
   end Changed;

   procedure Damage (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S      : Status_Code;
      B      : Audiolib.Buffers.Buffer;
      R      : Audiolib.Readers.Reader;
      D      : Audiolib.Decoders.Decoder;
      Config : Audiolib.Decoders.Configuration;
      Diags  : DG.Diagnostic_List;

      --  6 channels of 2 substreams, 40 samples a unit, 24 units.
      Shape  : constant Coded.Shape :=
        (TrueHD => Patented, Map => 16#0F#, Arrangement => 12, Channels => 6, Substreams => 2, others => <>);
      Id     : constant String := (if Patented then "A_TRUEHD" else "A_MLP");
      File   : constant Byte_Array := Coded.Stream (Shape, 77, 24);
      Frames : constant Positive := Coded.Frames (Shape, 24);
      Sound  : constant Sound_Access := new Sample_Array (0 .. 6 * Frames - 1);

      Seen   : DG.Diagnostic_List;

      --  Read a stream of this length, and collect in Seen what reading it reports.
      procedure Read_Whole (Data : Byte_Array; Into : Sound_Access; Message : String) is
         Done : Natural := 0;
      begin
         Seen := DG.Empty;
         R.Open_Memory (Data, S);
         Check_Status (S, Ok, Message);
         Check (R.Description.Total_Frames = Frame_Count (Frames), Message & ": the length"
                & R.Description.Total_Frames'Image);
         loop
            R.Read (B, 500, S);
            exit when S /= Ok;
            Add (Into, Done, B);
            for K in 1 .. R.Diagnostics.Count loop
               DG.Add (Seen, R.Diagnostics.Items (K));
            end loop;
         end loop;
         Check (S = End_Of_Stream and then Done = Into'Length, Message & ": reads to the end, " & S'Image);
      end Read_Whole;

      --  Whether units First .. Last - 1 are silent in Got and all others as they should be.
      function Lost (Got : Sound_Access; First, Last : Natural) return Boolean is
        (for all K in Got'Range => Got (K) = (if K / 240 in First .. Last - 1 then 0 else Sound (K)));

      procedure Refused (Data : Byte_Array; Want : Status_Code; Code : DG.Diagnostic_Code; Message : String) is
      begin
         R.Open_Memory (Data, S);
         Check_Status (S, Want, Message);
         Check_Diagnostic (R.Diagnostics, Code, Message);
      end Refused;
   begin
      Read_Whole (File, Sound, "the sound");
      --  The checksums over the sound are not real in these streams.
      Check_Diagnostic (Seen, DG.Mlp_Check_Failed, "a checksum over the sound");
      --  Damage in the sound of a unit costs it and those up to the next major sync, but no time.
      for Number in 1 .. 7 loop
         declare
            Got : constant Sound_Access := new Sample_Array (Sound'Range);
         begin
            Read_Whole (Changed (File, Place (File, Number) + 60, 16#10#), Got, "damage in unit" & Number'Image);
            Check (Lost (Got, Number, 8), "damage in unit" & Number'Image & " is silent up to the next major sync");
            Check_Diagnostic (Seen, DG.Mlp_Bad_Unit, "damage in a unit");
         end;
      end loop;
      --  A damaged header of a unit is recognised by the one behind it.
      declare
         Got : constant Sound_Access := new Sample_Array (Sound'Range);
      begin
         Read_Whole (Changed (File, Place (File, 10) + 5, 16#40#), Got, "a damaged header");
         Check (Lost (Got, 10, 16), "a damaged header costs the units up to the next major sync");
      end;
      --  Foreign bytes between units are skipped.
      declare
         Cut  : constant Byte_Offset := Place (File, 16);
         Junk : constant Byte_Array := [1 .. 333 => 16#55#];
      begin
         R.Open_Memory (File (0 .. Cut - 1) & Junk & File (Cut .. File'Last), S);
         Check (S = Ok and then R.Description.Total_Frames = Frame_Count (Frames), "bytes between units");
         Check_Diagnostic (R.Diagnostics, DG.Mlp_Lost_Sync, "bytes between units");
         R.Seek (16 * 40, S);
         R.Read (B, 40, S);
         Check (S = Ok and then Same (B, Sound, 16 * 40), "the unit behind them");
      end;
      R.Open_Memory (File (0 .. File'Last - 30), S);
      Check (S = Ok and then R.Description.Total_Frames = Frame_Count (Frames - 40), "a cut file");
      Check_Diagnostic (R.Diagnostics, DG.Mlp_Truncated_Unit, "a cut file");
      Refused (File (0 .. 200), Truncated, DG.Mlp_Bad_Configuration, "less than a unit");
      Refused (Changed (File, 8, 16#50#), Malformed, DG.Mlp_Bad_Configuration, "a damaged major sync");
      Refused (Coded.Stream ((Shape with delta Rate_Code => 3), 1, 2), Unsupported_Feature, DG.Mlp_Unsupported,
               "a rate of 384 kHz");

      --  The limits.
      R.Open_Memory (File, S, (Default with delta Max_Channels => 5));
      Check_Status (S, Over_Limit, "Max_Channels");
      R.Open_Memory (File, S, (Default with delta Max_Sample_Rate => 47_999));
      Check_Status (S, Over_Limit, "Max_Sample_Rate");
      R.Open_Memory (File, S, (Default with delta Max_Decoder_Memory => 4_096));
      Check_Status (S, Over_Limit, "Max_Decoder_Memory");

      --  Packets.
      Audiolib.Decoders.From_Container (Id, [1 .. 0 => 0], 32_000, 2, 0, Config, Diags, S);
      Check_Status (S, Invalid_Argument, "a rate that TrueHD does not have");
      Audiolib.Decoders.From_Container (Id, [1 .. 0 => 0], 48_000, 9, 0, Config, Diags, S);
      Check_Status (S, Invalid_Argument, "nine channels");
      Audiolib.Decoders.From_Container ((if Patented then "mlpa" else Id), [1 .. 0 => 0], 48_000, 6, 0, Config,
                                        Diags, S);
      Check (S = Ok and then Config.Codec = (if Patented then TrueHD else MLP), "TrueHD in MP4");
      D.Configure (Config, S, (Default with delta Max_Block_Frames => 79));
      Check_Status (S, Ok, "the packets");
      declare
         Third : constant Byte_Offset := Place (File, 2);
         Next  : constant Byte_Offset := Place (File, 3);
      begin
         D.Decode (File (0 .. Third - 1), B, S);
         Check_Status (S, Over_Limit, "Max_Block_Frames");
         D.Decode (File (0 .. Place (File, 1) - 1), B, S);
         Check (S = Ok and then Same (B, Sound, 0), "the first unit");
         D.Decode (File (Place (File, 1) .. Third - 2), B, S);
         Check_Status (S, Truncated, "a cut packet");
         D.Decode (File (Third .. Next - 1), B, S);
         Check (S = Ok and then B.Frames = 40 and then Silent (B), "waits for a major sync after damage");
         D.Decode (Changed (File (0 .. Third - 1), Place (File, 1) + 60, 1), B, S);
         Check (S = Over_Limit, "two units again");
         D.Decode ([1 .. 20 => 0], B, S);
         Check_Status (S, Malformed, "no unit");
      end;
      --  Fewer bits than the 24 that are assumed when the container says nothing.
      declare
         Plain_Shape : constant Coded.Shape :=
           (TrueHD => False, Arrangement => 12, Channels => 6, Substreams => 2, Depth => 0, others => <>);
         Narrow : constant Byte_Array := Coded.Stream (Plain_Shape, 5, 8);
         Plain  : Audiolib.Buffers.Buffer;
         Unit   : constant Byte_Offset := Unit_Bytes (Narrow, 0);
      begin
         R.Open_Memory (Narrow, S);
         Check (S = Ok and then R.Description.Bits_Per_Sample = 16, "a stream of 16 bits");
         R.Read (Plain, 40, S);
         Check_Status (S, Ok, "its samples");
         Audiolib.Decoders.From_Container
           ("A_MLP", [1 .. 0 => 0], Coded.Rate (Plain_Shape), Plain_Shape.Channels, 0, Config, Diags, S);
         D.Configure (Config, S);
         Check (S = Ok and then D.Description.Bits_Per_Sample = 24, "24 bits are assumed");
         D.Decode (Narrow (0 .. Unit - 1), B, S);
         Check (S = Ok and then B.Frames = Plain.Frames
                and then (for all C in 1 .. B.Channels =>
                            (for all N in 0 .. B.Frames - 1 =>
                               Integer (B.Integer_Sample (C, N)) = 256 * Integer (Plain.Integer_Sample (C, N)))),
                "16 bits are the upper ones of 24: " & S'Image);
         Audiolib.Decoders.From_Container
           ("A_MLP", [1 .. 0 => 0], Coded.Rate (Plain_Shape), Plain_Shape.Channels, 20, Config, Diags, S);
         D.Configure (Config, S);
         D.Decode (Narrow (0 .. Unit - 1), B, S);
         Check_Status (S, Unsupported_Feature, "other bits than described");
      end;
      --  Another stream than described.
      Audiolib.Decoders.From_Container (Id, [1 .. 0 => 0], 48_000, 2, 0, Config, Diags, S);
      D.Configure (Config, S);
      D.Decode (File (0 .. Place (File, 1) - 1), B, S);
      Check_Status (S, Unsupported_Feature, "other channels than described");
      declare
         Other : constant Byte_Array := Coded.Stream ((Shape with delta Rate_Code => 1), 5, 8);
         Total : Natural := 0;
      begin
         R.Open_Memory (File & Other, S);
         Check_Status (S, Ok, "a stream that changes");
         loop
            R.Read (B, 500, S);
            exit when S /= Ok;
            Total := Total + B.Frames;
         end loop;
         Check (S = Unsupported_Feature and then Total = Frames, "stops where the rate changes: " & S'Image);
      end;
   end Damage;

   ------------------------------------------------------------------------------------------------------------
   --  M20-04

   procedure Mutations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Random : Unsigned_64 := 16#1234_5678_9ABC_DEF1#;

      function Next (Limit : Positive) return Natural is
      begin
         Random := Random xor Shift_Left (Random, 13);
         Random := Random xor Shift_Right (Random, 7);
         Random := Random xor Shift_Left (Random, 17);
         return Natural (Shift_Right (Random, 11) mod Unsigned_64 (Limit));
      end Next;

      R      : Audiolib.Readers.Reader;
      D      : Audiolib.Decoders.Decoder;
      Config : Audiolib.Decoders.Configuration;
      Diags  : DG.Diagnostic_List;
      B      : Audiolib.Buffers.Buffer;
      S      : Status_Code;
   begin
      for Item of Coded.Cases when Patented or else not Item.Item.TrueHD loop
         declare
            --  Without checksums the damage reaches the decoder.
            Original : constant Byte_Array :=
              Coded.Stream ((Item.Item with delta Checked => False), Item.Seed, 9);
         begin
            for Round in 1 .. 60 loop
               declare
                  Data  : Byte_Array := Original;
                  From  : Byte_Offset;
                  Bytes : Byte_Offset;
               begin
                  for K in 0 .. Next (4) loop
                     Data (Byte_Offset (Next (if Round mod 3 = 0 then 120 else Data'Length))) := Byte (Next (256));
                  end loop;
                  R.Open_Memory (Data (0 .. (if Round mod 5 = 0 then Byte_Offset (Next (Data'Length))
                                             else Data'Last)), S);
                  if S = Ok then
                     for K in 1 .. 6 loop
                        R.Read (B, 1 + Next (500), S);
                        exit when S = End_Of_Stream;
                        if K mod 3 = 0 then
                           R.Seek (Frame_Count (Next (600)), S);
                        end if;
                     end loop;
                  end if;
                  Audiolib.Decoders.From_Container
                    ((if Item.Item.TrueHD then "A_TRUEHD" else "A_MLP"), Original (0 .. Unit_Bytes (Original, 0) - 1),
                     0, 0, 0, Config, Diags, S);
                  D.Configure (Config, S);
                  Check_Status (S, Ok, "the intact setup");
                  From := 0;
                  while From < Original'Length loop
                     Bytes := Unit_Bytes (Original, From);
                     D.Decode (Data (From .. From + Bytes - 1), B, S);
                     Check (S in Ok | Malformed | Truncated | Unsupported_Feature | Over_Limit,
                            "a mutated unit gives " & S'Image);
                     From := From + Bytes;
                  end loop;
               end;
            end loop;
         end;
      end loop;
   end Mutations;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Random_Streams'Access, "M20-01 random MLP and TrueHD streams equal FFmpeg, with every seek");
      Register_Routine (T, Public_Samples'Access, "M20-02 the public MLP and TrueHD samples equal FFmpeg's");
      Register_Routine (T, Damage'Access, "M20-03 damage, limits, packets and streams that change");
      Register_Routine (T, Mutations'Access, "M20-04 mutated streams never raise");
   end Register_Tests;

end Audiolib.Testing.Test_MLP;
