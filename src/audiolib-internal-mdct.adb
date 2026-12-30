with Ada.Numerics.Long_Elementary_Functions;
with Ada.Unchecked_Deallocation;

package body Audiolib.Internal.MDCT is

   use Ada.Numerics.Long_Elementary_Functions;

   Pi : constant := Ada.Numerics.Pi;

   procedure Free is new Ada.Unchecked_Deallocation (Real_Array, Real_Access);

   overriding procedure Finalize (Item : in out Plan) is
   begin
      Free (Item.Twiddle_Re);
      Free (Item.Twiddle_Im);
      Free (Item.Root_Re);
      Free (Item.Root_Im);
      Item.N := 0;
   end Finalize;

   procedure Prepare (Item : in out Plan; N : Positive) is
      M : constant Positive := N / 2;
      Q : constant Positive := M / 2;   --  the FFT size
   begin
      if Item.N = N then
         return;
      end if;
      Finalize (Item);
      Item.Twiddle_Re := new Real_Array (0 .. Q - 1);
      Item.Twiddle_Im := new Real_Array (0 .. Q - 1);
      for K in 0 .. Q - 1 loop
         Item.Twiddle_Re (K) := Cos (Pi * (Long_Float (K) + 0.125) / Long_Float (M));
         Item.Twiddle_Im (K) := -Sin (Pi * (Long_Float (K) + 0.125) / Long_Float (M));
      end loop;
      Item.Root_Re := new Real_Array (0 .. Q / 2 - 1);
      Item.Root_Im := new Real_Array (0 .. Q / 2 - 1);
      for J in 0 .. Q / 2 - 1 loop
         Item.Root_Re (J) := Cos (2.0 * Pi * Long_Float (J) / Long_Float (Q));
         Item.Root_Im (J) := -Sin (2.0 * Pi * Long_Float (J) / Long_Float (Q));
      end loop;
      Item.N := N;
   end Prepare;

   --  The forward complex DFT, sum over k of a (k) exp (-2 pi i n k / Q), in place, where Q is a power of two:
   --  iterative radix 2 with the input in bit-reversed order.
   procedure Radix_2 (Item : Plan; Re, Im : in out Real_Array) is
      Q    : constant Natural := Re'Length;
      J    : Natural := 0;
      Span : Natural := 1;
   begin
      for I in 0 .. Q - 2 loop
         if I < J then
            declare
               T_Re : constant Long_Float := Re (Re'First + I);
               T_Im : constant Long_Float := Im (Im'First + I);
            begin
               Re (Re'First + I) := Re (Re'First + J);
               Im (Im'First + I) := Im (Im'First + J);
               Re (Re'First + J) := T_Re;
               Im (Im'First + J) := T_Im;
            end;
         end if;
         declare
            Bit : Natural := Q / 2;
         begin
            while Bit > 0 and then J >= Bit loop
               J := J - Bit;
               Bit := Bit / 2;
            end loop;
            J := J + Bit;
         end;
      end loop;
      while Span < Q loop
         declare
            Stride : constant Positive := Item.N / 4 / (2 * Span);   --  root index step
         begin
            for Start in 0 .. Q / (2 * Span) - 1 loop
               for K in 0 .. Span - 1 loop
                  declare
                     A     : constant Natural := Re'First + Start * 2 * Span + K;
                     B     : constant Natural := A + Span;
                     W_Re  : constant Long_Float := Item.Root_Re (K * Stride);
                     W_Im  : constant Long_Float := Item.Root_Im (K * Stride);
                     T_Re  : constant Long_Float := W_Re * Re (B) - W_Im * Im (B);
                     T_Im  : constant Long_Float := W_Re * Im (B) + W_Im * Re (B);
                  begin
                     Re (B) := Re (A) - T_Re;
                     Im (B) := Im (A) - T_Im;
                     Re (A) := Re (A) + T_Re;
                     Im (A) := Im (A) + T_Im;
                  end;
               end loop;
            end loop;
         end;
         Span := 2 * Span;
      end loop;
   end Radix_2;

   --  The same for every supported size: Q = R * P, P a power of two, by R transforms of every R-th value.
   procedure FFT (Item : Plan; Re, Im : in out Real_Array) is
      Q : constant Positive := Re'Length;
      R : constant Positive := (if Q mod 15 = 0 then 15 elsif Q mod 3 = 0 then 3 else 1);
      P : constant Positive := Q / R;
   begin
      if R = 1 then
         Radix_2 (Item, Re, Im);
         return;
      end if;
      declare
         Part_Re, Part_Im : array (0 .. R - 1) of Real_Array (0 .. P - 1);
      begin
         for J in 0 .. R - 1 loop
            for M in 0 .. P - 1 loop
               Part_Re (J) (M) := Re (Re'First + J + R * M);
               Part_Im (J) (M) := Im (Im'First + J + R * M);
            end loop;
            Radix_2 (Item, Part_Re (J), Part_Im (J));
         end loop;
         for K in 0 .. Q - 1 loop
            declare
               Sum_Re : Long_Float := Part_Re (0) (K mod P);
               Sum_Im : Long_Float := Part_Im (0) (K mod P);
            begin
               for J in 1 .. R - 1 loop
                  declare
                     Turn : constant Natural := J * K mod Q;
                     --  The roots of the second half are those of the first, negated.
                     Sign : constant Long_Float := (if Turn < Q / 2 then 1.0 else -1.0);
                     W_Re : constant Long_Float := Sign * Item.Root_Re (Turn mod (Q / 2));
                     W_Im : constant Long_Float := Sign * Item.Root_Im (Turn mod (Q / 2));
                  begin
                     Sum_Re := Sum_Re + W_Re * Part_Re (J) (K mod P) - W_Im * Part_Im (J) (K mod P);
                     Sum_Im := Sum_Im + W_Re * Part_Im (J) (K mod P) + W_Im * Part_Re (J) (K mod P);
                  end;
               end loop;
               Re (Re'First + K) := Sum_Re;
               Im (Im'First + K) := Sum_Im;
            end;
         end loop;
      end;
   end FFT;

   --  The DCT-IV of X, M values: u (n) = sum over k of X (k) * cos (pi / M * (n + 1/2) * (k + 1/2)).
   procedure Cosine (Item : Plan; X : Real_Array; U : out Real_Array) is
      M  : constant Positive := Item.N / 2;
      Q  : constant Positive := M / 2;
      F  : constant Integer := X'First;
      Re : Real_Array (0 .. Q - 1);
      Im : Real_Array (0 .. Q - 1);
   begin
      --  z (k) = (X (2k) + i X (M - 1 - 2k)) * exp (-i pi (k + 1/8) / M).
      for K in 0 .. Q - 1 loop
         declare
            A : constant Long_Float := X (F + 2 * K);
            B : constant Long_Float := X (F + M - 1 - 2 * K);
         begin
            Re (K) := A * Item.Twiddle_Re (K) - B * Item.Twiddle_Im (K);
            Im (K) := A * Item.Twiddle_Im (K) + B * Item.Twiddle_Re (K);
         end;
      end loop;
      FFT (Item, Re, Im);
      --  Z (n) = exp (-i pi (n + 1/8) / M) * FFT (n); u (2n) = Re Z (n), u (M - 1 - 2n) = -Im Z (n).
      for N in 0 .. Q - 1 loop
         declare
            Z_Re : constant Long_Float := Re (N) * Item.Twiddle_Re (N) - Im (N) * Item.Twiddle_Im (N);
            Z_Im : constant Long_Float := Re (N) * Item.Twiddle_Im (N) + Im (N) * Item.Twiddle_Re (N);
         begin
            U (U'First + 2 * N) := Z_Re;
            U (U'First + M - 1 - 2 * N) := -Z_Im;
         end;
      end loop;
   end Cosine;

   procedure Inverse (Item : Plan; Spectrum : Real_Array; Output : out Real_Array) is
      M : constant Positive := Item.N / 2;
      U : Real_Array (0 .. M - 1);
   begin
      Cosine (Item, Spectrum, U);
      --  y (n) = u (n + M/2) for n < M/2, -u (3M/2 - 1 - n) for n < 3M/2, -u (n - 3M/2) beyond.
      for N in 0 .. 2 * M - 1 loop
         Output (Output'First + N) :=
           (if N < M / 2 then U (N + M / 2)
            elsif N < 3 * M / 2 then -U (3 * M / 2 - 1 - N)
            else -U (N - 3 * M / 2));
      end loop;
   end Inverse;

   procedure Forward (Item : Plan; Input : Real_Array; Spectrum : out Real_Array) is
      M : constant Positive := Item.N / 2;
      F : constant Integer := Input'First;
      U : Real_Array (0 .. M - 1);
   begin
      --  The transpose of what Inverse does after its DCT-IV, which is symmetric.
      for K in 0 .. M / 2 - 1 loop
         U (K) := -Input (F + 3 * M / 2 - 1 - K) - Input (F + 3 * M / 2 + K);
         U (M / 2 + K) := Input (F + K) - Input (F + M - 1 - K);
      end loop;
      Cosine (Item, U, Spectrum);
   end Forward;

   procedure Direct (Spectrum : Real_Array; Output : out Real_Array) is
      M : constant Natural := Spectrum'Length;
      N : constant Natural := 2 * M;
   begin
      for I in 0 .. N - 1 loop
         declare
            Sum : Long_Float := 0.0;
         begin
            for K in 0 .. M - 1 loop
               Sum := Sum + Spectrum (Spectrum'First + K)
                 * Cos (2.0 * Pi / Long_Float (N) * (Long_Float (I) + 0.5 + Long_Float (N) / 4.0)
                        * (Long_Float (K) + 0.5));
            end loop;
            Output (Output'First + I) := Sum;
         end;
      end loop;
   end Direct;

end Audiolib.Internal.MDCT;
