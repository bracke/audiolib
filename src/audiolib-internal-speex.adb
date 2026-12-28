with Ada.Numerics.Long_Elementary_Functions;
with Audiolib.Internal.Speex_Tables;

package body Audiolib.Internal.Speex is

   use Ada.Numerics.Long_Elementary_Functions;
   use Audiolib.Internal.Speex_Tables;
   use Interfaces;
   use type Byte_Offset;

   Subframe : constant := 40;

   --  The shortest pitch period; the longest is 127 more.
   Min_Pitch : constant := 17;

   --  No sound comes near this; it only keeps the filters finite when a damaged packet makes them unstable.
   Bound : constant := 1.0E9;

   function Bounded (Value : Long_Float) return Long_Float is
     (Long_Float'Max (-Bound, Long_Float'Min (Bound, Value))) with Inline;

   ---------------------------------------------------------------------------------------------------------------
   --  Bits, the most significant first.

   function Bits_Left (Data : Byte_Array; Place : Cursor) return Long_Long_Integer is
     (Long_Long_Integer (Data'Length) * 8 - Place.Bit);

   procedure Read (Data : Byte_Array; Place : in out Cursor; Count : Positive; Value : out Natural) is
   begin
      Value := 0;
      if Bits_Left (Data, Place) < Long_Long_Integer (Count) then
         Place.Overrun := True;
         return;
      end if;
      for K in 1 .. Count loop
         declare
            Whole : constant Byte := Data (Data'First + Byte_Offset (Place.Bit / 8));
         begin
            Value := 2 * Value + Natural (Shift_Right (Unsigned_8 (Whole), Natural (7 - Place.Bit mod 8)) and 1);
         end;
         Place.Bit := Place.Bit + 1;
      end loop;
   end Read;

   procedure Skip (Data : Byte_Array; Place : in out Cursor; Count : Natural) is
   begin
      Place.Bit := Place.Bit + Long_Long_Integer (Count);
      if Bits_Left (Data, Place) < 0 then
         Place.Overrun := True;
      end if;
   end Skip;

   ---------------------------------------------------------------------------------------------------------------
   --  The modes of the lower band (the manual, table 9.2) and of the upper ones (table 10.1).

   type Shape_Book is (Noise, Book_10_16, Book_20_32, Book_10_32, Book_5_64, Book_8_128, Book_5_256,
                       Upper_10_32, Upper_8_128);

   type Low_Mode is record
      Fine_Pairs   : Boolean;               --  five stages of line spectral pairs instead of three
      Frame_Pitch  : Boolean;               --  one pitch period for the frame
      Frame_Gain   : Boolean;               --  one pitch gain for the frame, and no filter of three taps
      Gain_Bits    : Natural range 0 .. 3;  --  of the gain of a subframe
      Twice        : Boolean;               --  a second code book refines the first
      Shape        : Shape_Book;
      Comb         : Long_Float;            --  the strength of the pitch enhancement
   end record;

   Low_Modes : constant array (1 .. 8) of Low_Mode :=
     [1 => (False, True, True, 0, False, Noise, -1.0),
      2 => (False, True, False, 0, False, Book_10_16, 0.6),
      3 => (False, False, False, 1, False, Book_10_32, 0.55),
      4 => (False, False, False, 1, False, Book_8_128, 0.45),
      5 => (True, False, False, 3, False, Book_5_64, 0.25),
      6 => (True, False, False, 3, False, Book_5_256, 0.15),
      7 => (True, False, False, 3, True, Book_5_64, 0.05),
      8 => (False, True, True, 0, False, Book_20_32, 0.5)];

   --  The bits of a layer above the lower band, with its mode.
   Layer_Bits : constant array (0 .. 7) of Natural := [4, 36, 112, 192, 352, 0, 0, 0];

   Energy_Ratios : constant array (0 .. 3) of Long_Float := [0.25, 0.315, 0.397, 0.5];

   Gains_1 : constant array (0 .. 1) of Long_Float := [0.70469, 1.05127];
   Gains_3 : constant array (0 .. 7) of Long_Float :=
     [0.06113, 0.163546, 0.310413, 0.42822, 0.555887, 0.719055, 0.938694, 1.326874];

   ---------------------------------------------------------------------------------------------------------------
   --  Signal tools.

   --  Noise of a standard deviation.
   procedure Next_Random (Seed : in out Unsigned_32; Deviation : Long_Float; Value : out Long_Float) is
   begin
      Seed := 1_664_525 * Seed + 1_013_904_223;
      Value := 3.4642 * Deviation * (Long_Float (Seed and 16#7F_FFFF#) / 2.0 ** 23 - 0.5);
   end Next_Random;

   function Loudness (Data : Signal) return Long_Float is
      Sum : Long_Float := 0.0;
   begin
      for X of Data loop
         Sum := Sum + X * X;
      end loop;
      return Sqrt (0.1 + Sum / Long_Float (Data'Length));
   end Loudness;

   --  Run the synthesis filter over Data in place.
   procedure Synthesise (Data : in out Signal; Predictor : Signal; Memory : in out Signal) is
      Value : Long_Float;
   begin
      for X of Data loop
         Value := Bounded (X + Memory (0));
         for J in 0 .. Memory'Last - 1 loop
            Memory (J) := Memory (J + 1) - Predictor (J) * Value;
         end loop;
         Memory (Memory'Last) := -(Predictor (Memory'Last) * Value);
         X := Value;
      end loop;
   end Synthesise;

   --  The line spectral pairs of a subframe: between those of the last frame and of this one, and kept apart.
   function Interpolated (Old_Pairs, Pairs : Signal; Part : Positive; Margin : Long_Float) return Signal is
      Weight : constant Long_Float := Long_Float (Part) / 4.0;
      Last   : constant Natural := Pairs'Last;
      Result : Signal (0 .. Last);
   begin
      for K in Result'Range loop
         Result (K) := (1.0 - Weight) * Old_Pairs (K) + Weight * Pairs (K);
      end loop;
      Result (0) := Long_Float'Max (Result (0), Margin);
      Result (Last) := Long_Float'Min (Result (Last), Ada.Numerics.Pi - Margin);
      for K in 1 .. Last - 1 loop
         Result (K) := Long_Float'Max (Result (K), Result (K - 1) + Margin);
         if Result (K) > Result (K + 1) - Margin then
            Result (K) := 0.5 * (Result (K) + Result (K + 1) - Margin);
         end if;
      end loop;
      return Result;
   end Interpolated;

   --  The cosine of an angle up to pi. The filters come out as the encoder meant them only with this approximation,
   --  which differs from the cosine by 1.0E-5: they are that sensitive.
   function Near_Cosine (Angle : Long_Float) return Long_Float is
      function Series (Square : Long_Float) return Long_Float is
        (0.9999932946 + Square * (-0.4999124376 + Square * (0.0414877472 - 0.0012712095 * Square)));
   begin
      return (if Angle < Ada.Numerics.Pi / 2.0 then Series (Angle ** 2)
              else -Series ((Ada.Numerics.Pi - Angle) ** 2));
   end Near_Cosine;

   --  The predictor whose line spectral pairs these are: half the sum of a symmetric and an antisymmetric polynomial,
   --  whose roots the pairs name in turn.
   function Predictor_Of (Pairs : Signal) return Signal is
      Order  : constant Positive := Pairs'Length;
      Even   : Signal (0 .. Order + 1) := [0 => 1.0, others => 0.0];
      Odd    : Signal (0 .. Order + 1) := [0 => 1.0, others => 0.0];
      Result : Signal (0 .. Order - 1);

      --  Multiply by 1 - 2 cos (Angle) z + z**2.
      procedure Add_Root (To : in out Signal; Angle : Long_Float) is
         Factor : constant Long_Float := 2.0 * Near_Cosine (Angle);
      begin
         for K in reverse 2 .. To'Last loop
            To (K) := To (K) - Factor * To (K - 1) + To (K - 2);
         end loop;
         To (1) := To (1) - Factor * To (0);
      end Add_Root;
   begin
      for K in Pairs'Range loop
         if K mod 2 = 0 then
            Add_Root (Even, Pairs (K));
         else
            Add_Root (Odd, Pairs (K));
         end if;
      end loop;
      for K in Result'Range loop
         Result (K) := 0.5 * (Even (K + 1) + Even (K) + Odd (K + 1) - Odd (K));
      end loop;
      return Result;
   end Predictor_Of;

   --  Add the vector of a code book that the next index names, scaled, to Pairs from From on.
   procedure Add_Stage
     (Data  : Byte_Array;
      Place : in out Cursor;
      Book  : Code_Book;
      Scale : Long_Float;
      Pairs : in out Signal;
      From  : Natural;
      Count : Positive)
   is
      Index : Natural;
   begin
      Read (Data, Place, 6, Index);
      for K in 0 .. Count - 1 loop
         Pairs (From + K) := Pairs (From + K) + Scale * Long_Float (Book (Index * Count + K));
      end loop;
   end Add_Stage;

   --  Read the innovation of a subframe.
   procedure Read_Innovation
     (Data   : Byte_Array;
      Place  : in out Cursor;
      Shape  : Shape_Book;
      Seed   : in out Unsigned_32;
      Output : out Signal)
   is
      procedure Split (Book : Code_Book; Size, Index_Bits : Positive; Signed : Boolean) is
         Sign  : Natural := 0;
         Index : Natural;
      begin
         for Part in 0 .. Output'Length / Size - 1 loop
            if Signed then
               Read (Data, Place, 1, Sign);
            end if;
            Read (Data, Place, Index_Bits, Index);
            for K in 0 .. Size - 1 loop
               Output (Output'First + Part * Size + K) :=
                 (if Sign = 1 then -0.03125 else 0.03125) * Long_Float (Book (Index * Size + K));
            end loop;
         end loop;
      end Split;
   begin
      case Shape is
         when Noise =>
            for X of Output loop
               Next_Random (Seed, 1.0, X);
            end loop;
         when Book_10_16  => Split (Shape_10_16, 10, 4, False);
         when Book_20_32  => Split (Shape_20_32, 20, 5, False);
         when Book_10_32  => Split (Shape_10_32, 10, 5, False);
         when Book_5_64   => Split (Shape_5_64, 5, 6, False);
         when Book_8_128  => Split (Shape_8_128, 8, 7, False);
         when Book_5_256  => Split (Shape_5_256, 5, 8, False);
         when Upper_10_32 => Split (Upper_Shape_10_32, 10, 5, False);
         when Upper_8_128 => Split (Upper_Shape_8_128, 8, 7, True);
      end case;
   end Read_Innovation;

   ---------------------------------------------------------------------------------------------------------------
   --  The pitch enhancement.

   --  Interpolation by a third of a sample to either side of a half.
   Shift_Filters : constant array (1 .. 3, 0 .. 6) of Long_Float :=
     [[-0.011915, 0.046995, -0.152373, 0.614108, 0.614108, -0.152373, 0.046995],
      [-0.0324855, 0.0859768, -0.2042986, 0.9640297, 0.2086420, -0.0302054, -0.0063646],
      [-0.0063646, -0.0302054, 0.2086420, 0.9640297, -0.2042986, 0.0859768, -0.0324855]];

   Comb_Length : constant := 2 * Subframe;
   subtype Comb_Signal is Signal (0 .. Comb_Length - 1);

   --  The excitation about Pitch samples before From (after it when negative), where it resembles that at From most.
   procedure Find_Similar (Excite : Excitation_History; From, Pitch : Integer; Output : out Comb_Signal) is
      Whole     : Signal (0 .. 6);
      Best      : Long_Float;
      Fraction  : Natural := 0;
      Shift     : Natural := 0;
      Start     : Integer;
      Value     : Long_Float;
   begin
      for J in Whole'Range loop
         Value := 0.0;
         for K in Output'Range loop
            Value := Value + Excite (From + K) * Excite (From + K - Pitch - 3 + J);
         end loop;
         Whole (J) := Value;
      end loop;
      Best := Whole (0);
      for J in Whole'Range loop
         if Whole (J) > Best then
            Best := Whole (J);
            Shift := J;
         end if;
      end loop;
      for F in Shift_Filters'Range (1) loop
         for J in Whole'Range loop
            Value := 0.0;
            for K in Integer'Max (0, 3 - J) .. Integer'Min (6, 9 - J) loop
               Value := Value + Shift_Filters (F, K) * Whole (J + K - 3);
            end loop;
            if Value > Best then
               Best := Value;
               Fraction := F;
               Shift := J;
            end if;
         end loop;
      end loop;
      Start := From - Pitch + Shift - 3;
      for K in Output'Range loop
         if Fraction = 0 then
            Output (K) := Excite (Start + K);
         else
            Value := 0.0;
            for T in 0 .. 6 loop
               Value := Value + Shift_Filters (Fraction, T) * Excite (Start + K + T - 3);
            end loop;
            Output (K) := Value;
         end if;
      end loop;
   end Find_Similar;

   function Product (A, B : Comb_Signal) return Long_Float is
      Sum : Long_Float := 0.0;
   begin
      for K in A'Range loop
         Sum := Sum + A (K) * B (K);
      end loop;
      return Sum;
   end Product;

   --  Strengthen what repeats with the pitch in the 80 samples at From, without making them louder.
   procedure Enhance
     (Excite : Excitation_History; From : Integer; Pitch : Positive; Strength : Long_Float; Output : out Comb_Signal)
   is
      Far   : constant Boolean := Pitch > Subframe;
      Input : Comb_Signal;
      Near  : Comb_Signal;
      Other : Comb_Signal;
      Low   : constant Long_Float := 0.4 * Strength + 0.07;
      High  : constant Long_Float := 0.5 + 1.72 * (Low - 0.07);

      function Gain (Similar : Comb_Signal) return Long_Float is
         Size    : constant Long_Float := Sqrt (1_000.0 + Product (Similar, Similar));
         Own     : constant Long_Float := Sqrt (1.0 + Product (Input, Input));
         Match   : constant Long_Float :=
           Long_Float'Min (1.0, Long_Float'Max (0.0, Product (Similar, Input)) / Own / Size);
      begin
         return Low / Long_Float'Max (Low, 1.0 - High * Match * Match) * (Own / Size);
      end Gain;

      Near_Gain, Other_Gain : Long_Float;
      Before, After         : Long_Float;
   begin
      for K in Input'Range loop
         Input (K) := Excite (From + K);
      end loop;
      Find_Similar (Excite, From, Pitch, Near);
      Find_Similar (Excite, From, (if Far then 2 * Pitch else -Pitch), Other);
      Near_Gain := (if Far then 0.7 else 0.6) * Gain (Near);
      Other_Gain := (if Far then 0.3 else 0.6) * Gain (Other);
      for K in Output'Range loop
         Output (K) := Input (K) + Near_Gain * Near (K) + Other_Gain * Other (K);
      end loop;
      After := Long_Float'Max (1.0, Loudness (Output));
      Before := Long_Float'Min (After, Long_Float'Max (1.0, Loudness (Input)));
      for X of Output loop
         X := X * (Before / After);
      end loop;
   end Enhance;

   ---------------------------------------------------------------------------------------------------------------
   --  The lower band.

   --  Remove what lies below speech.
   procedure Filter_Low (Item : in out Low_Band; Wideband : Boolean; Data : in out Signal) is
      Zero_1 : constant Long_Float := (if Wideband then -1.97277 else -1.92879);
      Zero_0 : constant Long_Float := (if Wideband then 0.98645 else 0.96446);
      Pole_1 : constant Long_Float := (if Wideband then -1.97226 else -1.92683);
      Pole_2 : constant Long_Float := (if Wideband then 0.97332 else 0.93071);
      Input  : Long_Float;
   begin
      for X of Data loop
         Input := X;
         X := Zero_0 * Input + Item.High_Pass (0);
         Item.High_Pass (0) := Item.High_Pass (1) + Zero_1 * Input - Pole_1 * X;
         Item.High_Pass (1) := Zero_0 * Input - Pole_2 * X;
      end loop;
   end Filter_Low;

   --  Find the mode of the next frame of the lower band behind requests and layers of a frame before.
   procedure Find_Mode
     (Stream : in out State; Data : Byte_Array; Place : in out Cursor; Mode : out Natural; Result : out Outcome)
   is
      Value  : Natural;
      Length : Natural;
      Layers : Natural := 0;
   begin
      Mode := 0;
      loop
         if Bits_Left (Data, Place) < 5 then
            Result := No_More;
            return;
         end if;
         Read (Data, Place, 1, Value);
         if Value = 1 then
            --  A layer nobody asked for.
            Read (Data, Place, 3, Value);
            Layers := Layers + 1;
            if Layers > 2 or else Layer_Bits (Value) = 0 then
               Result := Damaged;
               return;
            end if;
            Skip (Data, Place, Layer_Bits (Value) - 4);
         else
            Layers := 0;
            Read (Data, Place, 4, Mode);
            case Mode is
               when 0 .. 8 =>
                  Result := Decoded;
                  return;
               when 13 =>
                  --  Of the application.
                  Read (Data, Place, 4, Length);
                  Skip (Data, Place, 5 + 8 * Length);
               when 14 =>
                  Read (Data, Place, 4, Value);
                  if Value = 9 then
                     declare
                        Sign, Size, Ratio : Natural;
                     begin
                        Read (Data, Place, 1, Sign);
                        Read (Data, Place, 5, Size);
                        Read (Data, Place, 2, Ratio);
                        Stream.Balance := Exp ((if Sign = 1 then -0.25 else 0.25) * Long_Float (Size));
                        Stream.Energy_Ratio := Energy_Ratios (Ratio);
                     end;
                  else
                     Skip (Data, Place,
                           (case Value is
                               when 0 | 1 => 1, when 2 .. 7 => 4, when 8 | 9 => 8, when 10 | 11 => 16,
                               when 12 | 13 => 32, when others => 64));
                  end if;
               when 15 =>
                  Result := No_More;
                  return;
               when others =>
                  Result := Damaged;
                  return;
            end case;
         end if;
         if Place.Overrun then
            Result := Damaged;
            return;
         end if;
      end loop;
   end Find_Mode;

   --  Decode a frame of the lower band. Innovation and Louder go to the band above.
   procedure Decode_Low
     (Stream     : in out State;
      Data       : Byte_Array;
      Place      : in out Cursor;
      Output     : out Signal;
      Innovation : out Signal;
      Levels     : out Signal;
      Result     : out Outcome)
   is
      Item   : Low_Band renames Stream.Low;
      Number : Natural;

      procedure Take_Levels is
      begin
         for Part in 0 .. 3 loop
            declare
               Cut : Signal (0 .. Subframe - 1);
            begin
               for K in Cut'Range loop
                  Cut (K) := Item.Excite (Part * Subframe + K);
               end loop;
               Levels (Part) := Loudness (Cut);
            end;
         end loop;
      end Take_Levels;
   begin
      Output := [others => 0.0];
      Innovation := [others => 0.0];
      Levels := [others => 0.0];
      Find_Mode (Stream, Data, Place, Number, Result);
      if Result /= Decoded then
         return;
      end if;
      --  The six samples behind the frame come along: they blank as many of the new one, which the loudness of comfort
      --  noise is measured with.
      for K in Oldest .. 5 loop
         Item.Excite (K) := Item.Excite (K + 160);
      end loop;
      if Number = 0 then
         --  Nothing was sent: noise as loud as the last frame.
         declare
            Level  : Long_Float;
            Last   : Signal (0 .. 159);
            Softer : Signal (0 .. Low_Order - 1);
            Factor : Long_Float := 1.0;
         begin
            for K in Last'Range loop
               Last (K) := Item.Excite (K);
            end loop;
            Level := Loudness (Last);
            for K in Last'Range loop
               Next_Random (Item.Seed, Level, Item.Excite (K));
               Output (K) := Item.Excite (K);
            end loop;
            for K in Softer'Range loop
               Factor := Factor * 0.93;
               Softer (K) := Item.Predictor (K) * Factor;
            end loop;
            Item.First := True;
            Synthesise (Output, Softer, Item.Memory);
            Take_Levels;
            return;
         end;
      end if;
      declare
         Mode         : Low_Mode renames Low_Modes (Number);
         Pairs        : Signal (0 .. Low_Order - 1);
         Value        : Natural;
         Frame_Period : Positive := Min_Pitch;
         Frame_Coef   : Long_Float := 0.0;
         Frame_Level  : Long_Float;
         Best_Period  : Positive := 40;
         Best_Gain    : Long_Float := 0.0;
      begin
         for K in Pairs'Range loop
            Pairs (K) := 0.25 * Long_Float (K + 1);
         end loop;
         Add_Stage (Data, Place, LSP_Base, 0.0039062, Pairs, 0, 10);
         Add_Stage (Data, Place, LSP_Low_1, 0.0019531, Pairs, 0, 5);
         if Mode.Fine_Pairs then
            Add_Stage (Data, Place, LSP_Low_2, 0.00097656, Pairs, 0, 5);
         end if;
         Add_Stage (Data, Place, LSP_High_1, 0.0019531, Pairs, 5, 5);
         if Mode.Fine_Pairs then
            Add_Stage (Data, Place, LSP_High_2, 0.00097656, Pairs, 5, 5);
         end if;
         if Item.First then
            Item.Old_Pairs := Pairs;
         end if;
         if Mode.Frame_Pitch then
            Read (Data, Place, 7, Value);
            Frame_Period := Min_Pitch + Value;
         end if;
         if Mode.Frame_Gain then
            Read (Data, Place, 4, Value);
            Frame_Coef := 0.066667 * Long_Float (Value);
         end if;
         Read (Data, Place, 5, Value);
         Frame_Level := Exp (Long_Float (Value) / 3.5);
         if Number = 1 then
            Read (Data, Place, 4, Value);
            Item.Quiet := Value = 15;
         else
            Item.Quiet := False;
         end if;

         for Part in 0 .. 3 loop
            declare
               From     : constant Natural := Part * Subframe;
               Pitch    : Positive;
               Taps     : array (1 .. 3) of Long_Float := [others => 0.0];
               Periodic : Signal (0 .. Subframe - 1) := [others => 0.0];
               Fresh    : Signal (0 .. Subframe - 1);
               Strength : Long_Float;
               Level    : Long_Float;

               --  Whether a period is about a multiple of another.
               function Multiple (Longer, Shorter : Positive) return Boolean is
                 (abs (2 * Shorter - Longer) < 3 or else abs (3 * Shorter - Longer) < 4
                  or else abs (4 * Shorter - Longer) < 5);
            begin
               --  What the pitch repeats.
               if Mode.Frame_Gain then
                  Pitch := Frame_Period;
                  Taps (2) := Long_Float'Min (0.99, Frame_Coef);
                  for K in Periodic'Range loop
                     Periodic (K) := Taps (2) *
                       (if K >= Pitch then Periodic (K - Pitch) else Item.Excite (From + K - Pitch));
                  end loop;
               else
                  if Mode.Frame_Pitch then
                     Pitch := Frame_Period;
                  else
                     Read (Data, Place, 7, Value);
                     Pitch := Min_Pitch + Value;
                  end if;
                  Read (Data, Place, (if Mode.Fine_Pairs then 7 else 5), Value);
                  for T in Taps'Range loop
                     Taps (T) := 0.5 + 0.015625 * Long_Float
                       (if Mode.Fine_Pairs then Pitch_Gains (4 * Value + T - 1)
                        else Pitch_Gains_Low (4 * Value + T - 1));
                  end loop;
                  for T in Taps'Range loop
                     declare
                        Distance : constant Positive := Pitch + 2 - T;
                     begin
                        for K in 0 .. Integer'Min (Subframe, Distance + Pitch) - 1 loop
                           Periodic (K) := Periodic (K) + Taps (4 - T) * Item.Excite
                             (From + K - Distance - (if K >= Distance then Pitch else 0));
                        end loop;
                     end;
                  end loop;
               end if;
               for X of Periodic loop
                  X := Long_Float'Max (-32_000.0, Long_Float'Min (32_000.0, X));
               end loop;
               Strength := abs Taps (2)
                 + (if Taps (1) > 0.0 then Taps (1) else -(0.5 * Taps (1)))
                 + (if Taps (3) > 0.0 then Taps (3) else -(0.5 * Taps (3)));
               if (Strength > Best_Gain and then not Multiple (Pitch, Best_Period))
                 or else (Strength > 0.6 * Best_Gain and then Multiple (Best_Period, Pitch))
                 or else (0.67 * Strength > Best_Gain and then Multiple (Pitch, Best_Period))
               then
                  Best_Period := Pitch;
                  Best_Gain := Long_Float'Max (Best_Gain, Strength);
               end if;

               --  What is new.
               Level := Frame_Level;
               if Mode.Gain_Bits > 0 then
                  Read (Data, Place, Mode.Gain_Bits, Value);
                  Level := Level * (if Mode.Gain_Bits = 1 then Gains_1 (Value) else Gains_3 (Value));
               end if;
               Read_Innovation (Data, Place, Mode.Shape, Item.Seed, Fresh);
               for X of Fresh loop
                  X := X * Level;
               end loop;
               if Mode.Twice then
                  declare
                     Second : Signal (0 .. Subframe - 1);
                  begin
                     Read_Innovation (Data, Place, Mode.Shape, Item.Seed, Second);
                     for K in Fresh'Range loop
                        Fresh (K) := Fresh (K) + 0.454545 * Level * Second (K);
                     end loop;
                  end;
               end if;
               for K in Fresh'Range loop
                  Item.Excite (From + K) := Periodic (K) + Fresh (K);
                  Innovation (From + K) := Fresh (K);
               end loop;

               if Number = 1 then
                  --  A vocoder: pulses at the pitch, and noise.
                  declare
                     Voiced : constant Long_Float :=
                       Long_Float'Max (0.0, Long_Float'Min (1.0, 1.5 * (Frame_Coef - 0.2)));
                     Pulses : Signal (0 .. Subframe - 1) := [others => 0.0];
                     Mixed  : Long_Float;
                  begin
                     while Item.Voice_Next < Subframe loop
                        if Item.Voice_Next >= 0 then
                           Pulses (Item.Voice_Next) :=
                             Sqrt (2.0 * Long_Float (Frame_Period)) * Voiced * Frame_Level;
                        end if;
                        Item.Voice_Next := Item.Voice_Next + Frame_Period;
                     end loop;
                     Item.Voice_Next := Item.Voice_Next - Subframe;
                     for K in Pulses'Range loop
                        Mixed := 0.7 * Pulses (K) + 0.3 * Item.Voice_1 + (1.0 - 0.85 * Voiced) * Fresh (K)
                          - 0.15 * Voiced * Item.Voice_2;
                        Item.Voice_1 := Pulses (K);
                        Item.Voice_2 := Fresh (K);
                        Item.Voice_Mean := 0.8 * Item.Voice_Mean + 0.2 * Mixed;
                        Item.Excite (From + K) := Mixed - Item.Voice_Mean;
                     end loop;
                  end;
               end if;
            end;
         end loop;

         --  The output lags by a subframe, so the enhancement knows what follows.
         if Mode.Comb > 0.0 then
            declare
               Half : Comb_Signal;
            begin
               for H in 0 .. 1 loop
                  Enhance (Item.Excite, H * Comb_Length - Subframe, Best_Period, Mode.Comb, Half);
                  Output (H * Comb_Length .. (H + 1) * Comb_Length - 1) := Half;
               end loop;
            end;
         else
            for K in Output'Range loop
               Output (K) := Item.Excite (K - Subframe);
            end loop;
         end if;
         for Part in 0 .. 3 loop
            declare
               Next : constant Signal := Predictor_Of (Interpolated (Item.Old_Pairs, Pairs, Part + 1, 0.002));
               Sum  : Long_Float := 1.0;
               Cut  : Signal (0 .. Subframe - 1) := Output (Part * Subframe .. (Part + 1) * Subframe - 1);
            begin
               for K in 0 .. Low_Order / 2 - 1 loop
                  Sum := Sum + Next (2 * K + 1) - Next (2 * K);
               end loop;
               Item.Middle_Gain (Part) := Sum;
               Synthesise (Cut, Item.Predictor, Item.Memory);
               Output (Part * Subframe .. (Part + 1) * Subframe - 1) := Cut;
               Item.Predictor := Next;
            end;
         end loop;
         Filter_Low (Item, Stream.Mode /= Narrow, Output);
         Item.Old_Pairs := Pairs;
         Item.First := False;
         Take_Levels;
      end;
      if Place.Overrun then
         Result := Damaged;
      end if;
   end Decode_Low;

   ---------------------------------------------------------------------------------------------------------------
   --  The bands above.

   --  Join two bands of the same length to one of twice the rate.
   procedure Join (Item : in out High_Band; Low, High : Signal; Output : out Signal) is
      Size  : constant Positive := Low'Length;
      Mix   : Signal (0 .. Size + 31);  --  what came before, and from 32 on this frame
      Value : Long_Float;
   begin
      for K in 0 .. 31 loop
         Mix (31 - K) := Item.Low_Past (K) - Item.High_Past (K);
      end loop;
      for K in 0 .. Size - 1 loop
         Mix (32 + K) := Low (K) - High (K);
      end loop;
      for K in 0 .. Size - 1 loop
         Value := 0.0;
         for T in 0 .. 31 loop
            Value := Value + Band_Filter (2 * T) * Mix (32 + K - T);
         end loop;
         Output (2 * K) := 2.0 * Value;
      end loop;
      for K in 0 .. 31 loop
         Mix (31 - K) := Item.Low_Past (K) + Item.High_Past (K);
      end loop;
      for K in 0 .. Size - 1 loop
         Mix (32 + K) := Low (K) + High (K);
      end loop;
      for K in 0 .. Size - 1 loop
         Value := 0.0;
         for T in 0 .. 31 loop
            Value := Value + Band_Filter (2 * T + 1) * Mix (32 + K - T);
         end loop;
         Output (2 * K + 1) := 2.0 * Value;
      end loop;
      for K in 0 .. 31 loop
         Item.Low_Past (K) := Low (Size - 1 - K);
         Item.High_Past (K) := High (Size - 1 - K);
      end loop;
   end Join;

   --  Decode layer Layer (1 or 2) of a frame over the band below it, which holds half of Output's samples.
   procedure Decode_High
     (Stream      : in out State;
      Layer       : Positive;
      Data        : Byte_Array;
      Place       : in out Cursor;
      Low         : Signal;
      Low_Fresh   : Signal;
      Low_Middle  : Signal;
      Low_Levels  : Signal;
      Output      : out Signal;
      Innovation  : out Signal;
      Result      : out Outcome)
   is
      Item  : High_Band renames Stream.High (Layer);
      Size  : constant Positive := Low'Length;
      Part_Size : constant Positive := Size / 4;
      High  : Signal (0 .. Size - 1) := [others => 0.0];
      Mode  : Natural := 0;
      Value : Natural;
      Total : Long_Float := 0.0;
   begin
      Output := [others => 0.0];
      Innovation := [others => 0.0];
      Result := Decoded;
      if Bits_Left (Data, Place) > 0 then
         declare
            Peek : Cursor := Place;
         begin
            Read (Data, Peek, 1, Value);
            if Value = 1 then
               Place := Peek;
               Read (Data, Place, 3, Mode);
            end if;
         end;
      end if;
      if Place.Overrun or else Mode > (if Layer = 1 then 4 else 1) then
         Result := Damaged;
         return;
      end if;
      if Mode = 0 then
         Item.First := True;
         if Stream.Low.Quiet then
            for X of High loop
               Next_Random (Item.Seed, Item.Loudness, X);
            end loop;
         end if;
         Synthesise (High, Item.Predictor, Item.Memory);
         Join (Item, Low, High, Output);
         return;
      end if;
      declare
         Pairs : Signal (0 .. High_Order - 1);
      begin
         for K in Pairs'Range loop
            Pairs (K) := 0.75 + 0.3125 * Long_Float (K);
         end loop;
         Add_Stage (Data, Place, Upper_LSP_1, 0.0039062, Pairs, 0, 8);
         Add_Stage (Data, Place, Upper_LSP_2, 0.0019531, Pairs, 0, 8);
         if Item.First then
            Item.Old_Pairs := Pairs;
         end if;
         for Part in 0 .. 3 loop
            declare
               From   : constant Natural := Part * Part_Size;
               Next   : constant Signal := Predictor_Of (Interpolated (Item.Old_Pairs, Pairs, Part + 1, 0.05));
               At_Low : Long_Float := 1.0;   --  the gain of this filter where the bands meet
               At_Top : Long_Float := 1.0;
               Ratio  : Long_Float;
               Level  : Long_Float;
               Fresh  : Signal (0 .. Part_Size - 1);
               Cut    : Signal (0 .. Part_Size - 1);
               Own    : Long_Float;
            begin
               for K in 0 .. High_Order / 2 - 1 loop
                  At_Low := At_Low + Next (2 * K + 1) - Next (2 * K);
                  At_Top := At_Top + Next (2 * K + 1) + Next (2 * K);
               end loop;
               Item.Middle_Gain (Part) := At_Top;
               Ratio := At_Low + 0.01;
               Ratio := Long_Float'Max
                 (1.0E-15, (Low_Middle (Part) + 0.01) / (if abs Ratio < 1.0E-9 then 1.0E-9 else Ratio));
               if Mode = 1 then
                  --  The innovation of the band below, mirrored.
                  Read (Data, Place, 5, Value);
                  Level := Exp (0.125 * Long_Float (Value - 10)) / Ratio * (if Layer = 1 then 0.9 else 0.7);
                  for K in Fresh'Range loop
                     Fresh (K) := Bounded ((if K mod 2 = 0 then Level else -Level) * Low_Fresh (From + K));
                  end loop;
               else
                  Read (Data, Place, 4, Value);
                  Level := 0.87360 * Upper_Gains (Value) * Low_Levels (Part) / Ratio;
                  declare
                     Shape  : constant Shape_Book := (if Mode = 2 then Upper_10_32 else Upper_8_128);
                     Second : Signal (0 .. Part_Size - 1) := [others => 0.0];
                  begin
                     Read_Innovation (Data, Place, Shape, Item.Seed, Fresh);
                     if Mode = 4 then
                        Read_Innovation (Data, Place, Shape, Item.Seed, Second);
                     end if;
                     for K in Fresh'Range loop
                        Fresh (K) := Bounded (Level * (Fresh (K) + 0.4 * Second (K)));
                     end loop;
                  end;
               end if;
               for K in Fresh'Range loop
                  Innovation (2 * (From + K)) := Fresh (K);
               end loop;
               Cut := Item.Excite (0 .. Part_Size - 1);
               Synthesise (Cut, Item.Predictor, Item.Memory);
               High (From .. From + Part_Size - 1) := Cut;
               Item.Excite (0 .. Part_Size - 1) := Fresh;
               Item.Predictor := Next;
               Own := Loudness (Fresh);
               Total := Total + Own * Own / 4.0;
            end;
         end loop;
         Item.Loudness := Sqrt (Total);
         Join (Item, Low, High, Output);
         Item.Old_Pairs := Pairs;
         Item.First := False;
      end;
      if Place.Overrun then
         Result := Damaged;
      end if;
   end Decode_High;

   ---------------------------------------------------------------------------------------------------------------

   procedure Start (Item : out State; Mode : Band_Mode) is
   begin
      Item := (Mode => Mode, others => <>);
   end Start;

   procedure Decode
     (Item   : in out State;
      Data   : Byte_Array;
      Place  : in out Cursor;
      Output : out Signal;
      Result : out Outcome)
   is
      Low       : Signal (0 .. 159);
      Low_Fresh : Signal (0 .. 159);
      Levels    : Signal (0 .. 3);
      Below     : Signal (0 .. 3);
   begin
      Output := [others => 0.0];
      Decode_Low (Item, Data, Place, Low, Low_Fresh, Levels, Result);
      if Result /= Decoded then
         return;
      elsif Item.Mode = Narrow then
         Output (0 .. 159) := Low;
         return;
      end if;
      declare
         Middle       : Signal (0 .. 319);
         Middle_Fresh : Signal (0 .. 319);
      begin
         Below := Item.Low.Middle_Gain;
         Decode_High
           (Item, 1, Data, Place, Low, Low_Fresh, Below, Levels, Middle, Middle_Fresh, Result);
         if Result /= Decoded then
            return;
         elsif Item.Mode = Wide then
            Output (0 .. 319) := Middle;
            return;
         end if;
         declare
            Full, Unused : Signal (0 .. 639);
         begin
            Below := Item.High (1).Middle_Gain;
            Decode_High
              (Item, 2, Data, Place, Middle, Middle_Fresh, Below, Levels, Full, Unused, Result);
            Output (0 .. 639) := Full;
         end;
      end;
   end Decode;

   procedure To_Stereo (Item : in out State; Mono : Signal; Left, Right : out Signal) is
      Right_Gain : constant Long_Float := 1.0 / Sqrt (Item.Energy_Ratio * (1.0 + Item.Balance));
      Left_Gain  : constant Long_Float := Sqrt (Item.Balance) * Right_Gain;
   begin
      --  The gains glide from the last sample of a frame to the first, as encoders expect of every decoder.
      for K in reverse Mono'Range loop
         Item.Smooth_Left := 0.98 * Item.Smooth_Left + 0.02 * Left_Gain;
         Item.Smooth_Right := 0.98 * Item.Smooth_Right + 0.02 * Right_Gain;
         Left (K) := Item.Smooth_Left * Mono (K);
         Right (K) := Item.Smooth_Right * Mono (K);
      end loop;
   end To_Stereo;

end Audiolib.Internal.Speex;
