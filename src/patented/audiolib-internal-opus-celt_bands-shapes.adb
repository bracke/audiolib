with Ada.Numerics.Elementary_Functions;

package body Audiolib.Internal.Opus.CELT_Bands.Shapes is

   use Ada.Numerics.Elementary_Functions;

   package Coding renames Range_Encoders;

   None : constant := -1;

   type Context is record
      W         : Float_Array (0 .. 2 * Max_N - 1) := [others => 0.0];
      Remaining : Integer := 0;
   end record;

   --  The number of a vector among all of N whole numbers whose sizes add up to K, in the order of Decode_Pulses.
   procedure Put_Pulses (Enc : in out Coding.Encoder; Y : Int_Vector; K : Positive) is
      N      : constant Positive := Y'Length;
      U      : array (0 .. 129) of Unsigned_32 := [others => 0];
      U0, U1 : Unsigned_32;
      Total  : Unsigned_32;
      Index  : Unsigned_32 := 0;
      Left   : Natural := K;
   begin
      U (1) := 1;
      for I in 2 .. K + 1 loop
         U (I) := Unsigned_32 (2 * I - 1);
      end loop;
      for Row in 2 .. N - 1 loop
         U0 := 1;
         for J in 1 .. K loop
            U1 := U (J + 1) + U (J) + U0;
            U (J) := U0;
            U0 := U1;
         end loop;
         U (K + 1) := U0;
      end loop;
      Total := U (K) + U (K + 1);
      for V of Y loop
         if V < 0 then
            Index := Index + U (Left + 1);
         end if;
         Left := Left - abs V;
         Index := Index + U (Left);
         U0 := 0;
         for I in 1 .. Left + 1 loop
            U1 := U (I) - U (I - 1) - U0;
            U (I - 1) := U0;
            U0 := U1;
         end loop;
         U (Left + 1) := U0;
      end loop;
      Coding.Uniform (Enc, Index, Total);
   end Put_Pulses;

   --  The whole numbers of total size K that point most nearly in the direction of X.
   function Search (X : Float_Array; K : Positive) return Int_Vector is
      Y       : Int_Vector (X'Range) := [others => 0];
      Sizes   : Float_Array (X'Range);
      Sum     : Float := 0.0;
      Product : Float := 0.0;      --  of X and Y
      Power   : Float := 0.0;      --  of Y
      Left    : Natural := K;
      Best    : Natural;
      Top, Bottom, P, Q : Float;
   begin
      for I in X'Range loop
         Sizes (I) := abs X (I);
         Sum := Sum + Sizes (I);
      end loop;
      if Sum < 1.0E-15 then
         Y (Y'First) := K;
         return Y;
      end if;
      --  Most of them at once, rounded down, when there are many.
      if K > X'Length / 2 then
         for I in X'Range loop
            Y (I) := Integer (Float'Floor (Float (K) * Sizes (I) / Sum * 0.999_99));
            Left := Left - Y (I);
            Product := Product + Float (Y (I)) * Sizes (I);
            Power := Power + Float (Y (I)) ** 2;
         end loop;
      end if;
      while Left > 0 loop
         Best := X'First;
         Top := -1.0;
         Bottom := 1.0;
         for I in X'Range loop
            P := (Product + Sizes (I)) ** 2;
            Q := Power + 2.0 * Float (Y (I)) + 1.0;
            if P * Bottom > Top * Q then
               Top := P;
               Bottom := Q;
               Best := I;
            end if;
         end loop;
         Product := Product + Sizes (Best);
         Power := Power + 2.0 * Float (Y (Best)) + 1.0;
         Y (Best) := Y (Best) + 1;
         Left := Left - 1;
      end loop;
      for I in X'Range loop
         if X (I) < 0.0 then
            Y (I) := -Y (I);
         end if;
      end loop;
      return Y;
   end Search;

   procedure Put_Vector
     (Ctx : in out Context; Enc : in out Coding.Encoder; X : Natural; N, K, Spread, B : Positive'Base) is
   begin
      Exp_Rotation (Ctx.W, X, N, B, K, Spread, Forward => True);
      Put_Pulses (Enc, Search (Ctx.W (X .. X + N - 1), K), K);
   end Put_Vector;

   --  The numbers follow Quant_Band of the parent step by step; Left_Share and Right_Share are the amplitudes of two
   --  channels.
   procedure Put_Band
     (Ctx          : in out Context;
      Enc          : in out Coding.Encoder;
      I            : Natural;
      X            : Natural;
      Y_In         : Integer;
      N_In         : Natural;
      B_In         : Integer;
      Spread       : Natural;
      Blocks       : Natural;
      Intensity    : Natural;
      Tf_Change_In : Integer;
      LM_In        : Integer;
      Level        : Natural;
      Left_Share   : Float;
      Right_Share  : Float)
   is
      W          : Float_Array renames Ctx.W;
      N          : Natural := N_In;
      B          : Natural := Blocks;
      B0         : Natural;
      N_B        : Natural := N_In / Blocks;
      Bits       : Integer := B_In;
      Y          : Integer := Y_In;
      LM         : Integer := LM_In;
      Tf_Change  : Integer := Tf_Change_In;
      Stereo     : constant Boolean := Y_In /= None;
      Split      : Boolean := Stereo;
      Recombine  : Natural := 0;

      procedure Put_Sign (Place : Natural) is
      begin
         if Ctx.Remaining >= 2 ** Bit_Res then
            Coding.Raw_Bits (Enc, (if W (Place) < 0.0 then 1 else 0), 1);
            Ctx.Remaining := Ctx.Remaining - 2 ** Bit_Res;
         end if;
      end Put_Sign;

      procedure Put_Part (Place : Natural; Share : Integer) is
      begin
         Put_Band (Ctx, Enc, I, Place, None, N, Share, Spread, B, Intensity, Tf_Change, LM,
                   (if Stereo then 0 else Level + 1), 1.0, 1.0);
      end Put_Part;
   begin
      if N = 1 then
         Put_Sign (X);
         if Stereo then
            Put_Sign (Y);
         end if;
         return;
      end if;
      B0 := B;
      if not Stereo and then Level = 0 then
         Recombine := Integer'Max (0, Tf_Change);
         for K in 0 .. Recombine - 1 loop
            Haar1 (W, X, N / 2 ** K, 2 ** K);
         end loop;
         B := B / 2 ** Recombine;
         N_B := N_B * 2 ** Recombine;
         while N_B mod 2 = 0 and then Tf_Change < 0 loop
            Haar1 (W, X, N_B, B);
            B := B * 2;
            N_B := N_B / 2;
            Tf_Change := Tf_Change + 1;
         end loop;
         B0 := B;
         if B0 > 1 then
            Deinterleave_Hadamard (W, X, N_B / 2 ** Recombine, B0 * 2 ** Recombine, Blocks = 1);
         end if;
      end if;
      if not Stereo and then LM /= -1 and then N > 2 then
         declare
            Cache : constant Natural := Cache_Index (LM + 1, I);
         begin
            if Bits > Cache_Bits (Cache + Cache_Bits (Cache)) + 12 then
               N := N / 2;
               Y := X + N;
               Split := True;
               LM := LM - 1;
               B := (B + 1) / 2;
            end if;
         end;
      end if;
      if not Split then
         declare
            Q    : Natural := Bits_To_Pulses (I, LM, Bits);
            Cost : Natural := Pulses_To_Bits (I, LM, Q);
         begin
            Ctx.Remaining := Ctx.Remaining - Cost;
            while Ctx.Remaining < 0 and then Q > 0 loop
               Ctx.Remaining := Ctx.Remaining + Cost;
               Q := Q - 1;
               Cost := Pulses_To_Bits (I, LM, Q);
               Ctx.Remaining := Ctx.Remaining - Cost;
            end loop;
            if Q /= 0 then
               Put_Vector (Ctx, Enc, X, N, Get_Pulses (Q), Spread, B);
            end if;
         end;
         return;
      end if;
      declare
         Pulse_Cap  : constant Integer := Log_N (I) + LM * 2 ** Bit_Res;
         Offset     : constant Integer :=
           Shr (Pulse_Cap, 1) - (if Stereo and then N = 2 then QTheta_Offset_Two_Phase else QTheta_Offset);
         Qn         : constant Positive :=
           (if Stereo and then I >= Intensity then 1 else Compute_Qn (N, Bits, Offset, Pulse_Cap, Stereo));
         Tell       : constant Integer := Coding.Tell_Frac (Enc);
         One, Two   : Float := 1.0E-15;
         Part       : Float;
         Angle      : Integer;         --  how the energy is split, 0 all in the first and 16384 all in the second half
         Itheta     : Integer := 0;
         Qalloc, Mbits, Sbits, Delta_Bits, Rebalance : Integer;
      begin
         for J in 0 .. N - 1 loop
            if Stereo then
               One := One + (W (X + J) + W (Y + J)) ** 2;
               Two := Two + (W (X + J) - W (Y + J)) ** 2;
            else
               One := One + W (X + J) ** 2;
               Two := Two + W (Y + J) ** 2;
            end if;
         end loop;
         Angle := Integer (16_384.0 * Arctan (Sqrt (Two), Sqrt (One)) * (2.0 / Ada.Numerics.Pi));
         if Qn /= 1 then
            Itheta := Integer'Min (Qn, (Angle * Qn + 8_192) / 16_384);
            if Stereo and then N > 2 then
               declare
                  Half : constant Integer := Qn / 2;
                  Low  : constant Integer :=
                    (if Itheta <= Half then 3 * Itheta else Itheta - 1 - Half + (Half + 1) * 3);
                  High : constant Integer := (if Itheta <= Half then Low + 3 else Low + 1);
               begin
                  Coding.Encode (Enc, Unsigned_32 (Low), Unsigned_32 (High), Unsigned_32 (3 * (Half + 1) + Half));
               end;
            elsif B0 > 1 or else Stereo then
               Coding.Uniform (Enc, Unsigned_32 (Itheta), Unsigned_32 (Qn + 1));
            else
               declare
                  Half  : constant Integer := Qn / 2;
                  Total : constant Integer := (Half + 1) * (Half + 1);
                  Size  : constant Integer := (if Itheta <= Half then Itheta + 1 else Qn + 1 - Itheta);
                  Low   : constant Integer :=
                    (if Itheta <= Half then Itheta * (Itheta + 1) / 2
                     else Total - (Qn + 1 - Itheta) * (Qn + 2 - Itheta) / 2);
               begin
                  Coding.Encode (Enc, Unsigned_32 (Low), Unsigned_32 (Low + Size), Unsigned_32 (Total));
               end;
            end if;
            Itheta := Itheta * 16_384 / Qn;
            if Stereo then
               --  The middle and the side.
               for J in 0 .. N - 1 loop
                  Part := W (X + J);
                  W (X + J) := 0.707_106_78 * (Part + W (Y + J));
                  W (Y + J) := 0.707_106_78 * (W (Y + J) - Part);
               end loop;
            end if;
         elsif Stereo then
            --  One shape for both channels, turned round in the second when they mostly differ in sign.
            declare
               Turned : Boolean := Angle > 8_192;
            begin
               if Bits > 2 * 2 ** Bit_Res and then Ctx.Remaining > 2 * 2 ** Bit_Res then
                  Coding.Bit_Log_P (Enc, Turned, 2);
               else
                  Turned := False;
               end if;
               for J in 0 .. N - 1 loop
                  W (X + J) := Left_Share * W (X + J) + (if Turned then -Right_Share else Right_Share) * W (Y + J);
               end loop;
            end;
         end if;
         Qalloc := Coding.Tell_Frac (Enc) - Tell;
         Bits := Bits - Qalloc;
         Delta_Bits :=
           (if Itheta = 0 then -16_384 elsif Itheta = 16_384 then 16_384
            else Frac_Mul_16 ((N - 1) * 2 ** 7,
                              Bitexact_Log2_Tan (Bitexact_Cos (16_384 - Itheta), Bitexact_Cos (Itheta))));
         if N = 2 and then Stereo then
            declare
               Swap  : constant Boolean := Itheta > 8_192;
               First : constant Natural := (if Swap then Y else X);
               Other : constant Natural := (if Swap then X else Y);
            begin
               Sbits := (if Itheta in 0 | 16_384 then 0 else 2 ** Bit_Res);
               Mbits := Bits - Sbits;
               Ctx.Remaining := Ctx.Remaining - (Qalloc + Sbits);
               if Sbits /= 0 then
                  Coding.Raw_Bits
                    (Enc, (if W (First) * W (Other + 1) - W (First + 1) * W (Other) < 0.0 then 1 else 0), 1);
               end if;
               Put_Band (Ctx, Enc, I, First, None, N, Mbits, Spread, B, Intensity, Tf_Change, LM, Level, 1.0, 1.0);
            end;
            return;
         end if;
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
         Rebalance := Ctx.Remaining;
         if Mbits >= Sbits then
            Put_Part (X, Mbits);
            Rebalance := Mbits - (Rebalance - Ctx.Remaining);
            if Rebalance > 3 * 2 ** Bit_Res and then Itheta /= 0 then
               Sbits := Sbits + Rebalance - 3 * 2 ** Bit_Res;
            end if;
            Put_Part (Y, Sbits);
         else
            Put_Part (Y, Sbits);
            Rebalance := Sbits - (Rebalance - Ctx.Remaining);
            if Rebalance > 3 * 2 ** Bit_Res and then Itheta /= 16_384 then
               Mbits := Mbits + Rebalance - 3 * 2 ** Bit_Res;
            end if;
            Put_Part (X, Mbits);
         end if;
      end;
   end Put_Band;

   procedure Write
     (Start, Stop  : Natural;
      X            : Spectrum;
      Amplitudes   : Energies;
      C            : Positive;
      Pulses       : Band_Integers;
      Short_Blocks : Boolean;
      Spread       : Natural;
      Dual_Stereo  : Boolean;
      Intensity    : Natural;
      Tf_Res       : Band_Integers;
      Total_Bits   : Integer;
      Balance      : Integer;
      Enc          : in out Range_Encoders.Encoder;
      LM           : Natural;
      Coded_Bands  : Natural)
   is
      M    : constant Positive := 2 ** LM;
      B    : constant Positive := (if Short_Blocks then M else 1);
      Size : constant Positive := M * Short_Size;
      Ctx  : Context;
      Bal  : Integer := Balance;
      Tell : Integer;
      Bits : Integer;
   begin
      Ctx.W := X;
      for I in Start .. Stop - 1 loop
         declare
            Place : constant Natural := M * E_Bands (I);
            N     : constant Positive := M * (E_Bands (I + 1) - E_Bands (I));
            Whole : constant Float :=
              Sqrt (1.0E-15 + Amplitudes (I) ** 2 + (if C = 2 then Amplitudes (Bands + I) ** 2 else 0.0));
         begin
            Tell := Coding.Tell_Frac (Enc);
            if I /= Start then
               Bal := Bal - Tell;
            end if;
            Ctx.Remaining := Total_Bits - Tell - 1;
            Bits := (if I > Coded_Bands - 1 then 0
                     else Integer'Max
                       (0, Integer'Min
                         (16_383, Integer'Min (Ctx.Remaining + 1,
                                               Pulses (I) + Bal / Integer'Min (3, Coded_Bands - I)))));
            if Dual_Stereo and then I < Intensity then
               Put_Band (Ctx, Enc, I, Place, None, N, Bits / 2, Spread, B, Intensity, Tf_Res (I), LM, 0, 1.0, 1.0);
               Put_Band (Ctx, Enc, I, Size + Place, None, N, Bits / 2, Spread, B, Intensity, Tf_Res (I), LM, 0, 1.0,
                         1.0);
            else
               Put_Band
                 (Ctx, Enc, I, Place, (if C = 2 then Size + Place else None), N, Bits, Spread, B, Intensity,
                  Tf_Res (I), LM, 0, Amplitudes (I) / Whole, (if C = 2 then Amplitudes (Bands + I) / Whole else 0.0));
            end if;
            Bal := Bal + Pulses (I) + Tell;
         end;
      end loop;
   end Write;

end Audiolib.Internal.Opus.CELT_Bands.Shapes;
