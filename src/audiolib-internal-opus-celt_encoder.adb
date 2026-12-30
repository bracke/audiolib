with Ada.Numerics.Elementary_Functions;
with Ada.Numerics.Long_Elementary_Functions;
with Interfaces;
with Audiolib.Internal.Encoders.Hearing;
with Audiolib.Internal.Opus.CELT_Bands.Shapes;
with Audiolib.Internal.Opus.CELT_MDCT;
with Audiolib.Internal.Opus.Range_Encoders;

package body Audiolib.Internal.Opus.CELT_Encoder is

   use Ada.Numerics.Elementary_Functions;
   use CELT_Bands;
   use Interfaces;

   package Coding renames Range_Encoders;
   package Hearing renames Internal.Encoders.Hearing;
   package Long_Math renames Ada.Numerics.Long_Elementary_Functions;

   LM : constant := 3;
   M  : constant := 2 ** LM;

   Full_Scale : constant := 32_768.0;
   Emphasis   : constant := 0.85;       --  the high pass that the decoder undoes

   function Width (I : Natural) return Natural is (M * (E_Bands (I + 1) - E_Bands (I)));

   procedure Start (S : out State; Channels : Channel_Total; Stop : Positive; Thorough : Boolean) is
   begin
      S := (Channels => Channels, Stop => Stop, Thorough => Thorough, others => <>);
   end Start;

   procedure Analyse (S : in out State; PCM : Float_Array; Sudden : Boolean; Item : out Analysis) is
      Room  : Float_Array (0 .. Overlap + Frame_Size - 1);
      Freq  : Spectrum := [others => 0.0];
      Value : Float;
   begin
      Item := (Channels => S.Channels, Stop => S.Stop, Short => Sudden, others => <>);
      for C in 0 .. S.Channels - 1 loop
         Room (0 .. Overlap - 1) := S.Before (C * Overlap .. (C + 1) * Overlap - 1);
         for K in 0 .. Frame_Size - 1 loop
            Value := PCM (C * Frame_Size + K) * Full_Scale;
            Room (Overlap + K) := Value - Emphasis * S.Last_Sample (C);
            S.Last_Sample (C) := Value;
         end loop;
         S.Before (C * Overlap .. (C + 1) * Overlap - 1) := Room (Frame_Size .. Frame_Size + Overlap - 1);
         for V of Room loop
            Item.Silent := Item.Silent and then abs V < 0.01;
         end loop;
         if Sudden then
            for Block in 0 .. M - 1 loop
               CELT_MDCT.Forward (Room, Block * Short_Size, Freq, C * Frame_Size + Block, M, LM);
            end loop;
         else
            CELT_MDCT.Forward (Room, 0, Freq, C * Frame_Size, 1, 0);
         end if;
      end loop;
      for C in 0 .. S.Channels - 1 loop
         declare
            subtype Band_Values is Hearing.Real_Array (0 .. S.Stop - 1);
            Energy, Logs, Widths, Middles, Quiet, Allowed : Band_Values := [others => 0.0];
            Flat                                          : Hearing.Flags (Band_Values'Range);
            Turn, Weaker                                  : Long_Float;
         begin
            for I in Band_Values'Range loop
               for K in C * Frame_Size + M * E_Bands (I) .. C * Frame_Size + M * E_Bands (I + 1) - 1 loop
                  Energy (I) := Energy (I) + Long_Float (Freq (K)) ** 2;
                  Logs (I) := Logs (I) + Long_Math.Log (Long_Float (Freq (K)) ** 2 + 1.0E-9);
               end loop;
               Item.Amplitudes (C * Bands + I) := Float (Long_Math.Sqrt (Energy (I) + 1.0E-18));
               for K in C * Frame_Size + M * E_Bands (I) .. C * Frame_Size + M * E_Bands (I + 1) - 1 loop
                  Item.X (K) := Freq (K) / Item.Amplitudes (C * Bands + I);
               end loop;
               Item.Log_E (C * Bands + I) :=
                 Float'Max (-10.0, Log (Item.Amplitudes (C * Bands + I), 2.0) - E_Means (I));
               Widths (I) := Long_Float (Width (I));
               Middles (I) := 100.0 * Long_Float (E_Bands (I) + E_Bands (I + 1));
               --  What is hidden follows the sound as it was before the high pass.
               Turn := 2.0 * Ada.Numerics.Pi * Middles (I) / 48_000.0;
               Weaker := 1.0 + Emphasis ** 2 - 2.0 * Emphasis * Long_Math.Cos (Turn);
               Quiet (I) := Hearing.Silence (Middles (I), 1, Full_Scale) * Weaker;
               Energy (I) := (Energy (I) + 1.0E-9) / Weaker;
               Logs (I) := Logs (I) - Widths (I) * Long_Math.Log (Weaker);
               Quiet (I) := Quiet (I) / Weaker;
            end loop;
            Hearing.Hide (Energy, Logs, Widths, Middles, Quiet, Allowed, Flat);
            for I in Band_Values'Range loop
               Item.Wanted (C * Bands + I) := Float (0.5 * Long_Math.Log (Energy (I) / Allowed (I), 2.0));
            end loop;
         end;
      end loop;
   end Analyse;

   function Need (Item : Analysis; Factor : Long_Float) return Long_Float is
      Sum : Long_Float := 40.0;
   begin
      for C in 0 .. Item.Channels - 1 loop
         for I in 0 .. Item.Stop - 1 loop
            Sum := Sum + 2.0
              + Long_Float'Max (0.0, Long_Float (Item.Wanted (C * Bands + I)) - Factor) * Long_Float (Width (I));
         end loop;
      end loop;
      return Sum;
   end Need;

   ----------------
   -- Allocation --
   ----------------

   --  An allocation that is only tried.
   type Trial is record
      Last_Coded : Natural := 0;
   end record;

   --  Keep a band that gets half a bit for each of its coefficients or so, a little less when it was kept before.
   function Worth_Keeping (Band, Bits, Last_Coded : Integer) return Boolean is
     (Bits * 16 > (if Band < Last_Coded then 7 else 9) * Width (Band) * 2 ** Bit_Res);

   procedure Keep_Band (Dec : in out Trial; Band, Bits : Integer; Kept : out Boolean) is
   begin
      Kept := Worth_Keeping (Band, Bits, Dec.Last_Coded);
   end Keep_Band;

   procedure Code_Number (Dec : in out Trial; Total : Unsigned_32; Value : in out Natural) is null;
   procedure Code_Flag (Dec : in out Trial; Value : in out Boolean) is null;

   procedure Try_Allocation is new Allocate (Trial, Keep_Band, Code_Number, Code_Flag);

   type Writer is record
      Coder      : Coding.Encoder;
      Last_Coded : Natural := 0;
   end record;

   procedure Keep_Band (Dec : in out Writer; Band, Bits : Integer; Kept : out Boolean) is
   begin
      Kept := Worth_Keeping (Band, Bits, Dec.Last_Coded);
      Coding.Bit_Log_P (Dec.Coder, Kept, 1);
   end Keep_Band;

   procedure Code_Number (Dec : in out Writer; Total : Unsigned_32; Value : in out Natural) is
   begin
      Coding.Uniform (Dec.Coder, Unsigned_32 (Value), Total);
   end Code_Number;

   procedure Code_Flag (Dec : in out Writer; Value : in out Boolean) is
   begin
      Coding.Bit_Log_P (Dec.Coder, Value, 1);
   end Code_Flag;

   procedure Write_Allocation is new Allocate (Writer, Keep_Band, Code_Number, Code_Flag);

   function Quanta (I : Natural; C : Positive) return Positive is
     (Natural'Min (C * Width (I) * 2 ** Bit_Res, Natural'Max (6 * 2 ** Bit_Res, C * Width (I))));

   --  Choose the slope and the boosts. Bits are the eighths of bits that are left for them and all that follows.
   procedure Choose_Allocation
     (Item : Analysis; Factor : Float; Bits : Integer; Cap : Band_Integers; Intensity : Natural; Dual : Boolean;
      Last_Coded : Natural; Thorough : Boolean; Trim : out Natural; Offsets : out Band_Integers)
   is
      C : constant Positive := Item.Channels;

      --  How much noise is to be heard with a choice.
      function Cost (Trim : Natural; Offsets : Band_Integers) return Float is
         Test       : Trial := (Last_Coded => Last_Coded);
         Balance    : Integer;
         Pulses, Fine, Priority : Band_Integers;
         Coded      : Natural;
         Dual_Used  : Boolean := Dual;
         From       : Natural := Intensity;
         Spent      : Integer := 24;
         Sum        : Float := 0.0;
         Short, Got : Float;
      begin
         for I in 0 .. Item.Stop - 1 loop
            if Offsets (I) > 0 then
               Spent := Spent + (4 + Offsets (I) / Quanta (I, C)) * 2 ** Bit_Res;
            end if;
         end loop;
         Try_Allocation
           (0, Item.Stop, Offsets, Cap, Trim, From, Dual_Used, Bits - Spent, Balance, Pulses, Fine,
            Priority, C, LM, Test, Coded);
         for I in 0 .. Item.Stop - 1 loop
            Got := Float (Pulses (I)) / Float (2 ** Bit_Res * C * Width (I));
            for Ch in 0 .. C - 1 loop
               Short := Float'Max (-3.0, Float'Min (8.0, Item.Wanted (Ch * Bands + I) - Factor - Got));
               Sum := Sum + (if I < 8 then 0.6 else 1.0) * 2.0 ** Short;
            end loop;
         end loop;
         return Sum;
      end Cost;

      Least, Now : Float;
      Better     : Boolean;
      Trying     : Band_Integers;
   begin
      Offsets := [others => 0];
      Trim := 5;
      Least := Cost (5, Offsets);
      for T in 0 .. 10 loop
         Now := (if T = 5 then Least else Cost (T, Offsets));
         if Now < Least then
            Least := Now;
            Trim := T;
         end if;
      end loop;
      if not Thorough then
         return;
      end if;
      for Round in 1 .. 12 loop
         Better := False;
         declare
            Best : Natural := 0;
         begin
            for I in 0 .. Item.Stop - 1 loop
               Trying := Offsets;
               Trying (I) := Trying (I) + Quanta (I, C);
               if Trying (I) <= Cap (I) then
                  Now := Cost (Trim, Trying);
                  if Now < Least * 0.997 then
                     Least := Now;
                     Best := I;
                     Better := True;
                  end if;
               end if;
            end loop;
            exit when not Better;
            Offsets (Best) := Offsets (Best) + Quanta (Best, C);
         end;
      end loop;
   end Choose_Allocation;

   --------------
   -- Energies --
   --------------

   procedure Put_Coarse_Energy
     (Enc : in out Coding.Encoder; Stop : Positive; Log_E : Energies; Old, Rest : in out Energies; Intra : Boolean;
      C : Positive)
   is
      Prob   : constant Natural := LM * 84 + (if Intra then 42 else 0);
      Prev   : array (0 .. 1) of Float := [0.0, 0.0];
      Coef   : constant Float := (if Intra then 0.0 else Pred_Coef (LM));
      Beta   : constant Float := (if Intra then Beta_Intra else Beta_Coef (LM));
      Budget : constant Integer := Coding.Storage (Enc) * 8;
      Left   : Integer;
      Qi     : Integer;
      Guess, Q : Float;
   begin
      for I in 0 .. Stop - 1 loop
         for Ch in 0 .. C - 1 loop
            Left := Budget - Coding.Tell (Enc);
            Guess := Coef * Float'Max (-9.0, Old (I + Ch * Bands)) + Prev (Ch);
            Qi := Integer (Float'Rounding (Log_E (I + Ch * Bands) - Guess));
            if I > 0 and then Left - 3 * C * (Stop - I) < 16 then
               Qi := Integer'Max (-1, Integer'Min (1, Qi));
            end if;
            if Left >= 15 then
               Coding.Laplace
                 (Enc, Qi, Unsigned_32 (E_Prob_Model (Prob + 2 * Integer'Min (I, 20))) * 2 ** 7,
                  E_Prob_Model (Prob + 2 * Integer'Min (I, 20) + 1) * 2 ** 6);
            elsif Left >= 2 then
               Qi := Integer'Max (-1, Integer'Min (1, Qi));
               Coding.ICDF (Enc, (if Qi >= 0 then 2 * Qi else 1), Small_Energy_ICDF, 2);
            elsif Left = 1 then
               Qi := Integer'Max (-1, Integer'Min (0, Qi));
               Coding.Bit_Log_P (Enc, Qi < 0, 1);
            else
               Qi := -1;
            end if;
            Q := Float (Qi);
            Old (I + Ch * Bands) := Guess + Q;
            Rest (I + Ch * Bands) := Log_E (I + Ch * Bands) - Old (I + Ch * Bands);
            Prev (Ch) := Prev (Ch) + Q - Beta * Q;
         end loop;
      end loop;
   end Put_Coarse_Energy;

   procedure Put_Fine_Energy
     (Enc : in out Coding.Encoder; Stop : Positive; Old, Rest : in out Energies; Fine_Quant : Band_Integers;
      C : Positive)
   is
      Q2   : Integer;
      Move : Float;
   begin
      for I in 0 .. Stop - 1 loop
         if Fine_Quant (I) > 0 then
            for Ch in 0 .. C - 1 loop
               Q2 := Integer (Float'Floor
                 (Float'Max (0.0, Float'Min (1.0, Rest (I + Ch * Bands) + 0.5)) * Float (2 ** Fine_Quant (I))));
               Q2 := Integer'Min (Q2, 2 ** Fine_Quant (I) - 1);
               Coding.Raw_Bits (Enc, Unsigned_32 (Q2), Fine_Quant (I));
               Move := (Float (Q2) + 0.5) * Float (2 ** (14 - Fine_Quant (I))) * (1.0 / 16_384.0) - 0.5;
               Old (I + Ch * Bands) := Old (I + Ch * Bands) + Move;
               Rest (I + Ch * Bands) := Rest (I + Ch * Bands) - Move;
            end loop;
         end if;
      end loop;
   end Put_Fine_Energy;

   procedure Put_Last_Energy
     (Enc : in out Coding.Encoder; Stop : Positive; Old, Rest : in out Energies;
      Fine_Quant, Fine_Priority : Band_Integers; Bits_Left : Integer; C : Positive)
   is
      Left : Integer := Bits_Left;
      Up   : Boolean;
      Move : Float;
   begin
      for Prio in 0 .. 1 loop
         for I in 0 .. Stop - 1 loop
            exit when Left < C;
            if Fine_Quant (I) < Max_Fine and then Fine_Priority (I) = Prio then
               for Ch in 0 .. C - 1 loop
                  Up := Rest (I + Ch * Bands) >= 0.0;
                  Coding.Raw_Bits (Enc, Boolean'Pos (Up), 1);
                  Move := (Float (Boolean'Pos (Up)) - 0.5) * Float (2 ** (14 - Fine_Quant (I) - 1))
                    * (1.0 / 16_384.0);
                  Old (I + Ch * Bands) := Old (I + Ch * Bands) + Move;
                  Rest (I + Ch * Bands) := Rest (I + Ch * Bands) - Move;
                  Left := Left - 1;
               end loop;
            end if;
         end loop;
      end loop;
   end Put_Last_Energy;

   ------------------------
   -- Choices for shapes --
   ------------------------

   --  The sum of the sizes of a band's coefficients at another resolution: the smaller, the fewer pulses describe it.
   function Unevenness (Item : Analysis; Band, Change : Integer) return Float is
      N      : constant Positive := Width (Band);
      Blocks : Positive := (if Item.Short then M else 1);
      Size   : Natural := N / Blocks;
      W      : Float_Array (0 .. N - 1);
      Sum    : Float := 0.0;
      Left   : Integer := Change;
   begin
      for C in 0 .. Item.Channels - 1 loop
         W := Item.X (C * Frame_Size + M * E_Bands (Band) .. C * Frame_Size + M * E_Bands (Band + 1) - 1);
         Blocks := (if Item.Short then M else 1);
         Size := N / Blocks;
         Left := Change;
         for K in 0 .. Change - 1 loop
            Haar1 (W, 0, N / 2 ** K, 2 ** K);
         end loop;
         while Left < 0 and then Size mod 2 = 0 loop
            Haar1 (W, 0, Size, Blocks);
            Blocks := Blocks * 2;
            Size := Size / 2;
            Left := Left + 1;
         end loop;
         for V of W loop
            Sum := Sum + abs V;
         end loop;
      end loop;
      return Sum;
   end Unevenness;

   type Choices is array (Band_Index) of Natural range 0 .. 1;

   --  Choose the resolution of every band, and which pair of them the frame uses. A change of the choice costs bits.
   procedure Choose_Resolution (Item : Analysis; Choice : out Choices; Second : out Boolean) is
      Row   : constant Natural := (if Item.Short then 4 else 0);
      Price : constant := 0.04;
      Best  : Float := Float'Last;
   begin
      Choice := [others => 0];
      Second := False;
      for Pair in 0 .. 1 loop
         declare
            Total : array (0 .. 1) of Float := [0.0, 0.1];
            From  : array (Band_Index, 0 .. 1) of Natural := [others => [others => 0]];
            Next  : array (0 .. 1) of Float;
            Size  : array (0 .. 1) of Float;
            Now   : Natural;
         begin
            for I in 0 .. Item.Stop - 1 loop
               for K in 0 .. 1 loop
                  Size (K) := Unevenness (Item, I, Tf_Select_Table (LM, Row + 2 * Pair + K))
                    / Sqrt (Float (Width (I)));
               end loop;
               for K in 0 .. 1 loop
                  From (I, K) := (if Total (K) <= Total (1 - K) + Price then K else 1 - K);
                  Next (K) := Float'Min (Total (K), Total (1 - K) + Price) + Size (K);
               end loop;
               Total := [Next (0), Next (1)];
            end loop;
            Now := (if Total (1) < Total (0) then 1 else 0);
            if Total (Now) < Best - (if Pair = 1 then 0.02 else 0.0) then
               Best := Total (Now);
               Second := Pair = 1;
               for I in reverse 0 .. Item.Stop - 1 loop
                  Choice (I) := Now;
                  Now := From (I, Now);
               end loop;
            end if;
         end;
      end loop;
   end Choose_Resolution;

   --  How far the pulses are spread out: much in noise, not at all in lone tones.
   function Choose_Spread (Item : Analysis) return Natural is
      Sum, Count, Size : Float := 0.0;
   begin
      for C in 0 .. Item.Channels - 1 loop
         for I in 8 .. Item.Stop - 1 loop
            Size := 0.0;
            for K in C * Frame_Size + M * E_Bands (I) .. C * Frame_Size + M * E_Bands (I + 1) - 1 loop
               Size := Size + abs Item.X (K);
            end loop;
            Sum := Sum + Size * Size / Float (Width (I));
            Count := Count + 1.0;
         end loop;
      end loop;
      Sum := Sum / Count;
      return (if Sum > 0.56 then 3 elsif Sum > 0.35 then 2 elsif Sum > 0.2 then 1 else 0);
   end Choose_Spread;

   --  Whether left and right by themselves are more uneven than middle and side.
   function Choose_Dual (Item : Analysis) return Boolean is
      Apart, Joined, L, R : Float := 0.0;
   begin
      for K in 0 .. M * E_Bands (13) - 1 loop
         L := Item.X (K);
         R := Item.X (Frame_Size + K);
         Apart := Apart + abs L + abs R;
         Joined := Joined + 0.707_106_78 * (abs (L + R) + abs (L - R));
      end loop;
      return Apart < 0.98 * Joined;
   end Choose_Dual;

   -------------
   -- A frame --
   -------------

   procedure Encode (S : in out State; Item : Analysis; Factor : Long_Float; Data : out Byte_Array) is
      C         : constant Positive := S.Channels;
      Enc       : Coding.Encoder;
      Total     : Integer := 8 * Data'Length;
      Rate      : constant Natural := 50 * Total;       --  bits a second
      Rest      : Energies := [others => 0.0];
      Tf_Res    : Band_Integers := [others => 0];
      Spread    : Natural := 2;
      Cap, Offsets, Pulses, Fine_Quant, Fine_Priority : Band_Integers := [others => 0];
      Trim      : Natural := 5;
      Intensity : Natural := 0;
      Dual      : Boolean := False;
      Bits, Balance : Integer;
      Reserved  : Natural;
      Coded     : Natural;
   begin
      Coding.Start (Enc, Data'Length);
      Coding.Bit_Log_P (Enc, Item.Silent, 15);
      if Item.Silent then
         Coding.Finish (Enc, Data);
         S.Old_Band_E := [others => -28.0];
         for Ch in 0 .. 1 loop
            for I in S.Stop .. Bands - 1 loop
               S.Old_Band_E (Ch * Bands + I) := 0.0;
            end loop;
         end loop;
         return;
      end if;
      if Coding.Tell (Enc) + 16 <= Total then
         Coding.Bit_Log_P (Enc, False, 1);        --  no filter for the pitch
      end if;
      if Coding.Tell (Enc) + 3 <= Total then
         Coding.Bit_Log_P (Enc, Item.Short, 3);
      end if;
      --  The energies from those of the frame before, or by themselves when that is shorter.
      declare
         Alone     : Coding.Encoder := Enc;
         Alone_Old : Energies := S.Old_Band_E;
         Alone_Rest : Energies := Rest;
      begin
         if Coding.Tell (Enc) + 3 <= Total then
            Coding.Bit_Log_P (Enc, False, 3);
            Coding.Bit_Log_P (Alone, True, 3);
            Put_Coarse_Energy (Alone, S.Stop, Item.Log_E, Alone_Old, Alone_Rest, True, C);
         end if;
         Put_Coarse_Energy (Enc, S.Stop, Item.Log_E, S.Old_Band_E, Rest, False, C);
         if Coding.Tell (Alone) > 6 and then (S.Fresh or else Coding.Tell_Frac (Alone) < Coding.Tell_Frac (Enc)) then
            Enc := Alone;
            S.Old_Band_E := Alone_Old;
            Rest := Alone_Rest;
         end if;
      end;
      S.Fresh := False;
      declare
         Choice   : Choices;
         Second   : Boolean;
         Row      : constant Natural := (if Item.Short then 4 else 0);
         Log_P    : Positive := (if Item.Short then 2 else 4);
         Selects  : constant Boolean := Coding.Tell (Enc) + Log_P + 1 <= Total;
         Budget   : constant Integer := Total - Boolean'Pos (Selects);
         Now      : Natural := 0;
         Changed  : Natural := 0;
      begin
         Choose_Resolution (Item, Choice, Second);
         for I in 0 .. S.Stop - 1 loop
            if Coding.Tell (Enc) + Log_P <= Budget then
               Coding.Bit_Log_P (Enc, Choice (I) /= Now, Log_P);
               Now := Choice (I);
               Changed := Natural'Max (Changed, Now);
            end if;
            Tf_Res (I) := Now;
            Log_P := (if Item.Short then 4 else 5);
         end loop;
         if Selects and then Tf_Select_Table (LM, Row + Changed) /= Tf_Select_Table (LM, Row + 2 + Changed) then
            Coding.Bit_Log_P (Enc, Second, 1);
         else
            Second := False;
         end if;
         for I in 0 .. S.Stop - 1 loop
            Tf_Res (I) := Tf_Select_Table (LM, Row + 2 * Boolean'Pos (Second) + Tf_Res (I));
         end loop;
      end;
      if Coding.Tell (Enc) + 4 <= Total then
         Spread := Choose_Spread (Item);
         Coding.ICDF (Enc, Spread, Spread_ICDF, 5);
      end if;
      if C = 2 then
         --  From this band on the two channels share one shape.
         Intensity := Natural'Min
           (S.Stop, (if Rate < 32_000 then 13 elsif Rate < 48_000 then 15 elsif Rate < 64_000 then 17
                     elsif Rate < 80_000 then 18 elsif Rate < 96_000 then 19 elsif Rate < 112_000 then 20 else 21));
         Dual := Choose_Dual (Item);
      end if;
      Init_Caps (Cap, LM, C);
      Choose_Allocation
        (Item, Float (Factor), Total * 2 ** Bit_Res - Coding.Tell_Frac (Enc) - 1, Cap, Intensity, Dual, S.Last_Coded,
         S.Thorough, Trim, Offsets);
      Total := Total * 2 ** Bit_Res;
      declare
         First_Log_P : Natural := 6;
         Log_P       : Natural;
         Boost       : Natural;
         Boosts      : Integer := Total;
         More        : Boolean;
      begin
         for I in 0 .. S.Stop - 1 loop
            Log_P := First_Log_P;
            Boost := 0;
            while Coding.Tell_Frac (Enc) + Log_P * 2 ** Bit_Res < Boosts and then Boost < Cap (I) loop
               More := Boost < Offsets (I);
               Coding.Bit_Log_P (Enc, More, Log_P);
               exit when not More;
               Boost := Boost + Quanta (I, C);
               Boosts := Boosts - Quanta (I, C);
               Log_P := 1;
            end loop;
            Offsets (I) := Boost;
            if Boost > 0 then
               First_Log_P := Natural'Max (2, First_Log_P - 1);
            end if;
         end loop;
         if Coding.Tell_Frac (Enc) + 6 * 2 ** Bit_Res <= Boosts then
            Coding.ICDF (Enc, Trim, Trim_ICDF, 7);
         else
            Trim := 5;
         end if;
      end;
      Bits := Total - Coding.Tell_Frac (Enc) - 1;
      Reserved := (if Item.Short and then Bits >= (LM + 2) * 2 ** Bit_Res then 2 ** Bit_Res else 0);
      Bits := Bits - Reserved;
      declare
         Both : Writer := (Enc, S.Last_Coded);
      begin
         Write_Allocation
           (0, S.Stop, Offsets, Cap, Trim, Intensity, Dual, Bits, Balance, Pulses, Fine_Quant, Fine_Priority, C, LM,
            Both, Coded);
         Enc := Both.Coder;
      end;
      S.Last_Coded := Coded;
      Put_Fine_Energy (Enc, S.Stop, S.Old_Band_E, Rest, Fine_Quant, C);
      Shapes.Write
        (0, S.Stop, Item.X, Item.Amplitudes, C, Pulses, Item.Short, Spread, Dual, Intensity, Tf_Res, Total - Reserved,
         Balance, Enc, LM, Coded);
      if Reserved > 0 then
         Coding.Raw_Bits (Enc, 1, 1);             --  fill what collapsed in one of the short blocks
      end if;
      Put_Last_Energy
        (Enc, S.Stop, S.Old_Band_E, Rest, Fine_Quant, Fine_Priority, 8 * Data'Length - Coding.Tell (Enc), C);
      if C = 1 then
         S.Old_Band_E (Bands .. 2 * Bands - 1) := S.Old_Band_E (0 .. Bands - 1);
      end if;
      for Ch in 0 .. 1 loop
         for I in S.Stop .. Bands - 1 loop
            S.Old_Band_E (Ch * Bands + I) := 0.0;
         end loop;
      end loop;
      Coding.Finish (Enc, Data);
   end Encode;

end Audiolib.Internal.Opus.CELT_Encoder;
