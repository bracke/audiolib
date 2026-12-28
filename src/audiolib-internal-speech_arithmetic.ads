--  The arithmetic in which 3GPP defines its speech codecs (TS 26.073 and TS 26.173, the basic operators): numbers of
--  16 and 32 bits that saturate instead of overflowing. The operators are exact, so that a decoder written with them
--  gives the very samples the specification prescribes.
package Audiolib.Internal.Speech_Arithmetic is

   --  A number of 16 bits, usually a fraction.
   subtype Word is Integer range -2 ** 15 .. 2 ** 15 - 1;

   --  A number of 32 bits, usually a fraction.
   subtype Long is Integer range -2 ** 31 .. 2 ** 31 - 1;

   --  Samples, coefficients or anything else kept as a row of words.
   type Words is array (Integer range <>) of Word;

   --  X kept within a word.
   function Clip (X : Long) return Word is
     (if X > Word'Last then Word'Last elsif X < Word'First then Word'First else X);

   --  X kept within 32 bits.
   function Clip_Long (X : Long_Long_Integer) return Long is
     (if X > Long_Long_Integer (Long'Last) then Long'Last
      elsif X < Long_Long_Integer (Long'First) then Long'First
      else Long (X));

   --  A + B.
   function Add (A, B : Word) return Word is (Clip (A + B));

   --  A - B.
   function Sub (A, B : Word) return Word is (Clip (A - B));

   --  A + B.
   function Add_Long (A, B : Long) return Long is (Clip_Long (Long_Long_Integer (A) + Long_Long_Integer (B)));

   --  A - B.
   function Sub_Long (A, B : Long) return Long is (Clip_Long (Long_Long_Integer (A) - Long_Long_Integer (B)));

   --  The product of two fractions of 15 bits, as one of 31 bits.
   function Product (A, B : Word) return Long is
     (if A = Word'First and then B = Word'First then Long'Last else A * B * 2);

   --  Sum + A * B, as Product counts.
   function Plus (Sum : Long; A, B : Word) return Long is (Add_Long (Sum, Product (A, B)))
     with Inline;

   --  Sum - A * B, as Product counts.
   function Minus (Sum : Long; A, B : Word) return Long is (Sub_Long (Sum, Product (A, B)))
     with Inline;

   --  X * 2 ** By, or for a negative By X / 2 ** -By rounded down.
   function Shift_Long (X : Long; By : Integer) return Long
     with Inline;

   --  X * 2 ** By, or for a negative By X / 2 ** -By rounded down.
   function Shift (X : Word; By : Integer) return Word
     with Inline;

   --  X / 2 ** By rounded to the nearest, or X * 2 ** -By for a negative By.
   function Shift_Down_Rounded (X : Long; By : Integer) return Long;

   --  The product of two fractions of 15 bits, rounded down to 15 bits.
   function Times (A, B : Word) return Word
     with Inline;

   --  The product of two fractions of 15 bits, rounded to 15 bits.
   function Times_Rounded (A, B : Word) return Word
     with Inline;

   --  The upper half of X, rounded down.
   function High (X : Long) return Word
     with Inline;

   --  The lower half of X, as a signed number.
   function Low (X : Long) return Word
     with Inline;

   --  X as the upper half of 32 bits.
   function As_High (X : Word) return Long is (X * 2 ** 16);

   --  The upper half of X, rounded.
   function Rounded (X : Long) return Word is (High (Add_Long (X, 16#8000#)))
     with Inline;

   --  By how many bits X can move up without changing its sign; 0 for 0.
   function Room (X : Word) return Natural;

   --  By how many bits X can move up without changing its sign; 0 for 0.
   function Room_Long (X : Long) return Natural;

   --  A / B as a fraction of 15 bits. The specification defines it for 0 <= A <= B only; elsewhere, where only a
   --  damaged stream leads, the result is the nearest one that can be given.
   function Quotient (A, B : Word) return Word;

   --  A number of 32 bits in two halves: 2 ** 16 * Upper + 2 * Lower.
   --  @field Upper The upper 16 bits.
   --  @field Lower The next 15 bits.
   type Halves is record
      Upper : Word := 0;
      Lower : Word := 0;
   end record;

   --  X in halves.
   function Split (X : Long) return Halves;

   --  X in halves put together again.
   function Joined (X : Halves) return Long is (Plus (As_High (X.Upper), X.Lower, 1));

   --  The product of a fraction of 31 bits and one of 15.
   function Times_Long (X : Halves; By : Word) return Long is
     (Plus (Product (X.Upper, By), Times (X.Lower, By), 1));

   --  The product of two fractions of 31 bits.
   function Times_Long (X, By : Halves) return Long is
     (Plus (Plus (Product (X.Upper, By.Upper), Times (X.Upper, By.Lower), 1), Times (X.Lower, By.Upper), 1));

   --  The binary logarithm of X: Upper is the whole part, Lower the fraction. Zero unless X is positive.
   function Logarithm (X : Long) return Halves;

   --  2 ** (Whole + Fraction / 2 ** 15), rounded to an integer.
   function Power (Whole, Fraction : Word) return Long;

   --  The sum of X * Y, moved up as far as it goes.
   --  @param X One row.
   --  @param Y The other, as long.
   --  @param Exponent Receives what the result must be multiplied with, as a power of two.
   --  @return The sum as a fraction of 31 bits.
   function Scaled_Sum (X, Y : Words; Exponent : out Integer) return Long
     with Pre => X'Length = Y'Length;

   --  One divided by the square root of X * 2 ** Exponent, X being moved up as far as it goes.
   --  @param X The number, as Scaled_Sum gives it; replaced by the result.
   --  @param Exponent The power of two that goes with it, replaced likewise.
   procedure Invert_Root (X : in out Long; Exponent : in out Integer);

   --  One divided by the square root of X.
   function Inverse_Root (X : Long) return Long;

   --  Move every number by By bits, rounding.
   procedure Scale (X : in out Words; By : Integer);

   --  The next number of the generator that the codecs share.
   procedure Next_Random (Seed : in out Word);

end Audiolib.Internal.Speech_Arithmetic;
