--  The fixed-point arithmetic of the SILK decoder (RFC 6716 §4.2; reference: silk/SigProc_FIX.h, silk/macros.h
--  and silk/Inlines.h). Values are 32-bit two's complement integers held in Integer; operations that the
--  reference defines to wrap say so in their name, every other operation keeps Ada's overflow checks.
package Audiolib.Internal.Opus.SILK_Math
  with Preelaborate
is

   subtype Int_32 is Integer range -2 ** 31 .. 2 ** 31 - 1;
   subtype Int_16 is Integer range -2 ** 15 .. 2 ** 15 - 1;
   subtype Shift_Count is Natural range 0 .. 31;

   Int_32_Min : constant Int_32 := Int_32'First;
   Int_32_Max : constant Int_32 := Int_32'Last;
   Int_16_Min : constant Int_16 := Int_16'First;
   Int_16_Max : constant Int_16 := Int_16'Last;

   --  Raised when a value of a damaged stream leaves the range an operation is defined for. The reference's
   --  arithmetic is undefined there (only the *_ovflw operations wrap), so no valid stream reaches it; the
   --  elementary decoder reports the packet as invalid and resets.
   Stream_Overflow : exception;

   --  X as an Int_32; Stream_Overflow when it does not fit.
   function Checked (X : Long_Long_Integer) return Int_32;

   --  The low 32 bits of X as a signed value (a C cast to opus_int32).
   function Wrap (X : Long_Long_Integer) return Int_32;

   --  The low 16 bits of X as a signed value (a C cast to opus_int16).
   function To_16 (X : Long_Long_Integer) return Int_16;

   --  Arithmetic right shift (rounds toward minus infinity).
   function Shr (A : Long_Long_Integer; S : Natural) return Long_Long_Integer
     with Pre => S <= 62;
   function RShift (A : Int_32; S : Shift_Count) return Int_32 is (Int_32 (Shr (Long_Long_Integer (A), S)));

   --  silk_LSHIFT: the shift of the reference, which wraps.
   function LShift (A : Int_32; S : Shift_Count) return Int_32 is (Wrap (Long_Long_Integer (A) * 2 ** S));

   --  silk_LSHIFT without wrapping: the result must fit.
   function LShift_Checked (A : Int_32; S : Shift_Count) return Int_32 is (Checked (Long_Long_Integer (A) * 2 ** S));

   function RShift_Round (A : Int_32; S : Shift_Count) return Int_32
     with Pre => S >= 1;
   function RShift_Round_64 (A : Long_Long_Integer; S : Natural) return Long_Long_Integer
     with Pre => S in 1 .. 62;

   function SMULWB (A, B : Int_32) return Int_32;
   function SMLAWB (A, B, C : Int_32) return Int_32 is
     (Checked (Long_Long_Integer (A) + Long_Long_Integer (SMULWB (B, C))));
   function SMULWT (A, B : Int_32) return Int_32;
   function SMULBB (A, B : Int_32) return Int_32 is
     (Checked (Long_Long_Integer (To_16 (Long_Long_Integer (A))) * Long_Long_Integer (To_16 (Long_Long_Integer (B)))));
   function SMLABB (A, B, C : Int_32) return Int_32 is
     (Checked (Long_Long_Integer (A) + Long_Long_Integer (SMULBB (B, C))));
   function SMULWW (A, B : Int_32) return Int_32 is
     (Checked (Long_Long_Integer (SMULWB (A, B)) + Long_Long_Integer (A) * Long_Long_Integer (RShift_Round (B, 16))));
   function SMLAWW (A, B, C : Int_32) return Int_32 is
     (Checked (Long_Long_Integer (SMLAWB (A, B, C))
               + Long_Long_Integer (B) * Long_Long_Integer (RShift_Round (C, 16))));
   function SMULL (A, B : Int_32) return Long_Long_Integer is (Long_Long_Integer (A) * Long_Long_Integer (B));
   function SMMUL (A, B : Int_32) return Int_32 is (Int_32 (Shr (SMULL (A, B), 32)));

   --  The wrapping operations of the reference (silk_*_ovflw).
   function Add_Ovflw (A, B : Int_32) return Int_32 is (Wrap (Long_Long_Integer (A) + Long_Long_Integer (B)));
   function Sub_Ovflw (A, B : Int_32) return Int_32 is (Wrap (Long_Long_Integer (A) - Long_Long_Integer (B)));
   function SMLABB_Ovflw (A, B, C : Int_32) return Int_32 is
     (Wrap (Long_Long_Integer (A) + Long_Long_Integer (SMULBB (B, C))));

   function Add_Sat_32 (A, B : Int_32) return Int_32;
   function Sub_Sat_32 (A, B : Int_32) return Int_32;
   function Sat_16 (A : Long_Long_Integer) return Int_16 is
     (Int_16 (Long_Long_Integer'Max (-2 ** 15, Long_Long_Integer'Min (2 ** 15 - 1, A))));

   --  silk_LIMIT, which accepts its limits in either order.
   function Limit (A, Limit_1, Limit_2 : Int_32) return Int_32 is
     (if Limit_1 > Limit_2 then (if A > Limit_1 then Limit_1 elsif A < Limit_2 then Limit_2 else A)
      else (if A > Limit_2 then Limit_2 elsif A < Limit_1 then Limit_1 else A));

   function LShift_Sat_32 (A : Int_32; S : Shift_Count) return Int_32 is
     (LShift (Limit (A, RShift (Int_32_Min, S), RShift (Int_32_Max, S)), S));

   --  Leading zeros of the 32-bit pattern of A (32 for zero).
   function CLZ_32 (A : Int_32) return Natural;

   --  silk_ROR32.
   function Rotate_Right (A : Int_32; Rotation : Integer) return Int_32
     with Pre => Rotation in -31 .. 31;

   --  silk_CLZ_FRAC.
   procedure CLZ_Frac (A : Int_32; Leading_Zeros : out Natural; Frac_Q7 : out Natural);

   function Sqrt_Approx (X : Int_32) return Int_32;
   function Div_32_Var_Q (A, B : Int_32; Q_Res : Natural) return Int_32
     with Pre => B /= 0;
   function Inverse_32_Var_Q (B : Int_32; Q_Res : Positive) return Int_32
     with Pre => B /= 0;

   --  silk_RAND.
   function Rand (Seed : Int_32) return Int_32;

   --  silk_log2lin and silk_lin2log.
   function Log_2_Lin (In_Log_Q7 : Int_32) return Int_32
     with Pre => In_Log_Q7 <= 3_967;
   function Lin_2_Log (In_Lin : Int_32) return Int_32;

end Audiolib.Internal.Opus.SILK_Math;
