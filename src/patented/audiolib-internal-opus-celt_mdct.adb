with Ada.Numerics.Elementary_Functions;

package body Audiolib.Internal.Opus.CELT_MDCT is

   use Ada.Numerics.Elementary_Functions;

   Pi       : constant := Ada.Numerics.Pi;
   Full     : constant := 1_920;
   Base_FFT : constant := Full / 4;   --  480

   type Complex is record
      Re, Im : Float := 0.0;
   end record;

   type Complex_Array is array (Natural range <>) of Complex;

   function "*" (A, B : Complex) return Complex is ((A.Re * B.Re - A.Im * B.Im, A.Re * B.Im + A.Im * B.Re));
   function "+" (A, B : Complex) return Complex is ((A.Re + B.Re, A.Im + B.Im));

   Twiddle : Complex_Array (0 .. Base_FFT - 1);   --  exp (+2 pi i j / 480)
   Trig    : Float_Array (0 .. Full / 4);           --  cos (2 pi i / 1920)

   function Root (Numerator, N : Natural) return Complex is (Twiddle ((Numerator mod N) * (Base_FFT / N)));

   --  Out (Out_First + K) := sum over J of In (In_First + J * Stride) * exp (+2 pi i J K / N).
   procedure Inverse_DFT
     (Input     : Complex_Array;
      In_First  : Natural;
      Stride    : Positive;
      N         : Positive;
      Output    : in out Complex_Array;
      Out_First : Natural)
   is
      P : constant Positive := (if N mod 2 = 0 then 2 elsif N mod 3 = 0 then 3 else 5);
      M : constant Natural := N / P;
      T : Complex_Array (0 .. 4);
   begin
      if N = 1 then
         Output (Out_First) := Input (In_First);
         return;
      end if;
      for R in 0 .. P - 1 loop
         Inverse_DFT (Input, In_First + R * Stride, Stride * P, M, Output, Out_First + R * M);
      end loop;
      for K in 0 .. M - 1 loop
         for R in 0 .. P - 1 loop
            T (R) := Output (Out_First + R * M + K) * Root (R * K, N);
         end loop;
         for Q in 0 .. P - 1 loop
            declare
               Sum : Complex := T (0);
            begin
               for R in 1 .. P - 1 loop
                  Sum := Sum + T (R) * Root (R * Q, P);
               end loop;
               Output (Out_First + K + Q * M) := Sum;
            end;
         end loop;
      end loop;
   end Inverse_DFT;

   procedure Backward
     (Input  : Float_Array;
      First  : Natural;
      Stride : Positive;
      Output : in out Float_Array;
      Base   : Integer;
      Shift  : Natural)
   is
      N    : constant Natural := Full / 2 ** Shift;
      N2   : constant Natural := N / 2;
      N4   : constant Natural := N / 4;
      Sine : constant Float := 2.0 * Pi * 0.125 / Float (N);
      F2   : Complex_Array (0 .. N4 - 1);
      F    : Complex_Array (0 .. N4 - 1);
      Flat : Float_Array (0 .. N2 - 1);
      O    : constant Integer := Base - (N2 - Overlap) / 2;

      function T (I : Natural) return Float is (Trig (I * 2 ** Shift));
   begin
      --  Pre-rotation.
      for I in 0 .. N4 - 1 loop
         declare
            X1 : constant Float := Input (First + Stride * (2 * I));
            X2 : constant Float := Input (First + Stride * (N2 - 1 - 2 * I));
            Yr : constant Float := -X2 * T (I) + X1 * T (N4 - I);
            Yi : constant Float := -X2 * T (N4 - I) - X1 * T (I);
         begin
            F2 (I) := (Yr - Yi * Sine, Yi + Yr * Sine);
         end;
      end loop;
      Inverse_DFT (F2, 0, 1, N4, F, 0);
      --  Post-rotation.
      for I in 0 .. N4 - 1 loop
         declare
            Re : constant Float := F (I).Re;
            Im : constant Float := F (I).Im;
            Yr : constant Float := Re * T (I) - Im * T (N4 - I);
            Yi : constant Float := Im * T (I) + Re * T (N4 - I);
         begin
            Flat (2 * I) := Yr - Yi * Sine;
            Flat (2 * I + 1) := Yi + Yr * Sine;
         end;
      end loop;
      --  De-shuffle.
      declare
         Shuffled : Float_Array (0 .. N2 - 1);
      begin
         for I in 0 .. N4 - 1 loop
            Shuffled (2 * I) := -Flat (2 * I);
            Shuffled (2 * I + 1) := Flat (N2 - 1 - 2 * I);
         end loop;
         Flat := Shuffled;
      end;
      --  Mirror on both sides for the time-domain aliasing cancellation.
      declare
         Fp1 : Integer := N4 - 1;
         Xp1 : Integer := O + N2 - 1;
         Yp1 : Integer := O + N4 - Overlap / 2;
         Wp1 : Natural := 0;
         Wp2 : Integer := Overlap - 1;
      begin
         for I in 0 .. N4 - 1 loop
            if I < N4 - Overlap / 2 then
               Output (Xp1) := Flat (Fp1);
            else
               Output (Yp1) := Output (Yp1) - Window (Wp1) * Flat (Fp1);
               Output (Xp1) := Output (Xp1) + Window (Wp2) * Flat (Fp1);
               Yp1 := Yp1 + 1;
               Wp1 := Wp1 + 1;
               Wp2 := Wp2 - 1;
            end if;
            Xp1 := Xp1 - 1;
            Fp1 := Fp1 - 1;
         end loop;
      end;
      declare
         Fp2 : Natural := N4;
         Xp2 : Integer := O + N2;
         Yp2 : Integer := O + N - 1 - (N4 - Overlap / 2);
         Wp1 : Natural := 0;
         Wp2 : Integer := Overlap - 1;
      begin
         for I in 0 .. N4 - 1 loop
            if I < N4 - Overlap / 2 then
               Output (Xp2) := Flat (Fp2);
            else
               Output (Yp2) := Window (Wp1) * Flat (Fp2);
               Output (Xp2) := Window (Wp2) * Flat (Fp2);
               Yp2 := Yp2 - 1;
               Wp1 := Wp1 + 1;
               Wp2 := Wp2 - 1;
            end if;
            Xp2 := Xp2 + 1;
            Fp2 := Fp2 + 1;
         end loop;
      end;
   end Backward;

   procedure Forward
     (Input  : Float_Array;
      First  : Natural;
      Output : in out Float_Array;
      Base   : Natural;
      Stride : Positive;
      Shift  : Natural)
   is
      M      : constant Natural := Full / 2 ** Shift / 2;
      Half   : constant Natural := M / 2;
      Silent : constant Natural := (M - Overlap) / 2;      --  what the window leaves out at each end
      Folded : Float_Array (0 .. M - 1);
      Z, F   : Complex_Array (0 .. Half - 1);

      --  Sample N of the 2 * M that the window covers.
      function X (N : Natural) return Float is
        (if N < Silent or else N >= 2 * M - Silent then 0.0
         elsif N < Silent + Overlap then Input (First + N - Silent) * Window (N - Silent)
         elsif N >= 2 * M - Silent - Overlap then Input (First + N - Silent) * Window (2 * M - Silent - 1 - N)
         else Input (First + N - Silent));

      --  The turn by an eighth of a line more than N lines.
      function Turn (N : Natural) return Complex is
         Angle : constant Float := Pi * Float (4 * N + 1) / Float (4 * M);
      begin
         return (Cos (Angle), Sin (Angle));
      end Turn;
   begin
      for N in 0 .. Half - 1 loop
         Folded (N) := -X (3 * Half - 1 - N) - X (3 * Half + N);
         Folded (Half + N) := X (N) - X (M - 1 - N);
      end loop;
      --  A cosine transform of the fourth kind by a complex one of half the size, all conjugated.
      for N in Z'Range loop
         Z (N) := Complex'(Folded (2 * N), -Folded (M - 1 - 2 * N)) * Turn (N);
      end loop;
      Inverse_DFT (Z, 0, 1, Half, F, 0);
      for K in F'Range loop
         declare
            Y : constant Complex := F (K) * Turn (K);
         begin
            Output (Base + Stride * 2 * K) := Y.Re / Float (Half);
            Output (Base + Stride * (M - 1 - 2 * K)) := Y.Im / Float (Half);
         end;
      end loop;
   end Forward;

begin
   for J in Twiddle'Range loop
      Twiddle (J) := (Cos (2.0 * Pi * Float (J) / Float (Base_FFT)), Sin (2.0 * Pi * Float (J) / Float (Base_FFT)));
   end loop;
   for I in Trig'Range loop
      Trig (I) := Cos (2.0 * Pi * Float (I) / Float (Full));
   end loop;
end Audiolib.Internal.Opus.CELT_MDCT;
