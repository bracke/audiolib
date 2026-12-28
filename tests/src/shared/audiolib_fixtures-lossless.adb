package body Audiolib_Fixtures.Lossless is

   use Interfaces;
   use type Ada.Streams.Stream_Element;
   use type Ada.Streams.Stream_Element_Offset;
   use type Ada.Streams.Stream_Element_Array;

   subtype Place is Ada.Streams.Stream_Element_Offset;

   procedure Put_CRC (B : in out Builder; Data : Byte_Array) is
      C : Unsigned_32 := 16#FFFF_FFFF#;
   begin
      for V of Data loop
         C := C xor Unsigned_32 (V);
         for K in 1 .. 8 loop
            C := (if (C and 1) = 1 then Shift_Right (C, 1) xor 16#EDB8_8320# else Shift_Right (C, 1));
         end loop;
      end loop;
      B.U32_LE (not C);
   end Put_CRC;

   function TTA_Sample (Item : TTA_Shape; Channel : Positive; Frame : Natural) return Integer_64 is
     (Integer_Signal (Channel, Frame, Item.Bits) / (if Frame / 1_000 mod 2 = 0 then 1 else 100));

   ------------------------------------------------------------------------------------------------------------
   --  The TTA encoder. Arithmetic is modulo 2**32, as in the decoder.

   function Signed (Value : Unsigned_32) return Integer_64 is
     (if Value >= 2 ** 31 then Integer_64 (Value) - 2 ** 32 else Integer_64 (Value));

   function Raw (Value : Integer_64) return Unsigned_32 is
     (Unsigned_32 (Unsigned_64'Mod (Value) and 16#FFFF_FFFF#));

   type Taps is array (0 .. 7) of Unsigned_32;

   type State is record
      K0, K1       : Natural := 10;
      Sum0, Sum1   : Unsigned_32 := 2 ** 14;
      Weights, Steps, Past : Taps := [others => 0];
      Error, Last  : Integer_64 := 0;
   end record;

   type State_List is array (Positive range <>) of State;

   function TTA_Packet (Item : TTA_Shape; Index : Natural) return Byte_Array is
      First  : constant Natural := Index * TTA_Block (Item);
      Count  : constant Positive := Positive'Min (TTA_Block (Item), Item.Frames - First);
      Shift  : constant Positive := (if (Item.Bits + 7) / 8 = 2 then 9 else 10);
      Slope  : constant Positive := (if Item.Bits <= 8 then 4 else 5);
      States : State_List (1 .. Item.Channels);
      B      : Builder;
      Held   : Unsigned_64 := 0;
      Filled : Natural := 0;

      procedure Put (Value : Unsigned_32; Width : Natural) is
      begin
         Held := Held or Shift_Left (Unsigned_64 (Value), Filled);
         Filled := Filled + Width;
         while Filled >= 8 loop
            B.U8 (Natural (Held and 255));
            Held := Shift_Right (Held, 8);
            Filled := Filled - 8;
         end loop;
      end Put;

      procedure Put_Ones (Number : Natural) is
      begin
         for K in 1 .. Number loop
            Put (1, 1);
         end loop;
         Put (0, 1);
      end Put_Ones;

      procedure Adapt (K : in out Natural; Sum : in out Unsigned_32; Value : Unsigned_32) is
      begin
         Sum := Sum + Value - Sum / 16;
         if K > 0 and then Sum < 2 ** (K + 4) then
            K := K - 1;
         elsif Sum > 2 ** (K + 5) then
            K := K + 1;
         end if;
      end Adapt;

      procedure Put_Value (S : in out State; Value : Integer_64) is
         --  What the fixed predictor leaves, then what the filter leaves.
         Rest  : constant Unsigned_32 :=
           Raw (Value) - Shift_Right_Arithmetic (Raw (S.Last * (2 ** Slope - 1)), Slope);
         Sum   : Unsigned_32 := 2 ** (Shift - 1);
         Error : Integer_64;
         Code  : Unsigned_32;
         Above : Unsigned_32;
      begin
         S.Last := Value;
         for K in Taps'Range loop
            if S.Error < 0 then
               S.Weights (K) := S.Weights (K) - S.Steps (K);
            elsif S.Error > 0 then
               S.Weights (K) := S.Weights (K) + S.Steps (K);
            end if;
            Sum := Sum + S.Past (K) * S.Weights (K);
         end loop;
         Error := Signed (Rest - Shift_Right_Arithmetic (Sum, Shift));
         S.Error := Error;
         S.Steps (0 .. 3) := S.Steps (1 .. 4);
         S.Past (0 .. 3) := S.Past (1 .. 4);
         for K in 4 .. 7 loop
            --  The signs of the past values, times 1, 2, 2 and 4.
            S.Steps (K) := Raw ((if Signed (S.Past (K)) < 0 then -1 else 1)
                                * (case K is when 4 => 1, when 5 | 6 => 2, when others => 4));
         end loop;
         S.Past (4) := -S.Past (5);
         S.Past (5) := -S.Past (6);
         S.Past (6) := Rest - S.Past (7);
         S.Past (7) := Rest;
         S.Past (5) := S.Past (5) + S.Past (6);
         S.Past (4) := S.Past (4) + S.Past (5);
         Code := (if Error > 0 then Raw (2 * Error - 1) else Raw ((-2) * Error));
         if Code >= 2 ** S.K0 then
            Above := Code - 2 ** S.K0;
            Put_Ones (1 + Natural (Shift_Right (Above, S.K1)));
            Put (Above and (2 ** S.K1 - 1), S.K1);
            Adapt (S.K1, S.Sum1, Above);
         else
            Put_Ones (0);
            Put (Code, S.K0);
         end if;
         Adapt (S.K0, S.Sum0, Code);
      end Put_Value;
   begin
      for F in First .. First + Count - 1 loop
         declare
            X    : array (1 .. Item.Channels) of Integer_64;
            Step : Integer_64 := 0;
         begin
            for C in X'Range loop
               X (C) := TTA_Sample (Item, C, F);
            end loop;
            for C in 1 .. Item.Channels - 1 loop
               Step := X (C + 1) - X (C);
               Put_Value (States (C), Step);
            end loop;
            Put_Value (States (Item.Channels), X (Item.Channels) - Step / 2);
         end;
      end loop;
      if Filled > 0 then
         Put (0, 8 - Filled);
      end if;
      Put_CRC (B, B.To_Array);
      return B.To_Array;
   end TTA_Packet;

   function TTA_File (Item : TTA_Shape) return Byte_Array is
      Head, Sizes, Data : Builder;
   begin
      Head.Text ("TTA1");
      Head.U16_LE (1);
      Head.U16_LE (Item.Channels);
      Head.U16_LE (Item.Bits);
      Head.U32_LE (Unsigned_32 (Item.Rate));
      Head.U32_LE (Unsigned_32 (Item.Frames));
      Put_CRC (Head, Head.To_Array);
      for K in 0 .. (Item.Frames - 1) / TTA_Block (Item) loop
         declare
            Packet : constant Byte_Array := TTA_Packet (Item, K);
         begin
            Sizes.U32_LE (Packet'Length);
            Data.Bytes (Packet);
         end;
      end loop;
      Put_CRC (Sizes, Sizes.To_Array);
      return Head.To_Array & Sizes.To_Array & Data.To_Array;
   end TTA_File;

   function Cases return Case_Array is (
     [(new String'("tta 16-bit stereo"), (others => <>),
       new String'("c273ece769595dcf864dc282940db43b17263ce8c77addbfdee061dafd686fd9")),
      (new String'("tta 8-bit mono"), (Channels => 1, Bits => 8, others => <>),
       new String'("a919d0b3c94310442869f29ef9868a05395d7f8e21736b527786c162aa634929")),
      (new String'("tta 24-bit 5.1"), (Channels => 6, Bits => 24, Rate => 11_025, Frames => 15_000),
       new String'("153118b5a1157a2424ab8e965ec9d3fc2fe4055dfdc2f918b0003ba899fbd817")),
      (new String'("tta 16-bit, whole blocks"), (Channels => 2, Bits => 16, Rate => 8_000, Frames => 16_718),
       new String'("24e962317e24bef3f6aa45399ba119811ce0a00f20ef3b6c4e2532af637753a3"))]);

   ------------------------------------------------------------------------------------------------------------

   function AIFF_File
     (Kind     : String;
      Channels : Positive;
      Bits     : Natural;
      Frames   : Natural;
      Data     : Byte_Array;
      Rate     : Byte_Array := [16#40#, 16#0E#, 16#AC#, 16#44#, 0, 0, 0, 0, 0, 0]) return Byte_Array
   is
      Inside, B : Builder;

      procedure Chunk (Id : String; Bytes : Byte_Array) is
      begin
         Inside.Text (Id);
         Inside.U32_BE (Bytes'Length);
         Inside.Bytes (Bytes);
         if Bytes'Length mod 2 = 1 then
            Inside.U8 (0);
         end if;
      end Chunk;

      Common, Sound, Name : Builder;
   begin
      Inside.Text (if Kind = "" then "AIFF" else "AIFC");
      Common.U16_BE (Channels);
      Common.U32_BE (Unsigned_32 (Frames));
      Common.U16_BE (Bits);
      Common.Bytes (Rate);
      if Kind /= "" then
         Common.Text (Kind);
         Common.U16_BE (0);
      end if;
      Name.Text ("A name");
      Chunk ("COMM", Common.To_Array);
      Chunk ("NAME", Name.To_Array);
      --  Four bytes before the first sample, as files made for block devices have.
      Sound.U32_BE (4);
      Sound.U32_BE (0);
      Sound.U32_BE (16#DEAD_BEEF#);
      Sound.Bytes (Data);
      Chunk ("SSND", Sound.To_Array);
      B.Text ("FORM");
      B.U32_BE (Unsigned_32 (Inside.Length));
      B.Bytes (Inside.To_Array);
      return B.To_Array;
   end AIFF_File;

   function AU_File
     (Encoding   : Natural;
      Channels   : Positive;
      Data       : Byte_Array;
      Size_Known : Boolean := True;
      Note       : String := "") return Byte_Array
   is
      B : Builder;
   begin
      B.Text (".snd");
      B.U32_BE (Unsigned_32 (24 + (Note'Length + 7) / 8 * 8));
      B.U32_BE (if Size_Known then Data'Length else 16#FFFF_FFFF#);
      B.U32_BE (Unsigned_32 (Encoding));
      B.U32_BE (22_050);
      B.U32_BE (Unsigned_32 (Channels));
      B.Text (Note);
      while B.Length mod 8 /= 0 loop
         B.U8 (0);
      end loop;
      B.Bytes (Data);
      return B.To_Array;
   end AU_File;

   function Number (Data : Byte_Array; At_Place : Place) return Natural is
     (Natural (Data (At_Place)) + Natural (Data (At_Place + 1)) * 2 ** 8 + Natural (Data (At_Place + 2)) * 2 ** 16
      + Natural (Data (At_Place + 3)) * 2 ** 24);

   procedure Put_64 (B : in out Builder; Value : Natural) is
   begin
      B.U32_LE (Unsigned_32 (Value));
      B.U32_LE (0);
   end Put_64;

   function To_RF64 (Wave : Byte_Array; Signature : String := "RF64") return Byte_Array is
      Data : Byte_Array := Wave (Wave'First + 12 .. Wave'Last);
      At_Place : Place := Data'First;
      Size : Natural := 0;
      B    : Builder;
   begin
      while At_Place + 7 <= Data'Last loop
         Size := Number (Data, At_Place + 4);
         exit when Data (At_Place .. At_Place + 3) = [16#64#, 16#61#, 16#74#, 16#61#];
         At_Place := At_Place + 8 + Place (Size + Size mod 2);
      end loop;
      Data (At_Place + 4 .. At_Place + 7) := [others => 16#FF#];
      B.Text (Signature);
      B.U32_LE (16#FFFF_FFFF#);
      B.Text ("WAVEds64");
      B.U32_LE (28);
      Put_64 (B, Wave'Length - 8 + 36);
      Put_64 (B, Size);
      Put_64 (B, 0);
      B.U32_LE (0);
      B.Bytes (Data);
      return B.To_Array;
   end To_RF64;

   function To_Wave64 (Wave : Byte_Array) return Byte_Array is
      Tail     : constant Byte_Array :=
        [16#F3#, 16#AC#, 16#D3#, 16#11#, 16#8C#, 16#D1#, 16#00#, 16#C0#, 16#4F#, 16#8E#, 16#DB#, 16#8A#];
      At_Place : Place := Wave'First + 12;
      Size     : Natural;
      B        : Builder;
   begin
      B.Text ("riff");
      B.Bytes ([16#2E#, 16#91#, 16#CF#, 16#11#, 16#A5#, 16#D6#, 16#28#, 16#DB#, 16#04#, 16#C1#, 0, 0]);
      Put_64 (B, 0);
      B.Text ("wave");
      B.Bytes (Tail);
      while At_Place + 7 <= Wave'Last loop
         Size := Number (Wave, At_Place + 4);
         --  Every WAVE chunk with a Wave64 name of the same kind; the others stand under a name nobody knows.
         B.Bytes (Wave (At_Place .. At_Place + 3));
         if Wave (At_Place) in Character'Pos ('f') | Character'Pos ('d') then
            B.Bytes (Tail);
         else
            B.Bytes ([1 .. 12 => 7]);
         end if;
         Put_64 (B, 24 + Size);
         B.Bytes (Wave (At_Place + 8 .. At_Place + 7 + Place (Size)));
         while B.Length mod 8 /= 0 loop
            B.U8 (0);
         end loop;
         At_Place := At_Place + 8 + Place (Size + Size mod 2);
      end loop;
      B.Patch_U32_LE (16, Unsigned_32 (B.Length));
      return B.To_Array;
   end To_Wave64;

   function Matroska_WavPack (File : Byte_Array; Index : Natural) return Byte_Array is
      At_Place : Place := File'First;
      Current  : Integer := -1;
      Size     : Place;
      Flags    : Unsigned_32;
      B        : Builder;
   begin
      while At_Place + 31 <= File'Last loop
         Size := Place (Number (File, At_Place + 4)) + 8;
         exit when At_Place + Size - 1 > File'Last;
         Flags := Unsigned_32 (File (At_Place + 24)) + Unsigned_32 (File (At_Place + 25)) * 256;
         if (Flags and 16#800#) /= 0 then
            Current := Current + 1;
         end if;
         if Current = Index then
            if B.Length = 0 then
               B.Bytes (File (At_Place + 20 .. At_Place + 23));
            end if;
            B.Bytes (File (At_Place + 24 .. At_Place + 31));
            if (Flags and 16#1800#) /= 16#1800# then
               B.U32_LE (Unsigned_32 (Size - 32));
            end if;
            B.Bytes (File (At_Place + 32 .. At_Place + Size - 1));
            exit when (Flags and 16#1000#) /= 0;
         end if;
         At_Place := At_Place + Size;
      end loop;
      return B.To_Array;
   end Matroska_WavPack;

   function Samples return Sample_List is (
     [(new String'("lossless-audio/encrypted.tta"), 0, 0, False, 0,
       new String'("")),
      (new String'("lossless-audio/inside.tta"), 2, 16, False, 524_277,
       new String'("e49465b81ff556bf7d9403c7a489f5c4b2a72d0f84f577b019b6950d77b2cf9b")),
      (new String'("lossless-audio/luckynight-partial.tta"), 2, 16, False, 414_720,
       new String'("e5aac26031fa873fd612c04109dbbbf22c5c5309ee85e0770da39156fddefef0")),
      (new String'("lossless-audio/luckynight-partial.wv"), 2, 16, False, 418_950,
       new String'("5bfce5f3ee0609d443383f01d90760e732d9aac5a9f56c2421d6215e00cd4ca7")),
      (new String'("wavpack/lossless/12bit-partial.wv"), 2, 16, False, 859_950,
       new String'("cb2f7ffad9671674648ab1a49e52ab2ab7a43ab5cacc79854244a6369d2dd2d0")),
      (new String'("wavpack/lossless/16bit-partial.wv"), 2, 16, False, 485_100,
       new String'("dc6a5f67642b4437a3294715c48d21af6b39adffcb1a522124d0a04c991485d0")),
      (new String'("wavpack/lossless/24bit-partial.wv"), 2, 24, False, 242_550,
       new String'("7ac2bef37484dff1ece9bec32451c4af0b67fca97f6e5cba0f6daaeee52b7b64")),
      (new String'("wavpack/lossless/32bit_float-partial.wv"), 2, 32, True, 176_400,
       new String'("bceb8a4c8374c427d3e6960982777d5c7132a46af0ac77d952bf756a0ddd25b6")),
      (new String'("wavpack/lossless/32bit_int-partial.wv"), 2, 32, False, 154_350,
       new String'("241735a51ee48fd3a5d80427d6856d75342410fb9fa6486c2113e2691dacc04f")),
      (new String'("wavpack/lossless/8bit-partial.wv"), 2, 8, False, 1_300_950,
       new String'("281eebc3d02c5377b44716484b43b97e5a5298406e4afe4945d9f8544686e56d")),
      (new String'("wavpack/lossless/dsd.wv"), 0, 0, False, 0,
       new String'("")),
      (new String'("wavpack/lossy/2.0_32-bit_float.wv"), 2, 32, True, 1_148_792,
       new String'("4c39ef5d1fb21d1cf4e5e7e029d50ced0dcd73b497055378386881b81c85624b")),
      (new String'("wavpack/lossy/4.0_16-bit.wv"), 4, 16, False, 1_148_792,
       new String'("66ae02d8231a94e8147739790d36525d02db94b06e5346bf824782d5294144c7")),
      (new String'("wavpack/lossy/4.0_24-bit.wv"), 4, 24, False, 1_148_792,
       new String'("75c4667e235c0c54e5618e126ec165f07bf9c88c2959e2051d1ed30c83583366")),
      (new String'("wavpack/lossy/4.0_32-bit_int.wv"), 4, 32, False, 1_148_792,
       new String'("2f77f8dfa5cc2fe27bd7b515334cf913b18dd1892dea6d7ac00fa21f73b1db1a")),
      (new String'("wavpack/lossy/4.0_8-bit.wv"), 4, 8, False, 1_148_792,
       new String'("9bfb74d98ddf5b6aeedbfcb73d291ff007a6d799d1e36e499a6e5c4057096ac2")),
      (new String'("wavpack/num_channels/edward_4.0_16bit-partial.wv"), 4, 16, False, 576_000,
       new String'("a7c593345ca8e82a33b3c2ddbff5157507e37186df4706d6332e600e8c1625ad")),
      (new String'("wavpack/num_channels/eva_2.22_6.1_16bit-partial.wv"), 7, 16, False, 168_000,
       new String'("f57e6ebb8a3a52ca82c842bf0447963bca1a27ecafd64555253caba0678151a1")),
      (new String'("wavpack/num_channels/mono_16bit_int.wv"), 1, 16, False, 1_148_792,
       new String'("6f6349e079cc5c7f3b6732e626b4fc47dfa1586b1c73f13c0be30cb6fff4e5e9")),
      (new String'("wavpack/num_channels/mono_float-partial.wv"), 1, 32, True, 384_000,
       new String'("4ae29d120a967d30c58d7504f87295e20b8b8e0da2598058d9f3c6b7cae53dff")),
      (new String'("wavpack/num_channels/panslab_sample_5.1_16bit-partial.wv"), 6, 16, False, 312_000,
       new String'("d73efcc69fc54c8c8fc60370a113e2bfe2d5b40dc63266bb4fa18aa9a4aae3f7")),
      (new String'("wavpack/num_channels/panslab_sample_7.1_16bit-partial.wv"), 8, 16, False, 264_000,
       new String'("11a0cb23ecf6a1870bc7a232a103b62c5f49045f001f55baf5a388af43c6d281")),
      (new String'("wavpack/special/clipping.wv"), 2, 16, False, 1_005_596,
       new String'("84d8cc28b5e8d0574b079719ac54e22508e8d1d168f655dbe83bf11a97b4e83d")),
      (new String'("wavpack/special/false_stereo.wv"), 2, 16, False, 1_088_433,
       new String'("2d42e2482222abe2c9b3a84b391ab29a71fda32c3833c5c862cdac084e5d205f")),
      (new String'("wavpack/special/zero_lsbs.wv"), 2, 16, False, 1_085_136,
       new String'("ed31a6723f9bf12a40454286baa523067e78546a2f516534fe0fab28af43d72b")),
      (new String'("wavpack/speed_modes/default-partial.wv"), 2, 16, False, 463_050,
       new String'("83d2dbb3f11e92ba7bd9b19ae007d013b5d3ffa8ea3972cb1aabc4512f06f846")),
      (new String'("wavpack/speed_modes/fast-partial.wv"), 2, 16, False, 418_950,
       new String'("f0695b7364b5e168b26ebe022b8f09d67de5521f0763234c4649281e438d4700")),
      (new String'("wavpack/speed_modes/high-partial.wv"), 2, 16, False, 441_000,
       new String'("eb3e091dfe6c047f59f48c90b578113c90db1ab69961eca7c067676828b03077")),
      (new String'("wavpack/speed_modes/vhigh-partial.wv"), 2, 16, False, 441_000,
       new String'("eb3e091dfe6c047f59f48c90b578113c90db1ab69961eca7c067676828b03077"))]);

end Audiolib_Fixtures.Lossless;
