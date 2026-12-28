with Ada.Numerics.Long_Elementary_Functions;
with Audiolib.Internal.DTS_Extension_Tables;
with Audiolib.Internal.DTS_Tables;

package body Audiolib.Internal.DTS_Fixed is

   package Tables renames Audiolib.Internal.DTS_Extension_Tables;

   function Rounded (X : Wide; Bits : Natural) return Wide is
      Unit : constant Wide := 2 ** Bits;
      Sum  : constant Wide := X + Unit / 2;
   begin
      return (if Sum >= 0 then Sum / Unit else -((Unit - 1 - Sum) / Unit));
   end Rounded;

   function Scaling (Step, Factor : Natural) return Scale is
      Total : Wide := Wide (Step) * Wide (Factor);
      Bits  : Natural := 22;
   begin
      --  Only 23 bits of the product are used.
      if Total > 2 ** 23 then
         while Total >= 2 ** 23 loop
            Total := Total / 2;
            Bits := Natural'Max (Bits, 1) - 1;
         end loop;
      end if;
      return (Factor => Total, Bits => Bits);
   end Scaling;

   function Scaled (Value : Number; By : Scale) return Number is
     (Clip (Rounded (Wide (Value) * By.Factor, By.Bits)));

   -------------------
   --  The filters  --
   -------------------

   type Correction is record
      Place : Natural;
      Value : Number;
   end record;
   type Correction_List is array (Positive range <>) of Correction;

   --  The filters are the specification's in integers. A few values near a half are rounded the other way.
   Perfect_Corrections : constant Correction_List :=
     [(206, 1), (223, -1), (237, -1), (239, 1), (240, -1), (243, -1), (247, -1), (250, -1), (252, -1), (259, -1),
      (261, -1), (264, -1), (268, -1), (271, -1), (272, -1), (274, 1), (288, 1), (305, 1)];
   Usual_Corrections : constant Correction_List := [(235, -1), (242, -1), (269, -1), (276, 1)];

   --  A coefficient times Unit. The transform leaves out signs, which three of four quarters take over.
   function Tap (Item, Unit : Long_Float; Place, Quarter : Natural) return Number is
     (Number (Long_Float'Rounding (Item * Unit)) * (if Place / Quarter mod 4 = 0 then 1 else -1));

   function Narrow_Taps (Source : DTS_Tables.Filter; Corrections : Correction_List) return Numbers is
      Unit   : constant Long_Float := 2.0 ** 28 * Ada.Numerics.Long_Elementary_Functions.Sqrt (2.0);
      Result : Numbers (0 .. 511);
   begin
      for K in Result'Range loop
         Result (K) := Tap (Source (K), Unit, K, 16);
      end loop;
      for Item of Corrections loop
         Result (Item.Place) := Result (Item.Place) + Item.Value;
      end loop;
      return Result;
   end Narrow_Taps;

   Perfect_Taps : constant Numbers := Narrow_Taps (DTS_Tables.Perfect_Filter, Perfect_Corrections);
   Usual_Taps   : constant Numbers := Narrow_Taps (DTS_Tables.Usual_Filter, Usual_Corrections);
   Broad_Taps   : constant Numbers :=
     [for K in Tables.Wide_Filter'Range => Tap (Tables.Wide_Filter (K), 2.0 ** 29, K, 32)];

   ---------------------
   --  The transform  --
   ---------------------

   type Matrix is array (0 .. 7, 0 .. 7) of Wide;

   function Cosine (Numerator, Denominator : Natural) return Wide is
     (Wide (Long_Float'Rounding
        (2.0 ** 23 * Ada.Numerics.Long_Elementary_Functions.Cos
           (Long_Float (Numerator) * Ada.Numerics.Pi / Long_Float (Denominator)))));

   Odd_Matrix  : constant Matrix := [for I in 0 .. 7 => [for J in 0 .. 7 => Cosine ((2 * I + 1) * (2 * J + 1), 32)]];
   Even_Matrix : constant Matrix := [for I in 0 .. 7 => [for J in 0 .. 7 => Cosine ((2 * I + 1) * J, 16)]];

   procedure Clip_All (Item : in out Numbers) is
   begin
      for Value of Item loop
         Value := Clip (Wide (Value));
      end loop;
   end Clip_All;

   --  Split the Size values from First on into the inputs of two transforms of half the size, in the same places. Those
   --  of an odd transform are the sums of neighbours; those of an even one are its even and its odd values.
   procedure Split (Source : Numbers; Into : in out Numbers; First, Size : Natural; Odd : Boolean) is
      Half : constant Natural := Size / 2;
   begin
      if Odd then
         for K in 0 .. Half - 1 loop
            Into (First + K) := Source (First + 2 * K) + Source (First + 2 * K + 1);
         end loop;
         Into (First + Half) := Source (First);
         for K in 1 .. Half - 1 loop
            Into (First + Half + K) := Source (First + 2 * K) + Source (First + 2 * K - 1);
         end loop;
      else
         for K in 0 .. Half - 1 loop
            Into (First + K) := Source (First + 2 * K);
         end loop;
         Into (First + Half) := Source (First + 1);
         for K in 1 .. Half - 1 loop
            Into (First + Half + K) := Source (First + 2 * K - 1) + Source (First + 2 * K + 1);
         end loop;
      end if;
   end Split;

   --  The transform of the eight values from First on.
   procedure Transform_8 (Source : Numbers; Into : in out Numbers; First : Natural; Rows : Matrix) is
      Total : Wide;
   begin
      for I in 0 .. 7 loop
         Total := 0;
         for J in 0 .. 7 loop
            Total := Total + Rows (I, J) * Wide (Source (First + J));
         end loop;
         Into (First + I) := Limit (Rounded (Total, 23));
      end loop;
   end Transform_8;

   --  Join the halves of the values from First on. With as many factors as values, the sums and the differences are
   --  weighted; with half as many, the second half is before both are formed.
   procedure Join (Source : in out Numbers; Into : in out Numbers; First, Size : Natural; Factors : Tables.Integer_List)
   is
      Half : constant Natural := Size / 2;
      A, B : Number;
   begin
      if Factors'Length = Size then
         for K in 0 .. Half - 1 loop
            Into (First + K) := Product (Factors (K), Source (First + K) + Source (First + Half + K), 23);
            A := Source (First + Half - 1 - K);
            B := Source (First + Size - 1 - K);
            Into (First + Half + K) := Product (Factors (Half + K), A - B, 23);
         end loop;
      else
         for K in 0 .. Half - 1 loop
            Source (First + Half + K) := Product (Factors (K), Source (First + Half + K), 23);
         end loop;
         for K in 0 .. Half - 1 loop
            A := Source (First + K);
            B := Source (First + Half + K);
            Into (First + K) := Limit (Wide (A) + Wide (B));
            A := Source (First + Half - 1 - K);
            B := Source (First + Size - 1 - K);
            Into (First + Half + K) := Limit (Wide (A) - Wide (B));
         end loop;
      end if;
   end Join;

   --  The inverse modified cosine transform of one sample from each subband.
   procedure Transform (Bands : Numbers; Into : out Numbers) is
      Size  : constant Positive := Bands'Length;
      Level : Wide := 0;
      Shift : Natural;
      A, B  : Numbers (0 .. Size - 1);
   begin
      for Value of Bands loop
         Level := Level + abs Wide (Value);
      end loop;
      Shift := (if Level > 2 ** 22 then 2 else 0);
      for K in A'Range loop
         A (K) := Number (Rounded (Wide (Bands (K)), Shift));
      end loop;
      if Size = 64 then
         Split (A, B, 0, 64, Odd => True);
         Clip_All (B);
         A := B;
         Split (A, B, 0, 32, Odd => True);
         Split (A, B, 32, 32, Odd => False);
      else
         Split (A, B, 0, 32, Odd => True);
      end if;
      Clip_All (B);
      for Part in 0 .. Size / 16 - 1 loop
         Split (B, A, 16 * Part, 16, Odd => Part = 0);
      end loop;
      Clip_All (A);
      for Part in 0 .. Size / 8 - 1 loop
         Transform_8 (A, B, 8 * Part, (if Part = 0 then Odd_Matrix else Even_Matrix));
      end loop;
      Clip_All (B);
      Join (B, A, 0, 16, Tables.Join_Weighted_16);
      for Part in 1 .. Size / 16 - 1 loop
         Join (B, A, 16 * Part, 16, Tables.Join_Even_16);
      end loop;
      Clip_All (A);
      if Size = 64 then
         Join (A, B, 0, 32, Tables.Join_Weighted_32);
         Join (A, B, 32, 32, Tables.Join_Even_32);
         Clip_All (B);
         A := B;
         Join (A, B, 0, 64, Tables.Join_Last_64);
      else
         Join (A, B, 0, 32, Tables.Join_Last_32);
      end if;
      for Value of B loop
         Value := Clip (Wide (Value) * 2 ** Shift);
      end loop;
      for K in 0 .. Size / 2 - 1 loop
         Into (Into'First + K) := Clip (Wide (B (K)) - Wide (B (Size - 1 - K)));
         Into (Into'First + Size / 2 + K) := Clip (Wide (B (K)) + Wide (B (Size - 1 - K)));
      end loop;
   end Transform;

   ---------------------
   --  The synthesis  --
   ---------------------

   procedure Filter_Block
     (Past : in out Memory; Bands : Numbers; Taps : Numbers; Bits : Natural; Into : out Numbers)
   is
      Size       : constant Positive := Bands'Length;
      Half       : constant Positive := Size / 2;
      Total      : constant Positive := Taps'Length;
      A, B, C, D : Wide;
      Place      : Natural;
      J          : Natural;
   begin
      Transform (Bands, Past.Values (Past.Start .. Past.Start + Size - 1));
      for I in 0 .. Half - 1 loop
         A := Wide (Past.Carry (I)) * 2 ** Bits;
         B := Wide (Past.Carry (I + Half)) * 2 ** Bits;
         C := 0;
         D := 0;
         for Row in 0 .. 7 loop
            J := Row * 2 * Size;
            Place := (Past.Start + J) mod Total;
            A := A + Wide (Taps (J + I)) * Wide (Past.Values (Place + I));
            B := B + Wide (Taps (J + Half + I)) * Wide (Past.Values (Place + Half - 1 - I));
            C := C + Wide (Taps (J + Size + I)) * Wide (Past.Values (Place + Half + I));
            D := D + Wide (Taps (J + Size + Half + I)) * Wide (Past.Values (Place + Size - 1 - I));
         end loop;
         Into (I) := Clip (Rounded (A, Bits));
         Into (I + Half) := Clip (Rounded (B, Bits));
         Past.Carry (I) := Limit (Rounded (C, Bits));
         Past.Carry (I + Half) := Limit (Rounded (D, Bits));
      end loop;
      Past.Start := (Past.Start + Total - Size) mod Total;
   end Filter_Block;

   procedure Synthesize
     (Past : in out Memory; Bands : Numbers; Kind : Width; Perfect : Boolean; Into : out Numbers) is
   begin
      if Kind = Broad then
         Filter_Block (Past, Bands, Broad_Taps, 20, Into);
      elsif Perfect then
         Filter_Block (Past, Bands, Perfect_Taps, 21, Into);
      else
         Filter_Block (Past, Bands, Usual_Taps, 21, Into);
      end if;
   end Synthesize;

   function Low_Sample (Recent : Low_History; K : Natural) return Number is
      Total : Wide := 0;
   begin
      for N in Recent'Range loop
         Total := Total
           + Wide (Tables.Low_Filter (if K < 32 then 8 * K + N else 255 - 8 * (K - 32) - N)) * Wide (Recent (N));
      end loop;
      return Clip (Rounded (Total, 23));
   end Low_Sample;

end Audiolib.Internal.DTS_Fixed;
