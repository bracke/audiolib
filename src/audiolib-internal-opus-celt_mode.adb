with Ada.Numerics.Elementary_Functions;

package body Audiolib.Internal.Opus.CELT_Mode is

   use Interfaces;

   Index_Count : constant := (Max_LM + 2) * Bands;
   Caps_Count  : constant := (Max_LM + 1) * 2 * Bands;
   Bits_Limit  : constant := 512;

   Window_Table : Float_Array (0 .. Overlap - 1);
   Log_N_Table  : Natural_Array (0 .. Bands - 1);
   Index_Table  : Integer_Array (0 .. Index_Count - 1) := [others => -1];
   Bits_Table   : Natural_Array (0 .. Bits_Limit - 1) := [others => 0];
   Caps_Table   : Natural_Array (0 .. Caps_Count - 1) := [others => 0];

   function Log_N (Band : Natural) return Natural is (Log_N_Table (Band));
   function Window (I : Natural) return Float is (Window_Table (I));
   function Cache_Index (LM_Plus_1, Band : Natural) return Integer is (Index_Table (LM_Plus_1 * Bands + Band));
   function Cache_Bits (I : Natural) return Natural is (Bits_Table (I));
   function Cache_Caps (I : Natural) return Natural is (Caps_Table (I));

   function Log2_Frac (Value : Unsigned_32; Frac : Natural) return Natural is
      L : Natural := Ranges.Ilog (Value);
      V : Unsigned_32 := Value;
      R : Natural;
      B : Unsigned_32;
   begin
      if (V and (V - 1)) = 0 then
         return (L - 1) * 2 ** Frac;
      end if;
      --  V >> (L - 16), rounded up; or V << (16 - L).
      if L > 16 then
         V := Shift_Right (V, L - 16)
           + Shift_Right ((V and (Shift_Left (1, L - 16) - 1)) + Shift_Left (1, L - 16) - 1, L - 16);
      else
         V := Shift_Left (V, 16 - L);
      end if;
      L := (L - 1) * 2 ** Frac;
      R := L;
      for F in reverse 0 .. Frac loop
         B := Shift_Right (V, 16);
         R := R + Natural (B) * 2 ** F;
         V := Shift_Right (V + B, Natural (B));
         V := Shift_Right (V * V + 16#7FFF#, 15);
      end loop;
      return R + (if V > 16#8000# then 1 else 0);
   end Log2_Frac;

   --  Whether V(N, K) fits in 32 bits (fits_in32).
   function Fits_In_32 (N, K : Natural) return Boolean is
      Max_N : constant Natural_Array (0 .. 14) :=
        [32_767, 32_767, 32_767, 1_476, 283, 109, 60, 40, 29, 24, 20, 18, 16, 14, 13];
      Max_K : constant Natural_Array (0 .. 14) :=
        [32_767, 32_767, 32_767, 32_767, 1_172, 238, 95, 53, 36, 27, 22, 18, 16, 15, 13];
   begin
      if N >= 14 then
         return K < 14 and then N <= Max_N (K);
      end if;
      return K <= Max_K (N);
   end Fits_In_32;

   type U32_Array is array (Natural range <>) of Unsigned_32;

   --  U(N, 0 .. K + 1) of the pulse-vector recurrence (ncwrs_urow).
   procedure U_Row (N, K : Natural; U : out U32_Array) is
      U0, U1 : Unsigned_32;
   begin
      U := [others => 0];
      U (U'First + 1) := 1;
      for I in 2 .. K + 1 loop
         U (U'First + I) := Unsigned_32 (2 * I - 1);
      end loop;
      for Row in 2 .. N - 1 loop
         pragma Unreferenced (Row);
         --  unext(u + 1, K + 1, 1)
         U0 := 1;
         for J in 1 .. K loop
            U1 := U (U'First + 1 + J) + U (U'First + J) + U0;
            U (U'First + J) := U0;
            U0 := U1;
         end loop;
         U (U'First + K + 1) := U0;
      end loop;
   end U_Row;

   procedure Compute_Pulse_Cache is
      Entry_N, Entry_K, Entry_I : Natural_Array (0 .. 99) := [others => 0];
      Entries : Natural := 0;
      Current : Natural := 0;
   begin
      for I in 0 .. Max_LM + 1 loop
         for J in 0 .. Bands - 1 loop
            declare
               N : constant Natural := (E_Bands (J + 1) - E_Bands (J)) * 2 ** I / 2;
            begin
               Index_Table (I * Bands + J) := -1;
               for K in 0 .. I loop
                  for M in 0 .. Bands - 1 loop
                     exit when K = I and then M >= J;
                     if N = (E_Bands (M + 1) - E_Bands (M)) * 2 ** K / 2 then
                        Index_Table (I * Bands + J) := Index_Table (K * Bands + M);
                        exit;
                     end if;
                  end loop;
               end loop;
               if Index_Table (I * Bands + J) = -1 and then N /= 0 then
                  declare
                     K : Natural := 0;
                  begin
                     while K < Max_Pseudo and then Fits_In_32 (N, Get_Pulses (K + 1)) loop
                        K := K + 1;
                     end loop;
                     Entry_N (Entries) := N;
                     Entry_K (Entries) := K;
                     Index_Table (I * Bands + J) := Current;
                     Entry_I (Entries) := Current;
                     Current := Current + K + 1;
                     Entries := Entries + 1;
                  end;
               end if;
            end;
         end loop;
      end loop;
      --  The bit costs of every unique size (get_required_bits).
      for E in 0 .. Entries - 1 loop
         declare
            N     : constant Natural := Entry_N (E);
            Max_K : constant Natural := Get_Pulses (Entry_K (E));
            Bits  : Natural_Array (0 .. Max_K) := [others => 0];
            U     : U32_Array (0 .. Max_K + 1);
         begin
            if N = 1 then
               for K in 1 .. Max_K loop
                  Bits (K) := 2 ** Bit_Res;
               end loop;
            else
               U_Row (N, Max_K, U);
               for K in 1 .. Max_K loop
                  Bits (K) := Log2_Frac (U (K) + U (K + 1), Bit_Res);
               end loop;
            end if;
            for J in 1 .. Entry_K (E) loop
               Bits_Table (Entry_I (E) + J) := Bits (Get_Pulses (J)) - 1;
            end loop;
            Bits_Table (Entry_I (E)) := Entry_K (E);
         end;
      end loop;
      --  The rate caps.
      declare
         Cap : Natural := 0;
      begin
         for I in 0 .. Max_LM loop
            for C in 1 .. 2 loop
               for J in 0 .. Bands - 1 loop
                  declare
                     N0       : Natural := E_Bands (J + 1) - E_Bands (J);
                     Max_Bits : Integer;
                     LM0      : Integer := 0;
                     N        : Natural;
                     Offset, Num, Den, Qb, Ndof : Integer;
                     P        : Natural;
                  begin
                     if N0 * 2 ** I = 1 then
                        Max_Bits := C * (1 + Max_Fine) * 2 ** Bit_Res;
                     else
                        if N0 > 2 then
                           N0 := N0 / 2;
                           LM0 := -1;
                        elsif N0 <= 1 then
                           LM0 := Integer'Min (I, 1);
                           N0 := N0 * 2 ** LM0;
                        end if;
                        P := Index_Table ((LM0 + 1) * Bands + J);
                        Max_Bits := Bits_Table (P + Bits_Table (P)) + 1;
                        N := N0;
                        for K in 0 .. I - LM0 - 1 loop
                           Max_Bits := Max_Bits * 2;
                           Offset := (Log_N_Table (J) + (LM0 + K) * 2 ** Bit_Res) / 2 - QTheta_Offset;
                           Num := 459 * ((2 * N - 1) * Offset + Max_Bits);
                           Den := (2 * N - 1) * 2 ** 9 - 459;
                           Qb := Integer'Min ((Num + Den / 2) / Den, 57);
                           Max_Bits := Max_Bits + Qb;
                           N := N * 2;
                        end loop;
                        if C = 2 then
                           Max_Bits := Max_Bits * 2;
                           Offset := (Log_N_Table (J) + I * 2 ** Bit_Res) / 2
                             - (if N = 2 then QTheta_Offset_Two_Phase else QTheta_Offset);
                           Ndof := 2 * N - 1 - (if N = 2 then 1 else 0);
                           Num := (if N = 2 then 512 else 487) * (Max_Bits + Ndof * Offset);
                           Den := Ndof * 2 ** 9 - (if N = 2 then 512 else 487);
                           Qb := Integer'Min ((Num + Den / 2) / Den, (if N = 2 then 64 else 61));
                           Max_Bits := Max_Bits + Qb;
                        end if;
                        Ndof := C * N + (if C = 2 and then N > 2 then 1 else 0);
                        Offset := (Log_N_Table (J) + I * 2 ** Bit_Res) / 2 - Fine_Offset;
                        if N = 2 then
                           Offset := Offset + 2 ** Bit_Res / 4;
                        end if;
                        Num := Max_Bits + Ndof * Offset;
                        Den := (Ndof - 1) * 2 ** Bit_Res;
                        Qb := Integer'Min ((Num + Den / 2) / Den, Max_Fine);
                        Max_Bits := Max_Bits + C * Qb * 2 ** Bit_Res;
                     end if;
                     Max_Bits := 4 * Max_Bits / (C * ((E_Bands (J + 1) - E_Bands (J)) * 2 ** I)) - 64;
                     Caps_Table (Cap) := Max_Bits;
                     Cap := Cap + 1;
                  end;
               end loop;
            end loop;
         end loop;
      end;
   end Compute_Pulse_Cache;

   Pi : constant := Ada.Numerics.Pi;

begin
   for I in 0 .. Overlap - 1 loop
      declare
         use Ada.Numerics.Elementary_Functions;
         S : constant Float := Sin (0.5 * Pi * (Float (I) + 0.5) / Float (Overlap));
      begin
         Window_Table (I) := Sin (0.5 * Pi * S * S);
      end;
   end loop;
   for I in 0 .. Bands - 1 loop
      Log_N_Table (I) := Log2_Frac (Unsigned_32 (E_Bands (I + 1) - E_Bands (I)), Bit_Res);
   end loop;
   Compute_Pulse_Cache;
end Audiolib.Internal.Opus.CELT_Mode;
