with Audiolib.Internal.Opus.SILK_Tables;

package body Audiolib.Internal.Opus.SILK is

   package T renames SILK_Tables;

   type Coding_Kind is (Independently, Independently_No_LTP_Scaling, Conditionally);

   Voiced   : constant := 2;
   Inactive : constant := 0;

   type Control is record
      Pitch_L       : Int_32_Array (0 .. Max_Subframes - 1) := [others => 0];
      Gains_Q16     : Int_32_Array (0 .. Max_Subframes - 1) := [others => 0];
      Pred_Coef_Q12 : Int_32_Array (0 .. 2 * Max_LPC_Order - 1) := [others => 0];
      LTP_Coef_Q14  : Int_32_Array (0 .. LTP_Order * Max_Subframes - 1) := [others => 0];
      LTP_Scale_Q14 : Int_32 := 0;
   end record;

   subtype Frame_Buffer is Int_32_Array (0 .. Max_Frame_Length + 1);

   Gain_Offset    : constant := (2 * 128) / 6 + 16 * 128;
   Inv_Scale_Q16  : constant := (65_536 * (((88 - 2) * 128) / 6)) / (64 - 1);
   Bwe_After_Loss : constant := 63_570;

   --  A symbol coded with the inverse CDF starting at First in Table.
   function Symbol (Dec : in out Ranges.Decoder; Table : Ranges.Unsigned_8_Array; First : Natural := 0)
     return Int_32
   is (Int_32 (Ranges.ICDF (Dec, Table (Table'First + First .. Table'Last), 8)));

   --  The NLSF codebooks (silk_NLSF_CB_NB_MB and silk_NLSF_CB_WB).
   function Wideband (Ch : Channel_State) return Boolean is (Ch.Fs_kHz = 16);

   function CB1_NLSF_Q8 (WB : Boolean; I : Natural) return Int_32 is
     (Int_32 (if WB then T.NLSF_CB1_WB_Q8 (I) else T.NLSF_CB1_NB_MB_Q8 (I)));

   function CB_Select (WB : Boolean; I : Natural) return Int_32 is
     (Int_32 (if WB then T.NLSF_CB2_SELECT_WB (I) else T.NLSF_CB2_SELECT_NB_MB (I)));

   function CB_Pred_Q8 (WB : Boolean; I : Natural) return Int_32 is
     (Int_32 (if WB then T.NLSF_PRED_WB_Q8 (I) else T.NLSF_PRED_NB_MB_Q8 (I)));

   function CB_Delta_Min (WB : Boolean; I : Natural) return Int_32 is
     (if WB then T.NLSF_DELTA_MIN_WB_Q15 (I) else T.NLSF_DELTA_MIN_NB_MB_Q15 (I));

   function CB_Order (WB : Boolean) return Natural is (if WB then 16 else 10);

   function CB_Step_Q16 (WB : Boolean) return Int_32 is (if WB then 9_830 else 11_796);

   ---------------------------------------------------------------------------------------------------------------
   --  Resampler (silk/resampler.c, resampler_private_IIR_FIR.c with RFC 8251 §5, resampler_private_up2_HQ.c)
   ---------------------------------------------------------------------------------------------------------------

   procedure Resampler_Init (R : out Resampler_State; Fs_In_Hz : Positive) is
      Ratio : Int_32;
   begin
      R := (others => <>);
      R.Input_Delay := (case Fs_In_Hz is when 8_000 => 0, when 12_000 => 4, when others => 7);
      R.Fs_In_kHz := Fs_In_Hz / 1_000;
      R.Batch_Size := R.Fs_In_kHz * 10;
      Ratio := LShift (LShift (Fs_In_Hz, 15) / 48_000, 2);
      while SMULWW (Ratio, 48_000) < LShift (Fs_In_Hz, 1) loop
         Ratio := Ratio + 1;
      end loop;
      R.Inv_Ratio := Ratio;
   end Resampler_Init;

   procedure Up2_HQ
     (S         : in out Int_32_Array;
      Output    : in out Int_32_Array;
      Out_First : Natural;
      Input     : Int_32_Array;
      In_First  : Natural;
      Length    : Natural)
   is
      C0 : T.Integer_Table renames T.Resampler_Up2_Hq_0;
      C1 : T.Integer_Table renames T.Resampler_Up2_Hq_1;
      In_32, Out_1, Out_2, Y, X : Int_32;
   begin
      for K in 0 .. Length - 1 loop
         In_32 := LShift (Input (In_First + K), 10);

         Y := In_32 - S (S'First);
         X := SMULWB (Y, C0 (0));
         Out_1 := S (S'First) + X;
         S (S'First) := In_32 + X;
         Y := Out_1 - S (S'First + 1);
         X := SMULWB (Y, C0 (1));
         Out_2 := S (S'First + 1) + X;
         S (S'First + 1) := Out_1 + X;
         Y := Out_2 - S (S'First + 2);
         X := SMLAWB (Y, Y, C0 (2));
         Out_1 := S (S'First + 2) + X;
         S (S'First + 2) := Out_2 + X;
         Output (Out_First + 2 * K) := Sat_16 (Long_Long_Integer (RShift_Round (Out_1, 10)));

         Y := In_32 - S (S'First + 3);
         X := SMULWB (Y, C1 (0));
         Out_1 := S (S'First + 3) + X;
         S (S'First + 3) := In_32 + X;
         Y := Out_1 - S (S'First + 4);
         X := SMULWB (Y, C1 (1));
         Out_2 := S (S'First + 4) + X;
         S (S'First + 4) := Out_1 + X;
         Y := Out_2 - S (S'First + 5);
         X := SMLAWB (Y, Y, C1 (2));
         Out_1 := S (S'First + 5) + X;
         S (S'First + 5) := Out_2 + X;
         Output (Out_First + 2 * K + 1) := Sat_16 (Long_Long_Integer (RShift_Round (Out_1, 10)));
      end loop;
   end Up2_HQ;

   procedure IIR_FIR
     (R        : in out Resampler_State;
      Output   : in out Int_32_Array;
      Position : in out Natural;
      Input    : Int_32_Array;
      In_First : Natural;
      In_Count : Natural)
   is
      F         : T.Integer_Table renames T.Resampler_Frac_FIR_12;
      Buffer    : Int_32_Array (0 .. 2 * 480 + FIR_Order - 1) := [others => 0];
      First     : Natural := In_First;
      Remaining : Natural := In_Count;
      Count     : Natural;
      Max_Index : Int_32;
      Index     : Int_32;
      Table_Ix  : Natural;
      P         : Natural;
      Result    : Int_32;
   begin
      Buffer (0 .. FIR_Order - 1) := R.FIR;
      loop
         Count := Natural'Min (Remaining, R.Batch_Size);
         Up2_HQ (R.IIR, Buffer, FIR_Order, Input, First, Count);
         Max_Index := LShift (Count, 17);
         Index := 0;
         while Index < Max_Index loop
            Table_Ix := Natural (SMULWB (Index mod 65_536, 12));
            P := Natural (Index / 65_536);
            Result := SMULBB (Buffer (P), F (4 * Table_Ix));
            Result := SMLABB (Result, Buffer (P + 1), F (4 * Table_Ix + 1));
            Result := SMLABB (Result, Buffer (P + 2), F (4 * Table_Ix + 2));
            Result := SMLABB (Result, Buffer (P + 3), F (4 * Table_Ix + 3));
            Result := SMLABB (Result, Buffer (P + 4), F (4 * (11 - Table_Ix) + 3));
            Result := SMLABB (Result, Buffer (P + 5), F (4 * (11 - Table_Ix) + 2));
            Result := SMLABB (Result, Buffer (P + 6), F (4 * (11 - Table_Ix) + 1));
            Result := SMLABB (Result, Buffer (P + 7), F (4 * (11 - Table_Ix)));
            Output (Position) := Sat_16 (Long_Long_Integer (RShift_Round (Result, 15)));
            Position := Position + 1;
            Index := Index + R.Inv_Ratio;
         end loop;
         First := First + Count;
         Remaining := Remaining - Count;
         exit when Remaining = 0;
         Buffer (0 .. FIR_Order - 1) := Buffer (2 * Count .. 2 * Count + FIR_Order - 1);
      end loop;
      R.FIR := Buffer (2 * Count .. 2 * Count + FIR_Order - 1);
   end IIR_FIR;

   procedure Resample
     (R        : in out Resampler_State;
      Output   : in out Int_32_Array;
      Input    : Int_32_Array;
      In_First : Natural;
      In_Count : Natural)
   is
      Head     : constant Natural := R.Fs_In_kHz - R.Input_Delay;
      Delayed  : Int_32_Array (0 .. 47);
      Position : Natural := Output'First;
   begin
      R.Delay_Buffer (R.Input_Delay .. R.Fs_In_kHz - 1) := Input (In_First .. In_First + Head - 1);
      Delayed := R.Delay_Buffer;
      IIR_FIR (R, Output, Position, Delayed, 0, R.Fs_In_kHz);
      Position := Output'First + 48;
      IIR_FIR (R, Output, Position, Input, In_First + Head, In_Count - R.Fs_In_kHz);
      R.Delay_Buffer (0 .. R.Input_Delay - 1) :=
        Input (In_First + In_Count - R.Input_Delay .. In_First + In_Count - 1);
   end Resample;

   ---------------------------------------------------------------------------------------------------------------
   --  State set-up (init_decoder.c, decoder_set_fs.c, CNG.c and PLC.c resets)
   ---------------------------------------------------------------------------------------------------------------

   procedure CNG_Reset (Ch : in out Channel_State) is
      Step        : constant Int_32 := Int_16_Max / (Ch.LPC_Order + 1);
      Accumulated : Int_32 := 0;
   begin
      for I in 0 .. Ch.LPC_Order - 1 loop
         Accumulated := Accumulated + Step;
         Ch.CNG.Smth_NLSF_Q15 (I) := Accumulated;
      end loop;
      Ch.CNG.Smth_Gain_Q16 := 0;
      Ch.CNG.Rand_Seed := 3_176_576;
   end CNG_Reset;

   procedure PLC_Reset (Ch : in out Channel_State) is
   begin
      Ch.PLC.Pitch_L_Q8 := LShift (Ch.Frame_Length, 7);
      Ch.PLC.Prev_Gain_Q16 := [others => 65_536];
      Ch.PLC.Subframe_Length := 20;
      Ch.PLC.Subframes := 2;
   end PLC_Reset;

   procedure Init_Channel (Ch : out Channel_State) is
   begin
      Ch := (others => <>);
      Ch.First_Frame_After_Reset := True;
      Ch.Prev_Gain_Q16 := 65_536;
      CNG_Reset (Ch);
      PLC_Reset (Ch);
   end Init_Channel;

   procedure Set_Fs (Ch : in out Channel_State; Fs_kHz : Positive) is
      Frame_Length : Natural;
   begin
      Ch.Subframe_Length := 5 * Fs_kHz;
      Frame_Length := Ch.Subframes * Ch.Subframe_Length;
      if Ch.Fs_kHz /= Fs_kHz or else Ch.Fs_API_Hz /= 48_000 then
         Resampler_Init (Ch.Resampler, Fs_kHz * 1_000);
         Ch.Fs_API_Hz := 48_000;
      end if;
      if Ch.Fs_kHz /= Fs_kHz or else Frame_Length /= Ch.Frame_Length then
         if Ch.Fs_kHz /= Fs_kHz then
            Ch.LTP_Memory_Length := 20 * Fs_kHz;
            Ch.LPC_Order := (if Fs_kHz = 16 then 16 else 10);
            Ch.First_Frame_After_Reset := True;
            Ch.Lag_Prev := 100;
            Ch.Last_Gain_Index := 10;
            Ch.Prev_Signal_Type := Inactive;
            Ch.Out_Buffer := [others => 0];
            Ch.LPC_State_Q14 := [others => 0];
         end if;
         Ch.Fs_kHz := Fs_kHz;
         Ch.Frame_Length := Frame_Length;
      end if;
   end Set_Fs;

   procedure Initialize (D : out Decoder) is
   begin
      D := (others => <>);
      for N in D.Channels'Range loop
         Init_Channel (D.Channels (N));
      end loop;
      D.Stereo := (others => <>);
      D.Prev_Decode_Only_Middle := False;
   end Initialize;

   ---------------------------------------------------------------------------------------------------------------
   --  Entropy decoding (decode_indices.c, decode_pulses.c, shell_coder.c, code_signs.c, NLSF_unpack.c)
   ---------------------------------------------------------------------------------------------------------------

   procedure NLSF_Unpack
     (EC_Index  : out Int_32_Array;
      Pred_Q8   : out Int_32_Array;
      WB        : Boolean;
      CB1_Index : Natural)
   is
      Order : constant Natural := CB_Order (WB);
      Entry_Value : Int_32;
   begin
      EC_Index := [others => 0];
      Pred_Q8 := [others => 0];
      for I in 0 .. Order / 2 - 1 loop
         Entry_Value := CB_Select (WB, CB1_Index * Order / 2 + I);
         EC_Index (2 * I) := ((Entry_Value / 2) mod 8) * 9;
         Pred_Q8 (2 * I) := CB_Pred_Q8 (WB, 2 * I + Natural (Entry_Value mod 2) * (Order - 1));
         EC_Index (2 * I + 1) := ((Entry_Value / 32) mod 8) * 9;
         Pred_Q8 (2 * I + 1) := CB_Pred_Q8 (WB, 2 * I + Natural ((Entry_Value / 16) mod 2) * (Order - 1) + 1);
      end loop;
   end NLSF_Unpack;

   procedure Decode_Indices
     (Ch          : in out Channel_State;
      Dec         : in out Ranges.Decoder;
      Frame_Index : Natural;
      Decode_LBRR : Boolean;
      Coding      : Coding_Kind)
   is
      Ix       : Int_32;
      WB       : constant Boolean := Wideband (Ch);
      EC_Index : Int_32_Array (0 .. Max_LPC_Order - 1);
      Pred_Q8  : Int_32_Array (0 .. Max_LPC_Order - 1);
      Absolute : Boolean;
      Delta_Ix : Int_32;
   begin
      if Decode_LBRR or else Ch.VAD_Flags (Frame_Index) then
         Ix := Symbol (Dec, T.Type_Offset_VAD_ICDF) + 2;
      else
         Ix := Symbol (Dec, T.Type_Offset_No_VAD_ICDF);
      end if;
      Ch.Indices.Signal_Type := Ix / 2;
      Ch.Indices.Quant_Offset := Ix mod 2;

      if Coding = Conditionally then
         Ch.Indices.Gains (0) := Symbol (Dec, T.Delta_Gain_ICDF);
      else
         Ch.Indices.Gains (0) := Symbol (Dec, T.Gain_ICDF, 8 * Natural (Ch.Indices.Signal_Type)) * 8;
         Ch.Indices.Gains (0) := Ch.Indices.Gains (0) + Symbol (Dec, T.Uniform8_ICDF);
      end if;
      for I in 1 .. Ch.Subframes - 1 loop
         Ch.Indices.Gains (I) := Symbol (Dec, T.Delta_Gain_ICDF);
      end loop;

      Ch.Indices.NLSF (0) :=
        Symbol (Dec, (if WB then T.NLSF_CB1_ICDF_WB else T.NLSF_CB1_ICDF_NB_MB),
                Natural (Ch.Indices.Signal_Type / 2) * 32);
      NLSF_Unpack (EC_Index, Pred_Q8, WB, Natural (Ch.Indices.NLSF (0)));
      for I in 0 .. CB_Order (WB) - 1 loop
         Ix := Symbol (Dec, (if WB then T.NLSF_CB2_ICDF_WB else T.NLSF_CB2_ICDF_NB_MB), Natural (EC_Index (I)));
         if Ix = 0 then
            Ix := Ix - Symbol (Dec, T.NLSF_EXT_ICDF);
         elsif Ix = 8 then
            Ix := Ix + Symbol (Dec, T.NLSF_EXT_ICDF);
         end if;
         Ch.Indices.NLSF (I + 1) := Ix - 4;
      end loop;

      if Ch.Subframes = Max_Subframes then
         Ch.Indices.NLSF_Interp_Q2 := Symbol (Dec, T.NLSF_Interpolation_Factor_ICDF);
      else
         Ch.Indices.NLSF_Interp_Q2 := 4;
      end if;

      if Ch.Indices.Signal_Type = Voiced then
         Absolute := True;
         if Coding = Conditionally and then Ch.EC_Prev_Signal_Type = Voiced then
            Delta_Ix := Symbol (Dec, T.Pitch_Delta_ICDF);
            if Delta_Ix > 0 then
               Delta_Ix := Delta_Ix - 9;
               Ch.Indices.Lag := To_16 (Long_Long_Integer (Ch.EC_Prev_Lag_Index + Delta_Ix));
               Absolute := False;
            end if;
         end if;
         if Absolute then
            Ch.Indices.Lag := Symbol (Dec, T.Pitch_Lag_ICDF) * (Ch.Fs_kHz / 2);
            Ch.Indices.Lag := Ch.Indices.Lag
              + Symbol (Dec, (case Ch.Fs_kHz is
                                 when 16     => T.Uniform8_ICDF,
                                 when 12     => T.Uniform6_ICDF,
                                 when others => T.Uniform4_ICDF));
         end if;
         Ch.EC_Prev_Lag_Index := Ch.Indices.Lag;

         if Ch.Fs_kHz = 8 then
            Ch.Indices.Contour :=
              Symbol (Dec, (if Ch.Subframes = Max_Subframes then T.Pitch_Contour_NB_ICDF
                            else T.Pitch_Contour_10_Ms_NB_ICDF));
         else
            Ch.Indices.Contour :=
              Symbol (Dec, (if Ch.Subframes = Max_Subframes then T.Pitch_Contour_ICDF
                            else T.Pitch_Contour_10_Ms_ICDF));
         end if;

         Ch.Indices.PER := Symbol (Dec, T.LTP_Per_Index_ICDF);
         for K in 0 .. Ch.Subframes - 1 loop
            Ch.Indices.LTP (K) :=
              Symbol (Dec, (case Ch.Indices.PER is
                               when 0      => T.LTP_Gain_ICDF_0,
                               when 1      => T.LTP_Gain_ICDF_1,
                               when others => T.LTP_Gain_ICDF_2));
         end loop;

         if Coding = Independently then
            Ch.Indices.LTP_Scale := Symbol (Dec, T.LTPscale_ICDF);
         else
            Ch.Indices.LTP_Scale := 0;
         end if;
      end if;
      Ch.EC_Prev_Signal_Type := Ch.Indices.Signal_Type;

      Ch.Indices.Seed := Symbol (Dec, T.Uniform4_ICDF);
   end Decode_Indices;

   procedure Shell_Decode (Pulses : in out Int_32_Array; First : Natural; Dec : in out Ranges.Decoder;
                           Pulses_4 : Int_32)
   is
      Pulses_3 : Int_32_Array (0 .. 1);
      Pulses_2 : Int_32_Array (0 .. 3);
      Pulses_1 : Int_32_Array (0 .. 7);

      procedure Split (Child_1, Child_2 : out Int_32; P : Int_32; Table : Ranges.Unsigned_8_Array) is
      begin
         if P > 0 then
            Child_1 := Symbol (Dec, Table, Natural (T.Shell_Code_Table_Offsets (Natural (P))));
            Child_2 := P - Child_1;
         else
            Child_1 := 0;
            Child_2 := 0;
         end if;
      end Split;
   begin
      Split (Pulses_3 (0), Pulses_3 (1), Pulses_4, T.Shell_Code_Table3);
      Split (Pulses_2 (0), Pulses_2 (1), Pulses_3 (0), T.Shell_Code_Table2);
      Split (Pulses_1 (0), Pulses_1 (1), Pulses_2 (0), T.Shell_Code_Table1);
      Split (Pulses (First), Pulses (First + 1), Pulses_1 (0), T.Shell_Code_Table0);
      Split (Pulses (First + 2), Pulses (First + 3), Pulses_1 (1), T.Shell_Code_Table0);
      Split (Pulses_1 (2), Pulses_1 (3), Pulses_2 (1), T.Shell_Code_Table1);
      Split (Pulses (First + 4), Pulses (First + 5), Pulses_1 (2), T.Shell_Code_Table0);
      Split (Pulses (First + 6), Pulses (First + 7), Pulses_1 (3), T.Shell_Code_Table0);
      Split (Pulses_2 (2), Pulses_2 (3), Pulses_3 (1), T.Shell_Code_Table2);
      Split (Pulses_1 (4), Pulses_1 (5), Pulses_2 (2), T.Shell_Code_Table1);
      Split (Pulses (First + 8), Pulses (First + 9), Pulses_1 (4), T.Shell_Code_Table0);
      Split (Pulses (First + 10), Pulses (First + 11), Pulses_1 (5), T.Shell_Code_Table0);
      Split (Pulses_1 (6), Pulses_1 (7), Pulses_2 (3), T.Shell_Code_Table1);
      Split (Pulses (First + 12), Pulses (First + 13), Pulses_1 (6), T.Shell_Code_Table0);
      Split (Pulses (First + 14), Pulses (First + 15), Pulses_1 (7), T.Shell_Code_Table0);
   end Shell_Decode;

   procedure Decode_Pulses
     (Dec          : in out Ranges.Decoder;
      Pulses       : out Int_32_Array;
      Signal_Type  : Int_32;
      Quant_Offset : Int_32;
      Frame_Length : Natural)
   is
      Rate_Level : Int_32;
      Blocks     : Natural := Frame_Length / 16;
      Sums       : Int_32_Array (0 .. Max_Frame_Length / 16);
      Shifts     : Int_32_Array (0 .. Max_Frame_Length / 16);
      Value      : Int_32;
      Sign_Base  : Natural;
      Sign_Table : Ranges.Unsigned_8_Array (0 .. 1);
   begin
      Pulses := [others => 0];
      Rate_Level := Symbol (Dec, T.Rate_Levels_ICDF, 9 * Natural (Signal_Type / 2));
      if Blocks * 16 < Frame_Length then
         Blocks := Blocks + 1;
      end if;

      for I in 0 .. Blocks - 1 loop
         Shifts (I) := 0;
         Sums (I) := Symbol (Dec, T.Pulses_Per_Block_ICDF, 18 * Natural (Rate_Level));
         while Sums (I) = 17 loop
            Shifts (I) := Shifts (I) + 1;
            Sums (I) := Symbol (Dec, T.Pulses_Per_Block_ICDF, 18 * 9 + (if Shifts (I) = 10 then 1 else 0));
         end loop;
      end loop;

      for I in 0 .. Blocks - 1 loop
         if Sums (I) > 0 then
            Shell_Decode (Pulses, 16 * I, Dec, Sums (I));
         end if;
      end loop;

      for I in 0 .. Blocks - 1 loop
         if Shifts (I) > 0 then
            for K in 0 .. 15 loop
               Value := Pulses (16 * I + K);
               for J in 1 .. Shifts (I) loop
                  Value := Value * 2 + Symbol (Dec, T.Lsb_ICDF);
               end loop;
               Pulses (16 * I + K) := Value;
            end loop;
            Sums (I) := Int_32 (Long_Long_Integer (Sums (I)) mod 2 ** 5 + Long_Long_Integer (Shifts (I)) * 32);
         end if;
      end loop;

      --  silk_decode_signs.
      Sign_Base := 7 * Natural (Quant_Offset + 2 * Signal_Type);
      Sign_Table (1) := 0;
      for I in 0 .. (Frame_Length + 8) / 16 - 1 loop
         if Sums (I) > 0 then
            Sign_Table (0) := T.Sign_ICDF (Sign_Base + Natural (Int_32'Min (Sums (I) mod 32, 6)));
            for J in 0 .. 15 loop
               if Pulses (16 * I + J) > 0 then
                  Pulses (16 * I + J) :=
                    Pulses (16 * I + J) * (2 * Int_32 (Ranges.ICDF (Dec, Sign_Table, 8)) - 1);
               end if;
            end loop;
         end if;
      end loop;
   end Decode_Pulses;

   ---------------------------------------------------------------------------------------------------------------
   --  Parameter decoding (gain_quant.c, NLSF_decode.c, NLSF_stabilize.c with RFC 8251 §7, NLSF2A.c,
   --  LPC_inv_pred_gain.c with RFC 8251 §6, bwexpander.c, bwexpander_32.c, decode_pitch.c,
   --  decode_parameters.c)
   ---------------------------------------------------------------------------------------------------------------

   procedure Gains_Dequant
     (Gains       : out Int_32_Array;
      Indices     : Int_32_Array;
      Prev_Index  : in out Int_32;
      Conditional : Boolean;
      Subframes   : Natural)
   is
      Value     : Int_32;
      Threshold : Int_32;
   begin
      Gains := [others => 0];
      for K in 0 .. Subframes - 1 loop
         if K = 0 and then not Conditional then
            Prev_Index := Int_32'Max (Indices (K), Prev_Index - 16);
         else
            Value := Indices (K) - 4;
            Threshold := 2 * 36 - 64 + Prev_Index;
            if Value > Threshold then
               Prev_Index := Prev_Index + LShift (Value, 1) - Threshold;
            else
               Prev_Index := Prev_Index + Value;
            end if;
         end if;
         Prev_Index := Limit (Prev_Index, 0, 63);
         Gains (Gains'First + K) := Log_2_Lin (Int_32'Min (SMULWB (Inv_Scale_Q16, Prev_Index) + Gain_Offset, 3_967));
      end loop;
   end Gains_Dequant;

   procedure NLSF_Stabilize (NLSF : in out Int_32_Array; WB : Boolean) is
      L          : constant Natural := CB_Order (WB);
      Index      : Natural := 0;
      Min_Diff   : Int_32;
      Diff       : Int_32;
      Min_Center : Int_32;
      Max_Center : Int_32;
      Center     : Int_32;
      Value      : Int_32;
      Hole       : Integer;
   begin
      for Loops in 1 .. 20 loop
         Min_Diff := NLSF (0) - CB_Delta_Min (WB, 0);
         Index := 0;
         for I in 1 .. L - 1 loop
            Diff := NLSF (I) - (NLSF (I - 1) + CB_Delta_Min (WB, I));
            if Diff < Min_Diff then
               Min_Diff := Diff;
               Index := I;
            end if;
         end loop;
         Diff := 2 ** 15 - (NLSF (L - 1) + CB_Delta_Min (WB, L));
         if Diff < Min_Diff then
            Min_Diff := Diff;
            Index := L;
         end if;

         if Min_Diff >= 0 then
            return;
         end if;

         if Index = 0 then
            NLSF (0) := CB_Delta_Min (WB, 0);
         elsif Index = L then
            NLSF (L - 1) := 2 ** 15 - CB_Delta_Min (WB, L);
         else
            Min_Center := 0;
            for K in 0 .. Index - 1 loop
               Min_Center := Min_Center + CB_Delta_Min (WB, K);
            end loop;
            Min_Center := Min_Center + RShift (CB_Delta_Min (WB, Index), 1);
            Max_Center := 2 ** 15;
            for K in reverse Index + 1 .. L loop
               Max_Center := Max_Center - CB_Delta_Min (WB, K);
            end loop;
            Max_Center := Max_Center - RShift (CB_Delta_Min (WB, Index), 1);
            Center := To_16 (Long_Long_Integer
                               (Limit (RShift_Round (NLSF (Index - 1) + NLSF (Index), 1), Min_Center, Max_Center)));
            NLSF (Index - 1) := To_16 (Long_Long_Integer (Center - RShift (CB_Delta_Min (WB, Index), 1)));
            NLSF (Index) := To_16 (Long_Long_Integer (NLSF (Index - 1) + CB_Delta_Min (WB, Index)));
         end if;
      end loop;

      --  Fall back: insertion sort, then enforce the distances (silk_insertion_sort_increasing_all_values_int16).
      for I in 1 .. L - 1 loop
         Value := NLSF (I);
         Hole := I - 1;
         while Hole >= 0 and then Value < NLSF (Hole) loop
            NLSF (Hole + 1) := NLSF (Hole);
            Hole := Hole - 1;
         end loop;
         NLSF (Hole + 1) := Value;
      end loop;
      NLSF (0) := Int_32'Max (NLSF (0), CB_Delta_Min (WB, 0));
      for I in 1 .. L - 1 loop
         NLSF (I) := Int_32'Max (NLSF (I), Sat_16 (Long_Long_Integer (NLSF (I - 1) + CB_Delta_Min (WB, I))));
      end loop;
      NLSF (L - 1) := Int_32'Min (NLSF (L - 1), 2 ** 15 - CB_Delta_Min (WB, L));
      for I in reverse 0 .. L - 2 loop
         NLSF (I) := Int_32'Min (NLSF (I), NLSF (I + 1) - CB_Delta_Min (WB, I + 1));
      end loop;
   end NLSF_Stabilize;

   procedure NLSF_Decode (NLSF : out Int_32_Array; Indices : Int_32_Array; WB : Boolean) is
      Order    : constant Natural := CB_Order (WB);
      EC_Index : Int_32_Array (0 .. Max_LPC_Order - 1);
      Pred_Q8  : Int_32_Array (0 .. Max_LPC_Order - 1);
      Res_Q10  : Int_32_Array (0 .. Max_LPC_Order - 1) := [others => 0];
      Weights  : Int_32_Array (0 .. Max_LPC_Order - 1) := [others => 0];
      Out_Q10  : Int_32 := 0;
      Pred_Q10 : Int_32;
      W_Q9     : Int_32;
      Tmp_1    : Int_32;
      Tmp_2    : Int_32;
   begin
      NLSF := [others => 0];
      for I in 0 .. Order - 1 loop
         NLSF (I) := CB1_NLSF_Q8 (WB, Natural (Indices (0)) * Order + I) * 128;
      end loop;
      NLSF_Unpack (EC_Index, Pred_Q8, WB, Natural (Indices (0)));

      --  silk_NLSF_residual_dequant.
      for I in reverse 0 .. Order - 1 loop
         Pred_Q10 := RShift (SMULBB (Out_Q10, Pred_Q8 (I)), 8);
         Out_Q10 := LShift (Indices (I + 1), 10);
         if Out_Q10 > 0 then
            Out_Q10 := Out_Q10 - 102;
         elsif Out_Q10 < 0 then
            Out_Q10 := Out_Q10 + 102;
         end if;
         Out_Q10 := SMLAWB (Pred_Q10, Out_Q10, CB_Step_Q16 (WB));
         Res_Q10 (I) := To_16 (Long_Long_Integer (Out_Q10));
      end loop;

      --  silk_NLSF_VQ_weights_laroia.
      Tmp_1 := (2 ** 17) / Int_32'Max (NLSF (0), 1);
      Tmp_2 := (2 ** 17) / Int_32'Max (NLSF (1) - NLSF (0), 1);
      Weights (0) := Int_32'Min (Tmp_1 + Tmp_2, Int_16_Max);
      declare
         K : Natural := 1;
      begin
         while K < Order - 1 loop
            Tmp_1 := (2 ** 17) / Int_32'Max (NLSF (K + 1) - NLSF (K), 1);
            Weights (K) := Int_32'Min (Tmp_1 + Tmp_2, Int_16_Max);
            Tmp_2 := (2 ** 17) / Int_32'Max (NLSF (K + 2) - NLSF (K + 1), 1);
            Weights (K + 1) := Int_32'Min (Tmp_1 + Tmp_2, Int_16_Max);
            K := K + 2;
         end loop;
      end;
      Tmp_1 := (2 ** 17) / Int_32'Max (2 ** 15 - NLSF (Order - 1), 1);
      Weights (Order - 1) := Int_32'Min (Tmp_1 + Tmp_2, Int_16_Max);

      for I in 0 .. Order - 1 loop
         W_Q9 := Sqrt_Approx (LShift (Weights (I), 16));
         NLSF (I) := Limit (NLSF (I) + LShift (Res_Q10 (I), 14) / W_Q9, 0, 32_767);
      end loop;

      NLSF_Stabilize (NLSF, WB);
   end NLSF_Decode;

   procedure Bwexpander_32 (AR : in out Int_32_Array; D : Natural; Chirp_Start : Int_32) is
      Chirp           : Int_32 := Chirp_Start;
      Chirp_Minus_One : constant Int_32 := Chirp_Start - 65_536;
   begin
      for I in 0 .. D - 2 loop
         AR (I) := SMULWW (Chirp, AR (I));
         Chirp := Chirp + RShift_Round (Chirp * Chirp_Minus_One, 16);
      end loop;
      AR (D - 1) := SMULWW (Chirp, AR (D - 1));
   end Bwexpander_32;

   procedure Bwexpander (AR : in out Int_32_Array; First : Natural; D : Natural; Chirp_Start : Int_32) is
      Chirp           : Int_32 := Chirp_Start;
      Chirp_Minus_One : constant Int_32 := Chirp_Start - 65_536;
   begin
      for I in 0 .. D - 2 loop
         AR (First + I) := To_16 (Long_Long_Integer (RShift_Round (Chirp * AR (First + I), 16)));
         Chirp := Chirp + RShift_Round (Chirp * Chirp_Minus_One, 16);
      end loop;
      AR (First + D - 1) := To_16 (Long_Long_Integer (RShift_Round (Chirp * AR (First + D - 1), 16)));
   end Bwexpander;

   --  silk_LPC_inverse_pred_gain of the Q12 coefficients A (First .. First + Order - 1).
   function LPC_Inverse_Pred_Gain (A : Int_32_Array; First : Natural; Order : Natural) return Int_32 is
      Q_A     : constant := 24;
      A_Limit : constant := 16_773_022;
      type Pair is array (0 .. 1, 0 .. Max_LPC_Order - 1) of Int_32;
      Work         : Pair := [others => [others => 0]];
      New_Row      : Natural := Order mod 2;
      Old_Row      : Natural;
      DC_Response  : Int_32 := 0;
      Inv_Gain_Q30 : Int_32 := 2 ** 30;
      RC_Q31       : Int_32;
      RC_Mult_1    : Int_32;
      RC_Mult_2    : Int_32;
      Mult_2_Q     : Natural;
      Tmp          : Int_32;
      Tmp_64       : Long_Long_Integer;
   begin
      for K in 0 .. Order - 1 loop
         DC_Response := DC_Response + A (First + K);
         Work (New_Row, K) := LShift (A (First + K), Q_A - 12);
      end loop;
      if DC_Response >= 4_096 then
         return 0;
      end if;

      for K in reverse 1 .. Order - 1 loop
         if Work (New_Row, K) > A_Limit or else Work (New_Row, K) < -A_Limit then
            return 0;
         end if;
         RC_Q31 := -LShift (Work (New_Row, K), 31 - Q_A);
         RC_Mult_1 := 2 ** 30 - SMMUL (RC_Q31, RC_Q31);
         Mult_2_Q := 32 - CLZ_32 (abs RC_Mult_1);
         RC_Mult_2 := Inverse_32_Var_Q (RC_Mult_1, Mult_2_Q + 30);
         Inv_Gain_Q30 := LShift (SMMUL (Inv_Gain_Q30, RC_Mult_1), 2);
         Old_Row := New_Row;
         New_Row := K mod 2;
         for N in 0 .. K - 1 loop
            Tmp := Sub_Sat_32 (Work (Old_Row, N),
                               Int_32 (RShift_Round_64 (SMULL (Work (Old_Row, K - N - 1), RC_Q31), 31)));
            Tmp_64 := RShift_Round_64 (SMULL (Tmp, RC_Mult_2), Mult_2_Q);
            if Tmp_64 > Long_Long_Integer (Int_32_Max) or else Tmp_64 < Long_Long_Integer (Int_32_Min) then
               return 0;
            end if;
            Work (New_Row, N) := Int_32 (Tmp_64);
         end loop;
      end loop;

      if Work (New_Row, 0) > A_Limit or else Work (New_Row, 0) < -A_Limit then
         return 0;
      end if;
      RC_Q31 := -LShift (Work (New_Row, 0), 31 - Q_A);
      RC_Mult_1 := 2 ** 30 - SMMUL (RC_Q31, RC_Q31);
      Inv_Gain_Q30 := LShift (SMMUL (Inv_Gain_Q30, RC_Mult_1), 2);
      return Inv_Gain_Q30;
   end LPC_Inverse_Pred_Gain;

   --  silk_NLSF2A: the Q12 coefficients of NLSF into A (First .. First + D - 1).
   procedure NLSF_To_A (A : in out Int_32_Array; First : Natural; NLSF : Int_32_Array; D : Natural) is
      type Ordering is array (Natural range <>) of Natural;
      Ordering_16 : constant Ordering (0 .. 15) := [0, 15, 8, 7, 4, 11, 12, 3, 2, 13, 10, 5, 6, 9, 14, 1];
      Ordering_10 : constant Ordering (0 .. 9) := [0, 9, 6, 3, 4, 5, 8, 1, 2, 7];
      Cos_LSF     : Int_32_Array (0 .. Max_LPC_Order - 1) := [others => 0];
      P, Q        : Int_32_Array (0 .. Max_LPC_Order / 2) := [others => 0];
      A_32        : Int_32_Array (0 .. Max_LPC_Order - 1) := [others => 0];
      DD          : constant Natural := D / 2;
      F_Int       : Natural;
      F_Frac      : Int_32;
      Cos_Value   : Int_32;
      Delta_Value : Int_32;
      Max_Abs     : Int_32;
      Abs_Value   : Int_32;
      Max_Index   : Natural := 0;
      Scale_Q16   : Int_32;
      Iterations  : Natural := 0;

      procedure Find_Poly (Output : out Int_32_Array; Start : Natural) is
         F_Tmp : Int_32;
      begin
         Output := [others => 0];
         Output (0) := 2 ** 16;
         Output (1) := -Cos_LSF (Start);
         for K in 1 .. DD - 1 loop
            F_Tmp := Cos_LSF (Start + 2 * K);
            Output (K + 1) := LShift (Output (K - 1), 1) - Int_32 (RShift_Round_64 (SMULL (F_Tmp, Output (K)), 16));
            for N in reverse 2 .. K loop
               Output (N) := Output (N) + Output (N - 2)
                 - Int_32 (RShift_Round_64 (SMULL (F_Tmp, Output (N - 1)), 16));
            end loop;
            Output (1) := Output (1) - F_Tmp;
         end loop;
      end Find_Poly;
   begin
      for K in 0 .. D - 1 loop
         F_Int := Natural (RShift (NLSF (K), 8));
         F_Frac := NLSF (K) - LShift (F_Int, 8);
         Cos_Value := T.LSFCosTab_FIX_Q12 (F_Int);
         Delta_Value := T.LSFCosTab_FIX_Q12 (F_Int + 1) - Cos_Value;
         Cos_LSF (if D = 16 then Ordering_16 (K) else Ordering_10 (K)) :=
           RShift_Round (LShift (Cos_Value, 8) + Delta_Value * F_Frac, 4);
      end loop;

      Find_Poly (P, 0);
      Find_Poly (Q, 1);

      for K in 0 .. DD - 1 loop
         declare
            P_Tmp : constant Int_32 := P (K + 1) + P (K);
            Q_Tmp : constant Int_32 := Q (K + 1) - Q (K);
         begin
            A_32 (K) := -Q_Tmp - P_Tmp;
            A_32 (D - K - 1) := Q_Tmp - P_Tmp;
         end;
      end loop;

      while Iterations < 10 loop
         Max_Abs := 0;
         for K in 0 .. D - 1 loop
            Abs_Value := abs A_32 (K);
            if Abs_Value > Max_Abs then
               Max_Abs := Abs_Value;
               Max_Index := K;
            end if;
         end loop;
         Max_Abs := RShift_Round (Max_Abs, 5);
         exit when Max_Abs <= Int_16_Max;
         Max_Abs := Int_32'Min (Max_Abs, 163_838);
         Scale_Q16 := 65_470 - LShift (Max_Abs - Int_16_Max, 14) / RShift (Max_Abs * Int_32 (Max_Index + 1), 2);
         Bwexpander_32 (A_32, D, Scale_Q16);
         Iterations := Iterations + 1;
      end loop;

      if Iterations = 10 then
         for K in 0 .. D - 1 loop
            A (First + K) := Sat_16 (Long_Long_Integer (RShift_Round (A_32 (K), 5)));
            A_32 (K) := LShift (A (First + K), 5);
         end loop;
      else
         for K in 0 .. D - 1 loop
            A (First + K) := To_16 (Long_Long_Integer (RShift_Round (A_32 (K), 5)));
         end loop;
      end if;

      for I in 0 .. 15 loop
         exit when LPC_Inverse_Pred_Gain (A, First, D) >= 107_374;
         Bwexpander_32 (A_32, D, 65_536 - LShift (2, I));
         for K in 0 .. D - 1 loop
            A (First + K) := To_16 (Long_Long_Integer (RShift_Round (A_32 (K), 5)));
         end loop;
      end loop;
   end NLSF_To_A;

   procedure Decode_Pitch
     (Lag_Index : Int_32;
      Contour   : Int_32;
      Pitch     : in out Int_32_Array;
      Fs_kHz    : Natural;
      Subframes : Natural)
   is
      Min_Lag : constant Int_32 := 2 * Fs_kHz;
      Max_Lag : constant Int_32 := 18 * Fs_kHz;
      Lag     : constant Int_32 := Min_Lag + Lag_Index;
      Offset  : Int_32;
   begin
      for K in 0 .. Subframes - 1 loop
         if Fs_kHz = 8 then
            if Subframes = Max_Subframes then
               Offset := T.CB_Lags_Stage2 (K * 11 + Natural (Contour));
            else
               Offset := T.CB_Lags_Stage2_10_Ms (K * 3 + Natural (Contour));
            end if;
         elsif Subframes = Max_Subframes then
            Offset := T.CB_Lags_Stage3 (K * 34 + Natural (Contour));
         else
            Offset := T.CB_Lags_Stage3_10_Ms (K * 12 + Natural (Contour));
         end if;
         Pitch (K) := Limit (Lag + Offset, Min_Lag, Max_Lag);
      end loop;
   end Decode_Pitch;

   procedure Decode_Parameters (Ch : in out Channel_State; Ctl : in out Control; Coding : Coding_Kind) is
      WB      : constant Boolean := Wideband (Ch);
      NLSF    : Int_32_Array (0 .. Max_LPC_Order - 1);
      NLSF_0  : Int_32_Array (0 .. Max_LPC_Order - 1) := [others => 0];
      Ix      : Natural;
      Order   : constant Natural := Ch.LPC_Order;
   begin
      Gains_Dequant (Ctl.Gains_Q16, Ch.Indices.Gains, Ch.Last_Gain_Index, Coding = Conditionally, Ch.Subframes);

      NLSF_Decode (NLSF, Ch.Indices.NLSF, WB);
      NLSF_To_A (Ctl.Pred_Coef_Q12, Max_LPC_Order, NLSF, Order);

      if Ch.First_Frame_After_Reset then
         Ch.Indices.NLSF_Interp_Q2 := 4;
      end if;
      if Ch.Indices.NLSF_Interp_Q2 < 4 then
         for I in 0 .. Order - 1 loop
            NLSF_0 (I) := To_16 (Long_Long_Integer
                                   (Ch.Prev_NLSF_Q15 (I)
                                    + RShift (Ch.Indices.NLSF_Interp_Q2 * (NLSF (I) - Ch.Prev_NLSF_Q15 (I)), 2)));
         end loop;
         NLSF_To_A (Ctl.Pred_Coef_Q12, 0, NLSF_0, Order);
      else
         Ctl.Pred_Coef_Q12 (0 .. Order - 1) := Ctl.Pred_Coef_Q12 (Max_LPC_Order .. Max_LPC_Order + Order - 1);
      end if;
      Ch.Prev_NLSF_Q15 (0 .. Order - 1) := NLSF (0 .. Order - 1);

      if Ch.Loss_Count > 0 then
         Bwexpander (Ctl.Pred_Coef_Q12, 0, Order, Bwe_After_Loss);
         Bwexpander (Ctl.Pred_Coef_Q12, Max_LPC_Order, Order, Bwe_After_Loss);
      end if;

      if Ch.Indices.Signal_Type = Voiced then
         Decode_Pitch (Ch.Indices.Lag, Ch.Indices.Contour, Ctl.Pitch_L, Ch.Fs_kHz, Ch.Subframes);
         for K in 0 .. Ch.Subframes - 1 loop
            Ix := Natural (Ch.Indices.LTP (K));
            for I in 0 .. LTP_Order - 1 loop
               Ctl.LTP_Coef_Q14 (K * LTP_Order + I) :=
                 128 * (case Ch.Indices.PER is
                           when 0      => T.LTP_Gain_Vq_0 (Ix * LTP_Order + I),
                           when 1      => T.LTP_Gain_Vq_1 (Ix * LTP_Order + I),
                           when others => T.LTP_Gain_Vq_2 (Ix * LTP_Order + I));
            end loop;
         end loop;
         Ctl.LTP_Scale_Q14 := T.LTPScales_Table_Q14 (Natural (Ch.Indices.LTP_Scale));
      else
         Ctl.Pitch_L (0 .. Ch.Subframes - 1) := [others => 0];
         Ctl.LTP_Coef_Q14 (0 .. LTP_Order * Ch.Subframes - 1) := [others => 0];
         Ch.Indices.PER := 0;
         Ctl.LTP_Scale_Q14 := 0;
      end if;
   end Decode_Parameters;

   ---------------------------------------------------------------------------------------------------------------
   --  Synthesis (LPC_analysis_filter.c, decode_core.c)
   ---------------------------------------------------------------------------------------------------------------

   procedure LPC_Analysis_Filter
     (Output    : in out Int_32_Array;
      Out_First : Natural;
      Input     : Int_32_Array;
      In_First  : Natural;
      B         : Int_32_Array;
      B_First   : Natural;
      Length    : Natural;
      Order     : Natural)
   is
      Acc : Int_32;
      P   : Natural;
   begin
      for Ix in Order .. Length - 1 loop
         P := In_First + Ix - 1;
         Acc := SMULBB (Input (P), B (B_First));
         for J in 1 .. Order - 1 loop
            Acc := SMLABB_Ovflw (Acc, Input (P - J), B (B_First + J));
         end loop;
         Acc := Sub_Ovflw (LShift (Input (P + 1), 12), Acc);
         Output (Out_First + Ix) := Sat_16 (Long_Long_Integer (RShift_Round (Acc, 12)));
      end loop;
      Output (Out_First .. Out_First + Order - 1) := [others => 0];
   end LPC_Analysis_Filter;

   procedure Decode_Core
     (Ch       : in out Channel_State;
      Ctl      : in out Control;
      XQ       : in out Int_32_Array;
      XQ_First : Natural;
      Pulses   : Int_32_Array)
   is
      Order         : constant Natural := Ch.LPC_Order;
      Subframe      : constant Natural := Ch.Subframe_Length;
      Offset_Q10    : constant Int_32 :=
        T.Quantization_Offsets_Q10 (2 * Natural (Ch.Indices.Signal_Type / 2) + Natural (Ch.Indices.Quant_Offset));
      Interpolate   : constant Boolean := Ch.Indices.NLSF_Interp_Q2 < 4;
      S_LTP         : Int_32_Array (0 .. Max_Frame_Length - 1) := [others => 0];
      S_LTP_Q15     : Int_32_Array (0 .. 2 * Max_Frame_Length - 1) := [others => 0];
      Res_Q14       : Int_32_Array (0 .. Max_Subframe_Length - 1) := [others => 0];
      S_LPC_Q14     : Int_32_Array (0 .. Max_Subframe_Length + Max_LPC_Order - 1) := [others => 0];
      Seed          : Int_32 := Ch.Indices.Seed;
      Exc           : Int_32;
      Exc_Position  : Natural := 0;
      XQ_Position   : Natural := XQ_First;
      LTP_Index     : Natural := Ch.LTP_Memory_Length;
      Signal_Type   : Int_32;
      Gain_Q10      : Int_32;
      Inv_Gain_Q31  : Int_32;
      Gain_Adj_Q16  : Int_32;
      Lag           : Int_32 := 0;
      Start_Index   : Natural;
      A_Base        : Natural;
      B_Base        : Natural;
      P             : Natural;
      LTP_Pred_Q13  : Int_32;
      LPC_Pred_Q10  : Int_32;
      Use_Residual  : Boolean;
   begin
      for I in 0 .. Ch.Frame_Length - 1 loop
         Seed := Rand (Seed);
         Exc := LShift (Pulses (I), 14);
         if Exc > 0 then
            Exc := Exc - 80 * 16;
         elsif Exc < 0 then
            Exc := Exc + 80 * 16;
         end if;
         Exc := Exc + Offset_Q10 * 16;
         if Seed < 0 then
            Exc := -Exc;
         end if;
         Ch.Exc_Q14 (I) := Exc;
         Seed := Add_Ovflw (Seed, Pulses (I));
      end loop;

      S_LPC_Q14 (0 .. Max_LPC_Order - 1) := Ch.LPC_State_Q14;

      for K in 0 .. Ch.Subframes - 1 loop
         A_Base := Max_LPC_Order * (K / 2);
         B_Base := K * LTP_Order;
         Signal_Type := Ch.Indices.Signal_Type;
         Gain_Q10 := RShift (Ctl.Gains_Q16 (K), 6);
         Inv_Gain_Q31 := Inverse_32_Var_Q (Ctl.Gains_Q16 (K), 47);

         if Ctl.Gains_Q16 (K) /= Ch.Prev_Gain_Q16 then
            Gain_Adj_Q16 := Div_32_Var_Q (Ch.Prev_Gain_Q16, Ctl.Gains_Q16 (K), 16);
            for I in 0 .. Max_LPC_Order - 1 loop
               S_LPC_Q14 (I) := SMULWW (Gain_Adj_Q16, S_LPC_Q14 (I));
            end loop;
         else
            Gain_Adj_Q16 := 2 ** 16;
         end if;
         Ch.Prev_Gain_Q16 := Ctl.Gains_Q16 (K);

         if Ch.Loss_Count > 0 and then Ch.Prev_Signal_Type = Voiced and then Ch.Indices.Signal_Type /= Voiced
           and then K < Max_Subframes / 2
         then
            Ctl.LTP_Coef_Q14 (B_Base .. B_Base + LTP_Order - 1) := [others => 0];
            Ctl.LTP_Coef_Q14 (B_Base + LTP_Order / 2) := 4_096;
            Signal_Type := Voiced;
            Ctl.Pitch_L (K) := Ch.Lag_Prev;
         end if;

         if Signal_Type = Voiced then
            Lag := Ctl.Pitch_L (K);
            if K = 0 or else (K = 2 and then Interpolate) then
               Start_Index := Ch.LTP_Memory_Length - Natural (Lag) - Order - LTP_Order / 2;
               if K = 2 then
                  Ch.Out_Buffer (Ch.LTP_Memory_Length .. Ch.LTP_Memory_Length + 2 * Subframe - 1) :=
                    XQ (XQ_First .. XQ_First + 2 * Subframe - 1);
               end if;
               LPC_Analysis_Filter (S_LTP, Start_Index, Ch.Out_Buffer, Start_Index + K * Subframe,
                                    Ctl.Pred_Coef_Q12, A_Base, Ch.LTP_Memory_Length - Start_Index, Order);
               if K = 0 then
                  Inv_Gain_Q31 := LShift (SMULWB (Inv_Gain_Q31, Ctl.LTP_Scale_Q14), 2);
               end if;
               for I in 0 .. Natural (Lag) + LTP_Order / 2 - 1 loop
                  S_LTP_Q15 (LTP_Index - I - 1) := SMULWB (Inv_Gain_Q31, S_LTP (Ch.LTP_Memory_Length - I - 1));
               end loop;
            elsif Gain_Adj_Q16 /= 2 ** 16 then
               for I in 0 .. Natural (Lag) + LTP_Order / 2 - 1 loop
                  S_LTP_Q15 (LTP_Index - I - 1) := SMULWW (Gain_Adj_Q16, S_LTP_Q15 (LTP_Index - I - 1));
               end loop;
            end if;
         end if;

         if Signal_Type = Voiced then
            P := LTP_Index - Natural (Lag) + LTP_Order / 2;
            for I in 0 .. Subframe - 1 loop
               LTP_Pred_Q13 := 2;
               for J in 0 .. LTP_Order - 1 loop
                  LTP_Pred_Q13 := SMLAWB (LTP_Pred_Q13, S_LTP_Q15 (P - J), Ctl.LTP_Coef_Q14 (B_Base + J));
               end loop;
               P := P + 1;
               Res_Q14 (I) := Ch.Exc_Q14 (Exc_Position + I) + LShift (LTP_Pred_Q13, 1);
               S_LTP_Q15 (LTP_Index) := LShift (Res_Q14 (I), 1);
               LTP_Index := LTP_Index + 1;
            end loop;
            Use_Residual := True;
         else
            Use_Residual := False;
         end if;

         for I in 0 .. Subframe - 1 loop
            LPC_Pred_Q10 := Int_32 (Order / 2);
            for J in 0 .. Order - 1 loop
               LPC_Pred_Q10 := SMLAWB (LPC_Pred_Q10, S_LPC_Q14 (Max_LPC_Order + I - J - 1),
                                       Ctl.Pred_Coef_Q12 (A_Base + J));
            end loop;
            S_LPC_Q14 (Max_LPC_Order + I) :=
              (if Use_Residual then Res_Q14 (I) else Ch.Exc_Q14 (Exc_Position + I)) + LShift (LPC_Pred_Q10, 4);
            XQ (XQ_Position + I) :=
              Sat_16 (Long_Long_Integer (RShift_Round (SMULWW (S_LPC_Q14 (Max_LPC_Order + I), Gain_Q10), 8)));
         end loop;

         S_LPC_Q14 (0 .. Max_LPC_Order - 1) := S_LPC_Q14 (Subframe .. Subframe + Max_LPC_Order - 1);
         Exc_Position := Exc_Position + Subframe;
         XQ_Position := XQ_Position + Subframe;
      end loop;

      Ch.LPC_State_Q14 := S_LPC_Q14 (0 .. Max_LPC_Order - 1);
   end Decode_Core;

   ---------------------------------------------------------------------------------------------------------------
   --  Packet loss concealment (PLC.c, sum_sqr_shift.c) and comfort noise (CNG.c)
   ---------------------------------------------------------------------------------------------------------------

   function Unsigned_Value (X : Int_32) return Long_Long_Integer is (Long_Long_Integer (X) mod 2 ** 32);

   procedure Sum_Sqr_Shift
     (Energy : out Int_32;
      Shift  : out Natural;
      X      : Int_32_Array;
      First  : Natural;
      Length : Natural)
   is
      Last  : constant Integer := Length - 1;
      I     : Integer := 0;
      Sum   : Int_32 := 0;
      Part  : Int_32;
      Shift_Bits : Natural := 0;
   begin
      while I < Last loop
         Sum := SMLABB_Ovflw (Sum, X (First + I), X (First + I));
         Sum := SMLABB_Ovflw (Sum, X (First + I + 1), X (First + I + 1));
         if Sum < 0 then
            Sum := Int_32 (Unsigned_Value (Sum) / 4);
            Shift_Bits := 2;
            exit;
         end if;
         I := I + 2;
      end loop;
      while I < Last loop
         Part := SMULBB (X (First + I), X (First + I));
         Part := SMLABB_Ovflw (Part, X (First + I + 1), X (First + I + 1));
         Sum := Wrap (Unsigned_Value (Sum) + Unsigned_Value (Part) / 2 ** Shift_Bits);
         if Sum < 0 then
            Sum := Int_32 (Unsigned_Value (Sum) / 4);
            Shift_Bits := Shift_Bits + 2;
         end if;
         I := I + 2;
      end loop;
      if I = Last then
         Part := SMULBB (X (First + I), X (First + I));
         Sum := Wrap (Long_Long_Integer (Sum) + Long_Long_Integer (RShift (Part, Shift_Bits)));
      end if;
      if Unsigned_Value (Sum) >= 2 ** 30 then
         Sum := Int_32 (Unsigned_Value (Sum) / 4);
         Shift_Bits := Shift_Bits + 2;
      end if;
      Shift := Shift_Bits;
      Energy := Sum;
   end Sum_Sqr_Shift;

   procedure PLC_Update (Ch : in out Channel_State; Ctl : Control) is
      LTP_Gain  : Int_32 := 0;
      Candidate : Int_32;
      J         : Natural := 0;
      Scale     : Int_32;
      Last      : constant Natural := Ch.Subframes - 1;
   begin
      Ch.Prev_Signal_Type := Ch.Indices.Signal_Type;
      if Ch.Indices.Signal_Type = Voiced then
         while Int_32 (J * Ch.Subframe_Length) < Ctl.Pitch_L (Last) loop
            exit when J = Ch.Subframes;
            Candidate := 0;
            for I in 0 .. LTP_Order - 1 loop
               Candidate := Candidate + Ctl.LTP_Coef_Q14 ((Last - J) * LTP_Order + I);
            end loop;
            if Candidate > LTP_Gain then
               LTP_Gain := Candidate;
               Ch.PLC.LTP_Coef_Q14 := Ctl.LTP_Coef_Q14 ((Last - J) * LTP_Order .. (Last - J) * LTP_Order + 4);
               Ch.PLC.Pitch_L_Q8 := LShift (Ctl.Pitch_L (Last - J), 8);
            end if;
            J := J + 1;
         end loop;
         Ch.PLC.LTP_Coef_Q14 := [others => 0];
         Ch.PLC.LTP_Coef_Q14 (LTP_Order / 2) := To_16 (Long_Long_Integer (LTP_Gain));

         if LTP_Gain < 11_469 then
            Scale := LShift (11_469, 10) / Int_32'Max (LTP_Gain, 1);
            for I in 0 .. LTP_Order - 1 loop
               Ch.PLC.LTP_Coef_Q14 (I) :=
                 To_16 (Long_Long_Integer (RShift (SMULBB (Ch.PLC.LTP_Coef_Q14 (I), Scale), 10)));
            end loop;
         elsif LTP_Gain > 15_565 then
            Scale := LShift (15_565, 14) / Int_32'Max (LTP_Gain, 1);
            for I in 0 .. LTP_Order - 1 loop
               Ch.PLC.LTP_Coef_Q14 (I) :=
                 To_16 (Long_Long_Integer (RShift (SMULBB (Ch.PLC.LTP_Coef_Q14 (I), Scale), 14)));
            end loop;
         end if;
      else
         Ch.PLC.Pitch_L_Q8 := LShift (SMULBB (Ch.Fs_kHz, 18), 8);
         Ch.PLC.LTP_Coef_Q14 := [others => 0];
      end if;

      Ch.PLC.Prev_LPC_Q12 (0 .. Ch.LPC_Order - 1) :=
        Ctl.Pred_Coef_Q12 (Max_LPC_Order .. Max_LPC_Order + Ch.LPC_Order - 1);
      Ch.PLC.Prev_LTP_Scale_Q14 := Ctl.LTP_Scale_Q14;
      Ch.PLC.Prev_Gain_Q16 := Ctl.Gains_Q16 (Ch.Subframes - 2 .. Ch.Subframes - 1);
      Ch.PLC.Subframe_Length := Ch.Subframe_Length;
      Ch.PLC.Subframes := Ch.Subframes;
   end PLC_Update;

   procedure PLC_Conceal
     (Ch    : in out Channel_State;
      Ctl   : in out Control;
      Frame : in out Int_32_Array;
      First : Natural)
   is
      type Gain_Pair is array (0 .. 1) of Int_32;
      Harm_Att      : constant Gain_Pair := [32_440, 31_130];
      Rand_Att_V    : constant Gain_Pair := [31_130, 26_214];
      Rand_Att_UV   : constant Gain_Pair := [32_440, 29_491];
      Order         : constant Natural := Ch.LPC_Order;
      PLC           : PLC_State renames Ch.PLC;
      Exc_Buffer    : Int_32_Array (0 .. 2 * Max_Subframe_Length - 1) := [others => 0];
      A_Q12         : Int_32_Array (0 .. Max_LPC_Order - 1) := [others => 0];
      S_LTP         : Int_32_Array (0 .. Max_Frame_Length - 1) := [others => 0];
      S_LTP_Q14     : Int_32_Array (0 .. 2 * Max_Frame_Length - 1) := [others => 0];
      Prev_Gain_Q10 : constant Gain_Pair := [RShift (PLC.Prev_Gain_Q16 (0), 6), RShift (PLC.Prev_Gain_Q16 (1), 6)];
      Energy_1      : Int_32;
      Energy_2      : Int_32;
      Shift_1       : Natural;
      Shift_2       : Natural;
      Rand_Base     : Natural;
      Rand_Scale    : Int_32 := PLC.Rand_Scale_Q14;
      Harm_Gain     : constant Int_32 := Harm_Att (Natural'Min (1, Ch.Loss_Count));
      Rand_Gain     : Int_32;
      Seed          : Int_32;
      Lag           : Int_32;
      LTP_Index     : Natural := Ch.LTP_Memory_Length;
      Index         : Natural;
      Inv_Gain_Q30  : Int_32;
      P             : Natural;
      LTP_Pred_Q12  : Int_32;
      LPC_Pred_Q10  : Int_32;
      Base          : Natural;
      Down_Scale    : Int_32;
   begin
      if Ch.First_Frame_After_Reset then
         PLC.Prev_LPC_Q12 := [others => 0];
      end if;

      for K in 0 .. 1 loop
         for I in 0 .. PLC.Subframe_Length - 1 loop
            Exc_Buffer (K * PLC.Subframe_Length + I) :=
              Sat_16 (Long_Long_Integer
                        (RShift (SMULWW (Ch.Exc_Q14 (I + (K + PLC.Subframes - 2) * PLC.Subframe_Length),
                                         Prev_Gain_Q10 (K)), 8)));
         end loop;
      end loop;

      Sum_Sqr_Shift (Energy_1, Shift_1, Exc_Buffer, 0, PLC.Subframe_Length);
      Sum_Sqr_Shift (Energy_2, Shift_2, Exc_Buffer, PLC.Subframe_Length, PLC.Subframe_Length);
      if RShift (Energy_1, Shift_2) < RShift (Energy_2, Shift_1) then
         Rand_Base := Natural'Max (0, (PLC.Subframes - 1) * PLC.Subframe_Length - 128);
      else
         Rand_Base := Natural'Max (0, PLC.Subframes * PLC.Subframe_Length - 128);
      end if;

      if Ch.Prev_Signal_Type = Voiced then
         Rand_Gain := Rand_Att_V (Natural'Min (1, Ch.Loss_Count));
      else
         Rand_Gain := Rand_Att_UV (Natural'Min (1, Ch.Loss_Count));
      end if;

      Bwexpander (PLC.Prev_LPC_Q12, 0, Order, 64_881);
      A_Q12 (0 .. Order - 1) := PLC.Prev_LPC_Q12 (0 .. Order - 1);

      if Ch.Loss_Count = 0 then
         Rand_Scale := 2 ** 14;
         if Ch.Prev_Signal_Type = Voiced then
            for I in 0 .. LTP_Order - 1 loop
               Rand_Scale := To_16 (Long_Long_Integer (Rand_Scale - PLC.LTP_Coef_Q14 (I)));
            end loop;
            Rand_Scale := Int_32'Max (3_277, Rand_Scale);
            Rand_Scale := To_16 (Long_Long_Integer (RShift (SMULBB (Rand_Scale, PLC.Prev_LTP_Scale_Q14), 14)));
         else
            Down_Scale := Int_32'Min (RShift (2 ** 30, 3), LPC_Inverse_Pred_Gain (PLC.Prev_LPC_Q12, 0, Order));
            Down_Scale := Int_32'Max (RShift (2 ** 30, 8), Down_Scale);
            Down_Scale := LShift (Down_Scale, 3);
            Rand_Gain := RShift (SMULWB (Down_Scale, Rand_Gain), 14);
         end if;
      end if;

      Seed := PLC.Rand_Seed;
      Lag := RShift_Round (PLC.Pitch_L_Q8, 8);

      Index := Ch.LTP_Memory_Length - Natural (Lag) - Order - LTP_Order / 2;
      LPC_Analysis_Filter (S_LTP, Index, Ch.Out_Buffer, Index, A_Q12, 0, Ch.LTP_Memory_Length - Index, Order);

      Inv_Gain_Q30 := Inverse_32_Var_Q (PLC.Prev_Gain_Q16 (1), 46);
      Inv_Gain_Q30 := Int_32'Min (Inv_Gain_Q30, Int_32_Max / 2);
      for I in Index + Order .. Ch.LTP_Memory_Length - 1 loop
         S_LTP_Q14 (I) := SMULWB (Inv_Gain_Q30, S_LTP (I));
      end loop;

      for K in 0 .. Ch.Subframes - 1 loop
         P := LTP_Index - Natural (Lag) + LTP_Order / 2;
         for I in 0 .. Ch.Subframe_Length - 1 loop
            LTP_Pred_Q12 := 2;
            for J in 0 .. LTP_Order - 1 loop
               LTP_Pred_Q12 := SMLAWB (LTP_Pred_Q12, S_LTP_Q14 (P - J), PLC.LTP_Coef_Q14 (J));
            end loop;
            P := P + 1;
            Seed := Rand (Seed);
            S_LTP_Q14 (LTP_Index) :=
              LShift (SMLAWB (LTP_Pred_Q12, Ch.Exc_Q14 (Rand_Base + Natural (RShift (Seed, 25) mod 128)),
                              Rand_Scale), 2);
            LTP_Index := LTP_Index + 1;
         end loop;
         for J in 0 .. LTP_Order - 1 loop
            PLC.LTP_Coef_Q14 (J) := To_16 (Long_Long_Integer (RShift (SMULBB (Harm_Gain, PLC.LTP_Coef_Q14 (J)), 15)));
         end loop;
         Rand_Scale := To_16 (Long_Long_Integer (RShift (SMULBB (Rand_Scale, Rand_Gain), 15)));
         PLC.Pitch_L_Q8 := SMLAWB (PLC.Pitch_L_Q8, PLC.Pitch_L_Q8, 655);
         PLC.Pitch_L_Q8 := Int_32'Min (PLC.Pitch_L_Q8, LShift (SMULBB (18, Ch.Fs_kHz), 8));
         Lag := RShift_Round (PLC.Pitch_L_Q8, 8);
      end loop;

      Base := Ch.LTP_Memory_Length - Max_LPC_Order;
      S_LTP_Q14 (Base .. Base + Max_LPC_Order - 1) := Ch.LPC_State_Q14;
      for I in 0 .. Ch.Frame_Length - 1 loop
         LPC_Pred_Q10 := Int_32 (Order / 2);
         for J in 0 .. Order - 1 loop
            LPC_Pred_Q10 := SMLAWB (LPC_Pred_Q10, S_LTP_Q14 (Base + Max_LPC_Order + I - J - 1), A_Q12 (J));
         end loop;
         S_LTP_Q14 (Base + Max_LPC_Order + I) := S_LTP_Q14 (Base + Max_LPC_Order + I) + LShift (LPC_Pred_Q10, 4);
         Frame (First + I) :=
           Sat_16 (Long_Long_Integer
                     (RShift_Round (SMULWW (S_LTP_Q14 (Base + Max_LPC_Order + I), Prev_Gain_Q10 (1)), 8)));
      end loop;
      Ch.LPC_State_Q14 := S_LTP_Q14 (Base + Ch.Frame_Length .. Base + Ch.Frame_Length + Max_LPC_Order - 1);

      PLC.Rand_Seed := Seed;
      PLC.Rand_Scale_Q14 := Rand_Scale;
      Ctl.Pitch_L := [others => Lag];
   end PLC_Conceal;

   procedure PLC
     (Ch    : in out Channel_State;
      Ctl   : in out Control;
      Frame : in out Int_32_Array;
      First : Natural;
      Lost  : Boolean)
   is
   begin
      if Ch.Fs_kHz /= Ch.PLC.Fs_kHz then
         PLC_Reset (Ch);
         Ch.PLC.Fs_kHz := Ch.Fs_kHz;
      end if;
      if Lost then
         PLC_Conceal (Ch, Ctl, Frame, First);
         Ch.Loss_Count := Ch.Loss_Count + 1;
      else
         PLC_Update (Ch, Ctl);
      end if;
   end PLC;

   procedure PLC_Glue (Ch : in out Channel_State; Frame : in out Int_32_Array; First : Natural; Length : Natural)
   is
      PLC          : PLC_State renames Ch.PLC;
      Energy       : Int_32;
      Energy_Shift : Natural;
      Leading      : Integer;
      Frac_Q24     : Int_32;
      Gain_Q16     : Int_32;
      Slope_Q16    : Int_32;
   begin
      if Ch.Loss_Count > 0 then
         Sum_Sqr_Shift (PLC.Conc_Energy, PLC.Conc_Energy_Shift, Frame, First, Length);
         PLC.Last_Frame_Lost := True;
      else
         if PLC.Last_Frame_Lost then
            Sum_Sqr_Shift (Energy, Energy_Shift, Frame, First, Length);
            if Energy_Shift > PLC.Conc_Energy_Shift then
               PLC.Conc_Energy := RShift (PLC.Conc_Energy, Energy_Shift - PLC.Conc_Energy_Shift);
            elsif Energy_Shift < PLC.Conc_Energy_Shift then
               Energy := RShift (Energy, PLC.Conc_Energy_Shift - Energy_Shift);
            end if;
            if Energy > PLC.Conc_Energy then
               Leading := CLZ_32 (PLC.Conc_Energy) - 1;
               PLC.Conc_Energy := LShift (PLC.Conc_Energy, Leading);
               Energy := RShift (Energy, Integer'Max (24 - Leading, 0));
               Frac_Q24 := PLC.Conc_Energy / Int_32'Max (Energy, 1);
               Gain_Q16 := LShift (Sqrt_Approx (Frac_Q24), 4);
               Slope_Q16 := (2 ** 16 - Gain_Q16) / Int_32 (Length);
               Slope_Q16 := LShift (Slope_Q16, 2);
               for I in 0 .. Length - 1 loop
                  Frame (First + I) := To_16 (Long_Long_Integer (SMULWB (Gain_Q16, Frame (First + I))));
                  Gain_Q16 := Gain_Q16 + Slope_Q16;
                  exit when Gain_Q16 > 2 ** 16;
               end loop;
            end if;
         end if;
         PLC.Last_Frame_Lost := False;
      end if;
   end PLC_Glue;

   procedure CNG
     (Ch     : in out Channel_State;
      Ctl    : Control;
      Frame  : in out Int_32_Array;
      First  : Natural;
      Length : Natural)
   is
      State    : CNG_State renames Ch.CNG;
      Order    : constant Natural := Ch.LPC_Order;
      A_Q12    : Int_32_Array (0 .. Max_LPC_Order - 1) := [others => 0];
      Signal   : Int_32_Array (0 .. Max_Frame_Length + Max_LPC_Order - 1) := [others => 0];
      Max_Gain : Int_32;
      Strongest : Natural;
      Mask     : Int_32;
      Seed     : Int_32;
      Sum_Q6   : Int_32;
   begin
      if Ch.Fs_kHz /= State.Fs_kHz then
         CNG_Reset (Ch);
         State.Fs_kHz := Ch.Fs_kHz;
      end if;

      if Ch.Loss_Count = 0 and then Ch.Prev_Signal_Type = Inactive then
         for I in 0 .. Order - 1 loop
            State.Smth_NLSF_Q15 (I) := To_16 (Long_Long_Integer
                                                (State.Smth_NLSF_Q15 (I)
                                                 + SMULWB (Ch.Prev_NLSF_Q15 (I) - State.Smth_NLSF_Q15 (I), 16_348)));
         end loop;
         Max_Gain := 0;
         Strongest := 0;
         for I in 0 .. Ch.Subframes - 1 loop
            if Ctl.Gains_Q16 (I) > Max_Gain then
               Max_Gain := Ctl.Gains_Q16 (I);
               Strongest := I;
            end if;
         end loop;
         State.Exc_Buf_Q14 (Ch.Subframe_Length .. Ch.Subframes * Ch.Subframe_Length - 1) :=
           State.Exc_Buf_Q14 (0 .. (Ch.Subframes - 1) * Ch.Subframe_Length - 1);
         State.Exc_Buf_Q14 (0 .. Ch.Subframe_Length - 1) :=
           Ch.Exc_Q14 (Strongest * Ch.Subframe_Length .. (Strongest + 1) * Ch.Subframe_Length - 1);
         for I in 0 .. Ch.Subframes - 1 loop
            State.Smth_Gain_Q16 := State.Smth_Gain_Q16 + SMULWB (Ctl.Gains_Q16 (I) - State.Smth_Gain_Q16, 4_634);
         end loop;
      end if;

      if Ch.Loss_Count > 0 then
         Mask := 255;
         while Mask > Int_32 (Length) loop
            Mask := RShift (Mask, 1);
         end loop;
         Seed := State.Rand_Seed;
         for I in 0 .. Length - 1 loop
            Seed := Rand (Seed);
            Signal (Max_LPC_Order + I) :=
              Sat_16 (Long_Long_Integer
                        (SMULWW (State.Exc_Buf_Q14 (Natural (RShift (Seed, 24) mod (Mask + 1))),
                                 RShift (State.Smth_Gain_Q16, 4))));
         end loop;
         State.Rand_Seed := Seed;

         NLSF_To_A (A_Q12, 0, State.Smth_NLSF_Q15, Order);

         Signal (0 .. Max_LPC_Order - 1) := State.Synth_State;
         for I in 0 .. Length - 1 loop
            Sum_Q6 := Int_32 (Order / 2);
            for J in 0 .. Order - 1 loop
               Sum_Q6 := SMLAWB (Sum_Q6, Signal (Max_LPC_Order + I - J - 1), A_Q12 (J));
            end loop;
            Signal (Max_LPC_Order + I) := Signal (Max_LPC_Order + I) + LShift (Sum_Q6, 4);
            Frame (First + I) := Sat_16 (Long_Long_Integer (Frame (First + I) + RShift_Round (Sum_Q6, 6)));
         end loop;
         State.Synth_State := Signal (Length .. Length + Max_LPC_Order - 1);
      else
         State.Synth_State (0 .. Order - 1) := [others => 0];
      end if;
   end CNG;

   ---------------------------------------------------------------------------------------------------------------
   --  Frames (decode_frame.c), stereo (stereo_decode_pred.c, stereo_MS_to_LR.c) and the API (dec_API.c)
   ---------------------------------------------------------------------------------------------------------------

   procedure Decode_Frame
     (Ch      : in out Channel_State;
      Dec     : in out Ranges.Decoder;
      Output  : in out Int_32_Array;
      First   : Natural;
      Length  : out Natural;
      Loss    : Loss_Kind;
      Coding  : Coding_Kind)
   is
      Ctl    : Control;
      Pulses : Int_32_Array (0 .. Max_Frame_Length - 1);
      L      : Natural := Ch.Frame_Length;
      Kept   : Natural;
   begin
      if Loss = Normal or else (Loss = Redundancy and then Ch.LBRR_Flags (Ch.Frames_Decoded)) then
         Decode_Indices (Ch, Dec, Ch.Frames_Decoded, Loss /= Normal, Coding);
         Decode_Pulses (Dec, Pulses, Ch.Indices.Signal_Type, Ch.Indices.Quant_Offset, Ch.Frame_Length);
         Decode_Parameters (Ch, Ctl, Coding);
         L := Ch.Frame_Length;
         Decode_Core (Ch, Ctl, Output, First, Pulses);
         PLC (Ch, Ctl, Output, First, Lost => False);
         Ch.Loss_Count := 0;
         Ch.Prev_Signal_Type := Ch.Indices.Signal_Type;
         Ch.First_Frame_After_Reset := False;
      else
         PLC (Ch, Ctl, Output, First, Lost => True);
      end if;

      Kept := Ch.LTP_Memory_Length - Ch.Frame_Length;
      Ch.Out_Buffer (0 .. Kept - 1) := Ch.Out_Buffer (Ch.Frame_Length .. Ch.Frame_Length + Kept - 1);
      Ch.Out_Buffer (Kept .. Kept + Ch.Frame_Length - 1) := Output (First .. First + Ch.Frame_Length - 1);

      PLC_Glue (Ch, Output, First, L);
      CNG (Ch, Ctl, Output, First, L);

      Ch.Lag_Prev := Ctl.Pitch_L (Ch.Subframes - 1);
      Length := L;
   end Decode_Frame;

   procedure Stereo_Decode_Pred (Dec : in out Ranges.Decoder; Pred_Q13 : out Int_32_Array) is
      type Index_Matrix is array (0 .. 1, 0 .. 2) of Int_32;
      Ix   : Index_Matrix;
      N    : Int_32;
      Low  : Int_32;
      Step : Int_32;
   begin
      N := Symbol (Dec, T.Stereo_Pred_Joint_ICDF);
      Ix (0, 2) := N / 5;
      Ix (1, 2) := N - 5 * Ix (0, 2);
      for C in 0 .. 1 loop
         Ix (C, 0) := Symbol (Dec, T.Uniform3_ICDF);
         Ix (C, 1) := Symbol (Dec, T.Uniform5_ICDF);
      end loop;
      for C in 0 .. 1 loop
         Ix (C, 0) := Ix (C, 0) + 3 * Ix (C, 2);
         Low := T.Stereo_Pred_Quant_Q13 (Natural (Ix (C, 0)));
         Step := SMULWB (T.Stereo_Pred_Quant_Q13 (Natural (Ix (C, 0)) + 1) - Low, 6_554);
         Pred_Q13 (Pred_Q13'First + C) := SMLABB (Low, Step, 2 * Ix (C, 1) + 1);
      end loop;
      Pred_Q13 (Pred_Q13'First) := Pred_Q13 (Pred_Q13'First) - Pred_Q13 (Pred_Q13'First + 1);
   end Stereo_Decode_Pred;

   procedure MS_To_LR
     (State        : in out Stereo_State;
      X_1, X_2     : in out Frame_Buffer;
      Pred_Q13     : Int_32_Array;
      Fs_kHz       : Natural;
      Frame_Length : Natural)
   is
      Pred_0  : Int_32 := State.Pred_Prev_Q13 (0);
      Pred_1  : Int_32 := State.Pred_Prev_Q13 (1);
      Denom   : constant Int_32 := (2 ** 16) / Int_32 (8 * Fs_kHz);
      Delta_0 : constant Int_32 := RShift_Round (SMULBB (Pred_Q13 (0) - State.Pred_Prev_Q13 (0), Denom), 16);
      Delta_1 : constant Int_32 := RShift_Round (SMULBB (Pred_Q13 (1) - State.Pred_Prev_Q13 (1), Denom), 16);
      Sum     : Int_32;
      Diff    : Int_32;
   begin
      X_1 (0 .. 1) := State.Mid;
      X_2 (0 .. 1) := State.Side;
      State.Mid := X_1 (Frame_Length .. Frame_Length + 1);
      State.Side := X_2 (Frame_Length .. Frame_Length + 1);

      for N in 0 .. Frame_Length - 1 loop
         if N < 8 * Fs_kHz then
            Pred_0 := Pred_0 + Delta_0;
            Pred_1 := Pred_1 + Delta_1;
         elsif N = 8 * Fs_kHz then
            Pred_0 := Pred_Q13 (0);
            Pred_1 := Pred_Q13 (1);
         end if;
         Sum := LShift (X_1 (N) + X_1 (N + 2) + LShift (X_1 (N + 1), 1), 9);
         Sum := SMLAWB (LShift (X_2 (N + 1), 8), Sum, Pred_0);
         Sum := SMLAWB (Sum, LShift (X_1 (N + 1), 11), Pred_1);
         X_2 (N + 1) := Sat_16 (Long_Long_Integer (RShift_Round (Sum, 8)));
      end loop;
      State.Pred_Prev_Q13 := Pred_Q13 (0 .. 1);

      for N in 0 .. Frame_Length - 1 loop
         Sum := X_1 (N + 1) + X_2 (N + 1);
         Diff := X_1 (N + 1) - X_2 (N + 1);
         X_1 (N + 1) := Sat_16 (Long_Long_Integer (Sum));
         X_2 (N + 1) := Sat_16 (Long_Long_Integer (Diff));
      end loop;
   end MS_To_LR;

   procedure Decode
     (D                 : in out Decoder;
      Dec               : in out Ranges.Decoder;
      Output_Channels   : Channel_Count;
      Internal_Channels : Channel_Count;
      Internal_Rate     : Positive;
      Payload_Ms        : Natural;
      Loss              : Loss_Kind;
      New_Packet        : Boolean;
      PCM               : out Int_16_Array;
      Samples           : out Natural;
      Valid             : out Boolean)
   is
      type Frame_Buffers is array (0 .. 1) of Frame_Buffer;
      Channels           : Channel_States renames D.Channels;
      Buffers            : Frame_Buffers := [others => [others => 0]];
      Resampled          : Int_32_Array (0 .. 959) := [others => 0];
      MS_Pred_Q13        : Int_32_Array (0 .. 1) := [others => 0];
      Pulses             : Int_32_Array (0 .. Max_Frame_Length - 1);
      Decode_Only_Middle : Boolean := False;
      Has_Side           : Boolean;
      Stereo_To_Mono     : Boolean;
      Frame_Index        : Integer;
      Coding             : Coding_Kind;
      Decoded            : Natural := 0;
      Fs_kHz             : constant Positive := Internal_Rate / 1_024 + 1;
      LBRR_Symbol        : Int_32;
   begin
      PCM := [others => 0];
      Samples := 0;
      Valid := True;

      if New_Packet then
         for N in 0 .. Internal_Channels - 1 loop
            Channels (N).Frames_Decoded := 0;
         end loop;
      end if;

      if Internal_Channels > D.Internal_Channels then
         Init_Channel (Channels (1));
      end if;

      Stereo_To_Mono := Internal_Channels = 1 and then D.Internal_Channels = 2
        and then Internal_Rate = 1_000 * Channels (0).Fs_kHz;

      if Channels (0).Frames_Decoded = 0 then
         for N in 0 .. Internal_Channels - 1 loop
            case Payload_Ms is
               when 0 | 10 =>
                  Channels (N).Frames_Per_Packet := 1;
                  Channels (N).Subframes := 2;
               when 20 =>
                  Channels (N).Frames_Per_Packet := 1;
                  Channels (N).Subframes := 4;
               when 40 =>
                  Channels (N).Frames_Per_Packet := 2;
                  Channels (N).Subframes := 4;
               when 60 =>
                  Channels (N).Frames_Per_Packet := 3;
                  Channels (N).Subframes := 4;
               when others =>
                  Valid := False;
                  return;
            end case;
            Set_Fs (Channels (N), Fs_kHz);
         end loop;
      end if;

      if Output_Channels = 2 and then Internal_Channels = 2
        and then (D.API_Channels = 1 or else D.Internal_Channels = 1)
      then
         D.Stereo.Pred_Prev_Q13 := [others => 0];
         D.Stereo.Side := [others => 0];
         Channels (1).Resampler := Channels (0).Resampler;
      end if;
      D.API_Channels := Output_Channels;
      D.Internal_Channels := Internal_Channels;

      if Loss /= Lost and then Channels (0).Frames_Decoded = 0 then
         for N in 0 .. Internal_Channels - 1 loop
            for I in 0 .. Channels (N).Frames_Per_Packet - 1 loop
               Channels (N).VAD_Flags (I) := Ranges.Bit_Log_P (Dec, 1);
            end loop;
            Channels (N).LBRR_Flag := Ranges.Bit_Log_P (Dec, 1);
         end loop;
         for N in 0 .. Internal_Channels - 1 loop
            Channels (N).LBRR_Flags := [others => False];
            if Channels (N).LBRR_Flag then
               if Channels (N).Frames_Per_Packet = 1 then
                  Channels (N).LBRR_Flags (0) := True;
               else
                  LBRR_Symbol :=
                    Symbol (Dec, (if Channels (N).Frames_Per_Packet = 2 then T.LBRR_Flags_2_ICDF
                                  else T.LBRR_Flags_3_ICDF)) + 1;
                  for I in 0 .. Channels (N).Frames_Per_Packet - 1 loop
                     Channels (N).LBRR_Flags (I) := RShift (LBRR_Symbol, I) mod 2 = 1;
                  end loop;
               end if;
            end if;
         end loop;

         if Loss = Normal then
            for I in 0 .. Channels (0).Frames_Per_Packet - 1 loop
               for N in 0 .. Internal_Channels - 1 loop
                  if Channels (N).LBRR_Flags (I) then
                     if Internal_Channels = 2 and then N = 0 then
                        Stereo_Decode_Pred (Dec, MS_Pred_Q13);
                        if not Channels (1).LBRR_Flags (I) then
                           Decode_Only_Middle := Symbol (Dec, T.Stereo_Only_Code_Mid_ICDF) = 1;
                        end if;
                     end if;
                     Coding := (if I > 0 and then Channels (N).LBRR_Flags (I - 1) then Conditionally
                                else Independently);
                     Decode_Indices (Channels (N), Dec, I, True, Coding);
                     Decode_Pulses (Dec, Pulses, Channels (N).Indices.Signal_Type, Channels (N).Indices.Quant_Offset,
                                    Channels (N).Frame_Length);
                  end if;
               end loop;
            end loop;
         end if;
      end if;

      if Internal_Channels = 2 then
         if Loss = Normal
           or else (Loss = Redundancy and then Channels (0).LBRR_Flags (Channels (0).Frames_Decoded))
         then
            Stereo_Decode_Pred (Dec, MS_Pred_Q13);
            if (Loss = Normal and then not Channels (1).VAD_Flags (Channels (0).Frames_Decoded))
              or else (Loss = Redundancy and then not Channels (1).LBRR_Flags (Channels (0).Frames_Decoded))
            then
               Decode_Only_Middle := Symbol (Dec, T.Stereo_Only_Code_Mid_ICDF) = 1;
            else
               Decode_Only_Middle := False;
            end if;
         else
            MS_Pred_Q13 := D.Stereo.Pred_Prev_Q13;
         end if;
      end if;

      if Internal_Channels = 2 and then not Decode_Only_Middle and then D.Prev_Decode_Only_Middle then
         Channels (1).Out_Buffer := [others => 0];
         Channels (1).LPC_State_Q14 := [others => 0];
         Channels (1).Lag_Prev := 100;
         Channels (1).Last_Gain_Index := 10;
         Channels (1).Prev_Signal_Type := Inactive;
         Channels (1).First_Frame_After_Reset := True;
      end if;

      if Loss = Normal then
         Has_Side := not Decode_Only_Middle;
      else
         Has_Side := not D.Prev_Decode_Only_Middle
           or else (Internal_Channels = 2 and then Loss = Redundancy
                    and then Channels (1).LBRR_Flags (Channels (1).Frames_Decoded));
      end if;

      for N in 0 .. Internal_Channels - 1 loop
         if N = 0 or else Has_Side then
            Frame_Index := Channels (0).Frames_Decoded - N;
            if Frame_Index <= 0 then
               Coding := Independently;
            elsif Loss = Redundancy then
               Coding := (if Channels (N).LBRR_Flags (Frame_Index - 1) then Conditionally else Independently);
            elsif N > 0 and then D.Prev_Decode_Only_Middle then
               Coding := Independently_No_LTP_Scaling;
            else
               Coding := Conditionally;
            end if;
            Decode_Frame (Channels (N), Dec, Buffers (N), 2, Decoded, Loss, Coding);
         else
            Buffers (N) (2 .. 2 + Decoded - 1) := [others => 0];
         end if;
         Channels (N).Frames_Decoded := Channels (N).Frames_Decoded + 1;
      end loop;

      if Output_Channels = 2 and then Internal_Channels = 2 then
         MS_To_LR (D.Stereo, Buffers (0), Buffers (1), MS_Pred_Q13, Channels (0).Fs_kHz, Decoded);
      else
         Buffers (0) (0 .. 1) := D.Stereo.Mid;
         D.Stereo.Mid := Buffers (0) (Decoded .. Decoded + 1);
      end if;

      Samples := (Decoded * 48_000) / (Channels (0).Fs_kHz * 1_000);

      for N in 0 .. Natural'Min (Output_Channels, Internal_Channels) - 1 loop
         Resample (Channels (N).Resampler, Resampled, Buffers (N), 1, Decoded);
         for I in 0 .. Samples - 1 loop
            PCM (PCM'First + N + Output_Channels * I) := Resampled (I);
         end loop;
      end loop;

      if Output_Channels = 2 and then Internal_Channels = 1 then
         if Stereo_To_Mono then
            Resample (Channels (1).Resampler, Resampled, Buffers (0), 1, Decoded);
            for I in 0 .. Samples - 1 loop
               PCM (PCM'First + 1 + 2 * I) := Resampled (I);
            end loop;
         else
            for I in 0 .. Samples - 1 loop
               PCM (PCM'First + 1 + 2 * I) := PCM (PCM'First + 2 * I);
            end loop;
         end if;
      end if;

      if Channels (0).Prev_Signal_Type = Voiced then
         D.Prev_Pitch_Lag := Natural (Channels (0).Lag_Prev) * (case Channels (0).Fs_kHz is
                                                                   when 8 => 6, when 12 => 4, when others => 3);
      else
         D.Prev_Pitch_Lag := 0;
      end if;

      if Loss = Lost then
         for I in 0 .. D.Internal_Channels - 1 loop
            Channels (I).Last_Gain_Index := 10;
         end loop;
      else
         D.Prev_Decode_Only_Middle := Decode_Only_Middle;
      end if;
   end Decode;

end Audiolib.Internal.Opus.SILK;
