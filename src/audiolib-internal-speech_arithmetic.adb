with Ada.Unchecked_Conversion;
with Interfaces;

package body Audiolib.Internal.Speech_Arithmetic is

   use Interfaces;

   function To_Bits is new Ada.Unchecked_Conversion (Integer, Unsigned_32);
   function To_Number is new Ada.Unchecked_Conversion (Unsigned_32, Integer);

   --  X / 2 ** By, rounded down.
   function Down (X : Long; By : Natural) return Long is
     (To_Number (Shift_Right_Arithmetic (To_Bits (X), Natural'Min (By, 31))))
     with Inline;

   function Shift_Long (X : Long; By : Integer) return Long is
   begin
      if By <= 0 then
         return Down (X, (if By < -31 then 31 else -By));
      elsif X = 0 then
         return 0;
      elsif By > 31 then
         return (if X > 0 then Long'Last else Long'First);
      else
         return Clip_Long (Long_Long_Integer (X) * 2 ** By);
      end if;
   end Shift_Long;

   function Shift (X : Word; By : Integer) return Word is
   begin
      if By <= 0 then
         return Down (X, (if By < -31 then 31 else -By));
      elsif X = 0 then
         return 0;
      elsif By > 15 then
         return (if X > 0 then Word'Last else Word'First);
      else
         return Clip (X * 2 ** By);
      end if;
   end Shift;

   function Shift_Down_Rounded (X : Long; By : Integer) return Long is
   begin
      if By > 31 then
         return 0;
      elsif By <= 0 then
         return Shift_Long (X, -By);
      else
         return Down (X, By) + Down (X, By - 1) mod 2;
      end if;
   end Shift_Down_Rounded;

   function Times (A, B : Word) return Word is (Clip (Down (A * B, 15)));

   function Times_Rounded (A, B : Word) return Word is (Clip (Down (A * B + 2 ** 14, 15)));

   function High (X : Long) return Word is (Down (X, 16));

   function Low (X : Long) return Word is (To_Number (Shift_Right_Arithmetic (Shift_Left (To_Bits (X), 16), 16)));

   function Room_Long (X : Long) return Natural is
      Size  : Unsigned_32 := To_Bits (if X < 0 then -(X + 1) else X);
      Count : Natural := 0;
   begin
      if X = 0 then
         return 0;
      end if;
      while Size < 2 ** 30 and then Count < 31 loop
         Size := Shift_Left (Size, 1);
         Count := Count + 1;
      end loop;
      return Count;
   end Room_Long;

   function Room (X : Word) return Natural is (if X = 0 then 0 else Room_Long (X) - 16);

   function Quotient (A, B : Word) return Word is
     (if A <= 0 then 0 elsif B <= A then Word'Last else A * 2 ** 15 / B);

   function Split (X : Long) return Halves is
      Upper : constant Word := High (X);
   begin
      return (Upper, Low (Minus (Down (X, 1), Upper, 16_384)));
   end Split;

   --  The binary logarithm of 1 to 2 in steps of 1 / 32.
   Logarithms : constant Words (0 .. 32) :=
     [0, 1_455, 2_866, 4_236, 5_568, 6_863, 8_124, 9_352, 10_549, 11_716, 12_855, 13_967, 15_054, 16_117, 17_156,
      18_172, 19_167, 20_142, 21_097, 22_033, 22_951, 23_852, 24_735, 25_603, 26_455, 27_291, 28_113, 28_922,
      29_716, 30_497, 31_266, 32_023, 32_767];

   --  Two to the power of 0 to 1 in steps of 1 / 32, halved.
   Powers : constant Words (0 .. 32) :=
     [16_384, 16_743, 17_109, 17_484, 17_867, 18_258, 18_658, 19_066, 19_484, 19_911, 20_347, 20_792, 21_247, 21_713,
      22_188, 22_674, 23_170, 23_678, 24_196, 24_726, 25_268, 25_821, 26_386, 26_964, 27_554, 28_158, 28_774, 29_405,
      30_048, 30_706, 31_379, 32_066, 32_767];

   function Logarithm (X : Long) return Halves is
      Up     : constant Natural := Room_Long (X);
      Place  : Long;
      Index  : Natural;
      Beyond : Word;
   begin
      if X <= 0 then
         return (0, 0);
      end if;
      Place := Down (Shift_Long (X, Up), 9);
      Index := High (Place) - 32;
      Beyond := Down (Place, 1) mod 2 ** 15;
      return
        (Upper => 30 - Up,
         Lower => High (Minus (As_High (Logarithms (Index)), Logarithms (Index) - Logarithms (Index + 1), Beyond)));
   end Logarithm;

   function Power (Whole, Fraction : Word) return Long is
      Place  : constant Long := Product (Fraction, 32);
      Index  : constant Integer := High (Place);
      Beyond : constant Word := Down (Place, 1) mod 2 ** 15;
   begin
      --  A fraction is never negative in a sound stream.
      if Index not in 0 .. 31 then
         return 0;
      end if;
      return
        Shift_Down_Rounded
          (Minus (As_High (Powers (Index)), Powers (Index) - Powers (Index + 1), Beyond), 30 - Whole);
   end Power;

   function Scaled_Sum (X, Y : Words; Exponent : out Integer) return Long is
      Sum : Long := 1;
      Up  : Natural;
   begin
      for K in X'Range loop
         Sum := Plus (Sum, X (K), Y (Y'First + (K - X'First)));
      end loop;
      Up := Room_Long (Sum);
      Exponent := 30 - Up;
      return Shift_Long (Sum, Up);
   end Scaled_Sum;

   --  One divided by the square root of 1 to 4 in steps of 1 / 16.
   Roots : constant Words (0 .. 48) :=
     [32_767, 31_790, 30_894, 30_070, 29_309, 28_602, 27_945, 27_330, 26_755, 26_214, 25_705, 25_225, 24_770, 24_339,
      23_930, 23_541, 23_170, 22_817, 22_479, 22_155, 21_845, 21_548, 21_263, 20_988, 20_724, 20_470, 20_225, 19_988,
      19_760, 19_539, 19_326, 19_119, 18_919, 18_725, 18_536, 18_354, 18_176, 18_004, 17_837, 17_674, 17_515, 17_361,
      17_211, 17_064, 16_921, 16_782, 16_646, 16_514, 16_384];

   procedure Invert_Root (X : in out Long; Exponent : in out Integer) is
      Index  : Natural;
      Beyond : Word;
   begin
      if X <= 0 then
         X := Long'Last;
         Exponent := 0;
         return;
      end if;
      if Exponent mod 2 = 1 then
         X := Down (X, 1);
      end if;
      Exponent := -Down (Exponent - 1, 1);
      X := Down (X, 9);
      Index := High (X) - 16;
      Beyond := Down (X, 1) mod 2 ** 15;
      X := Minus (As_High (Roots (Index)), Roots (Index) - Roots (Index + 1), Beyond);
   end Invert_Root;

   function Inverse_Root (X : Long) return Long is
      Up       : constant Natural := Room_Long (X);
      Result   : Long := Shift_Long (X, Up);
      Exponent : Integer := 31 - Up;
   begin
      Invert_Root (Result, Exponent);
      return Shift_Long (Result, Exponent);
   end Inverse_Root;

   procedure Scale (X : in out Words; By : Integer) is
   begin
      if By /= 0 then
         for Item of X loop
            Item := Rounded (Shift_Long (As_High (Item), By));
         end loop;
      end if;
   end Scale;

   procedure Next_Random (Seed : in out Word) is
   begin
      Seed := Low (Seed * 31_821 + 13_849);
   end Next_Random;

end Audiolib.Internal.Speech_Arithmetic;
