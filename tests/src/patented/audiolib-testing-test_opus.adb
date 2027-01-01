with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Numerics.Long_Elementary_Functions;
with Ada.Streams.Stream_IO;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada.Unchecked_Conversion;
with GNAT.SHA256;
with Interfaces;
with Audiolib.Buffers;
with Audiolib.Decoders;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Internal.Opus.Elementary;
with Audiolib.Internal.Opus.Multistream;
with Audiolib.Internal.Opus.Packets;
with Audiolib.Internal.Opus.Ranges;
with Audiolib.Limits;
with Audiolib.Readers;
with Audiolib.Testing.Opus_Compare;
with Audiolib.Testing.Support;
with Audiolib_Fixtures.External;
with Audiolib_Fixtures.Ogg;
with Audiolib_Fixtures.Opus_Oracle;

package body Audiolib.Testing.Test_Opus is

   use Audiolib.Testing.Support;
   use Ada.Numerics.Long_Elementary_Functions;
   use Interfaces;
   use type Byte;
   use type Byte_Offset;
   use type Byte_Array;
   use type Audiolib.Internal.Opus.Packets.Frame_Bounds;
   use type Audiolib.Descriptions.Speaker_Position;
   use type Audiolib.Descriptions.Position_Array;
   use type Audiolib.Descriptions.Sample_Kind;
   use type Audiolib.Internal.Opus.Packets.Violation;
   use type Audiolib.Internal.Opus.Packets.Mode_Kind;
   use type Audiolib.Internal.Opus.Packets.Bandwidth_Kind;
   use type Audiolib.Internal.Opus.Elementary.Decode_Status;

   package DG renames Audiolib.Diagnostics;
   package Desc renames Audiolib.Descriptions;
   package P renames Audiolib.Internal.Opus.Packets;
   package E renames Audiolib.Internal.Opus.Elementary;
   package MS renames Audiolib.Internal.Opus.Multistream;
   package RD renames Audiolib.Internal.Opus.Ranges;
   package OC renames Audiolib.Testing.Opus_Compare;
   package OO renames Audiolib_Fixtures.Opus_Oracle;
   package OG renames Audiolib_Fixtures.Ogg;
   package X renames Audiolib_Fixtures.External;

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M5 Opus"));

   type Natural_Array is array (Positive range <>) of Natural;

   --  The tolerance against libopus' float output: the two float decoders round differently.
   Tolerance : constant Long_Float := 2.0 ** (-14);

   package Float_Vectors is new Ada.Containers.Vectors (Natural, Long_Float);
   type Channel_Floats is array (1 .. 8) of Float_Vectors.Vector;

   function Count (Item : Float_Vectors.Vector) return Natural is (Natural (Float_Vectors.Length (Item)));

   function Image (X : Long_Float) return String is (Long_Float'Image (X));

   function In_Tests (Path : String) return String is
     (if Ada.Directories.Exists (Path) then Path else Path (Path'First + 6 .. Path'Last));

   function Oracle_Directory return String is (In_Tests (OO.Directory));

   function Vector_Directory return String is
     (In_Tests ("tests/fixtures/external/" & X.Opus_Directory) & "/opus_newvectors");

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

   function Bytes (List : Natural_Array) return Byte_Array is
     ([for K in 1 .. Byte_Offset (List'Length) => Byte (List (List'First + Natural (K) - 1) mod 256)]);

   function Image (N : Natural) return String is
     (declare Text : constant String := Natural'Image (N); begin Text (Text'First + 1 .. Text'Last));

   function Filler (Length : Natural; Value : Byte := 16#5A#) return Byte_Array is
     (Byte_Array'(1 .. Byte_Offset (Length) => Value));

   --  Read R to its end in blocks of Block frames.
   procedure Drain
     (R       : in out Audiolib.Readers.Reader;
      Block   : Positive;
      Samples : out Channel_Floats;
      Status  : out Status_Code;
      Limit   : Natural := Natural'Last)
   is
      B : Audiolib.Buffers.Buffer;
   begin
      loop
         R.Read (B, Block, Status);
         exit when Status /= Ok;
         for C in 1 .. B.Channels loop
            for N in 0 .. B.Frames - 1 loop
               Samples (C).Append (B.Float_Sample (C, N));
            end loop;
         end loop;
         exit when Count (Samples (1)) >= Limit;
      end loop;
   end Drain;

   procedure Decode
     (Data     : Byte_Array;
      Samples  : out Channel_Floats;
      Info     : out Desc.Description;
      Status   : out Status_Code;
      Block    : Positive := 4_096)
   is
      R : Audiolib.Readers.Reader;
   begin
      R.Open_Memory (Data, Status);
      Info := (others => <>);
      if Status = Ok then
         Info := R.Description;
         Drain (R, Block, Samples, Status);
      end if;
   end Decode;

   function Same_Samples (A, B : Channel_Floats; Channels : Positive; From : Natural := 0;
                          Within : Long_Float := 0.0) return Boolean is
     (Count (A (1)) + From = Count (B (1))
      and then (for all C in 1 .. Channels =>
                  (for all N in 0 .. Count (A (C)) - 1 =>
                     abs (A (C).Element (N) - B (C).Element (N + From)) <= Within)));

   ---------------------------------------------------------------------------------------------------------------
   --  M5-01

   procedure TOC_Table (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      SILK_Samples : constant array (0 .. 3) of Positive := [480, 960, 1_920, 2_880];
      CELT_Samples : constant array (0 .. 3) of Positive := [120, 240, 480, 960];
   begin
      for Config in 0 .. 31 loop
         for Stereo in Boolean loop
            for Code in 0 .. 3 loop
               declare
                  TOC  : constant Byte := Byte (Config * 8 + (if Stereo then 4 else 0) + Code);
                  Info : constant P.TOC_Info := P.Info (TOC);
                  Mode : constant P.Mode_Kind :=
                    (if Config <= 11 then P.SILK_Only elsif Config <= 15 then P.Hybrid else P.CELT_Only);
                  Band : constant P.Bandwidth_Kind :=
                    (case Config is
                        when 0 .. 3 | 16 .. 19 => P.Narrowband,
                        when 4 .. 7            => P.Mediumband,
                        when 8 .. 11 | 20 .. 23 => P.Wideband,
                        when 12 .. 13 | 24 .. 27 => P.Superwideband,
                        when others            => P.Fullband);
                  Samples : constant Positive :=
                    (if Config <= 11 then SILK_Samples (Config mod 4)
                     elsif Config <= 15 then (if Config mod 2 = 0 then 480 else 960)
                     else CELT_Samples (Config mod 4));
               begin
                  Check (Info.Config = Config and then Info.Mode = Mode and then Info.Bandwidth = Band
                         and then Info.Samples = Samples and then Info.Stereo = Stereo and then Info.Code = Code,
                         "TOC" & TOC'Image & " is configuration" & Config'Image & " of RFC 6716 table 2");
               end;
            end loop;
         end loop;
      end loop;
   end TOC_Table;

   procedure Framing (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R       : P.Packet_Info;
      Problem : P.Violation;

      procedure Expect (Data : Byte_Array; Self_Delimited : Boolean; Lengths : Natural_Array;
                        First : Natural; Packet_End : Natural; What : String) is
         Ok_Frames : Boolean := True;
         Pos       : Natural := First;
      begin
         P.Parse (Data, Self_Delimited, R, Problem);
         Check (Problem = P.None, What & " parses: " & Problem'Image);
         Check (R.Count = Lengths'Length, What & " frame count" & R.Count'Image);
         if Problem = P.None and then R.Count = Lengths'Length then
            for K in Lengths'Range loop
               Ok_Frames := Ok_Frames and then R.Frames (K - Lengths'First + 1) = (First => Pos, Length => Lengths (K));
               Pos := Pos + Lengths (K);
            end loop;
            Check (Ok_Frames, What & " frame bounds");
            Check (R.Packet_End = Packet_End, What & " ends at" & R.Packet_End'Image);
         end if;
      end Expect;

      F31 : constant := 31 * 8;  --  CELT FB 20 ms
      F16 : constant := 16 * 8;  --  CELT NB 2.5 ms
   begin
      Expect (Byte_Array'(1 => F31) & Filler (10), False, [10], 1, 11, "code 0");
      Expect (Byte_Array'(1 => F31 + 1) & Filler (10), False, [5, 5], 1, 11, "code 1");
      Expect (Bytes ([F31 + 2, 3]) & Filler (7), False, [3, 4], 2, 9, "code 2, one-byte length");
      Expect (Bytes ([F31 + 2, 252, 1]) & Filler (266), False, [256, 10], 3, 269, "code 2, two-byte length");
      Expect (Bytes ([F16 + 3, 3]) & Filler (9), False, [3, 3, 3], 2, 11, "code 3 CBR");
      Expect (Bytes ([F16 + 3, 128 + 3, 2, 4]) & Filler (11), False, [2, 4, 5], 4, 15, "code 3 VBR");
      Expect (Bytes ([F16 + 3, 64 + 2, 255, 3]) & Filler (8) & Filler (257, 0), False, [4, 4], 4, 12,
              "code 3 CBR with 257 padding bytes");
      Expect (Bytes ([F16 + 3, 128 + 64 + 2, 0, 1]) & Filler (5), False, [1, 4], 4, 9,
              "code 3 VBR with zero padding");
      Expect (Bytes ([F31, 5]) & Filler (5) & Filler (3, 1), True, [5], 2, 7, "self-delimited code 0");
      Expect (Bytes ([F31 + 1, 4]) & Filler (8) & Filler (2, 1), True, [4, 4], 2, 10, "self-delimited code 1");
      Expect (Bytes ([F31 + 2, 2, 3]) & Filler (5) & Filler (2, 1), True, [2, 3], 3, 8, "self-delimited code 2");
      Expect (Bytes ([F16 + 3, 128 + 2, 1, 3]) & Filler (4) & Filler (6, 1), True, [1, 3], 4, 8,
              "self-delimited code 3 VBR");
      Expect (Bytes ([F16 + 3, 48]) & Filler (48), False, [for K in 1 .. 48 => 1], 2, 50, "48 frames of 2.5 ms");
      Check (P.Samples (Bytes ([F16 + 3, 48]) & Filler (48)) = 5_760, "120 ms in samples");
      Check (P.Samples (Byte_Array'(1 => 0) & Filler (3)) = 480, "a 10 ms SILK packet in samples");
   end Framing;

   procedure Malformed_Packets (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R       : P.Packet_Info;
      Problem : P.Violation;
      F31     : constant := 31 * 8;
      F16     : constant := 16 * 8;
      F3      : constant := 3 * 8;   --  SILK NB 60 ms

      procedure Expect (Data : Byte_Array; Self_Delimited : Boolean; Want : P.Violation; What : String) is
      begin
         P.Parse (Data, Self_Delimited, R, Problem);
         Check (Problem = Want, What & ": " & Problem'Image & " instead of " & Want'Image);
         Check (Problem /= P.None
                or else (for all K in 1 .. R.Count => R.Frames (K).First + R.Frames (K).Length <= Data'Length),
                What & ": every frame lies inside the packet");
      end Expect;
   begin
      Expect (Filler (0), False, P.R1_Empty, "R1 an empty packet");
      Expect (Byte_Array'(1 => F31) & Filler (1_276), False, P.R2_Frame_Too_Long, "R2 a 1276-byte frame");
      Expect (Byte_Array'(1 => F31 + 1) & Filler (2_552), False, P.R2_Frame_Too_Long, "R2 two 1276-byte frames");
      Expect (Bytes ([F31 + 2, 1]) & Filler (1_300), False, P.R2_Frame_Too_Long, "R2 a code 2 second frame of 1299");
      --  Self-delimited code 2: the last frame's length counts against what is left after its own length
      --  field; 3 bytes of 3 left including that field is one too many.
      Expect (Bytes ([16 * 8 + 2, 1, 3]) & Filler (3), True, P.R7_VBR_Lengths, "self-delimited code 2 over by 1");
      Expect (Bytes ([16 * 8 + 2, 1, 2]) & Filler (3), True, P.None, "self-delimited code 2 that fits");
      Expect (Bytes ([16 * 8 + 3, 128 + 2, 1, 3]) & Filler (3), True, P.R7_VBR_Lengths,
              "self-delimited VBR code 3 over by 1");
      Expect (Byte_Array'(1 => F31 + 1) & Filler (9), False, P.R3_Odd_Code_1, "R3 an odd code 1 payload");
      Expect (Bytes ([F31 + 2, 50]) & Filler (5), False, P.R4_Code_2_Length, "R4 a code 2 length past the end");
      Expect (Byte_Array'(1 => F31 + 2), False, P.R4_Code_2_Length, "R4 a code 2 packet without its length");
      Expect (Bytes ([F31 + 2, 253]), False, P.R4_Code_2_Length, "R4 a cut two-byte length");
      Expect (Bytes ([F16 + 3, 0]), False, P.R5_Over_120_ms, "R5 a code 3 packet of no frames");
      Expect (Bytes ([F16 + 3, 49]) & Filler (49), False, P.R5_Over_120_ms, "R5 49 frames of 2.5 ms");
      Expect (Bytes ([F3 + 3, 3]) & Filler (3), False, P.R5_Over_120_ms, "R5 three 60 ms frames");
      Expect (Byte_Array'(1 => F16 + 3), False, P.R6_CBR_Length, "R6 a code 3 packet without its count");
      Expect (Bytes ([F16 + 3, 3]) & Filler (10), False, P.R6_CBR_Length, "R6 a CBR payload of 10 for 3 frames");
      Expect (Bytes ([F16 + 3, 128 + 2, 200]) & Filler (10), False, P.R7_VBR_Lengths, "R7 a VBR length past the end");
      Expect (Bytes ([F16 + 3, 128 + 3, 4, 4]) & Filler (6), False, P.R7_VBR_Lengths, "R7 VBR lengths over the data");
      Expect (Bytes ([F16 + 3, 64 + 1, 255]), False, P.Padding_Overflow, "padding that leaves the packet");
      Expect (Bytes ([F16 + 3, 64 + 1, 20]) & Filler (5), False, P.Padding_Overflow, "a padding length too large");
      Expect (Bytes ([F31, 9]) & Filler (5), True, P.R7_VBR_Lengths, "a self-delimited length past the end");
      Expect (Bytes ([F31 + 1, 5]) & Filler (6), True, P.R6_CBR_Length, "a self-delimited code 1 over the data");
   end Malformed_Packets;

   procedure Range_Decoder (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      D     : RD.Decoder;
      Data  : constant Byte_Array := Bytes ([16#12#, 16#34#, 16#56#, 16#78#, 16#9A#, 16#A5#]);
      Value : Unsigned_32;
   begin
      RD.Start (D, Data);
      Check (RD.Tell (D) = 1, "ec_tell is 1 after initialisation (RFC 6716 4.1.6)");
      Check (RD.Tell_Frac (D) = 8, "ec_tell_frac is 8 after initialisation");
      --  Raw bits come from the end of the frame, least significant bit first (4.1.4).
      Value := RD.Raw_Bits (D, 4);
      Check (Value = 16#5#, "the first raw bits are the low nibble of the last byte");
      Value := RD.Raw_Bits (D, 8);
      Check (Value = 16#AA#, "raw bits continue into the byte before");
      Check (RD.Tell (D) = 13, "raw bits count in ec_tell");
      Check (not RD.Error (D), "no error in range");
      --  Decoding past the end of the data reads zeros and flags nothing until the raw bits meet the range bits.
      for K in 1 .. 100 loop
         if RD.Bit_Log_P (D, 1) then
            null;
         end if;
      end loop;
      Check (RD.Tell (D) = 113, "each even-odds symbol costs one bit, beyond the data too");
      declare
         A, B  : RD.Decoder;
         Table : constant RD.Unsigned_8_Array := [128, 0];
         Same  : Boolean := True;
      begin
         --  An empty frame reads as zeros (4.1.1): decoding is defined and deterministic.
         RD.Start (A, Filler (0));
         RD.Start (B, Filler (0));
         for K in 1 .. 32 loop
            Same := Same and then RD.ICDF (A, Table, 8) = RD.ICDF (B, Table, 8);
         end loop;
         Check (Same and then RD.Final_Range (A) = RD.Final_Range (B), "an empty frame decodes deterministically");
         Check (RD.Tell (A) = 33, "32 symbols of probability 1/2 cost 32 bits");
      end;
   end Range_Decoder;

   ---------------------------------------------------------------------------------------------------------------
   --  M5-02

   function Big_Endian (Data : Byte_Array; At_Byte : Byte_Offset) return Unsigned_32 is
     (Shift_Left (Unsigned_32 (Data (At_Byte)), 24) or Shift_Left (Unsigned_32 (Data (At_Byte + 1)), 16)
      or Shift_Left (Unsigned_32 (Data (At_Byte + 2)), 8) or Unsigned_32 (Data (At_Byte + 3)));

   function S16 (Data : Byte_Array) return OC.Sample_Array is
     ([for I in 0 .. Data'Length / 2 - 1 =>
         Float ((declare
                    Raw : constant Natural :=
                      Natural (Data (Data'First + Byte_Offset (2 * I)))
                      + 256 * Natural (Data (Data'First + Byte_Offset (2 * I) + 1));
                 begin
                    (if Raw >= 32_768 then Raw - 65_536 else Raw)))]);

   --  Decode test vector Number as opus_demo does at 48 kHz with Channels; count final range mismatches and
   --  refused packets, and measure the quality against the reference decode.
   procedure Run_Vector
     (Number    : Positive;
      Channels  : E.Channel_Count;
      Packets   : out Natural;
      Mismatch  : out Natural;
      Refused   : out Natural;
      Quality   : out Long_Float;
      Same_Size : out Boolean)
   is
      Tag   : constant String := (if Number < 10 then "0" else "") & Image (Number);
      Base  : constant String := Vector_Directory & "/testvector" & Tag;
      Data  : constant Byte_Array := Load (Base & ".bit");
      Ref   : constant OC.Sample_Array := S16 (Load (Base & (if Channels = 2 then ".dec" else "m.dec")));
      Room  : constant Natural := Ref'Length / 2 * Channels + E.Max_Packet_Samples * 2;
      Test  : OC.Sample_Array (0 .. Room - 1) := [others => 0.0];
      Used  : Natural := 0;
      D     : E.Decoder;
      PCM   : E.Float_Array (0 .. 2 * E.Max_Packet_Samples - 1);
      Pos   : Byte_Offset := Data'First;
   begin
      Packets := 0;
      Mismatch := 0;
      Refused := 0;
      E.Initialize (D, Channels);
      while Pos + 7 <= Data'Last loop
         declare
            Length   : constant Natural := Natural (Big_Endian (Data, Pos));
            Expected : constant Unsigned_32 := Big_Endian (Data, Pos + 4);
            Samples  : Natural;
            Consumed : Natural;
            Status   : E.Decode_Status;
            Problem  : P.Violation;
         begin
            Pos := Pos + 8;
            Packets := Packets + 1;
            if Length = 0 then
               E.Conceal (D, PCM, E.Max_Packet_Samples, Samples);
            else
               E.Decode (D, Data (Pos .. Pos + Byte_Offset (Length) - 1), False, PCM, Samples, Consumed, Status,
                         Problem);
               if Status /= E.OK then
                  Refused := Refused + 1;
               end if;
            end if;
            Pos := Pos + Byte_Offset (Length);
            for I in 0 .. Samples * Channels - 1 loop
               if Used < Test'Length then
                  Test (Used) := Float'Max (-32_768.0, Float'Min (32_767.0, Float'Rounding (PCM (I) * 32_768.0)));
                  Used := Used + 1;
               end if;
            end loop;
            --  opus_demo compares the range of every packet after the first.
            if Packets > 1 and then E.Final_Range (D) /= Expected then
               Mismatch := Mismatch + 1;
            end if;
         end;
      end loop;
      if Channels = 2 then
         Same_Size := Used = Ref'Length;
         Quality := (if Same_Size then OC.Quality (Ref, Test (0 .. Used - 1), 2) else -1.0E9);
      else
         Same_Size := Used = Ref'Length / 2;
         Quality := (if Same_Size then OC.Quality (OC.Downmix (Ref), Test (0 .. Used - 1), 1) else -1.0E9);
      end if;
   end Run_Vector;

   procedure Vectors (Channels : E.Channel_Count) is
      Missing : constant String :=
        X.Mismatches (In_Tests ("tests/fixtures/external/" & X.Opus_Directory), X.Opus_Files);
   begin
      Check (Missing = "", "the RFC 8251 test vectors are present (fetch_vectors): " & Missing);
      if Missing /= "" then
         return;
      end if;
      for Number in 1 .. 12 loop
         declare
            Packets, Mismatch, Refused : Natural;
            Quality   : Long_Float;
            Same_Size : Boolean;
            What      : constant String := "test vector" & Number'Image & (if Channels = 2 then " stereo" else " mono");
         begin
            Run_Vector (Number, Channels, Packets, Mismatch, Refused, Quality, Same_Size);
            Check (Packets > 500, What & " packets");
            Check (Refused = 0, What & ":" & Refused'Image & " packets refused");
            Check (Mismatch = 0, What & ":" & Mismatch'Image & " final range mismatches of" & Packets'Image);
            Check (Same_Size, What & " has the length of the reference decode");
            Check (Quality >= 0.0, What & " passes opus_compare, quality" & Image (Quality));
            Check (Quality >= 90.0, What & " has the recommended quality above 90:" & Image (Quality));
         end;
      end loop;
   end Vectors;

   procedure Vectors_Stereo (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      Vectors (2);
   end Vectors_Stereo;

   procedure Vectors_Mono (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      Vectors (1);
   end Vectors_Mono;

   ---------------------------------------------------------------------------------------------------------------
   --  M5-03

   function To_Float is new Ada.Unchecked_Conversion (Unsigned_32, IEEE_Float_32);

   function F32 (Data : Byte_Array; Index : Natural) return Long_Float is
     (declare
        At_Byte : constant Byte_Offset := Data'First + Byte_Offset (4 * Index);
      begin
        Long_Float (To_Float (Unsigned_32 (Data (At_Byte)) or Shift_Left (Unsigned_32 (Data (At_Byte + 1)), 8)
                              or Shift_Left (Unsigned_32 (Data (At_Byte + 2)), 16)
                              or Shift_Left (Unsigned_32 (Data (At_Byte + 3)), 24))));

   --  The channel of the description written K-th in channel mask order (FFmpeg's order), or K.
   function Mask_Order (Info : Desc.Description; K : Positive) return Positive is
      Seen : Natural := 0;
   begin
      if (for some C in 1 .. Info.Channels => Info.Positions (C) in Desc.Mono | Desc.Unassigned) then
         return K;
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

   procedure Oracle_Cases (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for Item of OO.Cases loop
         declare
            Base : constant String := Oracle_Directory & "/" & Item.Name.all;
            Opus : constant Byte_Array := Load (Base & ".opus");
            PCM  : constant Byte_Array := Load (Base & ".f32");
            Got  : Channel_Floats;
            Info : Desc.Description;
            St   : Status_Code;
            Worst : Long_Float := 0.0;
         begin
            Check (GNAT.SHA256.Digest (Opus) = Item.Opus_Digest.all, Item.Name.all & " Opus digest");
            Check (GNAT.SHA256.Digest (PCM) = Item.PCM_Digest.all, Item.Name.all & " oracle digest");
            --  The name states the modes (TOC configurations 0 to 11 SILK, 12 to 15 hybrid, 16 to 31 CELT) the
            --  encoder chose for the first stream: all SILK, all CELT, or hybrid among them.
            declare
               Packets : constant OG.Page_Vectors.Vector := OG.Packets_Of (Opus, OG.First_Serial (Opus));
               SILK, Hybrid, CELT : Natural := 0;
               function Has (Word : String) return Boolean is (Ada.Strings.Fixed.Index (Item.Name.all, Word) > 0);
            begin
               for K in 2 .. Packets.Last_Index loop
                  case Natural (Packets.Element (K) (Packets.Element (K)'First)) / 8 is
                     when 0 .. 11  => SILK := SILK + 1;
                     when 12 .. 15 => Hybrid := Hybrid + 1;
                     when others   => CELT := CELT + 1;
                  end case;
               end loop;
               Check ((if Has ("silk") then Hybrid + CELT = 0 and then SILK > 0
                       elsif Has ("celt") then SILK + Hybrid = 0 and then CELT > 0
                       elsif Has ("hybrid") then Hybrid > 0
                       else True),
                      Item.Name.all & " uses the modes of its name:" & SILK'Image & " SILK," & Hybrid'Image
                      & " hybrid," & CELT'Image & " CELT");
            end;
            Decode (Opus, Got, Info, St);
            Check_Status (St, End_Of_Stream, Item.Name.all & " decodes to its end");
            Check (Info.Codec = Audiolib.Opus and then Info.Container = Audiolib.Ogg and then Info.Sample_Rate = 48_000
                   and then Info.Channels = Item.Channels and then Info.Kind = Desc.Float_Samples,
                   Item.Name.all & " description");
            Check (Info.Total_Known and then Info.Total_Frames = Frame_Count (Item.Frames) and then Info.Seekable,
                   Item.Name.all & " total frames: pre-skip and end trimming");
            Check (Count (Got (1)) = Item.Frames, Item.Name.all & " decodes" & Count (Got (1))'Image & " frames of"
                   & Item.Frames'Image);
            Check (Item.Family /= 255 or else Info.Positions (1) = Desc.Unassigned,
                   Item.Name.all & " family 255 has no positions");
            Check (Item.Family /= 1 or else Info.Positions (Item.Channels) = Desc.Low_Frequency,
                   Item.Name.all & " family 1 ends with the LFE channel");
            Check (Item.Channels > 2 or else Info.Positions (1) in Desc.Mono | Desc.Front_Left,
                   Item.Name.all & " family 0 positions");
            if Count (Got (1)) = Item.Frames and then PCM'Length = 4 * Item.Frames * Item.Channels then
               for N in 0 .. Item.Frames - 1 loop
                  for K in 1 .. Item.Channels loop
                     Worst := Long_Float'Max
                       (Worst, abs (Got (Mask_Order (Info, K)).Element (N) - F32 (PCM, N * Item.Channels + K - 1)));
                  end loop;
               end loop;
               Check (Worst <= Tolerance, Item.Name.all & " within 2**-14 of libopus:" & Image (Worst));
            end if;
         end;
      end loop;
   end Oracle_Cases;

   --  An OpusTags packet of Vendor and Comments.
   function Tags_Packet (Vendor : String; Comments : Support.String_Array) return Byte_Array is
      function LE (N : Natural) return Byte_Array is
        (Bytes ([N mod 256, (N / 256) mod 256, (N / 65_536) mod 256, N / 16_777_216]));
      function Text (S : String) return Byte_Array is
        ([for K in 1 .. Byte_Offset (S'Length) => Byte (Character'Pos (S (S'First + Natural (K) - 1)))]);
      function Rest (K : Positive) return Byte_Array is
        (if K > Comments'Last then Filler (0)
         else LE (Comments (K)'Length) & Text (Comments (K).all) & Rest (K + 1));
   begin
      return Text ("OpusTags") & LE (Vendor'Length) & Text (Vendor) & LE (Comments'Length)
        & Rest (Comments'First);
   end Tags_Packet;

   --  The packets of an Ogg Opus file, from its first stream.
   function Packets_Of (Data : Byte_Array) return OG.Page_Vectors.Vector is
     (OG.Packets_Of (Data, OG.First_Serial (Data)));

   function Head_Of (Head_Bytes : Byte_Array) return MS.Head_Info is
      Head    : MS.Head_Info;
      Problem : MS.Head_Problem;
   begin
      MS.Parse_Head (Head_Bytes, Head, Problem);
      return Head;
   end Head_Of;

   --  A new Ogg Opus stream of Head, Tags and the first Audio_Count audio packets of Source: the granules start
   --  at Origin; the last page's granule is Final (or the end of its packets when Final is negative).
   function Rebuild
     (Source      : Byte_Array;
      Head        : Byte_Array;
      Origin      : Integer_64;
      Final       : Integer_64;
      Tags        : Byte_Array := Filler (0);
      Audio_Count : Natural := Natural'Last;
      Max_Body    : Positive := 4_000) return Byte_Array
   is
      Packets : constant OG.Page_Vectors.Vector := Packets_Of (Source);
      Info    : constant MS.Head_Info := Head_Of (Head);
      Last    : constant Natural :=
        (if Audio_Count < Natural (Packets.Length) - 2 then Audio_Count + 1 else Natural (Packets.Length) - 1);
      W       : OG.Writer;
      Granule : Integer_64 := Origin;
   begin
      W.Start (16#0B05#, Max_Body);
      W.Packet (Head, 0, Flush => True);
      W.Packet ((if Tags'Length > 0 then Tags else Packets.Element (1)), 0, Flush => True);
      for K in 2 .. Last loop
         Granule := Granule + Integer_64 (MS.Duration (Info, Packets.Element (K)));
         W.Packet (Packets.Element (K), (if K = Last and then Final >= 0 then Final else Granule));
      end loop;
      W.Finish;
      return OG.Join (W.Pages);
   end Rebuild;

   --  The total duration of the audio packets of Source.
   function Duration_Of (Source : Byte_Array) return Integer_64 is
      Packets : constant OG.Page_Vectors.Vector := Packets_Of (Source);
      Info    : constant MS.Head_Info := Head_Of (Packets.Element (0));
      Sum     : Integer_64 := 0;
   begin
      for K in 2 .. Natural (Packets.Length) - 1 loop
         Sum := Sum + Integer_64 (MS.Duration (Info, Packets.Element (K)));
      end loop;
      return Sum;
   end Duration_Of;

   --  Head with its 16-bit little-endian field at offset Offset set to Value.
   function With_Field (Head : Byte_Array; Offset : Natural; Value : Integer) return Byte_Array is
      Result : Byte_Array := Head;
      Raw    : constant Natural := (if Value < 0 then Value + 65_536 else Value);
   begin
      Result (Result'First + Byte_Offset (Offset)) := Byte (Raw mod 256);
      Result (Result'First + Byte_Offset (Offset) + 1) := Byte (Raw / 256);
      return Result;
   end With_Field;

   type Origin_List is array (1 .. 2) of Integer_64;
   type Gain_List is array (1 .. 2) of Integer;

   procedure Headers (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Stereo   : constant Byte_Array := Load (Oracle_Directory & "/opus_hybrid_stereo.opus");
      Packets  : constant OG.Page_Vectors.Vector := Packets_Of (Stereo);
      Head     : constant Byte_Array := Packets.Element (0);
      Info0    : constant MS.Head_Info := Head_Of (Head);
      Full     : Channel_Floats;
      Info     : Desc.Description;
      St       : Status_Code;
      Total    : constant Integer_64 := Duration_Of (Stereo);
      L        : Natural;
      Trim     : Integer_64;
   begin
      Check (Info0.Family = 0 and then Info0.Channels = 2 and then Info0.Streams = 1 and then Info0.Coupled = 1,
             "the stereo case is mapping family 0");
      Check (Info0.Pre_Skip > 0 and then Info0.Version = 1, "the stereo case has a pre-skip");
      Decode (Stereo, Full, Info, St);
      L := Count (Full (1));
      Trim := Total - Integer_64 (Info0.Pre_Skip) - Integer_64 (L);
      Check (Trim > 0 and then Trim < 960, "the stereo case trims its last packet");
      --  Repaginated from granule 0, and from a later initial granule (a cropped stream, section 4.5).
      for Origin of Origin_List'(0, 123_456) loop
         declare
            Got : Channel_Floats;
         begin
            Decode (Rebuild (Stereo, Head, Origin, Origin + Total - Trim, Max_Body => 700), Got, Info, St);
            Check (Same_Samples (Got, Full, 2), "initial granule" & Origin'Image & " decodes the same samples");
            Check (Info.Total_Frames = Frame_Count (L), "initial granule" & Origin'Image & " keeps the length");
         end;
      end loop;
      --  End trimming of 777 more samples.
      declare
         Got : Channel_Floats;
      begin
         Decode (Rebuild (Stereo, Head, 0, Total - Trim - 777), Got, Info, St);
         Check (Count (Got (1)) = L - 777 and then Info.Total_Frames = Frame_Count (L - 777),
                "the last granule trims 777 samples");
         Check ((for all C in 1 .. 2 =>
                   (for all N in 0 .. Count (Got (C)) - 1 => Got (C).Element (N) = Full (C).Element (N))),
                "the trimmed stream is a prefix");
      end;
      --  A pre-skip 1000 samples longer.
      declare
         Got : Channel_Floats;
      begin
         Decode (Rebuild (Stereo, With_Field (Head, 10, Info0.Pre_Skip + 1_000), 0, Total - Trim), Got, Info, St);
         Check (Count (Got (1)) = L - 1_000, "pre-skip + 1000 shortens the stream by 1000");
         Check (Same_Samples (Got, Full, 2, From => 1_000), "pre-skip + 1000 drops 1000 more samples");
      end;
      --  Output gains of +6.02 dB and -12.04 dB.
      for Gain of Gain_List'(1_541, -3_082) loop
         declare
            Got    : Channel_Floats;
            Factor : constant Long_Float := 10.0 ** (Long_Float (Gain) / 5_120.0);
            Same   : Boolean;
         begin
            Decode (Rebuild (Stereo, With_Field (Head, 16, Gain), 0, Total - Trim), Got, Info, St);
            Same := Count (Got (1)) = L;
            for C in 1 .. 2 loop
               for N in 0 .. Natural'Min (L, Count (Got (C))) - 1 loop
                  Same := Same and then abs (Got (C).Element (N) - Factor * Full (C).Element (N)) <= 1.0E-12;
               end loop;
            end loop;
            Check (Same, "output gain" & Gain'Image & " scales by 10 ** (gain / 5120)");
         end;
      end loop;
      --  The first audio page also the last, with a granule below its samples: the stream starts at 0 (4.5).
      declare
         Got : Channel_Floats;
         Keep : constant Integer_64 := 2_000;
      begin
         Decode (Rebuild (Stereo, Head, 0, Keep, Audio_Count => 3, Max_Body => 60_000), Got, Info, St);
         Check_Status (St, End_Of_Stream, "a one-page stream decodes");
         Check (Count (Got (1)) = Natural (Keep) - Info0.Pre_Skip,
                "a one-page stream keeps its granule less the pre-skip:" & Count (Got (1))'Image);
         Check ((for all N in 0 .. Count (Got (1)) - 1 => Got (1).Element (N) = Full (1).Element (N)),
                "a one-page stream decodes the first samples");
      end;
      --  OpusTags: vendor and comments.
      declare
         Got  : Channel_Floats;
         Tags : constant Byte_Array :=
           Tags_Packet ("audiolib test", [new String'("TITLE=Opus test"), new String'("R128_TRACK_GAIN=-256")]);
         Found : Natural := 0;
      begin
         Decode (Rebuild (Stereo, Head, 0, Total - Trim, Tags => Tags), Got, Info, St);
         Check (Ada.Strings.Unbounded.To_String (Info.Vendor) = "audiolib test", "the OpusTags vendor");
         for Item of Info.Tags loop
            if (Desc.Name (Item) = "TITLE" and then Desc.Value (Item) = "Opus test")
              or else (Desc.Name (Item) = "R128_TRACK_GAIN" and then Desc.Value (Item) = "-256")
            then
               Found := Found + 1;
            end if;
         end loop;
         Check (Found = 2, "the OpusTags comments");
         Check (Same_Samples (Got, Full, 2), "an R128 gain tag does not change the samples");
      end;
   end Headers;

   --  Mapping family 255 tables over the streams of the 5.1 case: duplicated, silent and coupled channels.
   procedure Mappings (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Surround : constant Byte_Array := Load (Oracle_Directory & "/opus_51_family1.opus");
      Packets  : constant OG.Page_Vectors.Vector := Packets_Of (Surround);
      Head     : constant Byte_Array := Packets.Element (0);
      Info0    : constant MS.Head_Info := Head_Of (Head);
      Full     : Channel_Floats;
      Info     : Desc.Description;
      St       : Status_Code;
      L        : Natural;

      --  The output channel of Full that carries decoded channel Decoded.
      function Source_Of (Decoded : Natural) return Positive is
      begin
         for C in 1 .. Info0.Channels loop
            if Info0.Mapping (C) = Decoded then
               return C;
            end if;
         end loop;
         raise Program_Error;
      end Source_Of;

      procedure One (Mapping : Natural_Array; What : String) is
         Channels : constant Positive := Mapping'Length;
         Table    : constant Byte_Array :=
           [for K in 1 .. Byte_Offset (Channels) => Byte (Mapping (Mapping'First + Natural (K) - 1) - 1)];
         New_Head : Byte_Array := Head (Head'First .. Head'First + 20) & Table;
         Got      : Channel_Floats;
         Same     : Boolean;
      begin
         New_Head (New_Head'First + 9) := Byte (Channels);
         New_Head (New_Head'First + 18) := 255;
         Decode (Rebuild (Surround, New_Head, 0, Integer_64 (Info0.Pre_Skip + L)), Got, Info, St);
         Check_Status (St, End_Of_Stream, What & " decodes");
         Check (Info.Channels = Channels and then Info.Positions (1) = Desc.Unassigned, What & " description");
         Same := Count (Got (1)) = L;
         for K in Mapping'Range loop
            declare
               C : constant Positive := K - Mapping'First + 1;
            begin
               for N in 0 .. Natural'Min (L, Count (Got (C))) - 1 loop
                  Same := Same and then Got (C).Element (N)
                    = (if Mapping (K) = 256 then 0.0 else Full (Source_Of (Mapping (K) - 1)).Element (N));
               end loop;
            end;
         end loop;
         Check (Same, What & " routes the decoded channels");
      end One;
   begin
      Check (Info0.Family = 1 and then Info0.Streams = 4 and then Info0.Coupled = 2, "the 5.1 case's streams");
      Decode (Surround, Full, Info, St);
      L := Count (Full (1));
      --  Mapping values are given plus one: 256 is the silent index 255.
      One ([6, 256, 1, 1, 4, 2], "a family 255 table with a silent and a duplicated channel");
      One ([2, 1], "a family 255 table of two channels from one coupled stream, swapped");
      One ([5, 6, 3, 4, 1, 2, 256, 256], "eight channels from six decoded ones");
   end Mappings;

   ---------------------------------------------------------------------------------------------------------------
   --  M5-04

   --  The pages of the first logical stream of an Ogg file, as the seek model needs them: the index (in the
   --  numbering of Packets_Of) of the packet in progress where the page starts, whether the page continues it,
   --  how many packets end on the page, its granule and whether it ends the stream.
   type Page_Facts is record
      Start     : Natural;
      Continued : Boolean;
      Ends      : Natural;
      Granule   : Integer_64;
      Last      : Boolean;
   end record;

   package Facts_Vectors is new Ada.Containers.Vectors (Natural, Page_Facts);

   function Pages_Of (Data : Byte_Array) return Facts_Vectors.Vector is
      Serial : constant Unsigned_32 := OG.First_Serial (Data);
      Result : Facts_Vectors.Vector;
      At_K   : Byte_Offset := Data'First;
      Index  : Natural := 0;
   begin
      while At_K + 27 <= Data'Last loop
         declare
            Kind     : constant Byte := Data (At_K + 5);
            Granule  : Unsigned_64 := 0;
            Page_Ser : Unsigned_32 := 0;
            Segments : constant Natural := Natural (Data (At_K + 26));
            Size     : Natural := 0;
            Ends     : Natural := 0;
         begin
            for K in reverse 0 .. Byte_Offset (7) loop
               Granule := Shift_Left (Granule, 8) or Unsigned_64 (Data (At_K + 6 + K));
            end loop;
            for K in reverse 0 .. Byte_Offset (3) loop
               Page_Ser := Shift_Left (Page_Ser, 8) or Unsigned_32 (Data (At_K + 14 + K));
            end loop;
            for K in 0 .. Byte_Offset (Segments) - 1 loop
               Size := Size + Natural (Data (At_K + 27 + K));
               if Data (At_K + 27 + K) < 255 then
                  Ends := Ends + 1;
               end if;
            end loop;
            if Page_Ser = Serial then
               Result.Append
                 (Page_Facts'(Start     => Index,
                   Continued => (Kind and 1) /= 0,
                   Ends      => Ends,
                   Granule   => (if Granule = Unsigned_64'Last then -1 else Integer_64 (Granule)),
                   Last      => (Kind and 4) /= 0));
               Index := Index + Ends;
            end if;
            At_K := At_K + 27 + Byte_Offset (Segments) + Byte_Offset (Size);
         end;
      end loop;
      return Result;
   end Pages_Of;

   procedure Seeks (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      --  The pre-roll of the reader: 80 ms (RFC 7845 section 4.6) and the longest packet, which may straddle
      --  the page boundary the decoding starts after.
      Margin : constant Integer_64 := 3_840 + Integer_64 (MS.Max_Packet_Samples);

      --  Data seeks to every target as the documented rule says: decoding starts with the first packet that
      --  begins after the last audio page whose granule is at most the target granule minus Margin, placed by
      --  the next page that ends a packet (never the end-of-stream page, whose granule may cut its last
      --  packet: the search then starts a page earlier), and from the start of the stream when there is no
      --  such page. Every seek must give exactly the samples of a fresh decoder fed the packets from there; for
      --  streams whose decoder converges within the pre-roll (Converges), they also equal the linear decode.
      procedure One (Data : Byte_Array; What : String; Converges : Boolean) is
         Full     : Channel_Floats;
         Info     : Desc.Description;
         St       : Status_Code;
         Packets  : constant OG.Page_Vectors.Vector := Packets_Of (Data);
         Pages    : constant Facts_Vectors.Vector := Pages_Of (Data);
         Head     : constant MS.Head_Info := Head_Of (Packets.Element (0));
         Origin   : Integer_64 := 0;

         function Duration (K : Natural) return Integer_64 is (Integer_64 (MS.Duration (Head, Packets.Element (K))));

         --  The first packet decoded for a seek to granule G, and the granule of its first sample; First is 2
         --  and Base the origin for a decode from the start.
         procedure Anchor (G : Integer_64; Start_Granule : Integer_64; First : out Natural; Base : out Integer_64)
         is
            Limit : Integer_64 := G - Margin;
            Found : Boolean;
            P     : Natural := 0;
         begin
            First := 2;
            Base := Origin;
            if Limit <= Start_Granule then
               return;
            end if;
            for Attempt in 1 .. 8 loop
               Found := False;
               for K in Pages.First_Index .. Pages.Last_Index loop
                  if Pages (K).Start >= 2 and then Pages (K).Granule >= 0 and then Pages (K).Granule <= Limit then
                     Found := True;
                     P := K;
                  end if;
               end loop;
               exit when not Found or else P = Pages.Last_Index;
               declare
                  B0  : constant Natural := Pages (P + 1).Start + (if Pages (P + 1).Continued then 1 else 0);
                  Sum : Integer_64 := 0;
                  Q   : Natural := P + 1;
               begin
                  --  The first page from P + 1 on that ends a packet at or after B0 and has a granule.
                  while Q <= Pages.Last_Index
                    and then not (Pages (Q).Granule >= 0 and then Pages (Q).Start + Pages (Q).Ends - 1 >= B0
                                  and then Pages (Q).Ends > 0)
                  loop
                     Q := Q + 1;
                  end loop;
                  exit when Q > Pages.Last_Index;
                  if not Pages (Q).Last then
                     for K in B0 .. Pages (Q).Start + Pages (Q).Ends - 1 loop
                        Sum := Sum + Duration (K);
                     end loop;
                     if Pages (Q).Granule - Sum <= G then
                        First := B0;
                        Base := Pages (Q).Granule - Sum;
                     end if;
                     return;
                  end if;
                  exit when Pages (P).Granule <= Start_Granule;
                  Limit := Pages (P).Granule - 1;
               end;
            end loop;
         end Anchor;
      begin
         Decode (Data, Full, Info, St);
         Check_Status (St, End_Of_Stream, What & " linear decode");
         --  The origin: the granule of the first audio page that ends a packet less the packets up to there.
         for K in Pages.First_Index .. Pages.Last_Index loop
            if Pages (K).Start >= 2 and then Pages (K).Ends > 0 and then Pages (K).Granule >= 0 then
               declare
                  Sum : Integer_64 := 0;
               begin
                  for N in 2 .. Pages (K).Start + Pages (K).Ends - 1 loop
                     Sum := Sum + Duration (N);
                  end loop;
                  Origin := Pages (K).Granule - Sum;
               end;
               exit;
            end if;
         end loop;
         declare
            Total   : constant Natural := Count (Full (1));
            Start_G : constant Integer_64 := Integer_64'Max (0, Origin) + Integer_64 (Head.Pre_Skip);
            Targets : constant array (1 .. 13) of Natural :=
              [0, 1, 311, 960, 3_000, 3_841, Total / 3, Total / 2 + 17, (2 * Total) / 3, Total - 5_000,
               Total - 300, Total - 1, Total];
            R       : Audiolib.Readers.Reader;
            Worst   : Long_Float := 0.0;
            Drift   : Long_Float := 0.0;
            Anchored : Natural := 0;
         begin
            R.Open_Memory (Data, St);
            Check_Status (St, Ok, What & " opens");
            for Target of Targets loop
               declare
                  Got   : Channel_Floats;
                  Want  : constant Natural := Natural'Min (Total - Target, 2_500);
                  G     : constant Integer_64 := Start_G + Integer_64 (Target);
                  First : Natural;
                  Base  : Integer_64;
                  Fresh : Channel_Floats;
               begin
                  R.Seek (Frame_Count (Target), St);
                  Check_Status (St, Ok, What & " seek to" & Target'Image);
                  Check (R.Position = Frame_Count (Target), What & " position after the seek to" & Target'Image);
                  Drain (R, 700, Got, St, Limit => 2_500);
                  Check (Count (Got (1)) >= Want and then Target + Count (Got (1)) <= Total,
                         What & " seek to" & Target'Image & " reads the frames after it");
                  Anchor (G, Start_G, First, Base);
                  if First = 2 then
                     for C in 1 .. Info.Channels loop
                        Fresh (C) := Full (C);
                     end loop;
                     Base := Start_G;
                  else
                     Anchored := Anchored + 1;
                     declare
                        Config : Audiolib.Decoders.Configuration;
                        Diags  : DG.Diagnostic_List;
                        Dec    : Audiolib.Decoders.Decoder;
                        S      : Status_Code;
                        Need   : constant Integer_64 := G - Base + Integer_64 (Want);
                        K      : Natural := First;
                     begin
                        Audiolib.Decoders.From_Container ("A_OPUS", Packets.Element (0), 0, 0, 0, Config, Diags, S);
                        Dec.Configure (Config, S);
                        while Integer_64 (Count (Fresh (1))) < Need and then K <= Packets.Last_Index loop
                           declare
                              B : Audiolib.Buffers.Buffer;
                           begin
                              Dec.Decode (Packets.Element (K), B, S);
                              Check_Status (S, Ok, What & " fresh decode");
                              for C in 1 .. B.Channels loop
                                 for N in 0 .. B.Frames - 1 loop
                                    Fresh (C).Append (B.Float_Sample (C, N));
                                 end loop;
                              end loop;
                           end;
                           K := K + 1;
                        end loop;
                     end;
                  end if;
                  for C in 1 .. Info.Channels loop
                     for N in 0 .. Natural'Min (Count (Got (C)), Total - Target) - 1 loop
                        Worst := Long_Float'Max
                          (Worst, abs (Got (C).Element (N) - Fresh (C).Element (Natural (G - Base) + N)));
                        Drift := Long_Float'Max (Drift, abs (Got (C).Element (N) - Full (C).Element (Target + N)));
                     end loop;
                  end loop;
               end;
            end loop;
            Check (Worst = 0.0, What & " seeks equal a fresh decode from the pre-roll packet:" & Image (Worst));
            Check (not Converges or else Drift = 0.0, What & " seeks equal the linear decode:" & Image (Drift));
            Check (Pages.Last_Index < 8 or else Anchored > 0, What & " seeks start inside the stream");
            R.Seek (Frame_Count (Total + 1), St);
            Check_Status (St, Invalid_Argument, What & " seek beyond the end");
         end;
      end One;
   begin
      for Item of OO.Cases loop
         One (Load (Oracle_Directory & "/" & Item.Name.all & ".opus"), Item.Name.all,
              Converges => Ada.Strings.Fixed.Index (Item.Name.all, "celt") > 0);
      end loop;
      --  Small pages, so that the short SILK and hybrid streams are entered in the middle too; SILK does not
      --  resynchronise exactly (nor does libopus), CELT does within the pre-roll.
      for Name of Support.String_Array'(new String'("opus_silk_mono_voip"), new String'("opus_silk_stereo_60ms"),
                                        new String'("opus_hybrid_stereo"), new String'("opus_celt_stereo_10ms"),
                                        new String'("opus_51_family1"))
      loop
         declare
            Source : constant Byte_Array := Load (Oracle_Directory & "/" & Name.all & ".opus");
            Head   : constant Byte_Array := Packets_Of (Source).Element (0);
         begin
            One (Rebuild (Source, Head, 50_000, -1, Max_Body => 300), Name.all & " in small pages from 50000",
                 Converges => Ada.Strings.Fixed.Index (Name.all, "celt") > 0);
         end;
      end loop;
   end Seeks;

   ---------------------------------------------------------------------------------------------------------------
   --  M5-05

   procedure A_OPUS (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for Item of OO.Cases loop
         declare
            Data    : constant Byte_Array := Load (Oracle_Directory & "/" & Item.Name.all & ".opus");
            Packets : constant OG.Page_Vectors.Vector := Packets_Of (Data);
            Head    : constant MS.Head_Info := Head_Of (Packets.Element (0));
            Full    : Channel_Floats;
            Info    : Desc.Description;
            Config  : Audiolib.Decoders.Configuration;
            Diags   : DG.Diagnostic_List;
            Dec     : Audiolib.Decoders.Decoder;
            B       : Audiolib.Buffers.Buffer;
            St      : Status_Code;
            Decoded : Natural := 0;
            Same    : Boolean := True;
            What    : constant String := Item.Name.all & " as A_OPUS";
         begin
            Decode (Data, Full, Info, St);
            Audiolib.Decoders.From_Container ("A_OPUS", Packets.Element (0), 48_000, Item.Channels, 0, Config,
                                              Diags, St);
            Check_Status (St, Ok, What & " configuration");
            Check (Config.Codec = Opus and then Config.Channels = Item.Channels and then Config.Sample_Rate = 48_000,
                   What & " configuration fields");
            Dec.Configure (Config, St);
            Check_Status (St, Ok, What & " configures");
            Check (Dec.Description.Codec = Opus and then Dec.Description.Channels = Item.Channels
                   and then Dec.Description.Positions = Info.Positions, What & " description");
            --  The decoder returns every sample: the container drops the pre-skip and trims the end.
            for K in 2 .. Natural (Packets.Length) - 1 loop
               Dec.Decode (Packets.Element (K), B, St);
               Same := Same and then St = Ok and then Dec.Packet_Frames (Packets.Element (K)) = B.Frames;
               for C in 1 .. Item.Channels loop
                  for N in 0 .. B.Frames - 1 loop
                     declare
                        At_Frame : constant Integer := Decoded + N - Head.Pre_Skip;
                     begin
                        if At_Frame >= 0 and then At_Frame < Count (Full (1)) then
                           Same := Same and then B.Float_Sample (C, N) = Full (C).Element (At_Frame);
                        end if;
                     end;
                  end loop;
               end loop;
               Decoded := Decoded + B.Frames;
            end loop;
            Check (Same, What & " packets decode as the Ogg stream");
            Check (Decoded >= Count (Full (1)) + Head.Pre_Skip, What & " packets give every sample");
            Dec.Reset;
            Dec.Decode (Packets.Element (2), B, St);
            Check (St = Ok and then B.Frames = MS.Duration (Head, Packets.Element (2)),
                   What & " decodes again after Reset");
         end;
      end loop;
   end A_OPUS;

   ---------------------------------------------------------------------------------------------------------------
   --  M8-01

   --  The dOps payload (Opus in ISO BMFF, clause 4.3.2) of an OpusHead packet: version 0, big-endian numbers.
   function Box_Of (Head : Byte_Array) return Byte_Array is
      F : constant Byte_Offset := Head'First;
   begin
      return Byte_Array'
        [0, Head (F + 9), Head (F + 11), Head (F + 10), Head (F + 15), Head (F + 14), Head (F + 13), Head (F + 12),
         Head (F + 17), Head (F + 16)] & Head (F + 18 .. Head'Last);
   end Box_Of;

   procedure Opus_In_MP4 (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure Refuse (Data : Byte_Array; What : String; Code : DG.Diagnostic_Code := DG.Config_Bad_Private) is
         Config : Audiolib.Decoders.Configuration;
         Diags  : DG.Diagnostic_List;
         St     : Status_Code;
      begin
         Audiolib.Decoders.From_Container ("Opus", Data, 48_000, 2, 0, Config, Diags, St);
         Check_Status (St, Malformed, What);
         Check_Diagnostic (Diags, Code, What);
      end Refuse;
   begin
      for Item of OO.Cases loop
         declare
            Packets : constant OG.Page_Vectors.Vector :=
              Packets_Of (Load (Oracle_Directory & "/" & Item.Name.all & ".opus"));
            Configs : array (1 .. 2) of Audiolib.Decoders.Configuration;
            Decs    : array (1 .. 2) of Audiolib.Decoders.Decoder;
            Blocks  : array (1 .. 2) of Audiolib.Buffers.Buffer;
            Diags   : DG.Diagnostic_List;
            St      : Status_Code;
            Same    : Boolean := True;
            What    : constant String := Item.Name.all & " as Opus in MP4";
         begin
            Audiolib.Decoders.From_Container ("A_OPUS", Packets.Element (0), 48_000, Item.Channels, 0, Configs (1),
                                              Diags, St);
            Audiolib.Decoders.From_Container ("Opus", Box_Of (Packets.Element (0)), 48_000, Item.Channels, 0,
                                              Configs (2), Diags, St);
            Check (St = Ok and then Diags.Count = 0, What & " configuration: " & St'Image);
            for K in 1 .. 2 loop
               Decs (K).Configure (Configs (K), St);
               Check_Status (St, Ok, What & " configures");
            end loop;
            Check (Decs (2).Description.Codec = Opus
                   and then Decs (2).Description.Positions = Decs (1).Description.Positions, What & " description");
            for P in 2 .. Natural (Packets.Length) - 1 loop
               for K in 1 .. 2 loop
                  Decs (K).Decode (Packets.Element (P), Blocks (K), St);
                  Same := Same and then St = Ok;
               end loop;
               Same := Same and then Blocks (1).Frames = Blocks (2).Frames
                 and then (for all C in 1 .. Item.Channels =>
                             (for all N in 0 .. Blocks (1).Frames - 1 =>
                                Blocks (1).Float_Sample (C, N) = Blocks (2).Float_Sample (C, N)));
            end loop;
            Check (Same, What & " gives the samples of A_OPUS");
         end;
      end loop;
      Refuse ([0, 2, 1, 56, 0, 0, 16#BB#, 16#80#, 0, 0], "a dOps box of ten bytes");
      Refuse ([1, 2, 1, 56, 0, 0, 16#BB#, 16#80#, 0, 0, 0], "a dOps box of version 1");
      Refuse ([1 .. 0 => 0], "no dOps box");
      Refuse ([0, 3, 1, 56, 0, 0, 16#BB#, 16#80#, 0, 0, 0], "three channels in family 0", DG.Opus_Bad_Mapping);
      Refuse ([0, 6, 1, 56, 0, 0, 16#BB#, 16#80#, 0, 0, 1, 4, 2, 0],
              "a channel mapping without its table", DG.Opus_Bad_Header);
   end Opus_In_MP4;

   ---------------------------------------------------------------------------------------------------------------
   --  M5-06

   procedure Malformed_Headers (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Stereo  : constant Byte_Array := Load (Oracle_Directory & "/opus_hybrid_stereo.opus");
      Head    : constant Byte_Array := Packets_Of (Stereo).Element (0);
      Surround : constant Byte_Array := Packets_Of (Load (Oracle_Directory & "/opus_51_family1.opus")).Element (0);

      procedure Expect (Data : Byte_Array; Want : Status_Code; Code : DG.Diagnostic_Code; What : String) is
         Config : Audiolib.Decoders.Configuration;
         Diags  : DG.Diagnostic_List;
         St     : Status_Code;
      begin
         Audiolib.Decoders.From_Container ("A_OPUS", Data, 0, 0, 0, Config, Diags, St);
         Check_Status (St, Want, What & " as A_OPUS");
         Check_Diagnostic (Diags, Code, What & " as A_OPUS is described");
         declare
            R : Audiolib.Readers.Reader;
         begin
            R.Open_Memory (Rebuild (Stereo, Data, 0, -1), St);
            Check_Status (St, Want, What & " in Ogg");
            Check_Diagnostic (R.Diagnostics, Code, What & " in Ogg is described");
         end;
      end Expect;

      function Set (Data : Byte_Array; Offset : Natural; Value : Natural) return Byte_Array is
         Result : Byte_Array := Data;
      begin
         Result (Result'First + Byte_Offset (Offset)) := Byte (Value);
         return Result;
      end Set;
   begin
      Expect (Head (Head'First .. Head'First + 17), Malformed, DG.Opus_Bad_Header, "an OpusHead of 18 bytes");
      Expect (Set (Head, 8, 16), Unsupported_Feature, DG.Opus_Bad_Header, "OpusHead version 16");
      Expect (Set (Head, 9, 0), Malformed, DG.Opus_Bad_Mapping, "no output channels");
      Expect (Set (Head, 9, 3), Malformed, DG.Opus_Bad_Mapping, "three channels in family 0");
      Expect (Surround (Surround'First .. Surround'Last - 1), Malformed, DG.Opus_Bad_Header,
              "a family 1 header without its whole table");
      Expect (Set (Set (Surround, 9, 9) & Bytes ([0, 0, 0]), 18, 1), Malformed, DG.Opus_Bad_Mapping,
              "nine channels in family 1");
      Expect (Set (Surround, 19, 0), Malformed, DG.Opus_Bad_Mapping, "no streams");
      Expect (Set (Surround, 20, 5), Malformed, DG.Opus_Bad_Mapping, "more coupled streams than streams");
      Expect (Set (Set (Surround, 19, 200), 20, 100), Malformed, DG.Opus_Bad_Mapping, "300 decoded channels");
      Expect (Set (Surround, 23, 6), Malformed, DG.Opus_Bad_Mapping, "a mapping to a decoded channel beyond 5");
      declare
         Config : Audiolib.Decoders.Configuration;
         Diags  : DG.Diagnostic_List;
         St     : Status_Code;
         Dec    : Audiolib.Decoders.Decoder;
         Wide   : constant Byte_Array :=
           Set (Set (Set (Surround (Surround'First .. Surround'First + 20), 9, 12), 18, 255), 19, 12)
           & Bytes ([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]);
      begin
         Audiolib.Decoders.From_Container ("A_OPUS", Wide, 0, 0, 0, Config, Diags, St);
         Check_Status (St, Over_Limit, "12 channels exceed the default Max_Channels");
         Config := (Codec => Opus, Sample_Rate => 48_000, Channels => 12, Layout => <>,
                    Setup => Audiolib.Decoders.Byte_Holders.To_Holder (Wide), Byte_Stream => False,
                    Setup_Given => False, others => <>);
         Dec.Configure (Config, St, (Audiolib.Limits.Default with delta Max_Channels => 12));
         Check_Status (St, Ok, "12 channels within a raised Max_Channels");
         Dec.Configure (Config, St, (Audiolib.Limits.Default with delta Max_Channels => 12,
                                                                  Max_Decoder_Memory => 100_000));
         Check_Status (St, Over_Limit, "12 streams exceed a small Max_Decoder_Memory");
      end;
      --  A second packet that is not OpusTags.
      declare
         R  : Audiolib.Readers.Reader;
         St : Status_Code;
      begin
         R.Open_Memory (Rebuild (Stereo, Head, 0, -1, Tags => Bytes ([79, 112, 117, 115, 84, 65, 71, 83, 0])), St);
         Check_Status (St, Malformed, "a comment packet without the OpusTags signature");
         Check_Diagnostic (R.Diagnostics, DG.Opus_Bad_Header, "a bad OpusTags signature is described");
         --  A damaged OpusTags body keeps the stream: its comments are dropped.
         R.Open_Memory (Rebuild (Stereo, Head, 0, -1, Tags => Tags_Packet ("x", []) (1 .. 14)), St);
         Check_Status (St, Ok, "a cut OpusTags packet is not fatal");
         Check_Diagnostic (R.Diagnostics, DG.Comment_Malformed, "a cut OpusTags packet is described");
      end;
      --  Granules that break section 4.5.
      declare
         R  : Audiolib.Readers.Reader;
         St : Status_Code;
      begin
         R.Open_Memory (Rebuild (Stereo, Head, -1_000, -1, Max_Body => 600), St);
         Check_Status (St, Malformed, "a first audio granule below its packets' samples");
         Check_Diagnostic (R.Diagnostics, DG.Ogg_Bad_Granule, "a granule below the first samples is described");
         R.Open_Memory (Rebuild (Stereo, Head, 0, 100, Audio_Count => 2, Max_Body => 60_000), St);
         Check_Status (St, Malformed, "a one-page stream that ends before its pre-skip");
      end;
   end Malformed_Headers;

   procedure Malformed_Audio (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Stereo   : constant Byte_Array := Load (Oracle_Directory & "/opus_celt_stereo_10ms.opus");
      Packets  : constant OG.Page_Vectors.Vector := Packets_Of (Stereo);
      Surround : constant Byte_Array := Load (Oracle_Directory & "/opus_51_family1.opus");
      Sur_Pkts : constant OG.Page_Vectors.Vector := Packets_Of (Surround);

      procedure Expect (Head, Packet : Byte_Array; What : String) is
         Config : Audiolib.Decoders.Configuration;
         Diags  : DG.Diagnostic_List;
         Dec    : Audiolib.Decoders.Decoder;
         B      : Audiolib.Buffers.Buffer;
         St     : Status_Code;
      begin
         Audiolib.Decoders.From_Container ("A_OPUS", Head, 0, 0, 0, Config, Diags, St);
         Dec.Configure (Config, St);
         Dec.Decode (Packet, B, St);
         Check_Status (St, Malformed, What);
         Check (B.Frames = 0, What & " gives no frames");
         Check_Diagnostic (Dec.Diagnostics, DG.Opus_Bad_Packet, What & " is described");
      end Expect;

      Good : constant Byte_Array := Sur_Pkts.Element (5);
   begin
      Expect (Packets.Element (0), Filler (0), "an empty packet");
      Expect (Packets.Element (0), Bytes ([31 * 8 + 1]) & Filler (9), "a code 1 packet of odd length");
      Expect (Packets.Element (0), Bytes ([16 * 8 + 3, 0]), "a code 3 packet of no frames");
      Expect (Sur_Pkts.Element (0), Good (Good'First .. Good'First + 4), "a multistream packet cut short");
      Expect (Sur_Pkts.Element (0), Bytes ([0, 0, 0]), "a multistream packet shorter than 2 N - 1");
      --  Streams of different durations: the first stream's TOC made 10 ms CELT, the others stay 20 ms.
      declare
         Mixed : Byte_Array := Good;
      begin
         Mixed (Mixed'First) := (Mixed (Mixed'First) and 16#07#) or 30 * 8;
         Expect (Sur_Pkts.Element (0), Mixed, "streams of different durations");
      end;
      --  In Ogg, a damaged packet is skipped and the samples after it keep their positions.
      declare
         Full   : Channel_Floats;
         Got    : Channel_Floats;
         Info   : Desc.Description;
         St     : Status_Code;
         W      : OG.Writer;
         Head   : constant MS.Head_Info := Head_Of (Packets.Element (0));
         Granule : Integer_64 := 0;
         R      : Audiolib.Readers.Reader;
         Bad    : Boolean := False;
      begin
         Decode (Stereo, Full, Info, St);
         W.Start (16#0B06#, 2_000);
         W.Packet (Packets.Element (0), 0, Flush => True);
         W.Packet (Packets.Element (1), 0, Flush => True);
         for K in 2 .. Natural (Packets.Length) - 1 loop
            Granule := Granule + Integer_64 (MS.Duration (Head, Packets.Element (K)));
            W.Packet ((if K = 40 then Bytes ([31 * 8 + 1]) & Filler (9) else Packets.Element (K)),
                      (if K = Natural (Packets.Length) - 1 then Integer_64 (Head.Pre_Skip + Count (Full (1)))
                       else Granule));
         end loop;
         W.Finish;
         R.Open_Memory (OG.Join (W.Pages), St);
         Check_Status (St, Ok, "a stream with a damaged packet opens");
         loop
            declare
               B : Audiolib.Buffers.Buffer;
            begin
               R.Read (B, 4_096, St);
               exit when St = End_Of_Stream;
               if St = Ok then
                  for C in 1 .. 2 loop
                     for N in 0 .. B.Frames - 1 loop
                        Got (C).Append (B.Float_Sample (C, N));
                     end loop;
                  end loop;
               elsif St = Malformed then
                  Bad := True;
                  Check_Diagnostic (R.Diagnostics, DG.Opus_Bad_Packet, "the damaged packet is described");
               else
                  exit;
               end if;
            end;
         end loop;
         Check (Bad, "the damaged packet is reported");
         Check (Count (Got (1)) = Count (Full (1)) - 480, "only the damaged packet's 10 ms are missing:"
                & Count (Got (1))'Image & " of" & Count (Full (1))'Image);
         Check (R.Position = Frame_Count (Count (Full (1))), "the stream ends at its last granule");
         Check ((for all N in 0 .. 38 * 480 - Head.Pre_Skip - 1 => Got (1).Element (N) = Full (1).Element (N)),
                "the samples before the damaged packet are unchanged");
      end;
   end Malformed_Audio;

   procedure Mutations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Seed : Unsigned_64 := 16#0B05#;

      function Next return Natural is
      begin
         Seed := Seed * 6_364_136_223_846_793_005 + 1_442_695_040_888_963_407;
         return Natural (Shift_Right (Seed, 33));
      end Next;

      Names : constant Support.String_Array (1 .. 4) :=
        [new String'("opus_silk_stereo_60ms"), new String'("opus_hybrid_stereo"),
         new String'("opus_celt_mono_2_5ms"), new String'("opus_51_family1")];
      Runs  : Natural := 0;
   begin
      for Name of Names loop
         declare
            Original : constant Byte_Array := Load (Oracle_Directory & "/" & Name.all & ".opus");
            Packets  : constant OG.Page_Vectors.Vector := Packets_Of (Original);
         begin
            --  Whole files: most mutations meet the page CRC.
            for Iteration in 1 .. 40 loop
               declare
                  Data     : Byte_Array := Original;
                  Got      : Channel_Floats;
                  Info     : Desc.Description;
                  St       : Status_Code;
               begin
                  for K in 1 .. 1 + Next mod 6 loop
                     declare
                        At_Byte : constant Byte_Offset := Data'First + Byte_Offset (Next mod Data'Length);
                     begin
                        Data (At_Byte) := Data (At_Byte) xor Byte (2 ** (Next mod 8));
                     end;
                  end loop;
                  Decode (Data (Data'First .. Data'First + Byte_Offset (Next mod Data'Length)), Got, Info, St);
                  Runs := Runs + 1;
               end;
            end loop;
            --  Packets behind the CRC: mutated packets to a packet decoder.
            declare
               Config : Audiolib.Decoders.Configuration;
               Diags  : DG.Diagnostic_List;
               Dec    : Audiolib.Decoders.Decoder;
               B      : Audiolib.Buffers.Buffer;
               St     : Status_Code;
            begin
               Audiolib.Decoders.From_Container ("A_OPUS", Packets.Element (0), 0, 0, 0, Config, Diags, St);
               Dec.Configure (Config, St);
               for Iteration in 1 .. 600 loop
                  declare
                     Packet : Byte_Array := Packets.Element (2 + Next mod (Natural (Packets.Length) - 2));
                  begin
                     for K in 1 .. 1 + Next mod 4 loop
                        declare
                           At_Byte : constant Byte_Offset := Packet'First + Byte_Offset (Next mod Packet'Length);
                        begin
                           Packet (At_Byte) := (if Next mod 3 = 0 then Byte (Next mod 256)
                                                else Packet (At_Byte) xor Byte (2 ** (Next mod 8)));
                        end;
                     end loop;
                     Dec.Decode (Packet (Packet'First .. Packet'First + Byte_Offset (Next mod Packet'Length)), B, St);
                     Check (St in Ok | Malformed, Name.all & " a mutated packet decodes or is refused: " & St'Image);
                     if Next mod 50 = 0 then
                        Dec.Reset;
                     end if;
                     Runs := Runs + 1;
                  end;
               end loop;
            end;
         end;
      end loop;
      Check (Runs = 4 * 640, "every mutation ran");
   end Mutations;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, TOC_Table'Access, "M5-01 every TOC configuration");
      Register_Routine (T, Framing'Access, "M5-01 frame packing codes 0 to 3, padding and self-delimited framing");
      Register_Routine (T, Malformed_Packets'Access, "M5-01 malformed packets break rules R1 to R7");
      Register_Routine (T, Range_Decoder'Access, "M5-01 the range decoder's initial state, raw bits and exhaustion");
      Register_Routine (T, Vectors_Stereo'Access, "M5-02 RFC 8251 test vectors: final ranges and quality, stereo");
      Register_Routine (T, Vectors_Mono'Access, "M5-02 RFC 8251 test vectors: final ranges and quality, mono");
      Register_Routine (T, Oracle_Cases'Access,
                        "M5-03 libopus streams of mapping families 0, 1 and 255 equal the oracle");
      Register_Routine (T, Headers'Access, "M5-03 OpusHead and OpusTags: pre-skip, output gain and end trimming");
      Register_Routine (T, Mappings'Access, "M5-03 family 255 tables route, duplicate and silence channels");
      Register_Routine (T, Seeks'Access, "M5-04 Ogg Opus seeks are exact and decode from 80 ms before the target");
      Register_Routine (T, A_OPUS'Access, "M5-05 A_OPUS packets decode as the Ogg stream");
      Register_Routine (T, Opus_In_MP4'Access, "M8-01 Opus packets with a dOps configuration decode as A_OPUS");
      Register_Routine (T, Malformed_Headers'Access, "M5-06 malformed Opus headers and limits");
      Register_Routine (T, Malformed_Audio'Access, "M5-06 malformed Opus packets are refused and skipped");
      Register_Routine (T, Mutations'Access, "M5-06 mutated Opus streams and packets never raise");
   end Register_Tests;

end Audiolib.Testing.Test_Opus;
