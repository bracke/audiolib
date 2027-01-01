package body Audiolib.Internal.Opus.SILK_Math is

   function Checked (X : Long_Long_Integer) return Int_32 is
   begin
      if X not in Long_Long_Integer (Int_32'First) .. Long_Long_Integer (Int_32'Last) then
         raise Stream_Overflow;
      end if;
      return Int_32 (X);
   end Checked;

   function Wrap (X : Long_Long_Integer) return Int_32 is
      Low : constant Long_Long_Integer := X mod 2 ** 32;
   begin
      return Int_32 (if Low >= 2 ** 31 then Low - 2 ** 32 else Low);
   end Wrap;

   function To_16 (X : Long_Long_Integer) return Int_16 is
      Low : constant Long_Long_Integer := X mod 2 ** 16;
   begin
      return Int_16 (if Low >= 2 ** 15 then Low - 2 ** 16 else Low);
   end To_16;

   function Shr (A : Long_Long_Integer; S : Natural) return Long_Long_Integer is
      Divisor : constant Long_Long_Integer := 2 ** S;
   begin
      if A >= 0 then
         return A / Divisor;
      else
         return -((-(A + 1)) / Divisor) - 1;
      end if;
   end Shr;

   function RShift_Round_64 (A : Long_Long_Integer; S : Natural) return Long_Long_Integer is
   begin
      if S = 1 then
         return Shr (A, 1) + A mod 2;
      else
         return Shr (Shr (A, S - 1) + 1, 1);
      end if;
   end RShift_Round_64;

   function RShift_Round (A : Int_32; S : Shift_Count) return Int_32 is
     (Int_32 (RShift_Round_64 (Long_Long_Integer (A), S)));

   function SMULWB (A, B : Int_32) return Int_32 is
      B_16 : constant Long_Long_Integer := Long_Long_Integer (To_16 (Long_Long_Integer (B)));
      Wide : constant Long_Long_Integer := Long_Long_Integer (A);
   begin
      return Checked (Shr (Wide, 16) * B_16 + Shr ((Wide mod 2 ** 16) * B_16, 16));
   end SMULWB;

   function SMULWT (A, B : Int_32) return Int_32 is
      B_High : constant Long_Long_Integer := Shr (Long_Long_Integer (B), 16);
      Wide   : constant Long_Long_Integer := Long_Long_Integer (A);
   begin
      return Checked (Shr (Wide, 16) * B_High + Shr ((Wide mod 2 ** 16) * B_High, 16));
   end SMULWT;

   function Add_Sat_32 (A, B : Int_32) return Int_32 is
     (Int_32 (Long_Long_Integer'Max
                (-2 ** 31, Long_Long_Integer'Min (2 ** 31 - 1, Long_Long_Integer (A) + Long_Long_Integer (B)))));

   function Sub_Sat_32 (A, B : Int_32) return Int_32 is
     (Int_32 (Long_Long_Integer'Max
                (-2 ** 31, Long_Long_Integer'Min (2 ** 31 - 1, Long_Long_Integer (A) - Long_Long_Integer (B)))));

   function CLZ_32 (A : Int_32) return Natural is
      Pattern : Long_Long_Integer := Long_Long_Integer (A) mod 2 ** 32;
      Count   : Natural := 32;
   begin
      while Pattern /= 0 loop
         Pattern := Pattern / 2;
         Count := Count - 1;
      end loop;
      return Count;
   end CLZ_32;

   function Rotate_Right (A : Int_32; Rotation : Integer) return Int_32 is
      X : constant Long_Long_Integer := Long_Long_Integer (A) mod 2 ** 32;
      R : constant Natural := Rotation mod 32;
   begin
      if R = 0 then
         return A;
      end if;
      return Wrap ((X / 2 ** R) + (X * 2 ** (32 - R)) mod 2 ** 32);
   end Rotate_Right;

   procedure CLZ_Frac (A : Int_32; Leading_Zeros : out Natural; Frac_Q7 : out Natural) is
   begin
      Leading_Zeros := CLZ_32 (A);
      Frac_Q7 := Natural (Long_Long_Integer (Rotate_Right (A, 24 - Leading_Zeros)) mod 128);
   end CLZ_Frac;

   function Sqrt_Approx (X : Int_32) return Int_32 is
      Leading_Zeros : Natural;
      Frac_Q7       : Natural;
      Y             : Int_32;
   begin
      if X <= 0 then
         return 0;
      end if;
      CLZ_Frac (X, Leading_Zeros, Frac_Q7);
      Y := (if Leading_Zeros mod 2 = 1 then 32_768 else 46_214);
      Y := RShift (Y, Leading_Zeros / 2);
      return SMLAWB (Y, Y, SMULBB (213, Frac_Q7));
   end Sqrt_Approx;

   function Div_32_Var_Q (A, B : Int_32; Q_Res : Natural) return Int_32 is
      A_Headroom : constant Integer := CLZ_32 (abs A) - 1;
      B_Headroom : constant Integer := CLZ_32 (abs B) - 1;
      A_Norm     : Int_32 := LShift (A, A_Headroom);
      B_Norm     : constant Int_32 := LShift (B, B_Headroom);
      B_Inverse  : constant Int_32 := (Int_32_Max / 4) / RShift (B_Norm, 16);
      Result     : Int_32 := SMULWB (A_Norm, B_Inverse);
      Left_Shift : Integer;
   begin
      A_Norm := Sub_Ovflw (A_Norm, LShift (SMMUL (B_Norm, Result), 3));
      Result := SMLAWB (Result, A_Norm, B_Inverse);
      Left_Shift := 29 + A_Headroom - B_Headroom - Q_Res;
      if Left_Shift < 0 then
         return LShift_Sat_32 (Result, -Left_Shift);
      elsif Left_Shift < 32 then
         return RShift (Result, Left_Shift);
      else
         return 0;
      end if;
   end Div_32_Var_Q;

   function Inverse_32_Var_Q (B : Int_32; Q_Res : Positive) return Int_32 is
      B_Headroom : constant Integer := CLZ_32 (abs B) - 1;
      B_Norm     : constant Int_32 := LShift (B, B_Headroom);
      B_Inverse  : constant Int_32 := (Int_32_Max / 4) / RShift (B_Norm, 16);
      Result     : Int_32 := LShift (B_Inverse, 16);
      Error_Q32  : constant Int_32 := LShift (2 ** 29 - SMULWB (B_Norm, B_Inverse), 3);
      Left_Shift : Integer;
   begin
      Result := SMLAWW (Result, Error_Q32, B_Inverse);
      Left_Shift := 61 - B_Headroom - Q_Res;
      if Left_Shift <= 0 then
         return LShift_Sat_32 (Result, -Left_Shift);
      elsif Left_Shift < 32 then
         return RShift (Result, Left_Shift);
      else
         return 0;
      end if;
   end Inverse_32_Var_Q;

   function Rand (Seed : Int_32) return Int_32 is
     (Wrap (907_633_515 + (Long_Long_Integer (Seed) mod 2 ** 32) * 196_314_165));

   function Log_2_Lin (In_Log_Q7 : Int_32) return Int_32 is
      Output  : Int_32;
      Frac_Q7 : Int_32;
   begin
      if In_Log_Q7 < 0 then
         return 0;
      end if;
      Output := 2 ** Natural (In_Log_Q7 / 128);
      Frac_Q7 := In_Log_Q7 mod 128;
      if In_Log_Q7 < 2_048 then
         return Output + RShift (Output * SMLAWB (Frac_Q7, SMULBB (Frac_Q7, 128 - Frac_Q7), -174), 7);
      else
         return Output + RShift (Output, 7) * SMLAWB (Frac_Q7, SMULBB (Frac_Q7, 128 - Frac_Q7), -174);
      end if;
   end Log_2_Lin;

   function Lin_2_Log (In_Lin : Int_32) return Int_32 is
      Leading_Zeros : Natural;
      Frac_Q7       : Natural;
   begin
      CLZ_Frac (In_Lin, Leading_Zeros, Frac_Q7);
      return (31 - Leading_Zeros) * 128 + SMLAWB (Frac_Q7, Frac_Q7 * (128 - Frac_Q7), 179);
   end Lin_2_Log;

end Audiolib.Internal.Opus.SILK_Math;
