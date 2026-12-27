with Ada.Numerics.Long_Elementary_Functions;

package body Audiolib_Fixtures.ADPCM is

   use Interfaces;
   use type Ada.Streams.Stream_Element_Offset;

   subtype Code is Natural range 0 .. 15;

   --  The step table is close to 7 * 1.1 ** N; these are the published values.
   IMA_Steps : constant array (0 .. 88) of Positive :=
     [7, 8, 9, 10, 11, 12, 13, 14, 16, 17,
      19, 21, 23, 25, 28, 31, 34, 37, 41, 45,
      50, 55, 60, 66, 73, 80, 88, 97, 107, 118,
      130, 143, 157, 173, 190, 209, 230, 253, 279, 307,
      337, 371, 408, 449, 494, 544, 598, 658, 724, 796,
      876, 963, 1_060, 1_166, 1_282, 1_411, 1_552, 1_707, 1_878, 2_066,
      2_272, 2_499, 2_749, 3_024, 3_327, 3_660, 4_026, 4_428, 4_871, 5_358,
      5_894, 6_484, 7_132, 7_845, 8_630, 9_493, 10_442, 11_487, 12_635, 13_899,
      15_289, 16_818, 18_500, 20_350, 22_385, 24_623, 27_086, 29_794, 32_767];

   Pairs : constant array (0 .. 6, 1 .. 2) of Integer :=
     [[256, 0], [512, -256], [0, 0], [192, 64], [240, 0], [460, -208], [392, -232]];

   Scales : constant array (Natural range 0 .. 8) of Positive := [230, 230, 230, 230, 307, 409, 512, 614, 768];

   --  A decoder of one channel, for all three layouts.
   type Track is record
      Last, Before : Integer := 0;
      Step         : Natural := 0;  --  the step size (Microsoft) or its index (IMA)
      Pair         : Natural := 0;
   end record;

   function Clip (Value : Long_Long_Integer) return Integer is
     (if Value > 32_767 then 32_767 elsif Value < -32_768 then -32_768 else Integer (Value));

   function After (Kind : Variant; From : Track; Next : Code) return Track is
      Result : Track := From;
      Size   : constant Natural := Next mod 8;
      Change : Natural;
   begin
      Result.Before := From.Last;
      if Kind = Microsoft then
         declare
            Guess : constant Long_Long_Integer :=
              (Long_Long_Integer (From.Last) * Long_Long_Integer (Pairs (From.Pair, 1))
               + Long_Long_Integer (From.Before) * Long_Long_Integer (Pairs (From.Pair, 2))) / 256;
            Value : constant Integer := (if Next > 7 then Next - 16 else Next);
         begin
            Result.Last := Clip (Guess + Long_Long_Integer (Value) * Long_Long_Integer (From.Step));
            Result.Step := Integer'Max (16, From.Step * Scales (abs Value) / 256);
         end;
      else
         --  The bits of the code count for the step, its half and its quarter; an eighth is always added.
         Change := IMA_Steps (From.Step) / 8;
         for Bit in 0 .. 2 loop
            if Size / 2 ** (2 - Bit) mod 2 = 1 then
               Change := Change + IMA_Steps (From.Step) / 2 ** Bit;
            end if;
         end loop;
         Result.Last := Clip (Long_Long_Integer (From.Last) + Long_Long_Integer (if Next > 7 then -Change else Change));
         Result.Step :=
           Integer'Max (0, Integer'Min (88, From.Step + (if Size < 4 then -1 else 2 * (Size - 3))));
      end if;
      return Result;
   end After;

   --  A tone that grows louder and fades, with a burst of clicks.
   function Signal (Channel : Positive; Frame : Natural) return Integer is
      use Ada.Numerics.Long_Elementary_Functions;
      Time  : constant Long_Float := Long_Float (Frame);
      Slow  : constant Long_Float := 0.5 - 0.5 * Cos (Time / 700.0);
      Tone  : constant Long_Float := Sin (Time * (0.05 + 0.07 * Long_Float (Channel))) + 0.3 * Sin (Time * 0.9);
      Click : constant Long_Float := (if Frame mod 311 < 3 then 0.9 else 0.0);
   begin
      return Integer (Long_Float'Max (-1.0, Long_Float'Min (1.0, 0.8 * Slow * Tone + Click)) * 32_000.0);
   end Signal;

   function Block_Frames (Item : Shape) return Positive is
     (case Item.Kind is
         when Microsoft => 2 + (Item.Block_Bytes - 7 * Item.Channels) * 2 / Item.Channels,
         when DVI       => 1 + (Item.Block_Bytes - 4 * Item.Channels) * 2 / Item.Channels,
         when QuickTime => 64);

   procedure Write (Item : Shape; Data : in out Builder; Samples : out Sample_Array) is
      Frames : constant Positive := Block_Frames (Item);
      Lead   : constant Natural := (case Item.Kind is when Microsoft => 2, when DVI => 1, when QuickTime => 0);
      Tracks : array (1 .. Item.Channels) of Track;
      Starts : array (1 .. Item.Channels) of Track;
      Codes  : array (1 .. Item.Channels, 0 .. Frames - 1) of Code := [others => [others => 0]];
      State  : Unsigned_32 := 99;

      function Random (Bound : Positive) return Natural is
      begin
         State := State * 1_103_515_245 + 12_345;
         return Natural (Shift_Right (State, 16) mod Unsigned_32 (Bound));
      end Random;

      --  The code whose sample comes closest, of those that leave the step within reason.
      function Best (From : Track; Wanted : Integer) return Code is
         Result : Code := 0;
      begin
         for Try in Code loop
            if abs (After (Item.Kind, From, Try).Last - Wanted) < abs (After (Item.Kind, From, Result).Last - Wanted)
              and then After (Item.Kind, From, Try).Step <= 8_192
            then
               Result := Try;
            end if;
         end loop;
         return Result;
      end Best;

      function Word (Value : Integer) return Natural is (if Value < 0 then Value + 65_536 else Value);

      --  Choose the codes of one block, and compute what they give.
      procedure Fill (Block : Natural; C : Positive) is
         T     : Track renames Tracks (C);
         Wild  : constant Boolean := Item.Wild and then Block mod 4 = 3;
         First : constant Natural := Block * Frames;
      begin
         case Item.Kind is
            when Microsoft =>
               T := (Last => Signal (C, First + 1), Before => Signal (C, First),
                     Step => Integer'Max (16, Integer'Min (T.Step, 32_767)), Pair => (Block + C) mod 7);
               Samples (C, First) := Integer_32 (T.Before);
               Samples (C, First + 1) := Integer_32 (T.Last);
            when DVI =>
               T.Last := Signal (C, First);
               Samples (C, First) := Integer_32 (T.Last);
            when QuickTime =>
               if Wild then
                  --  A header that does not follow from the block before.
                  T := (Last => 128 * (Random (400) - 200), Step => Random (89), others => 0);
               end if;
         end case;
         Starts (C) := T;
         for N in Lead .. Frames - 1 loop
            Codes (C, N) :=
              (if not Wild then Best (T, Signal (C, First + N))
               elsif Random (8) = 0 and then (Item.Kind /= Microsoft or else T.Step < 4_000) then Random (16)
               elsif Item.Kind = Microsoft then (13 + Random (7)) mod 16
               else Random (4) + 8 * Random (2));
            T := After (Item.Kind, T, Codes (C, N));
            Samples (C, First + N) := Integer_32 (T.Last);
         end loop;
      end Fill;

      procedure Put_Microsoft is
         Half : Natural := 0;
         Even : Boolean := True;
      begin
         for Start of Starts loop
            Data.U8 (Start.Pair);
         end loop;
         for Start of Starts loop
            Data.U16_LE (Start.Step);
         end loop;
         for Start of Starts loop
            Data.U16_LE (Word (Start.Last));
         end loop;
         for Start of Starts loop
            Data.U16_LE (Word (Start.Before));
         end loop;
         for N in Lead .. Frames - 1 loop
            for C in Starts'Range loop
               if Even then
                  Half := Codes (C, N);
               else
                  Data.U8 (16 * Half + Codes (C, N));
               end if;
               Even := not Even;
            end loop;
         end loop;
      end Put_Microsoft;

      procedure Put_DVI is
         N : Positive := 1;
      begin
         for Start of Starts loop
            Data.U16_LE (Word (Start.Last));
            Data.U8 (Start.Step);
            Data.U8 (0);
         end loop;
         while N < Frames loop
            for C in Starts'Range loop
               for K in 0 .. 3 loop
                  Data.U8 (Codes (C, N + 2 * K) + 16 * Codes (C, N + 2 * K + 1));
               end loop;
            end loop;
            N := N + 8;
         end loop;
      end Put_DVI;

      procedure Put_QuickTime is
      begin
         for C in Starts'Range loop
            Data.U16_BE (Word (Starts (C).Last) / 128 * 128 + Starts (C).Step);
            for N in 0 .. 31 loop
               Data.U8 (Codes (C, 2 * N) + 16 * Codes (C, 2 * N + 1));
            end loop;
         end loop;
      end Put_QuickTime;
   begin
      for Block in 0 .. Item.Blocks - 1 loop
         for C in 1 .. Item.Channels loop
            Fill (Block, C);
         end loop;
         case Item.Kind is
            when Microsoft => Put_Microsoft;
            when DVI       => Put_DVI;
            when QuickTime => Put_QuickTime;
         end case;
      end loop;
   end Write;

   function Blocks (Item : Shape) return Byte_Array is
      Data    : Builder;
      Samples : Sample_Array (1 .. Item.Channels, 0 .. Item.Blocks * Block_Frames (Item) - 1);
   begin
      Write (Item, Data, Samples);
      return Data.To_Array;
   end Blocks;

   function Format (Item : Shape) return Byte_Array is
      B      : Builder;
      Frames : constant Positive := Block_Frames (Item);
   begin
      if Item.Kind = QuickTime then
         return [1 .. 0 => 0];
      end if;
      B.U16_LE (if Item.Kind = Microsoft then 2 else 17);
      B.U16_LE (Item.Channels);
      B.U32_LE (Unsigned_32 (Item.Rate));
      B.U32_LE (Unsigned_32 (Long_Long_Integer (Item.Rate) * Long_Long_Integer (Item.Block_Bytes)
                             / Long_Long_Integer (Frames)));
      B.U16_LE (Item.Block_Bytes);
      B.U16_LE (4);
      B.U16_LE (if Item.Kind = Microsoft then 32 else 2);
      B.U16_LE (Frames);
      if Item.Kind = Microsoft then
         B.U16_LE (7);
         for K in Pairs'Range (1) loop
            for N in 1 .. 2 loop
               B.U16_LE (if Pairs (K, N) < 0 then Pairs (K, N) + 65_536 else Pairs (K, N));
            end loop;
         end loop;
      end if;
      return B.To_Array;
   end Format;

   function File (Item : Shape; Frames : Natural := 0) return Byte_Array is
      B    : Builder;
      Data : constant Byte_Array := Blocks (Item);
      Head : constant Byte_Array := Format (Item);
   begin
      if Item.Kind = QuickTime then
         B.Text ("caff");
         B.U16_BE (1);
         B.U16_BE (0);
         B.Text ("desc");
         B.Word (32, 8, True);
         --  The rate as a 64-bit float: an exponent and the bits behind the first.
         declare
            Exponent : Natural := 0;
         begin
            while 2 ** (Exponent + 1) <= Item.Rate loop
               Exponent := Exponent + 1;
            end loop;
            B.Word (Unsigned_64 (1_023 + Exponent) * 2 ** 52
                    + Unsigned_64 (Item.Rate - 2 ** Exponent) * 2 ** (52 - Exponent), 8, True);
         end;
         B.Text ("ima4");
         B.U32_BE (0);
         B.U32_BE (Unsigned_32 (Item.Block_Bytes));
         B.U32_BE (64);
         B.U32_BE (Unsigned_32 (Item.Channels));
         B.U32_BE (0);
         B.Text ("data");
         B.Word (Unsigned_64 (Data'Length + 4), 8, True);
         B.U32_BE (0);
      else
         B.Text ("RIFF");
         B.U32_LE (Unsigned_32 (20 + Head'Length + (if Frames = 0 then 0 else 12) + Data'Length));
         B.Text ("WAVEfmt ");
         B.U32_LE (Head'Length);
         B.Bytes (Head);
         if Frames /= 0 then
            B.Text ("fact");
            B.U32_LE (4);
            B.U32_LE (Unsigned_32 (Frames));
         end if;
         B.Text ("data");
         B.U32_LE (Data'Length);
      end if;
      B.Bytes (Data);
      return B.To_Array;
   end File;

   function T (Value : String) return Text is (new String'(Value));

   function Cases return Case_Array is
     [(T ("ms_mono"), (Microsoft, 1, 256, 9, 11_025, True),
       T ("3e237e8a5841686d3f9f8ddbcd5940ffe59c34459b270841a9ab60c37017eb86")),
      (T ("ms_stereo"), (Microsoft, 2, 1_024, 9, 44_100, True),
       T ("77bdf844149998d26529610eb79399dc45dd9b5480f822f46d2fb6edca698824")),
      (T ("dvi_mono"), (DVI, 1, 256, 9, 8_000, False),
       T ("3ec5a32543c1fcee97acd0854f4f6fdd0592ebd2f12e5f3ba5ebe292f5ba6ef1")),
      (T ("dvi_stereo"), (DVI, 2, 2_048, 5, 44_100, False),
       T ("4c4197d1eeb84b93c1e32dbd953dd29ae7c33234cc7f80e2abcc78646e493283")),
      (T ("ima4_mono"), (QuickTime, 1, 34, 60, 22_050, True),
       T ("ded3b10955666b29de6d30cba61e5efd42949f7dd08906e6defc10807ffd9349")),
      (T ("ima4_stereo"), (QuickTime, 2, 68, 90, 44_100, True),
       T ("894ff6d0048e8529de5a0a95c6cbc3e0fb3e37460d1fe710565d630632a65fca"))];

end Audiolib_Fixtures.ADPCM;
