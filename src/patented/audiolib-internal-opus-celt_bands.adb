with Ada.Numerics.Elementary_Functions;

package body Audiolib.Internal.Opus.CELT_Bands is

   use Ada.Numerics.Elementary_Functions;

   Pi : constant := Ada.Numerics.Pi;

   function Bitexact_Cos (X : Integer) return Integer is
      X2 : constant Integer := Shr (4_096 + X * X, 13);
      R  : constant Integer :=
        (32_767 - X2) + Frac_Mul_16 (X2, -7_651 + Frac_Mul_16 (X2, 8_277 + Frac_Mul_16 (-626, X2)));
   begin
      return 1 + R;
   end Bitexact_Cos;

   function Bitexact_Log2_Tan (Sine, Cosine : Integer) return Integer is
      Lc : constant Natural := Ranges.Ilog (Unsigned_32 (Cosine));
      Ls : constant Natural := Ranges.Ilog (Unsigned_32 (Sine));
      C  : constant Integer := Cosine * 2 ** (15 - Lc);
      S  : constant Integer := Sine * 2 ** (15 - Ls);
   begin
      return (Ls - Lc) * 2 ** 11 + Frac_Mul_16 (S, Frac_Mul_16 (S, -2_597) + 7_932)
        - Frac_Mul_16 (C, Frac_Mul_16 (C, -2_597) + 7_932);
   end Bitexact_Log2_Tan;

   --  The integer square root, rounded down.
   function Isqrt (Value : Unsigned_32) return Natural is
      Result : Unsigned_32 := 0;
      Bit    : Unsigned_32 := 2 ** 30;
      V      : Unsigned_32 := Value;
   begin
      while Bit > V loop
         Bit := Shift_Right (Bit, 2);
      end loop;
      while Bit /= 0 loop
         if V >= Result + Bit then
            V := V - (Result + Bit);
            Result := Shift_Right (Result, 1) + Bit;
         else
            Result := Shift_Right (Result, 1);
         end if;
         Bit := Shift_Right (Bit, 2);
      end loop;
      return Natural (Result);
   end Isqrt;

   ------------------------------------------------------------------
   --  Pulse vectors (§4.3.4.2, cwrs.c)
   ------------------------------------------------------------------

   Max_K : constant := 128;
   type U32_Array is array (0 .. Max_K + 1) of Unsigned_32;

   procedure Decode_Pulses (Y : out Int_Vector; N, K : Positive; Dec : in out Ranges.Decoder) is
      U   : U32_Array := [others => 0];
      U0, U1 : Unsigned_32;
      Index : Unsigned_32;
      Kk  : Natural := K;
      P   : Unsigned_32;
      Yj  : Integer;
      Negative : Boolean;
   begin
      --  U(N, 0 .. K + 1) (ncwrs_urow).
      U (1) := 1;
      for I in 2 .. K + 1 loop
         U (I) := Unsigned_32 (2 * I - 1);
      end loop;
      for Row in 2 .. N - 1 loop
         pragma Unreferenced (Row);
         U0 := 1;
         for J in 1 .. K loop
            U1 := U (J + 1) + U (J) + U0;
            U (J) := U0;
            U0 := U1;
         end loop;
         U (K + 1) := U0;
      end loop;
      Index := Ranges.Uniform (Dec, U (K) + U (K + 1));
      --  cwrsi
      for J in 0 .. N - 1 loop
         P := U (Kk + 1);
         Negative := Index >= P;
         if Negative then
            Index := Index - P;
         end if;
         Yj := Kk;
         P := U (Kk);
         while P > Index loop
            Kk := Kk - 1;
            P := U (Kk);
         end loop;
         Index := Index - P;
         Yj := Yj - Kk;
         Y (Y'First + J) := (if Negative then -Yj else Yj);
         --  uprev(u, Kk + 2, 0)
         U0 := 0;
         for I in 1 .. Kk + 1 loop
            U1 := U (I) - U (I - 1) - U0;
            U (I - 1) := U0;
            U0 := U1;
         end loop;
         U (Kk + 1) := U0;
      end loop;
   end Decode_Pulses;

   ------------------------------------------------------------------
   --  Allocation (§4.3.3, rate.c)
   ------------------------------------------------------------------

   Log2_Frac_Table : constant Natural_Array (0 .. 23) :=
     [0, 8, 13, 16, 19, 21, 23, 24, 26, 27, 28, 29, 30, 31, 32, 32, 33, 34, 34, 35, 36, 36, 37, 37];

   Alloc_Steps : constant := 6;

   procedure Init_Caps (Cap : out Band_Integers; LM, C : Natural) is
   begin
      for I in Band_Index loop
         Cap (I) := (Cache_Caps (Bands * (2 * LM + C - 1) + I) + 64) * C * ((E_Bands (I + 1) - E_Bands (I)) * 2 ** LM)
           / 4;
      end loop;
   end Init_Caps;

   function Width (I : Natural) return Natural is (E_Bands (I + 1) - E_Bands (I));

   procedure Allocate
     (Start, Stop    : Natural;
      Offsets, Cap   : Band_Integers;
      Alloc_Trim     : Natural;
      Intensity      : in out Natural;
      Dual_Stereo    : in out Boolean;
      Total          : Integer;
      Balance        : out Integer;
      Pulses         : out Band_Integers;
      Fine_Quant     : out Band_Integers;
      Fine_Priority  : out Band_Integers;
      C, LM          : Natural;
      Dec            : in out Coder;
      Coded_Bands    : out Natural)
   is
      procedure Interp_Bits_To_Pulses
        (Start, Stop, Skip_Start : Natural;
         Bits1, Bits2, Thresh, Cap : Band_Integers;
         Total_In      : Integer;
         Balance_Out   : out Integer;
         Skip_Rsv      : Integer;
         Intensity     : in out Natural;
         Intensity_Rsv_In : Integer;
         Dual_Stereo   : in out Boolean;
         Dual_Stereo_Rsv_In : Integer;
         Bits          : out Band_Integers;
         E_Bits        : out Band_Integers;
         Fine_Priority : out Band_Integers;
         C, LM         : Natural;
         Dec           : in out Coder;
         Coded_Bands   : out Natural)
      is
         Alloc_Floor : constant Integer := C * 2 ** Bit_Res;
         Stereo      : constant Natural := (if C > 1 then 1 else 0);
         Log_M       : constant Integer := LM * 2 ** Bit_Res;
         Total       : Integer := Total_In;
         Intensity_Rsv : Integer := Intensity_Rsv_In;
         Dual_Stereo_Rsv : Integer := Dual_Stereo_Rsv_In;
         Lo          : Integer := 0;
         Hi          : Integer := 2 ** Alloc_Steps;
         Psum        : Integer;
         Done        : Boolean;
         Left, Per_Coeff : Integer;
         Balance     : Integer;
         J           : Integer;
         Coded       : Integer;
         Kept        : Boolean;
         Number      : Natural;
      begin
         Bits := [others => 0];
         E_Bits := [others => 0];
         Fine_Priority := [others => 0];
         for Step in 1 .. Alloc_Steps loop
            pragma Unreferenced (Step);
            declare
               Mid : constant Integer := (Lo + Hi) / 2;
            begin
               Psum := 0;
               Done := False;
               for Jj in reverse Start .. Stop - 1 loop
                  declare
                     Tmp : constant Integer := Bits1 (Jj) + Shr (Mid * Bits2 (Jj), Alloc_Steps);
                  begin
                     if Tmp >= Thresh (Jj) or else Done then
                        Done := True;
                        Psum := Psum + Integer'Min (Tmp, Cap (Jj));
                     elsif Tmp >= Alloc_Floor then
                        Psum := Psum + Alloc_Floor;
                     end if;
                  end;
               end loop;
               if Psum > Total then
                  Hi := Mid;
               else
                  Lo := Mid;
               end if;
            end;
         end loop;
         Psum := 0;
         Done := False;
         for Jj in reverse Start .. Stop - 1 loop
            declare
               Tmp : Integer := Bits1 (Jj) + Shr (Lo * Bits2 (Jj), Alloc_Steps);
            begin
               if Tmp < Thresh (Jj) and then not Done then
                  Tmp := (if Tmp >= Alloc_Floor then Alloc_Floor else 0);
               else
                  Done := True;
               end if;
               Tmp := Integer'Min (Tmp, Cap (Jj));
               Bits (Jj) := Tmp;
               Psum := Psum + Tmp;
            end;
         end loop;
         --  Skipping, from the end.
         Coded := Stop;
         loop
            J := Coded - 1;
            if J <= Skip_Start then
               Total := Total + Skip_Rsv;
               exit;
            end if;
            declare
               Band_Width : constant Integer := E_Bands (Coded) - E_Bands (J);
               Band_Bits  : Integer;
               Rem_Bits   : Integer;
            begin
               Left := Total - Psum;
               Per_Coeff := Left / (E_Bands (Coded) - E_Bands (Start));
               Left := Left - (E_Bands (Coded) - E_Bands (Start)) * Per_Coeff;
               Rem_Bits := Integer'Max (Left - (E_Bands (J) - E_Bands (Start)), 0);
               Band_Bits := Bits (J) + Per_Coeff * Band_Width + Rem_Bits;
               if Band_Bits >= Integer'Max (Thresh (J), Alloc_Floor + 2 ** Bit_Res) then
                  Keep_Band (Dec, J, Band_Bits, Kept);
                  exit when Kept;
                  Psum := Psum + 2 ** Bit_Res;
                  Band_Bits := Band_Bits - 2 ** Bit_Res;
               end if;
               Psum := Psum - (Bits (J) + Intensity_Rsv);
               if Intensity_Rsv > 0 then
                  Intensity_Rsv := Log2_Frac_Table (J - Start);
               end if;
               Psum := Psum + Intensity_Rsv;
               if Band_Bits >= Alloc_Floor then
                  Psum := Psum + Alloc_Floor;
                  Bits (J) := Alloc_Floor;
               else
                  Bits (J) := 0;
               end if;
            end;
            Coded := Coded - 1;
         end loop;
         --  Intensity and dual stereo.
         if Intensity_Rsv > 0 then
            Number := Integer'Max (0, Integer'Min (Intensity, Coded) - Start);
            Code_Number (Dec, Unsigned_32 (Coded + 1 - Start), Number);
            Intensity := Start + Number;
         else
            Intensity := 0;
         end if;
         if Intensity <= Start then
            Total := Total + Dual_Stereo_Rsv;
            Dual_Stereo_Rsv := 0;
         end if;
         if Dual_Stereo_Rsv > 0 then
            Code_Flag (Dec, Dual_Stereo);
         else
            Dual_Stereo := False;
         end if;
         --  The remaining bits.
         Left := Total - Psum;
         Per_Coeff := Left / (E_Bands (Coded) - E_Bands (Start));
         Left := Left - (E_Bands (Coded) - E_Bands (Start)) * Per_Coeff;
         for Jj in Start .. Coded - 1 loop
            Bits (Jj) := Bits (Jj) + Per_Coeff * Width (Jj);
         end loop;
         for Jj in Start .. Coded - 1 loop
            declare
               Tmp : constant Integer := Integer'Min (Left, Width (Jj));
            begin
               Bits (Jj) := Bits (Jj) + Tmp;
               Left := Left - Tmp;
            end;
         end loop;
         Balance := 0;
         J := Start;
         while J < Coded loop
            declare
               N0     : constant Natural := Width (J);
               N      : constant Natural := N0 * 2 ** LM;
               Den, Offset, NC_Log_N, Excess : Integer;
            begin
               Bits (J) := Bits (J) + Balance;
               if N > 1 then
                  Excess := Integer'Max (Bits (J) - Cap (J), 0);
                  Bits (J) := Bits (J) - Excess;
                  Den := C * N
                    + (if C = 2 and then N > 2 and then not Dual_Stereo and then J < Intensity then 1 else 0);
                  NC_Log_N := Den * (Log_N (J) + Log_M);
                  Offset := Shr (NC_Log_N, 1) - Den * Fine_Offset;
                  if N = 2 then
                     Offset := Offset + Den * 2 ** Bit_Res / 4;
                  end if;
                  if Bits (J) + Offset < Den * 2 * 2 ** Bit_Res then
                     Offset := Offset + Shr (NC_Log_N, 2);
                  elsif Bits (J) + Offset < Den * 3 * 2 ** Bit_Res then
                     Offset := Offset + Shr (NC_Log_N, 3);
                  end if;
                  E_Bits (J) := Integer'Max (0, (Bits (J) + Offset + Den * 2 ** (Bit_Res - 1)) / (Den * 2 ** Bit_Res));
                  if C * E_Bits (J) > Shr (Bits (J), Bit_Res) then
                     E_Bits (J) := Shr (Shr (Bits (J), Stereo), Bit_Res);
                  end if;
                  E_Bits (J) := Integer'Min (E_Bits (J), Max_Fine);
                  Fine_Priority (J) := (if E_Bits (J) * (Den * 2 ** Bit_Res) >= Bits (J) + Offset then 1 else 0);
                  Bits (J) := Bits (J) - C * E_Bits (J) * 2 ** Bit_Res;
               else
                  Excess := Integer'Max (0, Bits (J) - C * 2 ** Bit_Res);
                  Bits (J) := Bits (J) - Excess;
                  E_Bits (J) := 0;
                  Fine_Priority (J) := 1;
               end if;
               if Excess > 0 then
                  declare
                     Extra_Fine : constant Integer :=
                       Integer'Min (Shr (Excess, Stereo + Bit_Res), Max_Fine - E_Bits (J));
                     Extra_Bits : constant Integer := Extra_Fine * C * 2 ** Bit_Res;
                  begin
                     E_Bits (J) := E_Bits (J) + Extra_Fine;
                     Fine_Priority (J) := (if Extra_Bits >= Excess - Balance then 1 else 0);
                     Excess := Excess - Extra_Bits;
                  end;
               end if;
               Balance := Excess;
            end;
            J := J + 1;
         end loop;
         Balance_Out := Balance;
         while J < Stop loop
            E_Bits (J) := Shr (Shr (Bits (J), Stereo), Bit_Res);
            Bits (J) := 0;
            Fine_Priority (J) := (if E_Bits (J) < 1 then 1 else 0);
            J := J + 1;
         end loop;
         Coded_Bands := Coded;
      end Interp_Bits_To_Pulses;

      Budget          : Integer := Integer'Max (Total, 0);
      Skip_Start      : Natural := Start;
      Skip_Rsv        : Integer;
      Intensity_Rsv   : Integer := 0;
      Dual_Stereo_Rsv : Integer := 0;
      Bits1, Bits2, Thresh, Trim_Offset : Band_Integers := [others => 0];
      Lo, Hi          : Integer;
   begin
      Skip_Rsv := (if Budget >= 2 ** Bit_Res then 2 ** Bit_Res else 0);
      Budget := Budget - Skip_Rsv;
      if C = 2 then
         Intensity_Rsv := Log2_Frac_Table (Stop - Start);
         if Intensity_Rsv > Budget then
            Intensity_Rsv := 0;
         else
            Budget := Budget - Intensity_Rsv;
            Dual_Stereo_Rsv := (if Budget >= 2 ** Bit_Res then 2 ** Bit_Res else 0);
            Budget := Budget - Dual_Stereo_Rsv;
         end if;
      end if;
      for J in Start .. Stop - 1 loop
         Thresh (J) := Integer'Max (C * 2 ** Bit_Res, (3 * Width (J) * 2 ** LM * 2 ** Bit_Res) / 16);
         Trim_Offset (J) :=
           Shr (C * Width (J) * (Alloc_Trim - 5 - LM) * (Stop - J - 1) * 2 ** (LM + Bit_Res), 6);
         if Width (J) * 2 ** LM = 1 then
            Trim_Offset (J) := Trim_Offset (J) - C * 2 ** Bit_Res;
         end if;
      end loop;
      Lo := 1;
      Hi := Alloc_Vectors - 1;
      loop
         declare
            Done : Boolean := False;
            Psum : Integer := 0;
            Mid  : constant Integer := (Lo + Hi) / 2;
         begin
            for J in reverse Start .. Stop - 1 loop
               declare
                  Bitsj : Integer := C * Width (J) * Band_Allocation (Mid * Bands + J) * 2 ** LM / 4;
               begin
                  if Bitsj > 0 then
                     Bitsj := Integer'Max (0, Bitsj + Trim_Offset (J));
                  end if;
                  Bitsj := Bitsj + Offsets (J);
                  if Bitsj >= Thresh (J) or else Done then
                     Done := True;
                     Psum := Psum + Integer'Min (Bitsj, Cap (J));
                  elsif Bitsj >= C * 2 ** Bit_Res then
                     Psum := Psum + C * 2 ** Bit_Res;
                  end if;
               end;
            end loop;
            if Psum > Budget then
               Hi := Mid - 1;
            else
               Lo := Mid + 1;
            end if;
         end;
         exit when Lo > Hi;
      end loop;
      Hi := Lo;
      Lo := Lo - 1;
      for J in Start .. Stop - 1 loop
         declare
            Bits1j : Integer := C * Width (J) * Band_Allocation (Lo * Bands + J) * 2 ** LM / 4;
            Bits2j : Integer :=
              (if Hi >= Alloc_Vectors then Cap (J)
               else C * Width (J) * Band_Allocation (Hi * Bands + J) * 2 ** LM / 4);
         begin
            if Bits1j > 0 then
               Bits1j := Integer'Max (0, Bits1j + Trim_Offset (J));
            end if;
            if Bits2j > 0 then
               Bits2j := Integer'Max (0, Bits2j + Trim_Offset (J));
            end if;
            if Lo > 0 then
               Bits1j := Bits1j + Offsets (J);
            end if;
            Bits2j := Bits2j + Offsets (J);
            if Offsets (J) > 0 then
               Skip_Start := J;
            end if;
            Bits2j := Integer'Max (0, Bits2j - Bits1j);
            Bits1 (J) := Bits1j;
            Bits2 (J) := Bits2j;
         end;
      end loop;
      Interp_Bits_To_Pulses
        (Start, Stop, Skip_Start, Bits1, Bits2, Thresh, Cap, Budget, Balance, Skip_Rsv, Intensity, Intensity_Rsv,
         Dual_Stereo, Dual_Stereo_Rsv, Pulses, Fine_Quant, Fine_Priority, C, LM, Dec, Coded_Bands);
   end Allocate;

   procedure Read_Keep (Dec : in out Ranges.Decoder; Band, Bits : Integer; Kept : out Boolean) is
      pragma Unreferenced (Band, Bits);
   begin
      Kept := Ranges.Bit_Log_P (Dec, 1);
   end Read_Keep;

   procedure Read_Number (Dec : in out Ranges.Decoder; Total : Unsigned_32; Value : in out Natural) is
   begin
      Value := Natural (Ranges.Uniform (Dec, Total));
   end Read_Number;

   procedure Read_Flag (Dec : in out Ranges.Decoder; Value : in out Boolean) is
   begin
      Value := Ranges.Bit_Log_P (Dec, 1);
   end Read_Flag;

   procedure Read_Allocation is new Allocate (Ranges.Decoder, Read_Keep, Read_Number, Read_Flag);

   procedure Compute_Allocation
     (Start, Stop    : Natural;
      Offsets, Cap   : Band_Integers;
      Alloc_Trim     : Natural;
      Intensity      : out Natural;
      Dual_Stereo    : out Boolean;
      Total          : Integer;
      Balance        : out Integer;
      Pulses         : out Band_Integers;
      Fine_Quant     : out Band_Integers;
      Fine_Priority  : out Band_Integers;
      C, LM          : Natural;
      Dec            : in out Ranges.Decoder;
      Coded_Bands    : out Natural)
   is
   begin
      Intensity := 0;
      Dual_Stereo := False;
      Read_Allocation
        (Start, Stop, Offsets, Cap, Alloc_Trim, Intensity, Dual_Stereo, Total, Balance, Pulses, Fine_Quant,
         Fine_Priority, C, LM, Dec, Coded_Bands);
   end Compute_Allocation;

   ------------------------------------------------------------------
   --  Energies (§4.3.2, quant_bands.c)
   ------------------------------------------------------------------

   procedure Unquant_Coarse_Energy
     (Start, Stop : Natural; Old : in out Energies; Intra : Boolean; Dec : in out Ranges.Decoder; C, LM : Natural)
   is
      Prob   : constant Natural := LM * 84 + (if Intra then 42 else 0);
      Prev   : array (0 .. 1) of Float := [0.0, 0.0];
      Coef   : constant Float := (if Intra then 0.0 else Pred_Coef (LM));
      Beta   : constant Float := (if Intra then Beta_Intra else Beta_Coef (LM));
      Budget : constant Integer := Ranges.Storage (Dec) * 8;
      Tell   : Integer;
      Qi     : Integer;
      Q, Tmp : Float;
   begin
      for I in Start .. Stop - 1 loop
         for Ch in 0 .. C - 1 loop
            Tell := Ranges.Tell (Dec);
            if Budget - Tell >= 15 then
               declare
                  Pi_Index : constant Natural := 2 * Integer'Min (I, 20);
               begin
                  Qi := Ranges.Laplace
                    (Dec, Unsigned_32 (E_Prob_Model (Prob + Pi_Index)) * 2 ** 7,
                     E_Prob_Model (Prob + Pi_Index + 1) * 2 ** 6);
               end;
            elsif Budget - Tell >= 2 then
               Qi := Ranges.ICDF (Dec, Small_Energy_ICDF, 2);
               Qi := (if Qi mod 2 = 1 then -(Qi / 2) - 1 else Qi / 2);
            elsif Budget - Tell >= 1 then
               Qi := (if Ranges.Bit_Log_P (Dec, 1) then -1 else 0);
            else
               Qi := -1;
            end if;
            Q := Float (Qi);
            Old (I + Ch * Bands) := Float'Max (-9.0, Old (I + Ch * Bands));
            Tmp := Coef * Old (I + Ch * Bands) + Prev (Ch) + Q;
            Old (I + Ch * Bands) := Tmp;
            Prev (Ch) := Prev (Ch) + Q - Beta * Q;
         end loop;
      end loop;
   end Unquant_Coarse_Energy;

   procedure Unquant_Fine_Energy
     (Start, Stop : Natural; Old : in out Energies; Fine_Quant : Band_Integers; Dec : in out Ranges.Decoder;
      C : Natural)
   is
      Q2 : Unsigned_32;
   begin
      for I in Start .. Stop - 1 loop
         if Fine_Quant (I) > 0 then
            for Ch in 0 .. C - 1 loop
               Q2 := Ranges.Raw_Bits (Dec, Fine_Quant (I));
               Old (I + Ch * Bands) := Old (I + Ch * Bands)
                 + (Float (Q2) + 0.5) * Float (2 ** (14 - Fine_Quant (I))) * (1.0 / 16_384.0) - 0.5;
            end loop;
         end if;
      end loop;
   end Unquant_Fine_Energy;

   procedure Unquant_Energy_Finalise
     (Start, Stop   : Natural;
      Old           : in out Energies;
      Fine_Quant    : Band_Integers;
      Fine_Priority : Band_Integers;
      Bits_Left     : Integer;
      Dec           : in out Ranges.Decoder;
      C             : Natural)
   is
      Left : Integer := Bits_Left;
      Q2   : Unsigned_32;
   begin
      for Prio in 0 .. 1 loop
         for I in Start .. Stop - 1 loop
            exit when Left < C;
            if Fine_Quant (I) < Max_Fine and then Fine_Priority (I) = Prio then
               for Ch in 0 .. C - 1 loop
                  Q2 := Ranges.Raw_Bits (Dec, 1);
                  Old (I + Ch * Bands) := Old (I + Ch * Bands)
                    + (Float (Q2) - 0.5) * Float (2 ** (14 - Fine_Quant (I) - 1)) * (1.0 / 16_384.0);
                  Left := Left - 1;
               end loop;
            end if;
         end loop;
      end loop;
   end Unquant_Energy_Finalise;

   procedure Log2_Amp (Start, Stop : Natural; Amp : out Energies; Old : Energies; C : Natural) is
   begin
      Amp := [others => 0.0];
      for Ch in 0 .. C - 1 loop
         for I in Start .. Stop - 1 loop
            declare
               Lg : constant Float := Float'Min (32.0, Old (I + Ch * Bands) + E_Means (I));
            begin
               Amp (I + Ch * Bands) := 2.0 ** Lg;
            end;
         end loop;
      end loop;
   end Log2_Amp;

   ------------------------------------------------------------------
   --  Shapes (§4.3.4, bands.c and vq.c)
   ------------------------------------------------------------------

   procedure Renormalise (X : in out Float_Array; First, N : Natural; Gain : Float) is
      E : Float := 1.0E-15;
      G : Float;
   begin
      for I in First .. First + N - 1 loop
         E := E + X (I) * X (I);
      end loop;
      G := Gain / Sqrt (E);
      for I in First .. First + N - 1 loop
         X (I) := G * X (I);
      end loop;
   end Renormalise;

   --  The working storage of Quant_All_Bands: the two channels of the spectrum (Y at N), the folding
   --  sources of both channels and the scratch band, as offsets into one buffer as the reference's pointers.
   Norm_Base    : constant := 2 * Max_N;
   Norm_Size    : constant := 8 * 100;
   Scratch_Base : constant := Norm_Base + 2 * Norm_Size;
   Work_Size    : constant := Scratch_Base + 8 * 22;

   None : constant := -1;

   type Context is record
      W           : Float_Array (0 .. Work_Size - 1) := [others => 0.0];
      Remaining   : Integer := 0;
      Seed        : Unsigned_32 := 0;
      Disable_Inv : Boolean := False;
   end record;

   Ordery_Table : constant Natural_Array (0 .. 29) :=
     [1, 0, 3, 0, 2, 1, 7, 0, 4, 3, 6, 1, 5, 2, 15, 0, 8, 7, 12, 3, 11, 4, 14, 1, 9, 6, 13, 2, 10, 5];

   procedure Haar1 (W : in out Float_Array; X : Natural; N0_In, Stride : Natural) is
      N0 : constant Natural := N0_In / 2;
      Tmp1, Tmp2 : Float;
   begin
      for I in 0 .. Stride - 1 loop
         for J in 0 .. N0 - 1 loop
            Tmp1 := 0.70710678 * W (X + Stride * 2 * J + I);
            Tmp2 := 0.70710678 * W (X + Stride * (2 * J + 1) + I);
            W (X + Stride * 2 * J + I) := Tmp1 + Tmp2;
            W (X + Stride * (2 * J + 1) + I) := Tmp1 - Tmp2;
         end loop;
      end loop;
   end Haar1;

   procedure Deinterleave_Hadamard (W : in out Float_Array; X : Natural; N0, Stride : Natural; Hadamard : Boolean) is
      N   : constant Natural := N0 * Stride;
      Tmp : Float_Array (0 .. N - 1);
   begin
      for I in 0 .. Stride - 1 loop
         for J in 0 .. N0 - 1 loop
            if Hadamard then
               Tmp (Ordery_Table (Stride - 2 + I) * N0 + J) := W (X + J * Stride + I);
            else
               Tmp (I * N0 + J) := W (X + J * Stride + I);
            end if;
         end loop;
      end loop;
      W (X .. X + N - 1) := Tmp;
   end Deinterleave_Hadamard;

   procedure Interleave_Hadamard (W : in out Float_Array; X : Natural; N0, Stride : Natural; Hadamard : Boolean) is
      N   : constant Natural := N0 * Stride;
      Tmp : Float_Array (0 .. N - 1);
   begin
      for I in 0 .. Stride - 1 loop
         for J in 0 .. N0 - 1 loop
            if Hadamard then
               Tmp (J * Stride + I) := W (X + Ordery_Table (Stride - 2 + I) * N0 + J);
            else
               Tmp (J * Stride + I) := W (X + I * N0 + J);
            end if;
         end loop;
      end loop;
      W (X .. X + N - 1) := Tmp;
   end Interleave_Hadamard;

   function Compute_Qn (N, B, Offset, Pulse_Cap : Integer; Stereo : Boolean) return Natural is
      Exp2_Table_8 : constant Natural_Array (0 .. 7) :=
        [16_384, 17_866, 19_483, 21_247, 23_170, 25_267, 27_554, 30_048];
      N2 : Integer := 2 * N - 1;
      Qb : Integer;
      Qn : Natural;
   begin
      if Stereo and then N = 2 then
         N2 := N2 - 1;
      end if;
      Qb := Integer'Min (B - Pulse_Cap - 4 * 2 ** Bit_Res, (B + N2 * Offset) / N2);
      Qb := Integer'Min (8 * 2 ** Bit_Res, Qb);
      if Qb < 2 ** Bit_Res / 2 then
         Qn := 1;
      else
         Qn := Exp2_Table_8 (Qb mod 8) / 2 ** (14 - Qb / 8);
         Qn := (Qn + 1) / 2 * 2;
      end if;
      return Qn;
   end Compute_Qn;

   procedure Exp_Rotation_1 (W : in out Float_Array; X : Natural; Len, Stride : Natural; C, S : Float) is
      X1, X2 : Float;
   begin
      for I in 0 .. Len - Stride - 1 loop
         X1 := W (X + I);
         X2 := W (X + I + Stride);
         W (X + I + Stride) := C * X2 + S * X1;
         W (X + I) := C * X1 - S * X2;
      end loop;
      for I in reverse 0 .. Len - 2 * Stride - 1 loop
         X1 := W (X + I);
         X2 := W (X + I + Stride);
         W (X + I + Stride) := C * X2 + S * X1;
         W (X + I) := C * X1 - S * X2;
      end loop;
   end Exp_Rotation_1;

   procedure Exp_Rotation
     (W : in out Float_Array; X : Natural; Len_In, Stride, K, Spread : Natural; Forward : Boolean := False)
   is
      Spread_Factor : constant Natural_Array (1 .. 3) := [15, 10, 5];
      Len     : Natural := Len_In;
      Gain, Theta, C, S : Float;
      Stride2 : Natural := 0;
   begin
      if 2 * K >= Len or else Spread = 0 then
         return;
      end if;
      Gain := Float (Len) / Float (Len + Spread_Factor (Spread) * K);
      Theta := 0.5 * Gain * Gain;
      C := Cos (0.5 * Pi * Theta);
      S := Cos (0.5 * Pi * (1.0 - Theta));
      if Len >= 8 * Stride then
         Stride2 := 1;
         while (Stride2 * Stride2 + Stride2) * Stride + Stride / 4 < Len loop
            Stride2 := Stride2 + 1;
         end loop;
      end if;
      Len := Len / Stride;
      for I in 0 .. Stride - 1 loop
         if Forward then
            Exp_Rotation_1 (W, X + I * Len, Len, 1, C, -S);
            if Stride2 /= 0 then
               Exp_Rotation_1 (W, X + I * Len, Len, Stride2, S, -C);
            end if;
         else
            if Stride2 /= 0 then
               Exp_Rotation_1 (W, X + I * Len, Len, Stride2, S, C);
            end if;
            Exp_Rotation_1 (W, X + I * Len, Len, 1, C, S);
         end if;
      end loop;
   end Exp_Rotation;

   function Alg_Unquant
     (Ctx : in out Context; Dec : in out Ranges.Decoder; X : Natural; N, K, Spread, B : Natural; Gain : Float)
      return Unsigned_32
   is
      Iy   : Int_Vector (0 .. N - 1);
      Ryy  : Float := 0.0;
      G    : Float;
      Mask : Unsigned_32 := 0;
   begin
      Decode_Pulses (Iy, N, K, Dec);
      for I in Iy'Range loop
         Ryy := Ryy + Float (Iy (I)) * Float (Iy (I));
      end loop;
      G := Gain / Sqrt (Ryy);
      for I in Iy'Range loop
         Ctx.W (X + I) := G * Float (Iy (I));
      end loop;
      Exp_Rotation (Ctx.W, X, N, B, K, Spread);
      if B <= 1 then
         return 1;
      end if;
      declare
         N0 : constant Natural := N / B;
      begin
         for I in 0 .. B - 1 loop
            for J in 0 .. N0 - 1 loop
               if Iy (I * N0 + J) /= 0 then
                  Mask := Mask or Shift_Left (1, I);
               end if;
            end loop;
         end loop;
      end;
      return Mask;
   end Alg_Unquant;

   procedure Stereo_Merge (W : in out Float_Array; X, Y : Natural; Mid : Float; N : Natural) is
      Xp, Side, El, Er, L_Gain, R_Gain, L, R : Float := 0.0;
   begin
      for J in 0 .. N - 1 loop
         Xp := Xp + W (X + J) * W (Y + J);
         Side := Side + W (Y + J) * W (Y + J);
      end loop;
      Xp := Mid * Xp;
      El := Mid * Mid + Side - 2.0 * Xp;
      Er := Mid * Mid + Side + 2.0 * Xp;
      if Er < 6.0E-4 or else El < 6.0E-4 then
         W (Y .. Y + N - 1) := W (X .. X + N - 1);
         return;
      end if;
      L_Gain := 1.0 / Sqrt (El);
      R_Gain := 1.0 / Sqrt (Er);
      for J in 0 .. N - 1 loop
         L := Mid * W (X + J);
         R := W (Y + J);
         W (X + J) := L_Gain * (L - R);
         W (Y + J) := R_Gain * (L + R);
      end loop;
   end Stereo_Merge;

   function Bits_To_Pulses (Band, LM, Bits_In : Integer) return Natural is
      Cache : constant Natural := Cache_Index (LM + 1, Band);
      Lo    : Natural := 0;
      Hi    : Natural := Cache_Bits (Cache);
      Bits  : constant Integer := Bits_In - 1;
      Mid   : Natural;
   begin
      for I in 1 .. 6 loop
         pragma Unreferenced (I);
         Mid := (Lo + Hi + 1) / 2;
         if Cache_Bits (Cache + Mid) >= Bits then
            Hi := Mid;
         else
            Lo := Mid;
         end if;
      end loop;
      if Bits - (if Lo = 0 then -1 else Cache_Bits (Cache + Lo)) <= Cache_Bits (Cache + Hi) - Bits then
         return Lo;
      end if;
      return Hi;
   end Bits_To_Pulses;

   function Pulses_To_Bits (Band, LM, Pulses : Integer) return Natural is
     (if Pulses = 0 then 0 else Cache_Bits (Cache_Index (LM + 1, Band) + Pulses) + 1);

   Bit_Interleave : constant Natural_Array (0 .. 15) := [0, 1, 1, 1, 2, 3, 3, 3, 2, 3, 3, 3, 2, 3, 3, 3];
   Bit_Deinterleave : constant Natural_Array (0 .. 15) :=
     [16#00#, 16#03#, 16#0C#, 16#0F#, 16#30#, 16#33#, 16#3C#, 16#3F#,
      16#C0#, 16#C3#, 16#CC#, 16#CF#, 16#F0#, 16#F3#, 16#FC#, 16#FF#];

   function Mask_Of (B : Natural) return Unsigned_32 is (Shift_Left (1, B) - 1);

   function Quant_Band
     (Ctx          : in out Context;
      Dec          : in out Ranges.Decoder;
      I            : Natural;
      X            : Natural;
      Y_In         : Integer;
      N_In         : Natural;
      B_In         : Integer;
      Spread       : Natural;
      Blocks       : Natural;
      Intensity    : Natural;
      Tf_Change_In : Integer;
      Lowband_In   : Integer;
      LM_In        : Integer;
      Lowband_Out  : Integer;
      Level        : Natural;
      Gain         : Float;
      Scratch      : Integer;
      Fill_In      : Unsigned_32) return Unsigned_32
   is
      W          : Float_Array renames Ctx.W;
      N          : Natural := N_In;
      N0         : constant Natural := N_In;
      B          : Natural := Blocks;
      B0         : Natural := Blocks;
      N_B        : Natural := N_In / Blocks;
      N_B0       : Natural;
      Bits       : Integer := B_In;
      Y          : Integer := Y_In;
      LM         : Integer := LM_In;
      Lowband    : Integer := Lowband_In;
      Tf_Change  : Integer := Tf_Change_In;
      Fill       : Unsigned_32 := Fill_In;
      Stereo     : constant Boolean := Y_In /= None;
      Split      : Boolean := Stereo;
      Time_Divide : Natural := 0;
      Recombine  : Natural := 0;
      Inv        : Boolean := False;
      Mid, Side  : Float := 0.0;
      Long_Blocks : constant Boolean := Blocks = 1;
      Cm         : Unsigned_32 := 0;
   begin
      N_B0 := N_B;
      --  One sample.
      if N = 1 then
         declare
            Target : Natural := X;
         begin
            for Ch in 1 .. (if Stereo then 2 else 1) loop
               declare
                  Sign : Unsigned_32 := 0;
               begin
                  if Ctx.Remaining >= 2 ** Bit_Res then
                     Sign := Ranges.Raw_Bits (Dec, 1);
                     Ctx.Remaining := Ctx.Remaining - 2 ** Bit_Res;
                     Bits := Bits - 2 ** Bit_Res;
                  end if;
                  W (Target) := (if Sign = 1 then -1.0 else 1.0);
               end;
               if Ch = 1 and then Stereo then
                  Target := Y;
               end if;
            end loop;
         end;
         if Lowband_Out /= None then
            W (Lowband_Out) := W (X);
         end if;
         return 1;
      end if;
      if not Stereo and then Level = 0 then
         if Tf_Change > 0 then
            Recombine := Tf_Change;
         end if;
         if Lowband /= None and then (Recombine /= 0 or else (N_B mod 2 = 0 and then Tf_Change < 0) or else B0 > 1)
         then
            W (Scratch .. Scratch + N - 1) := W (Lowband .. Lowband + N - 1);
            Lowband := Scratch;
         end if;
         for K in 0 .. Recombine - 1 loop
            if Lowband /= None then
               Haar1 (W, Lowband, N / 2 ** K, 2 ** K);
            end if;
            Fill := Unsigned_32 (Bit_Interleave (Natural (Fill and 16#F#)))
              or Shift_Left (Unsigned_32 (Bit_Interleave (Natural (Shift_Right (Fill, 4)))), 2);
         end loop;
         B := B / 2 ** Recombine;
         N_B := N_B * 2 ** Recombine;
         while N_B mod 2 = 0 and then Tf_Change < 0 loop
            if Lowband /= None then
               Haar1 (W, Lowband, N_B, B);
            end if;
            Fill := Fill or Shift_Left (Fill, B);
            B := B * 2;
            N_B := N_B / 2;
            Time_Divide := Time_Divide + 1;
            Tf_Change := Tf_Change + 1;
         end loop;
         B0 := B;
         N_B0 := N_B;
         if B0 > 1 and then Lowband /= None then
            Deinterleave_Hadamard (W, Lowband, N_B / 2 ** Recombine, B0 * 2 ** Recombine, Long_Blocks);
         end if;
      end if;
      --  Split the band when it would need more than the largest codebook.
      if not Stereo and then LM /= -1 and then N > 2 then
         declare
            Cache : constant Natural := Cache_Index (LM + 1, I);
         begin
            if Bits > Cache_Bits (Cache + Cache_Bits (Cache)) + 12 then
               N := N / 2;
               Y := X + N;
               Split := True;
               LM := LM - 1;
               if B = 1 then
                  Fill := (Fill and 1) or Shift_Left (Fill, 1);
               end if;
               B := (B + 1) / 2;
            end if;
         end;
      end if;
      if Split then
         declare
            Pulse_Cap : constant Integer := Log_N (I) + LM * 2 ** Bit_Res;
            Offset    : constant Integer :=
              Shr (Pulse_Cap, 1) - (if Stereo and then N = 2 then QTheta_Offset_Two_Phase else QTheta_Offset);
            Qn        : Natural := Compute_Qn (N, Bits, Offset, Pulse_Cap, Stereo);
            Itheta    : Integer := 0;
            Tell      : constant Integer := Ranges.Tell_Frac (Dec);
            Qalloc    : Integer;
            Imid, Iside, Delta_Bits : Integer;
            Mbits, Sbits : Integer;
            Orig_Fill : Unsigned_32;
         begin
            if Stereo and then I >= Intensity then
               Qn := 1;
            end if;
            if Qn /= 1 then
               if Stereo and then N > 2 then
                  declare
                     P0  : constant := 3;
                     X0  : constant Integer := Qn / 2;
                     Ft  : constant Integer := P0 * (X0 + 1) + X0;
                     Fs  : constant Integer := Integer (Ranges.Decode (Dec, Unsigned_32 (Ft)));
                     Xv  : Integer;
                  begin
                     if Fs < (X0 + 1) * P0 then
                        Xv := Fs / P0;
                     else
                        Xv := X0 + 1 + (Fs - (X0 + 1) * P0);
                     end if;
                     Ranges.Update
                       (Dec,
                        Unsigned_32 (if Xv <= X0 then P0 * Xv else (Xv - 1 - X0) + (X0 + 1) * P0),
                        Unsigned_32 (if Xv <= X0 then P0 * (Xv + 1) else (Xv - X0) + (X0 + 1) * P0),
                        Unsigned_32 (Ft));
                     Itheta := Xv;
                  end;
               elsif B0 > 1 or else Stereo then
                  Itheta := Integer (Ranges.Uniform (Dec, Unsigned_32 (Qn + 1)));
               else
                  declare
                     Half : constant Integer := Qn / 2;
                     Ft   : constant Integer := (Half + 1) * (Half + 1);
                     Fm   : constant Integer := Integer (Ranges.Decode (Dec, Unsigned_32 (Ft)));
                     Fs, Fl : Integer;
                  begin
                     if Fm < Half * (Half + 1) / 2 then
                        Itheta := (Isqrt (8 * Unsigned_32 (Fm) + 1) - 1) / 2;
                        Fs := Itheta + 1;
                        Fl := Itheta * (Itheta + 1) / 2;
                     else
                        Itheta := (2 * (Qn + 1) - Isqrt (8 * Unsigned_32 (Ft - Fm - 1) + 1)) / 2;
                        Fs := Qn + 1 - Itheta;
                        Fl := Ft - (Qn + 1 - Itheta) * (Qn + 2 - Itheta) / 2;
                     end if;
                     Ranges.Update (Dec, Unsigned_32 (Fl), Unsigned_32 (Fl + Fs), Unsigned_32 (Ft));
                  end;
               end if;
               Itheta := Itheta * 16_384 / Qn;
            elsif Stereo then
               if Bits > 2 * 2 ** Bit_Res and then Ctx.Remaining > 2 * 2 ** Bit_Res then
                  Inv := Ranges.Bit_Log_P (Dec, 2);
               else
                  Inv := False;
               end if;
               if Ctx.Disable_Inv then
                  Inv := False;
               end if;
               Itheta := 0;
            end if;
            Qalloc := Ranges.Tell_Frac (Dec) - Tell;
            Bits := Bits - Qalloc;
            Orig_Fill := Fill;
            if Itheta = 0 then
               Imid := 32_767;
               Iside := 0;
               Fill := Fill and Mask_Of (B);
               Delta_Bits := -16_384;
            elsif Itheta = 16_384 then
               Imid := 0;
               Iside := 32_767;
               Fill := Fill and Shift_Left (Mask_Of (B), B);
               Delta_Bits := 16_384;
            else
               Imid := Bitexact_Cos (Itheta);
               Iside := Bitexact_Cos (16_384 - Itheta);
               Delta_Bits := Frac_Mul_16 ((N - 1) * 2 ** 7, Bitexact_Log2_Tan (Iside, Imid));
            end if;
            Mid := (1.0 / 32_768.0) * Float (Imid);
            Side := (1.0 / 32_768.0) * Float (Iside);
            if N = 2 and then Stereo then
               declare
                  Swap : constant Boolean := Itheta > 8_192;
                  X2   : constant Natural := (if Swap then Y else X);
                  Y2   : constant Natural := (if Swap then X else Y);
                  Sign : Integer := 0;
                  Tmp  : Float;
               begin
                  Mbits := Bits;
                  Sbits := 0;
                  if Itheta /= 0 and then Itheta /= 16_384 then
                     Sbits := 2 ** Bit_Res;
                  end if;
                  Mbits := Mbits - Sbits;
                  Ctx.Remaining := Ctx.Remaining - (Qalloc + Sbits);
                  if Sbits /= 0 then
                     Sign := Integer (Ranges.Raw_Bits (Dec, 1));
                  end if;
                  Sign := 1 - 2 * Sign;
                  Cm := Quant_Band (Ctx, Dec, I, X2, None, N, Mbits, Spread, B, Intensity, Tf_Change, Lowband, LM,
                                    Lowband_Out, Level, Gain, Scratch, Orig_Fill);
                  W (Y2) := -Float (Sign) * W (X2 + 1);
                  W (Y2 + 1) := Float (Sign) * W (X2);
                  W (X) := Mid * W (X);
                  W (X + 1) := Mid * W (X + 1);
                  W (Y) := Side * W (Y);
                  W (Y + 1) := Side * W (Y + 1);
                  Tmp := W (X);
                  W (X) := Tmp - W (Y);
                  W (Y) := Tmp + W (Y);
                  Tmp := W (X + 1);
                  W (X + 1) := Tmp - W (Y + 1);
                  W (Y + 1) := Tmp + W (Y + 1);
               end;
            else
               declare
                  Next_Lowband_2     : Integer := None;
                  Next_Lowband_Out_1 : Integer := None;
                  Next_Level         : Natural := 0;
                  Rebalance          : Integer;
                  Side_Shift         : constant Natural := (if Stereo then 0 else B0 / 2);
               begin
                  if B0 > 1 and then not Stereo and then Itheta mod 16_384 /= 0 then
                     if Itheta > 8_192 then
                        Delta_Bits := Delta_Bits - Shr (Delta_Bits, 4 - LM);
                     else
                        Delta_Bits := Integer'Min (0, Delta_Bits + Shr (N * 2 ** Bit_Res, 5 - LM));
                     end if;
                  end if;
                  Mbits := Integer'Max (0, Integer'Min (Bits, (Bits - Delta_Bits) / 2));
                  Sbits := Bits - Mbits;
                  Ctx.Remaining := Ctx.Remaining - Qalloc;
                  if Lowband /= None and then not Stereo then
                     Next_Lowband_2 := Lowband + N;
                  end if;
                  if Stereo then
                     Next_Lowband_Out_1 := Lowband_Out;
                  else
                     Next_Level := Level + 1;
                  end if;
                  Rebalance := Ctx.Remaining;
                  if Mbits >= Sbits then
                     Cm := Quant_Band (Ctx, Dec, I, X, None, N, Mbits, Spread, B, Intensity, Tf_Change, Lowband, LM,
                                       Next_Lowband_Out_1, Next_Level, (if Stereo then 1.0 else Gain * Mid), Scratch,
                                       Fill);
                     Rebalance := Mbits - (Rebalance - Ctx.Remaining);
                     if Rebalance > 3 * 2 ** Bit_Res and then Itheta /= 0 then
                        Sbits := Sbits + Rebalance - 3 * 2 ** Bit_Res;
                     end if;
                     Cm := Cm or Shift_Left
                       (Quant_Band (Ctx, Dec, I, Y, None, N, Sbits, Spread, B, Intensity, Tf_Change, Next_Lowband_2,
                                    LM, None, Next_Level, Gain * Side, None, Shift_Right (Fill, B)), Side_Shift);
                  else
                     Cm := Shift_Left
                       (Quant_Band (Ctx, Dec, I, Y, None, N, Sbits, Spread, B, Intensity, Tf_Change, Next_Lowband_2,
                                    LM, None, Next_Level, Gain * Side, None, Shift_Right (Fill, B)), Side_Shift);
                     Rebalance := Sbits - (Rebalance - Ctx.Remaining);
                     if Rebalance > 3 * 2 ** Bit_Res and then Itheta /= 16_384 then
                        Mbits := Mbits + Rebalance - 3 * 2 ** Bit_Res;
                     end if;
                     Cm := Cm or Quant_Band (Ctx, Dec, I, X, None, N, Mbits, Spread, B, Intensity, Tf_Change, Lowband,
                                             LM, Next_Lowband_Out_1, Next_Level,
                                             (if Stereo then 1.0 else Gain * Mid), Scratch, Fill);
                  end if;
               end;
            end if;
         end;
      else
         --  No split: a codebook of K pulses.
         declare
            Q         : Natural := Bits_To_Pulses (I, LM, Bits);
            Curr_Bits : Natural := Pulses_To_Bits (I, LM, Q);
         begin
            Ctx.Remaining := Ctx.Remaining - Curr_Bits;
            while Ctx.Remaining < 0 and then Q > 0 loop
               Ctx.Remaining := Ctx.Remaining + Curr_Bits;
               Q := Q - 1;
               Curr_Bits := Pulses_To_Bits (I, LM, Q);
               Ctx.Remaining := Ctx.Remaining - Curr_Bits;
            end loop;
            if Q /= 0 then
               Cm := Alg_Unquant (Ctx, Dec, X, N, Get_Pulses (Q), Spread, B, Gain);
            else
               declare
                  Cm_Mask : constant Unsigned_32 := Mask_Of (B);
               begin
                  Fill := Fill and Cm_Mask;
                  if Fill = 0 then
                     W (X .. X + N - 1) := [others => 0.0];
                  else
                     if Lowband = None then
                        for J in 0 .. N - 1 loop
                           Ctx.Seed := LCG (Ctx.Seed);
                           --  The seed as a signed 32-bit value, shifted right by 20.
                           W (X + J) :=
                             Float (Integer (Ctx.Seed / 2 ** 20) - (if Ctx.Seed >= 2 ** 31 then 4_096 else 0));
                        end loop;
                        Cm := Cm_Mask;
                     else
                        for J in 0 .. N - 1 loop
                           Ctx.Seed := LCG (Ctx.Seed);
                           W (X + J) := W (Lowband + J)
                             + (if (Ctx.Seed and 16#8000#) /= 0 then 1.0 / 256.0 else -1.0 / 256.0);
                        end loop;
                        Cm := Fill;
                     end if;
                     Renormalise (W, X, N, Gain);
                  end if;
               end;
            end if;
         end;
      end if;
      --  Resynthesis.
      if Stereo then
         if N /= 2 then
            Stereo_Merge (W, X, Y, Mid, N);
         end if;
         if Inv then
            for J in 0 .. N - 1 loop
               W (Y + J) := -W (Y + J);
            end loop;
         end if;
      elsif Level = 0 then
         if B0 > 1 then
            Interleave_Hadamard (W, X, N_B / 2 ** Recombine, B0 * 2 ** Recombine, Long_Blocks);
         end if;
         N_B := N_B0;
         B := B0;
         for K in 1 .. Time_Divide loop
            pragma Unreferenced (K);
            B := B / 2;
            N_B := N_B * 2;
            Cm := Cm or Shift_Right (Cm, B);
            Haar1 (W, X, N_B, B);
         end loop;
         for K in 0 .. Recombine - 1 loop
            Cm := Unsigned_32 (Bit_Deinterleave (Natural (Cm)));
            Haar1 (W, X, N0 / 2 ** K, 2 ** K);
         end loop;
         B := B * 2 ** Recombine;
         if Lowband_Out /= None then
            declare
               Scale : constant Float := Sqrt (Float (N0));
            begin
               for J in 0 .. N0 - 1 loop
                  W (Lowband_Out + J) := Scale * W (X + J);
               end loop;
            end;
         end if;
         Cm := Cm and Mask_Of (B);
      end if;
      return Cm;
   end Quant_Band;

   procedure Quant_All_Bands
     (Start, Stop    : Natural;
      X              : in out Spectrum;
      C              : Natural;
      Collapse_Masks : out Collapse_Array;
      Pulses         : Band_Integers;
      Short_Blocks   : Boolean;
      Spread         : Natural;
      Dual_Stereo    : Boolean;
      Intensity      : Natural;
      Tf_Res         : Band_Integers;
      Total_Bits     : Integer;
      Balance        : Integer;
      Dec            : in out Ranges.Decoder;
      LM             : Natural;
      Coded_Bands    : Natural;
      Seed           : in out Unsigned_32;
      Disable_Inv    : Boolean)
   is
      M              : constant Natural := 2 ** LM;
      B              : constant Natural := (if Short_Blocks then M else 1);
      Size           : constant Natural := M * Short_Size;
      Norm           : constant Natural := Norm_Base;
      Norm2          : constant Natural := Norm_Base + M * E_Bands (Bands);
      Ctx            : Context;
      Lowband_Offset : Natural := 0;
      Update_Lowband : Boolean := True;
      Dual           : Boolean := Dual_Stereo;
      Bal            : Integer := Balance;
   begin
      Collapse_Masks := [others => 0];
      Ctx.W (0 .. 2 * Max_N - 1) := X;
      Ctx.Seed := Seed;
      Ctx.Disable_Inv := Disable_Inv;
      for I in Start .. Stop - 1 loop
         declare
            Xo   : constant Natural := M * E_Bands (I);
            Yo   : constant Integer := (if C = 2 then Size + M * E_Bands (I) else None);
            N    : constant Natural := M * E_Bands (I + 1) - M * E_Bands (I);
            Tell : constant Integer := Ranges.Tell_Frac (Dec);
            Bits : Integer;
            Effective_Lowband : Integer := None;
            X_Cm, Y_Cm : Unsigned_32;
            Tf_Change : constant Integer := Tf_Res (I);
         begin
            if I /= Start then
               Bal := Bal - Tell;
            end if;
            Ctx.Remaining := Total_Bits - Tell - 1;
            if I <= Coded_Bands - 1 then
               declare
                  Curr_Balance : constant Integer := Bal / Integer'Min (3, Coded_Bands - I);
               begin
                  Bits := Integer'Max
                    (0, Integer'Min (16_383, Integer'Min (Ctx.Remaining + 1, Pulses (I) + Curr_Balance)));
               end;
            else
               Bits := 0;
            end if;
            --  RFC 8251 §9: the band after the first may always fold.
            if (M * E_Bands (I) - N >= M * E_Bands (Start) or else I = Start + 1)
              and then (Update_Lowband or else Lowband_Offset = 0)
            then
               Lowband_Offset := I;
            end if;
            if I = Start + 1 then
               declare
                  N1     : constant Natural := M * (E_Bands (Start + 1) - E_Bands (Start));
                  N2     : constant Natural := M * (E_Bands (Start + 2) - E_Bands (Start + 1));
                  Offset : constant Natural := M * E_Bands (Start);
               begin
                  if N2 > N1 then
                     Ctx.W (Norm + Offset + N1 .. Norm + Offset + N2 - 1) :=
                       Ctx.W (Norm + Offset + 2 * N1 - N2 .. Norm + Offset + N1 - 1);
                     if C = 2 then
                        Ctx.W (Norm2 + Offset + N1 .. Norm2 + Offset + N2 - 1) :=
                          Ctx.W (Norm2 + Offset + 2 * N1 - N2 .. Norm2 + Offset + N1 - 1);
                     end if;
                  end if;
               end;
            end if;
            if Lowband_Offset /= 0 and then (Spread /= 3 or else B > 1 or else Tf_Change < 0) then
               declare
                  Fold_Start : Natural := Lowband_Offset;
                  Fold_End   : Natural := Lowband_Offset - 1;
               begin
                  Effective_Lowband := Integer'Max (M * E_Bands (Start), M * E_Bands (Lowband_Offset) - N);
                  loop
                     Fold_Start := Fold_Start - 1;
                     exit when M * E_Bands (Fold_Start) <= Effective_Lowband;
                  end loop;
                  loop
                     Fold_End := Fold_End + 1;
                     exit when not (Fold_End < I and then M * E_Bands (Fold_End) < Effective_Lowband + N);
                  end loop;
                  X_Cm := 0;
                  Y_Cm := 0;
                  for Fold_I in Fold_Start .. Integer'Max (Fold_Start, Fold_End - 1) loop
                     X_Cm := X_Cm or Unsigned_32 (Collapse_Masks (Fold_I * C));
                     Y_Cm := Y_Cm or Unsigned_32 (Collapse_Masks (Fold_I * C + C - 1));
                  end loop;
               end;
            else
               X_Cm := Mask_Of (B);
               Y_Cm := Mask_Of (B);
            end if;
            if Dual and then I = Intensity then
               Dual := False;
               for J in M * E_Bands (Start) .. M * E_Bands (I) - 1 loop
                  Ctx.W (Norm + J) := 0.5 * (Ctx.W (Norm + J) + Ctx.W (Norm2 + J));
               end loop;
            end if;
            if Dual then
               X_Cm := Quant_Band
                 (Ctx, Dec, I, Xo, None, N, Bits / 2, Spread, B, Intensity, Tf_Change,
                  (if Effective_Lowband /= None then Norm + Effective_Lowband else None), LM, Norm + M * E_Bands (I), 0,
                  1.0, Scratch_Base, X_Cm);
               Y_Cm := Quant_Band
                 (Ctx, Dec, I, Yo, None, N, Bits / 2, Spread, B, Intensity, Tf_Change,
                  (if Effective_Lowband /= None then Norm2 + Effective_Lowband else None), LM, Norm2 + M * E_Bands (I),
                  0, 1.0, Scratch_Base, Y_Cm);
            else
               X_Cm := Quant_Band
                 (Ctx, Dec, I, Xo, Yo, N, Bits, Spread, B, Intensity, Tf_Change,
                  (if Effective_Lowband /= None then Norm + Effective_Lowband else None), LM, Norm + M * E_Bands (I), 0,
                  1.0, Scratch_Base, X_Cm or Y_Cm);
               Y_Cm := X_Cm;
            end if;
            Collapse_Masks (I * C) := Unsigned_8 (X_Cm and 16#FF#);
            Collapse_Masks (I * C + C - 1) := Unsigned_8 (Y_Cm and 16#FF#);
            Bal := Bal + Pulses (I) + Tell;
            Update_Lowband := Bits > N * 2 ** Bit_Res;
         end;
      end loop;
      X := Ctx.W (0 .. 2 * Max_N - 1);
      Seed := Ctx.Seed;
   end Quant_All_Bands;

   procedure Anti_Collapse
     (X              : in out Spectrum;
      Collapse_Masks : Collapse_Array;
      LM, C          : Natural;
      Start, Stop    : Natural;
      Log_E, Prev1_Log_E, Prev2_Log_E : Energies;
      Pulses         : Band_Integers;
      Seed           : Unsigned_32)
   is
      S    : Unsigned_32 := Seed;
      Size : constant Natural := 2 ** LM * Short_Size;
   begin
      for I in Start .. Stop - 1 loop
         declare
            N0     : constant Natural := Width (I);
            Depth  : constant Integer := (1 + Pulses (I)) / (N0 * 2 ** LM);
            Thresh : constant Float := 0.5 * 2.0 ** (-0.125 * Float (Depth));
            Sqrt_1 : constant Float := 1.0 / Sqrt (Float (N0 * 2 ** LM));
         begin
            for Ch in 0 .. C - 1 loop
               declare
                  Prev1 : Float := Prev1_Log_E (Ch * Bands + I);
                  Prev2 : Float := Prev2_Log_E (Ch * Bands + I);
                  E_Diff, R : Float;
                  Renorm : Boolean := False;
                  Base : constant Natural := Ch * Size + E_Bands (I) * 2 ** LM;
               begin
                  if C = 1 then
                     Prev1 := Float'Max (Prev1, Prev1_Log_E (Bands + I));
                     Prev2 := Float'Max (Prev2, Prev2_Log_E (Bands + I));
                  end if;
                  E_Diff := Float'Max (0.0, Log_E (Ch * Bands + I) - Float'Min (Prev1, Prev2));
                  R := 2.0 * 2.0 ** (-E_Diff);
                  if LM = 3 then
                     R := R * 1.41421356;
                  end if;
                  R := Float'Min (Thresh, R) * Sqrt_1;
                  for K in 0 .. 2 ** LM - 1 loop
                     if (Unsigned_32 (Collapse_Masks (I * C + Ch)) and Shift_Left (1, K)) = 0 then
                        for J in 0 .. N0 - 1 loop
                           S := LCG (S);
                           X (Base + J * 2 ** LM + K) := (if (S and 16#8000#) /= 0 then R else -R);
                        end loop;
                        Renorm := True;
                     end if;
                  end loop;
                  if Renorm then
                     Renormalise (X, Base, N0 * 2 ** LM, 1.0);
                  end if;
               end;
            end loop;
         end;
      end loop;
   end Anti_Collapse;

   procedure Denormalise_Bands
     (X : Spectrum; Freq : out Spectrum; Amp : Energies; Stop : Natural; C, M : Natural)
   is
      N : constant Natural := M * Short_Size;
   begin
      Freq := [others => 0.0];
      for Ch in 0 .. C - 1 loop
         for I in 0 .. Stop - 1 loop
            for J in M * E_Bands (I) .. M * E_Bands (I + 1) - 1 loop
               Freq (Ch * N + J) := X (Ch * N + J) * Amp (I + Ch * Bands);
            end loop;
         end loop;
      end loop;
   end Denormalise_Bands;

end Audiolib.Internal.Opus.CELT_Bands;
