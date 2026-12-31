with Interfaces;
with Ada.Strings.Unbounded;
with Audiolib.Container_Tags;
with Audiolib.Pictures;
with Audiolib.Sources;
with Audiolib.Flac_Tags;
with Audiolib.Buffers;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Limits;
with Audiolib.Readers;
with Audiolib.Testing.Support;
with Audiolib_Fixtures.ALAC;

package body Audiolib.Testing.Test_CAF is

   use Audiolib.Testing.Support;
   use Interfaces;
   use type Byte;
   use type Byte_Offset;
   use type Byte_Array;
   use type Audiolib.Descriptions.Position_Array;
   use type Audiolib.Descriptions.Sample_Kind;
   use type Audiolib.Descriptions.Speaker_Position;

   package DG renames Audiolib.Diagnostics;
   package Desc renames Audiolib.Descriptions;
   package F renames Audiolib_Fixtures;
   package Coded renames Audiolib_Fixtures.ALAC;

   Default : Audiolib.Limits.Limits renames Audiolib.Limits.Default;

   type Natural_Array is array (Positive range <>) of Natural;
   subtype Rate_Pattern is Byte_Array (1 .. 8);
   type Rate_Patterns is array (Positive range <>) of Rate_Pattern;

   No_Bytes : constant Byte_Array := [1 .. 0 => 0];

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M11 CAF"));

   function Number (Value : Unsigned_64; Bytes : Positive; Big_Endian : Boolean := True) return Byte_Array is
      B : F.Builder;
   begin
      B.Word (Value, Bytes, Big_Endian);
      return B.To_Array;
   end Number;

   function Text (Value : String) return Byte_Array is
      Result : Byte_Array (1 .. Value'Length);
   begin
      for K in Result'Range loop
         Result (K) := Character'Pos (Value (Value'First + Integer (K) - 1));
      end loop;
      return Result;
   end Text;

   function Chunk (Id : String; Data : Byte_Array) return Byte_Array is
     (Text (Id) & Number (Data'Length, 8) & Data);

   --  The pattern of a rate below 2 ** 31 as a 64-bit float.
   function Rate_Bytes (Rate : Positive) return Byte_Array is
      Exponent : Natural := 0;
   begin
      while 2 ** (Exponent + 1) <= Unsigned_64 (Rate) loop
         Exponent := Exponent + 1;
      end loop;
      return Number (Unsigned_64 (1_023 + Exponent) * 2 ** 52
                     + (Unsigned_64 (Rate) - 2 ** Exponent) * 2 ** (52 - Exponent), 8);
   end Rate_Bytes;

   function Description
     (Format : String; Flags, Packet_Bytes, Packet_Frames, Channels, Bits : Natural; Rate : Positive := 48_000)
      return Byte_Array is
     (Chunk ("desc", Rate_Bytes (Rate) & Text (Format) & Number (Unsigned_64 (Flags), 4)
             & Number (Unsigned_64 (Packet_Bytes), 4) & Number (Unsigned_64 (Packet_Frames), 4)
             & Number (Unsigned_64 (Channels), 4) & Number (Unsigned_64 (Bits), 4)));

   Head  : constant Byte_Array := Text ("caff") & Byte_Array'([0, 1, 0, 0]);
   Edits : constant Byte_Array := [0, 0, 0, 0];

   function Table (Packets, Valid, Priming, Remainder : Natural; Sizes : Byte_Array) return Byte_Array is
     (Chunk ("pakt", Number (Unsigned_64 (Packets), 8) & Number (Unsigned_64 (Valid), 8)
             & Number (Unsigned_64 (Priming), 4) & Number (Unsigned_64 (Remainder), 4) & Sizes));

   function Size_Code (Value : Natural) return Byte_Array is
     (if Value < 128 then [Byte (Value)]
      else [Byte (128 + Value / 128 mod 128), Byte (Value mod 128)])
     with Pre => Value < 2 ** 14;

   function Strings return Byte_Array is
     (Chunk ("info", Number (2, 4) & Text ("title") & Byte_Array'([0]) & Text ("Low tide") & Byte_Array'([0])
             & Text ("artist") & Byte_Array'([0]) & Text ("Nobody") & Byte_Array'([0])));

   --  Frames frames of integer or float PCM.
   function PCM_Data (Channels, Bits, Frames : Positive; Float_Samples, Little : Boolean) return Byte_Array is
      B     : F.Builder;
      Bytes : constant Positive := (Bits + 7) / 8;
   begin
      for N in 0 .. Frames - 1 loop
         for C in 1 .. Channels loop
            if Float_Samples then
               --  The halves -0.5 and 0.5 and the ones, whose patterns are short.
               declare
                  Sign : constant Unsigned_64 := (if (N + C) mod 2 = 0 then 1 else 0);
                  Half : constant Unsigned_64 := (if N mod 3 = 0 then 1 else 0);
               begin
                  B.Word ((if Bits = 32 then Sign * 2 ** 31 + (127 - Half) * 2 ** 23
                           else Sign * 2 ** 63 + (1_023 - Half) * 2 ** 52), Bytes, not Little);
               end;
            else
               declare
                  V : constant Integer_64 := Coded.Signal (C, N, Bits) * 2 ** (8 * Bytes - Bits);
               begin
                  B.Word ((if V < 0 then Unsigned_64 (V + 2 ** (8 * Bytes)) else Unsigned_64 (V)), Bytes, not Little);
               end;
            end if;
         end loop;
      end loop;
      return B.To_Array;
   end PCM_Data;

   function PCM_File
     (Channels, Bits, Frames : Positive; Float_Samples, Little : Boolean := False; Extra : Byte_Array := No_Bytes;
      Tail : Byte_Array := No_Bytes) return Byte_Array is
     (Head & Description ("lpcm", (if Float_Samples then 1 else 0) + (if Little then 2 else 0),
                          Channels * ((Bits + 7) / 8), 1, Channels, Bits)
      & Extra & Chunk ("data", Edits & PCM_Data (Channels, Bits, Frames, Float_Samples, Little)) & Tail);

   --  An ALAC file of three packets, the last a short one; the table stands behind the audio data. Overstated: the
   --  table counts the last packet as a full one, as FFmpeg writes it.
   type ALAC_Case is record
      Shape : Coded.Shape;
      Skip  : Natural := 0;
      Drop  : Natural := 0;
      Overstated : Boolean := False;
   end record;

   Last_Frames : constant := 37;

   function Frames_Of (Item : ALAC_Case) return Positive is
     (2 * Item.Shape.Frame_Length + Last_Frames - Item.Skip - Item.Drop);

   function ALAC_File (Item : ALAC_Case) return Byte_Array is
      Length : constant Positive := Item.Shape.Frame_Length;
      One    : constant Byte_Array := Coded.Packet (Item.Shape, 0, Length);
      Two    : constant Byte_Array := Coded.Packet (Item.Shape, Length, Length);
      Three  : constant Byte_Array := Coded.Packet (Item.Shape, 2 * Length, Last_Frames);
   begin
      return Head & Description ("alac", 0, 0, Length, Item.Shape.Channels, 0)
        & Chunk ("kuki", Coded.Cookie (Item.Shape)) & Chunk ("free", [1 .. 11 => 0])
        & Chunk ("data", Edits & One & Two & Three)
        & Table (3, (if Item.Overstated then 3 * Length - Item.Skip else Frames_Of (Item)), Item.Skip,
                 (if Item.Overstated then 0 else Length - Last_Frames + Item.Drop),
                 Size_Code (One'Length) & Size_Code (Two'Length) & Size_Code (Three'Length));
   end ALAC_File;

   ------------------------------------------------------------------------------------------------------------
   --  M11-01

   procedure Signals (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R : Audiolib.Readers.Reader;
      B : Audiolib.Buffers.Buffer;
      S : Status_Code;

      --  Read the open stream from the start and after seeks; Sample gives what is expected.
      procedure Compare
        (What : String; Channels, Bits, Frames : Positive; First : Natural;
         Sample : not null access function (Channel : Positive; Frame : Natural) return Long_Float)
      is
         Place : Natural := 0;

         procedure Block is
         begin
            Check (B.Channels = Channels
                   and then (for all C in 1 .. Channels =>
                               (for all N in 0 .. B.Frames - 1 =>
                                  (if B.Kind = Desc.Float_Samples then B.Float_Sample (C, N)
                                   else Long_Float (B.Integer_Sample (C, N))) = Sample (C, First + Place + N))),
                   What & ": the samples at" & Place'Image);
         end Block;
      begin
         Check_Status (S, Ok, What);
         Check (R.Description.Container = CAF and then R.Description.Channels = Channels
                and then R.Description.Bits_Per_Sample = Bits and then R.Description.Sample_Rate = 48_000
                and then R.Description.Total_Known and then R.Description.Total_Frames = Frame_Count (Frames)
                and then R.Description.Seekable, What & ": the description");
         loop
            R.Read (B, 1_000, S);
            exit when S /= Ok;
            Block;
            Place := Place + B.Frames;
         end loop;
         Check (S = End_Of_Stream and then Place = Frames, What & ": the length:" & Place'Image);
         for Target of Natural_Array'[Frames - 1, 0, Frames / 2, Frames / 3 + 1, Frames] loop
            R.Seek (Frame_Count (Target), S);
            Check (S = Ok and then R.Position = Frame_Count (Target), What & ": seek");
            Place := Target;
            R.Read (B, 50, S);
            if Target = Frames then
               Check_Status (S, End_Of_Stream, What & ": the end");
            else
               Check (S = Ok and then B.Frames > 0, What & ": after a seek");
               Block;
            end if;
         end loop;
         R.Seek (Frame_Count (Frames) + 1, S);
         Check_Status (S, Invalid_Argument, What & ": beyond the end");
      end Compare;

      Bits_Now : Positive := 16;

      function Integer_Value (Channel : Positive; Frame : Natural) return Long_Float is
        (Long_Float (Coded.Signal (Channel, Frame, Bits_Now)));

      function Float_Value (Channel : Positive; Frame : Natural) return Long_Float is
        ((if (Frame + Channel) mod 2 = 0 then -1.0 else 1.0) * (if Frame mod 3 = 0 then 0.5 else 1.0));
   begin
      for Little in Boolean loop
         for Bits of Natural_Array'[8, 12, 16, 20, 24, 32] loop
            Bits_Now := Bits;
            R.Open_Memory (PCM_File (2, Bits, 2_500, Little => Little), S);
            Compare ("PCM of" & Bits'Image & " bits", 2, Bits, 2_500, 0, Integer_Value'Access);
         end loop;
         for Bits of Natural_Array'[32, 64] loop
            R.Open_Memory (PCM_File (3, Bits, 1_200, Float_Samples => True, Little => Little), S);
            Compare ("floats of" & Bits'Image & " bits", 3, Bits, 1_200, 0, Float_Value'Access);
         end loop;
      end loop;
      --  A-law and mu-law: silence, the smallest and the largest values.
      for A_Law in Boolean loop
         declare
            Law : constant String := (if A_Law then "alaw" else "ulaw");

            function Value (Channel : Positive; Frame : Natural) return Long_Float is
              (if (Frame + Channel) mod 2 = 0 then (if A_Law then 32_256.0 else 32_124.0)
               else (if A_Law then -8.0 else 0.0));

            Loud  : constant Byte := (if A_Law then 16#AA# else 16#80#);
            Quiet : constant Byte := (if A_Law then 16#55# else 16#7F#);
         begin
            R.Open_Memory
              (Head & Description (Law, 0, 2, 1, 2, 8)
               & Chunk ("data", Edits & Byte_Array'([for K in Byte_Offset range 0 .. 2_399 =>
                                                       (if K / 2 mod 2 = K mod 2 then Quiet else Loud)])), S);
            Compare (Law, 2, 16, 1_200, 0, Value'Access);
            Check (R.Description.Codec = PCM, Law & ": the codec");
         end;
      end loop;
      --  A packet table presents a part of PCM too.
      Bits_Now := 16;
      R.Open_Memory (PCM_File (1, 16, 900, Extra => Table (900, 700, 150, 50, No_Bytes)), S);
      Compare ("PCM with priming frames", 1, 16, 700, 150, Integer_Value'Access);
      for Bits of Natural_Array'[16, 20, 24, 32] loop
         Bits_Now := Bits;
         for Channels in 1 .. 8 loop
            declare
               Item : constant ALAC_Case :=
                 (Shape => (Bits => Bits, Channels => Channels, Frame_Length => 512,
                             Low_Bytes => (if Bits = 32 then 2 elsif Bits = 24 then 1 else 0), others => <>),
                  Skip  => (if Channels mod 2 = 0 then 0 else 600), Drop => (if Channels < 4 then 0 else 40),
                  Overstated => Channels = 2);
            begin
               R.Open_Memory (ALAC_File (Item), S);
               --  ALAC orders its channels its own way, which the decoder keeps.
               Compare ("ALAC of" & Bits'Image & " bits," & Channels'Image & " channels", Channels, Bits,
                        Frames_Of (Item), Item.Skip, Integer_Value'Access);
               Check (R.Description.Codec = ALAC and then R.Diagnostics.Count = 1
                      and then DG.Contains (R.Diagnostics, DG.Seek_Out_Of_Range), "ALAC without other remarks");
            end;
         end loop;
      end loop;

      --  Data to the end of the file, strings and channel positions.
      Bits_Now := 16;
      declare
         Bytes : constant Byte_Array := PCM_Data (2, 16, 400, False, False);
      begin
         R.Open_Memory (Head & Description ("lpcm", 0, 4, 1, 2, 16) & Strings & Text ("data")
                        & Byte_Array'([1 .. 8 => 255]) & Edits & Bytes, S);
         Compare ("data of unknown size", 2, 16, 400, 0, Integer_Value'Access);
         declare
            Info : constant Desc.Description := R.Description;
         begin
            Check (Natural (Info.Tags.Length) = 2 and then Desc.Name (Info.Tags.Element (1)) = "title"
                   and then Desc.Value (Info.Tags.Element (1)) = "Low tide"
                   and then Desc.Value (Info.Tags.Element (2)) = "Nobody", "the strings");
         end;
      end;
      R.Open_Memory (PCM_File (3, 16, 4, Extra => Chunk ("chan", Number (16#1_0000#, 4) & Number (16#107#, 4)
                                                         & Number (0, 4))), S);
      Check (S = Ok and then R.Description.Channel_Mask_Known and then R.Description.Channel_Mask = 16#107#
             and then R.Description.Positions (3) = Desc.Front_Center, "a channel mask");
      R.Open_Memory (PCM_File (6, 16, 4, Extra => Chunk ("chan", Number (16#79_0006#, 4) & Number (0, 8))), S);
      Check (S = Ok and then R.Description.Positions = Desc.Default_Positions (6), "5.1 in WAVE order");
      R.Open_Memory (PCM_File (6, 16, 4, Extra => Chunk ("chan", Number (16#7C_0006#, 4) & Number (0, 8))), S);
      Check (S = Ok and then R.Description.Positions (1) = Desc.Unassigned, "5.1 in another order");
   end Signals;

   ------------------------------------------------------------------------------------------------------------
   --  M11-02

   procedure Damage (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R : Audiolib.Readers.Reader;
      B : Audiolib.Buffers.Buffer;
      S : Status_Code;

      procedure Expect (Data : Byte_Array; Want : Status_Code; Code : DG.Diagnostic_Code; What : String;
                        Bounds : Audiolib.Limits.Limits := Default) is
      begin
         R.Open_Memory (Data, S, Bounds);
         Check_Status (S, Want, What);
         Check_Diagnostic (R.Diagnostics, Code, What);
      end Expect;

      function Plain (Flags, Packet_Bytes, Packet_Frames, Channels, Bits : Natural; Format : String := "lpcm";
                      Rate : Positive := 48_000) return Byte_Array is
        (Head & Description (Format, Flags, Packet_Bytes, Packet_Frames, Channels, Bits, Rate)
         & Chunk ("data", Edits & Byte_Array'([1 .. 64 => 1])));

      Good  : constant Byte_Array := PCM_File (2, 16, 100);
      Item  : constant ALAC_Case := (Shape => (Frame_Length => 512, others => <>), others => <>);
      Whole : constant Byte_Array := ALAC_File (Item);
      Setup : constant Byte_Array := Chunk ("kuki", Coded.Cookie (Item.Shape));
      One   : constant Byte_Array := Coded.Packet (Item.Shape, 0, 512);
      Audio : constant Byte_Array := Chunk ("data", Edits & One & One);
      Start : constant Byte_Array := Head & Description ("alac", 0, 0, 512, 2, 0);
   begin
      Expect (Text ("caff") & Byte_Array'([0, 2]) & Good (Good'First + 6 .. Good'Last), Unsupported_Feature,
              DG.Caf_Unsupported_Format, "version 2");
      Expect (Head & Chunk ("data", Edits), Malformed, DG.Caf_Bad_Chunk, "no desc chunk first");
      Expect (Head, Malformed, DG.Caf_Bad_Chunk, "no chunk");
      Expect (Head & Chunk ("desc", [1 .. 31 => 0]), Malformed, DG.Caf_Bad_Format, "a short desc chunk");
      Expect (Head & Description ("lpcm", 0, 4, 1, 2, 16), Malformed, DG.Caf_Bad_Chunk, "no data chunk");
      Expect (Head & Description ("lpcm", 0, 4, 1, 2, 16) & Chunk ("data", [1 .. 3 => 0]), Malformed, DG.Caf_Bad_Chunk,
              "no edit count");
      Expect (Head & Description ("lpcm", 0, 4, 1, 2, 16) & Text ("free") & Number (100, 8), Malformed,
              DG.Caf_Chunk_Overflow, "a chunk beyond the file");
      Expect (Plain (0, 2, 1, 0, 16), Malformed, DG.Caf_Bad_Format, "no channels");
      Expect (Plain (0, 4, 2, 2, 16), Malformed, DG.Caf_Bad_Format, "two frames in a PCM packet");
      Expect (Plain (0, 3, 1, 2, 16), Malformed, DG.Caf_Bad_Format, "half samples");
      Expect (Plain (0, 4, 1, 2, 24), Malformed, DG.Caf_Bad_Format, "too many bits");
      Expect (Plain (0, 4, 1, 2, 0), Malformed, DG.Caf_Bad_Format, "no bits");
      Expect (Plain (0, 8, 1, 2, 16), Unsupported_Feature, DG.Caf_Unsupported_Format, "padding bytes");
      Expect (Plain (0, 16, 1, 2, 64), Unsupported_Feature, DG.Caf_Unsupported_Format, "64-bit integers");
      Expect (Plain (1, 4, 1, 2, 16), Unsupported_Feature, DG.Caf_Unsupported_Format, "16-bit floats");
      Expect (Plain (1, 16, 1, 2, 32), Malformed, DG.Caf_Bad_Format, "32-bit floats in 64 bits");
      Expect (Plain (0, 4, 1, 2, 16, "alaw"), Malformed, DG.Caf_Bad_Format, "A-law of 16 bits");
      Expect (Plain (0, 2, 2, 2, 8, "ulaw"), Malformed, DG.Caf_Bad_Format, "two frames in a mu-law packet");
      Expect (Plain (0, 2, 1, 2, 8, "alaw"), Over_Limit, DG.Generic_Limit, "Max_Packet_Bytes of A-law",
              (Default with delta Max_Packet_Bytes => 1));
      Expect (Plain (0, 0, 1_024, 2, 0, "aac "), Unsupported_Codec, DG.Caf_Unsupported_Format, "AAC");
      Expect (Plain (0, 4, 1, 2, 16), Over_Limit, DG.Generic_Limit, "Max_Channels",
              (Default with delta Max_Channels => 1));
      Expect (Plain (0, 4, 1, 2, 16), Over_Limit, DG.Generic_Limit, "Max_Sample_Rate",
              (Default with delta Max_Sample_Rate => 44_100));
      Expect (Plain (0, 4, 1, 2, 16), Over_Limit, DG.Generic_Limit, "Max_Packet_Bytes",
              (Default with delta Max_Packet_Bytes => 3));
      Expect (Good, Over_Limit, DG.Source_Too_Large, "Max_Input_Bytes", (Default with delta Max_Input_Bytes => 99));
      for Rate of Rate_Patterns'[[16#40#, 16#E5#, 16#88#, 16#80#, 16#80#, 0, 0, 0], [others => 0], [others => 255],
                                 [16#7F#, 16#F0#, others => 0], [16#41#, 16#E0#, others => 0]]
      loop
         declare
            Data : Byte_Array := Good;
         begin
            Data (Data'First + 20 .. Data'First + 27) := Rate;
            R.Open_Memory (Data, S);
            Check (S = (if Rate (2) = 16#E5# then Unsupported_Feature else Malformed), "a rate: " & S'Image);
         end;
      end loop;

      --  Cut and partial audio data.
      Expect (Good (Good'First .. Good'Last - 1), Ok, DG.Caf_Chunk_Overflow, "a cut file");
      Check (R.Description.Total_Frames = 99 and then DG.Contains (R.Diagnostics, DG.Caf_Partial_Frame),
             "the whole frames of a cut file");
      Expect (Good & Text ("info") & Number (50, 8), Ok, DG.Caf_Chunk_Overflow, "a cut chunk behind the data");

      --  ALAC and its table.
      Expect (Start & Audio, Malformed, DG.Caf_Bad_Format, "no configuration");
      Expect (Start & Setup & Audio, Malformed, DG.Caf_Bad_Packet_Table, "no packet table");
      Expect (Start & Setup & Audio & Chunk ("pakt", [1 .. 23 => 0]), Malformed, DG.Caf_Bad_Packet_Table,
              "a short packet table");
      Expect (Start & Setup & Audio & Table (3, 1_024, 0, 0, Size_Code (100)), Malformed, DG.Caf_Bad_Packet_Table,
              "fewer sizes than packets");
      Expect (Start & Setup & Audio & Table (2, 1_024, 0, 0, Byte_Array'([128, 128, 1])), Malformed,
              DG.Caf_Bad_Packet_Table, "an unfinished size");
      Expect (Start & Setup & Audio & Table (1, 512, 0, 0, Byte_Array'([1 .. 6 => 255])), Malformed,
              DG.Caf_Bad_Packet_Table, "a size of six bytes");
      Expect (Start & Setup & Audio & Chunk ("pakt", Byte_Array'([1 .. 32 => 255])), Malformed,
              DG.Caf_Bad_Packet_Table, "negative numbers");
      Expect (Head & Description ("alac", 0, 0, 0, 2, 0) & Setup & Audio & Table (0, 0, 0, 0, No_Bytes),
              Unsupported_Feature, DG.Caf_Unsupported_Format, "packets of varying length");
      Expect (Start & Setup & Audio & Table (3, 1_536, 0, 0, Size_Code (One'Length) & Size_Code (One'Length)
                                             & Size_Code (One'Length)), Ok, DG.Caf_Bad_Packet_Table,
              "a packet beyond the data");
      Check (R.Description.Total_Frames = 1_024, "the packets that are there");
      Expect (Whole, Over_Limit, DG.Generic_Limit, "Max_Block_Frames", (Default with delta Max_Block_Frames => 511));
      Expect (Whole, Over_Limit, DG.Generic_Limit, "Max_Setup_Bytes", (Default with delta Max_Setup_Bytes => 23));
      Expect (Whole, Over_Limit, DG.Generic_Limit, "a packet above Max_Packet_Bytes",
              (Default with delta Max_Packet_Bytes => 50));
      Expect (Head & Description ("alac", 0, 0, 512, 2, 0, 44_100) & Setup & Audio
              & Table (1, 512, 0, 0, Size_Code (One'Length)), Ok, DG.Config_Mismatch, "another rate in desc");

      --  A damaged packet costs its own frames.
      declare
         Data  : Byte_Array := Whole;
         Place : Byte_Offset := Data'First;
      begin
         while Data (Place .. Place + 3) /= Text ("data") loop
            Place := Place + 1;
         end loop;
         Data (Place + 16 .. Place + 19) := [others => 255];
         R.Open_Memory (Data, S);
         Check_Status (S, Ok, "a damaged packet opens");
         R.Read (B, 100, S);
         Check (S in Malformed | Truncated and then B.Frames = 0, "a damaged packet: " & S'Image);
         R.Read (B, 100, S);
         Check (S = Ok and then R.Position = 612
                and then Integer_64 (B.Integer_Sample (1, 0)) = Coded.Signal (1, 512, 16), "the packet behind it");
      end;
   end Damage;

   procedure Mutations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R     : Audiolib.Readers.Reader;
      B     : Audiolib.Buffers.Buffer;
      S     : Status_Code;
      State : Unsigned_64 := 11;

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
                  R.Seek (Frame_Count (Next (2_000)), S);
               end if;
            end loop;
         end if;
      end Run;

      procedure Mutate (Good : Byte_Array; Rounds : Positive) is
      begin
         for Round in 1 .. Rounds loop
            declare
               Data : Byte_Array := Good;
            begin
               for K in 0 .. Next (4) loop
                  --  Mostly the headers.
                  Data (Data'First + Byte_Offset (Next (if Round mod 3 = 0 then Data'Length else 200))) :=
                    Byte (Next (256));
               end loop;
               Run (Data);
            end;
         end loop;
         for Last in Good'First - 1 .. Good'First + 250 loop
            Run (Good (Good'First .. Last));
         end loop;
      end Mutate;

      Item : constant ALAC_Case := (Shape => (Frame_Length => 256, others => <>), others => <>);
   begin
      Mutate (PCM_File (2, 16, 300, Extra => Strings), 4_000);
      Mutate (ALAC_File (Item), 6_000);
      Check (True, "no exception");
   end Mutations;

   procedure Editing (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Ada.Strings.Unbounded;
      Data : constant Byte_Array := PCM_File (2, 16, 300, Extra => Strings);
      Raw : String (1 .. Data'Length) with Import, Address => Data'Address;
      Head, Tail : Unbounded_String;
      Skip, Size : Natural;
      Status : Status_Code;
      Diags : DG.Diagnostic_List;
      R : Readers.Reader;
   begin
      Container_Tags.Rewrite (Raw, Flac_Tags.Title, "High tide", Head, Tail, Skip, Size, Status, Diags);
      Check (Status = Ok and then Size = 1_216, "CAF unchanged data chunk");
      R.Open_Memory (Text (To_String (Head) & Raw (Skip + 1 .. Skip + Size) & To_String (Tail)), Status);
      Check (Status = Ok and then (for some V of R.Description.Tags => Desc.Value (V) = "High tide")
             and then (for some V of R.Description.Tags => Desc.Value (V) = "Nobody"), "CAF replace and retain");
      Container_Tags.Rewrite (Raw & Raw, Flac_Tags.Title, "", Head, Tail, Skip, Size, Status, Diags);
      Check (Status /= Ok and Size = 0, "reject malformed CAF");
      declare
         Image : constant String := Character'Val (137) & "PNG" & ASCII.CR & ASCII.LF &
           Character'Val (26) & ASCII.LF & "test";
         Other : constant String := "uuid" & String'(1 .. 7 => ASCII.NUL) & Character'Val (16) &
           "unrelated-record";
         File : Sources.Memory_Source;
         Seen : Boolean := False;
         procedure Receive (Bytes : Byte_Array; Accepted : out Boolean) is
         begin
            Seen := Bytes = Text (Image);
            Accepted := True;
         end Receive;
      begin
         Container_Tags.Rewrite (Raw & Other, Flac_Tags.Front_Cover, Image, Head, Tail, Skip, Size, Status, Diags);
         Check (Status = Ok and then Size = 1_216, "insert CAF artwork");
         declare
            Result : constant String := To_String (Head) & Raw (Skip + 1 .. Skip + Size) & To_String (Tail);
         begin
            File.Set (Text (Result));
            Pictures.Embedded (File, Receive'Access);
            Check (Seen, "CAF artwork extraction skips unrelated UUID");
            Container_Tags.Rewrite (Result, Flac_Tags.Front_Cover, "", Head, Tail, Skip, Size, Status, Diags);
            Check (Status = Ok and then To_String (Head) & Result (Skip + 1 .. Skip + Size) &
                   To_String (Tail) = Raw & Other, "remove only CAF artwork");
         end;
      end;
   end Editing;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Signals'Access, "M11-01 Core Audio files of PCM and ALAC give the signal exactly");
      Register_Routine (T, Damage'Access, "M11-02 damaged and unsupported Core Audio files give their status");
      Register_Routine (T, Mutations'Access, "M11-03 mutated Core Audio files never raise");
      Register_Routine (T, Editing'Access, "M11 CAF text replacement");
   end Register_Tests;

end Audiolib.Testing.Test_CAF;
