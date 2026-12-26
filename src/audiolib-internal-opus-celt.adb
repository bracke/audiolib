with Ada.Numerics.Elementary_Functions;
with Audiolib.Internal.Opus.CELT_MDCT;

package body Audiolib.Internal.Opus.CELT is

   use Ada.Numerics.Elementary_Functions;
   use CELT_Bands;

   Min_Period : constant := 15;
   Coef_0     : constant := 0.850_006_103_5;   --  pre-emphasis of the 48 kHz mode

   Tf_Select_Table : constant array (0 .. 3, 0 .. 7) of Integer :=
     [[0, -1, 0, -1, 0, -1, 0, -1],
      [0, -1, 0, -2, 1, 0, 1, -1],
      [0, -2, 0, -3, 2, 0, 1, -1],
      [0, -2, 0, -3, 3, 0, 1, -1]];

   Gains : constant array (0 .. 2, 0 .. 2) of Float :=
     [[0.306_640_625_0, 0.217_041_015_6, 0.129_638_671_9],
      [0.463_867_187_5, 0.268_066_406_2, 0.0],
      [0.799_804_687_5, 0.100_097_656_2, 0.0]];

   procedure Initialize (D : out Decoder; Channels : Channel_Count) is
   begin
      D := (CC => Channels, Stream_Channels => Channels, others => <>);
      Reset (D);
   end Initialize;

   procedure Reset (D : in out Decoder) is
   begin
      D.Rng := 0;
      D.Error := False;
      D.Last_Pitch_Index := 0;
      D.Loss_Count := 0;
      D.Postfilter_Period := 0;
      D.Postfilter_Period_Old := 0;
      D.Postfilter_Gain := 0.0;
      D.Postfilter_Gain_Old := 0.0;
      D.Postfilter_Tapset := 0;
      D.Postfilter_Tapset_Old := 0;
      D.Preemph_Mem := [others => 0.0];
      D.Mem := [others => 0.0];
      D.LPC := [others => 0.0];
      D.Old_Band_E := [others => 0.0];
      D.Old_Log_E := [others => -28.0];
      D.Old_Log_E2 := [others => -28.0];
      D.Background_Log_E := [others => 0.0];
   end Reset;

   procedure Set_Start_Band (D : in out Decoder; Band : Natural) is
   begin
      D.Start := Band;
   end Set_Start_Band;

   procedure Set_End_Band (D : in out Decoder; Band : Positive) is
   begin
      D.Stop := Band;
   end Set_End_Band;

   procedure Set_Stream_Channels (D : in out Decoder; Channels : Channel_Count) is
   begin
      D.Stream_Channels := Channels;
   end Set_Stream_Channels;

   procedure Set_Phase_Inversion_Disabled (D : in out Decoder; Disabled : Boolean) is
   begin
      D.Disable_Inv := Disabled;
   end Set_Phase_Inversion_Disabled;

   --  The offset of channel C's history and the start of its overlap memory.
   function Channel_Base (C : Natural) return Natural is (C * Channel_Mem);
   function Overlap_Base (C : Natural) return Natural is (C * Channel_Mem + Buffer_Size);

   ------------------------------------------------------------------
   --  Post-filter and de-emphasis
   ------------------------------------------------------------------

   No_Source : constant Float_Array (1 .. 0) := [others => 0.0];

   --  The comb filter with the cross-fade of the first Fade samples (comb_filter), from X into Y; it reads
   --  Y itself, as the reference does when both are the same, when In_Place (X is then No_Source).
   procedure Comb_Filter
     (Y       : in out Float_Array;
      Y_Off   : Natural;
      X       : Float_Array;
      X_Off   : Natural;
      In_Place : Boolean;
      T0, T1  : Natural;
      N       : Natural;
      G0, G1  : Float;
      Tapset0, Tapset1 : Natural;
      Fade    : Natural)
   is
      G00 : constant Float := G0 * Gains (Tapset0, 0);
      G01 : constant Float := G0 * Gains (Tapset0, 1);
      G02 : constant Float := G0 * Gains (Tapset0, 2);
      G10 : constant Float := G1 * Gains (Tapset1, 0);
      G11 : constant Float := G1 * Gains (Tapset1, 1);
      G12 : constant Float := G1 * Gains (Tapset1, 2);

      function S (I : Integer) return Float is (if In_Place then Y (Y_Off + I) else X (X_Off + I));
   begin
      --  With both gains zero every tap is multiplied by zero and the output is the input. The reference still
      --  reads the taps, which for a period of 0 (no post-filter yet, as in a loss before any decoded frame)
      --  lie past the history; those reads cannot change the result, so they are not made.
      if G0 = 0.0 and then G1 = 0.0 then
         if not In_Place then
            for I in 0 .. N - 1 loop
               Y (Y_Off + I) := X (X_Off + I);
            end loop;
         end if;
         return;
      end if;
      for I in 0 .. N - 1 loop
         if I < Fade then
            declare
               F : constant Float := Window (I) * Window (I);
               V : constant Float := S (I)
                 + ((1.0 - F) * G00) * S (I - T0)
                 + ((1.0 - F) * G01) * S (I - T0 - 1)
                 + ((1.0 - F) * G01) * S (I - T0 + 1)
                 + ((1.0 - F) * G02) * S (I - T0 - 2)
                 + ((1.0 - F) * G02) * S (I - T0 + 2)
                 + (F * G10) * S (I - T1)
                 + (F * G11) * S (I - T1 - 1)
                 + (F * G11) * S (I - T1 + 1)
                 + (F * G12) * S (I - T1 - 2)
                 + (F * G12) * S (I - T1 + 2);
            begin
               Y (Y_Off + I) := V;
            end;
         else
            declare
               V : constant Float := S (I)
                 + G10 * S (I - T1)
                 + G11 * S (I - T1 - 1)
                 + G11 * S (I - T1 + 1)
                 + G12 * S (I - T1 - 2)
                 + G12 * S (I - T1 + 2);
            begin
               Y (Y_Off + I) := V;
            end;
         end if;
      end loop;
   end Comb_Filter;

   procedure Deemphasis (D : in out Decoder; PCM : out Float_Array; N : Natural; Synth : Natural) is
   begin
      for C in 0 .. D.CC - 1 loop
         declare
            M : Float := D.Preemph_Mem (C);
            Tmp : Float;
         begin
            for J in 0 .. N - 1 loop
               Tmp := D.Mem (Channel_Base (C) + Synth + J) + M;
               M := Coef_0 * Tmp;
               PCM (PCM'First + J * D.CC + C) := Tmp * (1.0 / 32_768.0);
            end loop;
            D.Preemph_Mem (C) := M;
         end;
      end loop;
   end Deemphasis;

   --  The inverse MDCTs of all channels into the history at Synth (compute_inv_mdcts).
   procedure Inverse_MDCTs (D : in out Decoder; Short_Blocks : Natural; Freq : Spectrum; LM : Natural;
                            Synth : Natural; Channels : Positive)
   is
      N : constant Natural := Short_Size * 2 ** LM;
      X : Float_Array (0 .. N + Overlap - 1);
      Blocks : constant Positive := (if Short_Blocks > 0 then Short_Blocks else 1);
      N2 : constant Natural := (if Short_Blocks > 0 then Short_Size else N);
   begin
      for C in 0 .. Channels - 1 loop
         X := [others => 0.0];
         for B in 0 .. Blocks - 1 loop
            CELT_MDCT.Backward
              (Freq, B + C * N2 * Blocks, Blocks, X, N2 * B, (if Short_Blocks > 0 then Max_LM else Max_LM - LM));
         end loop;
         declare
            Out_Base : constant Natural := Channel_Base (C) + Synth;
            Ov       : constant Natural := Overlap_Base (C);
         begin
            for J in 0 .. Overlap - 1 loop
               D.Mem (Out_Base + J) := X (J) + D.Mem (Ov + J);
            end loop;
            for J in Overlap .. N - 1 loop
               D.Mem (Out_Base + J) := X (J);
            end loop;
            for J in 0 .. Overlap - 1 loop
               D.Mem (Ov + J) := X (N + J);
            end loop;
         end;
      end loop;
   end Inverse_MDCTs;

   ------------------------------------------------------------------
   --  Concealment (celt_decode_lost, pitch.c, celt_lpc.c)
   ------------------------------------------------------------------

   procedure Autocorrelation (X : Float_Array; Ac : out Float_Array; Use_Window : Boolean; Lag, N : Natural) is
      Xx : Float_Array (0 .. N - 1) := X (X'First .. X'First + N - 1);
      Sum : Float;
   begin
      if Use_Window then
         for I in 0 .. Overlap - 1 loop
            Xx (I) := X (X'First + I) * Window (I);
            Xx (N - I - 1) := X (X'First + N - I - 1) * Window (I);
         end loop;
      end if;
      for L in reverse 0 .. Lag loop
         Sum := 0.0;
         for I in L .. N - 1 loop
            Sum := Sum + Xx (I) * Xx (I - L);
         end loop;
         Ac (Ac'First + L) := Sum;
      end loop;
      Ac (Ac'First) := Ac (Ac'First) + 10.0;
   end Autocorrelation;

   procedure Levinson (Lpc : out Float_Array; Ac : Float_Array; P : Natural) is
      Error : Float := Ac (Ac'First);
      R, Rr, Tmp1, Tmp2 : Float;
   begin
      Lpc := [others => 0.0];
      if Ac (Ac'First) /= 0.0 then
         for I in 0 .. P - 1 loop
            Rr := 0.0;
            for J in 0 .. I - 1 loop
               Rr := Rr + Lpc (Lpc'First + J) * Ac (Ac'First + I - J);
            end loop;
            Rr := Rr + Ac (Ac'First + I + 1);
            R := -Rr / Error;
            Lpc (Lpc'First + I) := R;
            for J in 0 .. (I + 1) / 2 - 1 loop
               Tmp1 := Lpc (Lpc'First + J);
               Tmp2 := Lpc (Lpc'First + I - 1 - J);
               Lpc (Lpc'First + J) := Tmp1 + R * Tmp2;
               Lpc (Lpc'First + I - 1 - J) := Tmp2 + R * Tmp1;
            end loop;
            Error := Error - R * R * Error;
            exit when Error < 0.001 * Ac (Ac'First);
         end loop;
      end if;
   end Levinson;

   --  The FIR filter of celt_fir, in place.
   procedure FIR (X : in out Float_Array; Num : Float_Array; N, Order : Natural; Mem : in out Float_Array) is
      Sum : Float;
      Xi  : Float;
   begin
      for I in 0 .. N - 1 loop
         Xi := X (X'First + I);
         Sum := Xi;
         for J in 0 .. Order - 1 loop
            Sum := Sum + Num (Num'First + J) * Mem (Mem'First + J);
         end loop;
         for J in reverse 1 .. Order - 1 loop
            Mem (Mem'First + J) := Mem (Mem'First + J - 1);
         end loop;
         Mem (Mem'First) := Xi;
         X (X'First + I) := Sum;
      end loop;
   end FIR;

   --  The IIR filter of celt_iir, in place.
   procedure IIR (X : in out Float_Array; Den : Float_Array; N, Order : Natural; Mem : in out Float_Array) is
      Sum : Float;
   begin
      for I in 0 .. N - 1 loop
         Sum := X (X'First + I);
         for J in 0 .. Order - 1 loop
            Sum := Sum - Den (Den'First + J) * Mem (Mem'First + J);
         end loop;
         for J in reverse 1 .. Order - 1 loop
            Mem (Mem'First + J) := Mem (Mem'First + J - 1);
         end loop;
         Mem (Mem'First) := Sum;
         X (X'First + I) := Sum;
      end loop;
   end IIR;

   procedure Pitch_Downsample (D : Decoder; X_Lp : out Float_Array; Len : Natural; C : Natural) is
      Ac  : Float_Array (0 .. 4);
      Tmp : Float := 1.0;
      Lpc : Float_Array (0 .. 3);
      Mem : Float_Array (0 .. 3) := [others => 0.0];
      Half : constant Natural := Len / 2;

      function Xs (Ch, I : Natural) return Float is (D.Mem (Channel_Base (Ch) + I));
   begin
      X_Lp := [others => 0.0];
      for Ch in 0 .. C - 1 loop
         for I in 1 .. Half - 1 loop
            X_Lp (I) := X_Lp (I) + 0.5 * (0.5 * (Xs (Ch, 2 * I - 1) + Xs (Ch, 2 * I + 1)) + Xs (Ch, 2 * I));
         end loop;
         X_Lp (0) := X_Lp (0) + 0.5 * (0.5 * Xs (Ch, 1) + Xs (Ch, 0));
      end loop;
      Autocorrelation (X_Lp, Ac, False, 4, Half);
      Ac (0) := Ac (0) * 1.0001;
      for I in 1 .. 4 loop
         Ac (I) := Ac (I) - Ac (I) * (0.008 * Float (I)) * (0.008 * Float (I));
      end loop;
      Levinson (Lpc, Ac, 4);
      for I in 0 .. 3 loop
         Tmp := 0.9 * Tmp;
         Lpc (I) := Lpc (I) * Tmp;
      end loop;
      FIR (X_Lp, Lpc, Half, 4, Mem);
      Mem (0) := 0.0;
      Lpc (0) := 0.8;
      FIR (X_Lp, Lpc, Half, 1, Mem);
   end Pitch_Downsample;

   --  The squared correlations and their cross products are formed in Long_Float: for a loud (but finite) history
   --  they exceed Float'Last, where the reference's float arithmetic gives infinities and NaNs.
   procedure Find_Best_Pitch
     (Xcorr : Float_Array; Y : Float_Array; Len, Max_Pitch : Natural; Best : out Natural_Array)
   is
      type Wide_Pair is array (0 .. 1) of Long_Float;
      Syy      : Float := 1.0;
      Best_Num : Wide_Pair := [-1.0, -1.0];
      Best_Den : Wide_Pair := [0.0, 0.0];
      Num      : Long_Float;
   begin
      Best := [0, 1];
      for J in 0 .. Len - 1 loop
         Syy := Syy + Y (Y'First + J) * Y (Y'First + J);
      end loop;
      for I in 0 .. Max_Pitch - 1 loop
         if Xcorr (Xcorr'First + I) > 0.0 then
            Num := Long_Float (Xcorr (Xcorr'First + I)) * Long_Float (Xcorr (Xcorr'First + I));
            if Num * Best_Den (1) > Best_Num (1) * Long_Float (Syy) then
               if Num * Best_Den (0) > Best_Num (0) * Long_Float (Syy) then
                  Best_Num (1) := Best_Num (0);
                  Best_Den (1) := Best_Den (0);
                  Best (Best'First + 1) := Best (Best'First);
                  Best_Num (0) := Num;
                  Best_Den (0) := Long_Float (Syy);
                  Best (Best'First) := I;
               else
                  Best_Num (1) := Num;
                  Best_Den (1) := Long_Float (Syy);
                  Best (Best'First + 1) := I;
               end if;
            end if;
         end if;
         Syy := Syy + Y (Y'First + I + Len) * Y (Y'First + I + Len) - Y (Y'First + I) * Y (Y'First + I);
         Syy := Float'Max (1.0, Syy);
      end loop;
   end Find_Best_Pitch;

   function Pitch_Search (X_Lp : Float_Array; Y : Float_Array; Len, Max_Pitch : Natural) return Integer is
      Lag    : constant Natural := Len + Max_Pitch;
      X_Lp4  : Float_Array (0 .. Len / 4 - 1);
      Y_Lp4  : Float_Array (0 .. Lag / 4 - 1);
      Xcorr  : Float_Array (0 .. Max_Pitch / 2 - 1) := [others => 0.0];
      Best   : Natural_Array (0 .. 1) := [0, 0];
      Sum    : Float;
      Offset : Integer;
   begin
      for J in X_Lp4'Range loop
         X_Lp4 (J) := X_Lp (X_Lp'First + 2 * J);
      end loop;
      for J in Y_Lp4'Range loop
         Y_Lp4 (J) := Y (Y'First + 2 * J);
      end loop;
      for I in 0 .. Max_Pitch / 4 - 1 loop
         Sum := 0.0;
         for J in 0 .. Len / 4 - 1 loop
            Sum := Sum + X_Lp4 (J) * Y_Lp4 (I + J);
         end loop;
         Xcorr (I) := Float'Max (-1.0, Sum);
      end loop;
      Find_Best_Pitch (Xcorr, Y_Lp4, Len / 4, Max_Pitch / 4, Best);
      for I in 0 .. Max_Pitch / 2 - 1 loop
         Xcorr (I) := 0.0;
         if abs (I - 2 * Best (0)) <= 2 or else abs (I - 2 * Best (1)) <= 2 then
            Sum := 0.0;
            for J in 0 .. Len / 2 - 1 loop
               Sum := Sum + X_Lp (X_Lp'First + J) * Y (Y'First + I + J);
            end loop;
            Xcorr (I) := Float'Max (-1.0, Sum);
         end if;
      end loop;
      Find_Best_Pitch (Xcorr, Y, Len / 2, Max_Pitch / 2, Best);
      if Best (0) > 0 and then Best (0) < Max_Pitch / 2 - 1 then
         declare
            A : constant Float := Xcorr (Best (0) - 1);
            B : constant Float := Xcorr (Best (0));
            C : constant Float := Xcorr (Best (0) + 1);
         begin
            if C - A > 0.7 * (B - A) then
               Offset := 1;
            elsif A - C > 0.7 * (B - C) then
               Offset := -1;
            else
               Offset := 0;
            end if;
         end;
      else
         Offset := 0;
      end if;
      return 2 * Best (0) - Offset;
   end Pitch_Search;

   procedure Conceal (D : in out Decoder; PCM : out Float_Array; Frame_Size : Positive) is
      LM    : Natural := 0;
      N     : constant Natural := Frame_Size;
      C     : constant Positive := D.CC;
      Len   : constant Natural := N + Overlap;
      Synth : constant Natural := Buffer_Size - N;    --  out_syn, relative to the channel base
      Out_M : constant Natural := Buffer_Size - Max_Period;   --  out_mem, relative to the channel base
   begin
      while Short_Size * 2 ** LM /= Frame_Size loop
         LM := LM + 1;
      end loop;
      if D.Loss_Count >= 5 or else D.Start /= 0 then
         --  Noise-based concealment.
         declare
            X       : Spectrum := [others => 0.0];
            Freq    : Spectrum;
            Amp     : Energies;
            Seed    : Unsigned_32 := D.Rng;
            Eff_End : constant Natural := Natural'Min (D.Stop, Bands);
         begin
            if D.Loss_Count >= 5 then
               Log2_Amp (D.Start, D.Stop, Amp, D.Background_Log_E, C);
            else
               declare
                  Decay : constant Float := (if D.Loss_Count = 0 then 1.5 else 0.5);
               begin
                  for Ch in 0 .. C - 1 loop
                     for I in D.Start .. D.Stop - 1 loop
                        D.Old_Band_E (Ch * Bands + I) := D.Old_Band_E (Ch * Bands + I) - Decay;
                     end loop;
                  end loop;
                  Log2_Amp (D.Start, D.Stop, Amp, D.Old_Band_E, C);
               end;
            end if;
            for Ch in 0 .. C - 1 loop
               for I in D.Start .. Bands - 1 loop
                  declare
                     Offset : constant Natural := N * Ch + E_Bands (I) * 2 ** LM;
                     Length : constant Natural := (E_Bands (I + 1) - E_Bands (I)) * 2 ** LM;
                  begin
                     for J in 0 .. Length - 1 loop
                        Seed := LCG (Seed);
                        X (Offset + J) := Float (Integer (Seed / 2 ** 20) - (if Seed >= 2 ** 31 then 4_096 else 0));
                     end loop;
                     Renormalise (X, Offset, Length, 1.0);
                  end;
               end loop;
               for I in E_Bands (D.Stop) * 2 ** LM .. N - 1 loop
                  X (Ch * N + I) := 0.0;
               end loop;
            end loop;
            D.Rng := Seed;
            Denormalise_Bands (X, Freq, Amp, Bands, C, 2 ** LM);
            for Ch in 0 .. C - 1 loop
               for I in 0 .. E_Bands (D.Start) * 2 ** LM - 1 loop
                  Freq (Ch * N + I) := 0.0;
               end loop;
               for I in E_Bands (Eff_End) * 2 ** LM .. N - 1 loop
                  Freq (Ch * N + I) := 0.0;
               end loop;
            end loop;
            Inverse_MDCTs (D, 0, Freq, LM, Synth, C);
         end;
      else
         --  Pitch-based concealment.
         declare
            Pitch_Index : Natural;
            Fade        : Float := 1.0;
         begin
            if D.Loss_Count = 0 then
               declare
                  Pitch_Buf : Float_Array (0 .. Buffer_Size / 2 - 1);
                  P_Offset  : constant := 720;
               begin
                  Pitch_Downsample (D, Pitch_Buf, Buffer_Size, C);
                  Pitch_Index := Pitch_Search
                    (Pitch_Buf (P_Offset / 2 .. Pitch_Buf'Last), Pitch_Buf, Buffer_Size - P_Offset, P_Offset - 100);
                  Pitch_Index := P_Offset - Pitch_Index;
                  D.Last_Pitch_Index := Pitch_Index;
               end;
            else
               Pitch_Index := D.Last_Pitch_Index;
               Fade := 0.8;
            end if;
            for Ch in 0 .. C - 1 loop
               declare
                  Cb     : constant Natural := Channel_Base (Ch);
                  E      : Float_Array (0 .. Max_Period + 2 * Overlap - 1) := [others => 0.0];
                  Exc    : Float_Array (0 .. Max_Period - 1);
                  Ac     : Float_Array (0 .. LPC_Order);
                  Decay  : Float;
                  S1     : Float := 0.0;
                  Mem    : Float_Array (0 .. LPC_Order - 1);
                  Offset : Integer := Max_Period - Pitch_Index;
                  Lpc    : Float_Array (0 .. LPC_Order - 1) :=
                    D.LPC (Ch * LPC_Order .. Ch * LPC_Order + LPC_Order - 1);

                  function Out_Mem (I : Integer) return Float is (D.Mem (Cb + Out_M + I));
               begin
                  for I in Exc'Range loop
                     Exc (I) := Out_Mem (I);
                  end loop;
                  if D.Loss_Count = 0 then
                     Autocorrelation (Exc, Ac, True, LPC_Order, Max_Period);
                     Ac (0) := Ac (0) * 1.0001;
                     for I in 1 .. LPC_Order loop
                        Ac (I) := Ac (I) - Ac (I) * (0.008 * Float (I)) * (0.008 * Float (I));
                     end loop;
                     Levinson (Lpc, Ac, LPC_Order);
                     D.LPC (Ch * LPC_Order .. Ch * LPC_Order + LPC_Order - 1) := Lpc;
                  end if;
                  for I in 0 .. LPC_Order - 1 loop
                     Mem (I) := Out_Mem (Max_Period - 1 - I);
                  end loop;
                  FIR (Exc, Lpc, Max_Period, LPC_Order, Mem);
                  declare
                     E1, E2 : Float := 1.0;
                     Period : constant Natural := Natural'Min (Pitch_Index, Max_Period / 2);
                  begin
                     for I in 0 .. Period - 1 loop
                        E1 := E1 + Exc (Max_Period - Period + I) * Exc (Max_Period - Period + I);
                        E2 := E2 + Exc (Max_Period - 2 * Period + I) * Exc (Max_Period - 2 * Period + I);
                     end loop;
                     E1 := Float'Min (E1, E2);
                     Decay := Sqrt (E1 / E2);
                  end;
                  for I in 0 .. Len + Overlap - 1 loop
                     if Offset + I >= Max_Period then
                        Offset := Offset - Pitch_Index;
                        Decay := Decay * Decay;
                     end if;
                     E (I) := Decay * Exc (Offset + I);
                     S1 := S1 + Out_Mem (Offset + I) * Out_Mem (Offset + I);
                  end loop;
                  for I in 0 .. LPC_Order - 1 loop
                     Mem (I) := Out_Mem (Max_Period - 1 - I);
                  end loop;
                  for I in 0 .. Len + Overlap - 1 loop
                     E (I) := Fade * E (I);
                  end loop;
                  IIR (E, Lpc, Len + Overlap, LPC_Order, Mem);
                  declare
                     S2 : Float := 0.0;
                  begin
                     for I in 0 .. Len + Overlap - 1 loop
                        S2 := S2 + E (I) * E (I);
                     end loop;
                     if not (S1 > 0.2 * S2) then
                        E := [others => 0.0];
                     elsif S1 < S2 then
                        declare
                           Ratio : constant Float := Sqrt ((S1 + 1.0) / (S2 + 1.0));
                        begin
                           for I in 0 .. Len + Overlap - 1 loop
                              E (I) := Ratio * E (I);
                           end loop;
                        end;
                     end if;
                  end;
                  --  The post-filter on the overlap of the previous frame.
                  Comb_Filter
                    (D.Mem, Cb + Out_M + Max_Period, No_Source, 0, True,
                     D.Postfilter_Period, D.Postfilter_Period, Overlap, D.Postfilter_Gain, D.Postfilter_Gain,
                     D.Postfilter_Tapset, D.Postfilter_Tapset, 0);
                  for I in 0 .. Max_Period + Overlap - N - 1 loop
                     D.Mem (Cb + Out_M + I) := D.Mem (Cb + Out_M + N + I);
                  end loop;
                  for I in 0 .. Overlap / 2 - 1 loop
                     declare
                        Tmp : constant Float :=
                          Window (I) * E (N + Overlap - 1 - I) + Window (Overlap - I - 1) * E (N + I);
                     begin
                        D.Mem (Cb + Out_M + Max_Period + I) := Window (Overlap - I - 1) * Tmp;
                        D.Mem (Cb + Out_M + Max_Period + Overlap - I - 1) := Window (I) * Tmp;
                     end;
                  end loop;
                  for I in 0 .. N - 1 loop
                     D.Mem (Cb + Out_M + Max_Period - N + I) := E (I);
                  end loop;
                  --  The pre-filter on the overlap for the next frame.
                  Comb_Filter
                    (E, 0, D.Mem, Cb + Out_M + Max_Period, False,
                     D.Postfilter_Period, D.Postfilter_Period, Overlap, -D.Postfilter_Gain, -D.Postfilter_Gain,
                     D.Postfilter_Tapset, D.Postfilter_Tapset, 0);
                  for I in 0 .. Overlap - 1 loop
                     D.Mem (Cb + Out_M + Max_Period + I) := E (I);
                  end loop;
               end;
            end loop;
         end;
      end if;
      Deemphasis (D, PCM, N, Synth);
      D.Loss_Count := D.Loss_Count + 1;
   end Conceal;

   ------------------------------------------------------------------
   --  Decoding
   ------------------------------------------------------------------

   procedure Tf_Decode
     (Start, Stop : Natural; Transient : Boolean; Tf_Res : out Band_Integers; LM : Natural;
      Dec : in out Ranges.Decoder)
   is
      Budget     : Integer := Ranges.Storage (Dec) * 8;
      Tell       : Integer := Ranges.Tell (Dec);
      Tr         : constant Natural := (if Transient then 1 else 0);
      Log_P      : Natural := (if Transient then 2 else 4);
      Select_Rsv : constant Boolean := LM > 0 and then Tell + Log_P + 1 <= Budget;
      Changed    : Natural := 0;
      Curr       : Natural := 0;
      Tf_Select  : Natural := 0;
   begin
      Tf_Res := [others => 0];
      if Select_Rsv then
         Budget := Budget - 1;
      end if;
      for I in Start .. Stop - 1 loop
         if Tell + Log_P <= Budget then
            if Ranges.Bit_Log_P (Dec, Log_P) then
               Curr := 1 - Curr;
            end if;
            Tell := Ranges.Tell (Dec);
            Changed := Natural'Max (Changed, Curr);
         end if;
         Tf_Res (I) := Curr;
         Log_P := (if Transient then 4 else 5);
      end loop;
      if Select_Rsv
        and then Tf_Select_Table (LM, 4 * Tr + Changed) /= Tf_Select_Table (LM, 4 * Tr + 2 + Changed)
      then
         Tf_Select := (if Ranges.Bit_Log_P (Dec, 1) then 1 else 0);
      end if;
      for I in Start .. Stop - 1 loop
         Tf_Res (I) := Tf_Select_Table (LM, 4 * Tr + 2 * Tf_Select + Tf_Res (I));
      end loop;
   end Tf_Decode;

   procedure Decode
     (D          : in out Decoder;
      Dec        : in out Ranges.Decoder;
      Length     : Natural;
      PCM        : out Float_Array;
      Frame_Size : Positive;
      Valid      : out Boolean)
   is
      CC       : constant Positive := D.CC;
      C        : constant Positive := D.Stream_Channels;
      LM       : Natural := 0;
      M, N     : Natural;
      Eff_End  : constant Natural := Natural'Min (D.Stop, Bands);
      X        : Spectrum := [others => 0.0];
      Freq     : Spectrum;
      Amp      : Energies;
      Total_Bits : Integer;
      Tell     : Integer;
      Silence  : Boolean;
      Postfilter_Gain   : Float := 0.0;
      Postfilter_Pitch  : Natural := 0;
      Postfilter_Tapset : Natural := 0;
      Transient : Boolean := False;
      Short_Blocks : Natural;
      Intra    : Boolean;
      Tf_Res   : Band_Integers;
      Spread   : Natural := 2;
      Cap, Offsets, Pulses, Fine_Quant, Fine_Priority : Band_Integers := [others => 0];
      Dynalloc_Log_P : Natural := 6;
      Alloc_Trim : Natural;
      Bits     : Integer;
      Anti_Collapse_Rsv : Natural;
      Anti_Collapse_On  : Boolean := False;
      Intensity : Natural;
      Dual_Stereo : Boolean;
      Balance  : Integer;
      Coded_Bands : Natural;
      Collapse_Masks : Collapse_Array;
   begin
      Valid := True;
      if Length <= 1 then
         Conceal (D, PCM, Frame_Size);
         return;
      end if;
      while Short_Size * 2 ** LM /= Frame_Size loop
         LM := LM + 1;
      end loop;
      M := 2 ** LM;
      N := M * Short_Size;
      if C = 1 then
         for I in 0 .. Bands - 1 loop
            D.Old_Band_E (I) := Float'Max (D.Old_Band_E (I), D.Old_Band_E (Bands + I));
         end loop;
      end if;
      Total_Bits := Length * 8;
      Tell := Ranges.Tell (Dec);
      if Tell >= Total_Bits then
         Silence := True;
      elsif Tell = 1 then
         Silence := Ranges.Bit_Log_P (Dec, 15);
      else
         Silence := False;
      end if;
      if Silence then
         Tell := Length * 8;
         Ranges.Skip_Bits (Dec, Integer'Max (0, Tell - Ranges.Tell (Dec)));
      end if;
      if D.Start = 0 and then Tell + 16 <= Total_Bits then
         if Ranges.Bit_Log_P (Dec, 1) then
            declare
               Octave : constant Natural := Natural (Ranges.Uniform (Dec, 6));
               Qg     : Natural;
            begin
               Postfilter_Pitch := 16 * 2 ** Octave + Natural (Ranges.Raw_Bits (Dec, 4 + Octave)) - 1;
               Qg := Natural (Ranges.Raw_Bits (Dec, 3));
               if Ranges.Tell (Dec) + 2 <= Total_Bits then
                  Postfilter_Tapset := Ranges.ICDF (Dec, Tapset_ICDF, 2);
               end if;
               Postfilter_Gain := 0.093_75 * Float (Qg + 1);
            end;
         end if;
         Tell := Ranges.Tell (Dec);
      end if;
      if LM > 0 and then Tell + 3 <= Total_Bits then
         Transient := Ranges.Bit_Log_P (Dec, 3);
         Tell := Ranges.Tell (Dec);
      end if;
      Short_Blocks := (if Transient then M else 0);
      Intra := (if Tell + 3 <= Total_Bits then Ranges.Bit_Log_P (Dec, 3) else False);
      Unquant_Coarse_Energy (D.Start, D.Stop, D.Old_Band_E, Intra, Dec, C, LM);
      Tf_Decode (D.Start, D.Stop, Transient, Tf_Res, LM, Dec);
      Tell := Ranges.Tell (Dec);
      if Tell + 4 <= Total_Bits then
         Spread := Ranges.ICDF (Dec, Spread_ICDF, 5);
      end if;
      Init_Caps (Cap, LM, C);
      Total_Bits := Total_Bits * 2 ** Bit_Res;
      Tell := Ranges.Tell_Frac (Dec);
      for I in D.Start .. D.Stop - 1 loop
         declare
            Width  : constant Natural := C * (E_Bands (I + 1) - E_Bands (I)) * 2 ** LM;
            Quanta : constant Natural := Natural'Min (Width * 2 ** Bit_Res, Natural'Max (6 * 2 ** Bit_Res, Width));
            Loop_Log_P : Natural := Dynalloc_Log_P;
            Boost  : Natural := 0;
         begin
            while Tell + Loop_Log_P * 2 ** Bit_Res < Total_Bits and then Boost < Cap (I) loop
               declare
                  Flag : constant Boolean := Ranges.Bit_Log_P (Dec, Loop_Log_P);
               begin
                  Tell := Ranges.Tell_Frac (Dec);
                  exit when not Flag;
                  Boost := Boost + Quanta;
                  Total_Bits := Total_Bits - Quanta;
                  Loop_Log_P := 1;
               end;
            end loop;
            Offsets (I) := Boost;
            if Boost > 0 then
               Dynalloc_Log_P := Natural'Max (2, Dynalloc_Log_P - 1);
            end if;
         end;
      end loop;
      Alloc_Trim := (if Tell + 6 * 2 ** Bit_Res <= Total_Bits then Ranges.ICDF (Dec, Trim_ICDF, 7) else 5);
      Bits := Length * 8 * 2 ** Bit_Res - Ranges.Tell_Frac (Dec) - 1;
      Anti_Collapse_Rsv :=
        (if Transient and then LM >= 2 and then Bits >= (LM + 2) * 2 ** Bit_Res then 2 ** Bit_Res else 0);
      Bits := Bits - Anti_Collapse_Rsv;
      Compute_Allocation
        (D.Start, D.Stop, Offsets, Cap, Alloc_Trim, Intensity, Dual_Stereo, Bits, Balance, Pulses, Fine_Quant,
         Fine_Priority, C, LM, Dec, Coded_Bands);
      Unquant_Fine_Energy (D.Start, D.Stop, D.Old_Band_E, Fine_Quant, Dec, C);
      Quant_All_Bands
        (D.Start, D.Stop, X, C, Collapse_Masks, Pulses, Short_Blocks > 0, Spread, Dual_Stereo, Intensity, Tf_Res,
         Length * 8 * 2 ** Bit_Res - Anti_Collapse_Rsv, Balance, Dec, LM, Coded_Bands, D.Rng, D.Disable_Inv);
      if Anti_Collapse_Rsv > 0 then
         Anti_Collapse_On := Ranges.Raw_Bits (Dec, 1) = 1;
      end if;
      Unquant_Energy_Finalise
        (D.Start, D.Stop, D.Old_Band_E, Fine_Quant, Fine_Priority, Length * 8 - Ranges.Tell (Dec), Dec, C);
      if Anti_Collapse_On then
         Anti_Collapse
           (X, Collapse_Masks, LM, C, D.Start, D.Stop, D.Old_Band_E, D.Old_Log_E, D.Old_Log_E2, Pulses, D.Rng);
      end if;
      Log2_Amp (D.Start, D.Stop, Amp, D.Old_Band_E, C);
      if Silence then
         Amp := [others => 0.0];
         D.Old_Band_E := [others => -28.0];
      end if;
      --  Synthesis.
      Denormalise_Bands (X, Freq, Amp, Eff_End, C, M);
      for Ch in 0 .. CC - 1 loop
         declare
            Cb : constant Natural := Channel_Base (Ch);
         begin
            D.Mem (Cb .. Cb + Buffer_Size - N - 1) := D.Mem (Cb + N .. Cb + Buffer_Size - 1);
         end;
      end loop;
      for Ch in 0 .. C - 1 loop
         for I in 0 .. M * E_Bands (D.Start) - 1 loop
            Freq (Ch * N + I) := 0.0;
         end loop;
         for I in M * E_Bands (Eff_End) .. N - 1 loop
            Freq (Ch * N + I) := 0.0;
         end loop;
      end loop;
      if CC = 2 and then C = 1 then
         Freq (N .. 2 * N - 1) := Freq (0 .. N - 1);
      elsif CC = 1 and then C = 2 then
         for I in 0 .. N - 1 loop
            Freq (I) := 0.5 * (Freq (I) + Freq (N + I));
         end loop;
      end if;
      Inverse_MDCTs (D, Short_Blocks, Freq, LM, Buffer_Size - N, CC);
      for Ch in 0 .. CC - 1 loop
         declare
            Syn : constant Natural := Channel_Base (Ch) + Buffer_Size - N;
         begin
            D.Postfilter_Period := Natural'Max (D.Postfilter_Period, Min_Period);
            D.Postfilter_Period_Old := Natural'Max (D.Postfilter_Period_Old, Min_Period);
            Comb_Filter
              (D.Mem, Syn, No_Source, 0, True, D.Postfilter_Period_Old, D.Postfilter_Period, Short_Size,
               D.Postfilter_Gain_Old, D.Postfilter_Gain, D.Postfilter_Tapset_Old, D.Postfilter_Tapset, Overlap);
            if LM /= 0 then
               Comb_Filter
                 (D.Mem, Syn + Short_Size, No_Source, 0, True, D.Postfilter_Period, Postfilter_Pitch,
                  N - Short_Size, D.Postfilter_Gain, Postfilter_Gain, D.Postfilter_Tapset, Postfilter_Tapset,
                  Overlap);
            end if;
         end;
      end loop;
      D.Postfilter_Period_Old := D.Postfilter_Period;
      D.Postfilter_Gain_Old := D.Postfilter_Gain;
      D.Postfilter_Tapset_Old := D.Postfilter_Tapset;
      D.Postfilter_Period := Postfilter_Pitch;
      D.Postfilter_Gain := Postfilter_Gain;
      D.Postfilter_Tapset := Postfilter_Tapset;
      if LM /= 0 then
         D.Postfilter_Period_Old := D.Postfilter_Period;
         D.Postfilter_Gain_Old := D.Postfilter_Gain;
         D.Postfilter_Tapset_Old := D.Postfilter_Tapset;
      end if;
      if C = 1 then
         D.Old_Band_E (Bands .. 2 * Bands - 1) := D.Old_Band_E (0 .. Bands - 1);
      end if;
      if not Transient then
         D.Old_Log_E2 := D.Old_Log_E;
         D.Old_Log_E := D.Old_Band_E;
         for I in Energies'Range loop
            D.Background_Log_E (I) := Float'Min (D.Background_Log_E (I) + Float (M) * 0.001, D.Old_Band_E (I));
         end loop;
      else
         for I in Energies'Range loop
            D.Old_Log_E (I) := Float'Min (D.Old_Log_E (I), D.Old_Band_E (I));
         end loop;
      end if;
      for Ch in 0 .. 1 loop
         for I in 0 .. D.Start - 1 loop
            D.Old_Band_E (Ch * Bands + I) := 0.0;
            D.Old_Log_E (Ch * Bands + I) := -28.0;
            D.Old_Log_E2 (Ch * Bands + I) := -28.0;
         end loop;
         for I in D.Stop .. Bands - 1 loop
            D.Old_Band_E (Ch * Bands + I) := 0.0;
            D.Old_Log_E (Ch * Bands + I) := -28.0;
            D.Old_Log_E2 (Ch * Bands + I) := -28.0;
         end loop;
      end loop;
      D.Rng := Ranges.Final_Range (Dec);
      Deemphasis (D, PCM, N, Buffer_Size - N);
      D.Loss_Count := 0;
      if Ranges.Tell (Dec) > 8 * Length then
         Valid := False;
      end if;
      if Ranges.Error (Dec) then
         D.Error := True;
      end if;
   end Decode;

   procedure Decode
     (D          : in out Decoder;
      Data       : Byte_Array;
      PCM        : out Float_Array;
      Frame_Size : Positive;
      Valid      : out Boolean)
   is
      Dec : Ranges.Decoder;
   begin
      if Data'Length <= 1 then
         Valid := True;
         Conceal (D, PCM, Frame_Size);
         return;
      end if;
      Ranges.Start (Dec, Data);
      Decode (D, Dec, Data'Length, PCM, Frame_Size, Valid);
   end Decode;

end Audiolib.Internal.Opus.CELT;
