with Ada.Numerics.Long_Elementary_Functions;
with Audiolib.Internal.AMR_Wideband;
with Audiolib.Internal.USAC_Lattice;
with Audiolib.Internal.USAC_Tables;

package body Audiolib.Internal.USAC_Speech is

   use Ada.Numerics.Long_Elementary_Functions;
   use USAC_Bits;

   package T renames Audiolib.Internal.USAC_Tables;

   Emphasis : constant := 0.68;   --  the weight of the sample before in the filter that lifts high frequencies
   Damping  : constant := 0.92;   --  of the prediction filter where it shapes noise

   ---------------
   -- Transform --
   ---------------

   procedure Prepare (Item : in out Tables; Lines : Frame_Lines; Rate : Positive) is
   begin
      Item.Lines := Lines;
      Item.Rate := Rate;
      for I in Item.Plans'Range loop
         MDCT.Prepare (Item.Plans (I), 2 * Lines / 2 ** I);
      end loop;
   end Prepare;

   --  The inverse transform: twice as many samples as lines, not scaled.
   procedure Transform (Core : Tables; Lines : Real_Array; Output : out Real_Array) is
      Step : Natural := 0;
   begin
      while Core.Lines / 2 ** Step > Lines'Length loop
         Step := Step + 1;
      end loop;
      MDCT.Inverse (Core.Plans (Step), Lines, Output);
   end Transform;

   --  The DCT-IV, not scaled.
   procedure Transform_Four (Core : Tables; Lines : Real_Array; Output : out Real_Array) is
      Count  : constant Positive := Lines'Length;
      Folded : Real_Array (0 .. 2 * Count - 1);
   begin
      Transform (Core, Lines, Folded);
      for K in 0 .. Count - 1 loop
         --  The transform's output is this one shifted by half its length, and mirrored.
         Output (Output'First + K) :=
           (if K >= Count / 2 then Folded (K - Count / 2) else -Folded (3 * Count / 2 - 1 - K));
      end loop;
   end Transform_Four;

   --  The rising sine slope of Length samples.
   function Rise (K, Length : Natural) return Long_Float is
     (Sin (Ada.Numerics.Pi * (Long_Float (K) + 0.5) / Long_Float (2 * Length)));

   -------------
   -- Filters --
   -------------

   function Damped (Item : Filter) return Filter is
      Result : Filter := Item;
      Factor : Long_Float := 1.0;
   begin
      for I in 1 .. Order loop
         Factor := Factor * Damping;
         Result (I) := Item (I) * Factor;
      end loop;
      return Result;
   end Damped;

   --  What the prediction leaves of Input: samples From on, with Order samples before them.
   procedure Take_Residual (By : Filter; Input : Real_Array; From, Count : Integer; Output : in out Real_Array;
                            To : Integer)
   is
      Sum : Long_Float;
   begin
      for K in 0 .. Count - 1 loop
         Sum := Input (From + K);
         for I in 1 .. Order loop
            Sum := Sum + By (I) * Input (From + K - I);
         end loop;
         Output (To + K) := Sum;
      end loop;
   end Take_Residual;

   --  The opposite, in place, from From on; the Order samples before are the memory.
   procedure Synthesise (By : Filter; Samples : in out Real_Array; From, Count : Integer) is
      Sum : Long_Float;
   begin
      for K in From .. From + Count - 1 loop
         Sum := Samples (K);
         for I in 1 .. Order loop
            Sum := Sum - By (I) * Samples (K - I);
         end loop;
         Samples (K) := Sum;
      end loop;
   end Synthesise;

   --  The filter that belongs to the cosines of line spectral frequencies.
   function To_Filter (Pairs : Frequencies) return Filter is
      Half : constant := Order / 2;
      type Polynomial is array (0 .. Half) of Long_Float;

      function Product (First : Positive) return Polynomial is
         Result : Polynomial := [0 => 1.0, others => 0.0];
         B      : Long_Float := -2.0 * Pairs (First);
      begin
         Result (1) := B;
         for I in 2 .. Half loop
            B := -2.0 * Pairs (First + 2 * (I - 1));
            Result (I) := B * Result (I - 1) + 2.0 * Result (I - 2);
            for J in reverse 2 .. I - 1 loop
               Result (J) := Result (J) + B * Result (J - 1) + Result (J - 2);
            end loop;
            Result (1) := Result (1) + B;
         end loop;
         return Result;
      end Product;

      Even   : Polynomial := Product (1);
      Odd    : Polynomial := Product (2);
      Result : Filter := [0 => 1.0, others => 0.0];
   begin
      for I in reverse 1 .. Half loop
         Even (I) := Even (I) + Even (I - 1);
         Odd (I) := Odd (I) - Odd (I - 1);
      end loop;
      for I in 1 .. Half loop
         Result (I) := 0.5 * (Even (I) + Odd (I));
         Result (Order + 1 - I) := 0.5 * (Even (I) - Odd (I));
      end loop;
      return Result;
   end To_Filter;

   --  Line spectral frequencies are in units of 1/6400 of the band.
   Band : constant := 6_400.0;

   function To_Pairs (Lines : Frequencies) return Frequencies is
     [for I in Frequencies'Range => Cos (Lines (I) * Ada.Numerics.Pi / Band)];

   function To_Lines (Pairs : Frequencies) return Frequencies is
     [for I in Frequencies'Range =>
        Arccos (Long_Float'Max (-1.0, Long_Float'Min (1.0, Pairs (I)))) * Band / Ada.Numerics.Pi];

   function Between (A, B : Frequencies; Part : Long_Float) return Frequencies is
     [for I in Frequencies'Range => A (I) * (1.0 - Part) + B (I) * Part];

   -----------------
   -- Corrections --
   -----------------

   procedure Read_Correction
     (Bits      : in out USAC_Bits.Reader;
      Data      : Byte_Array;
      Count     : Positive;
      With_Gain : Boolean;
      Result    : out Correction)
   is
      Value : USAC_Lattice.Point;
   begin
      Result := (Present => True, others => <>);
      if With_Gain then
         Result.Gain := Get (Bits, Data, 7);
      end if;
      for Part in 0 .. Count / 8 - 1 loop
         USAC_Lattice.Read (Bits, Data, USAC_Lattice.Unary (Bits, Data), Value);
         for I in Value'Range loop
            Result.Lines (8 * Part + I) := Value (I);
         end loop;
      end loop;
   end Read_Correction;

   --  From the lines of a correction to its samples: transformed, then filtered by the damped Shaped_By over twice
   --  their number.
   procedure Make_Correction (Core : Tables; Lines : Real_Array; Shaped_By : Filter; Result : out Real_Array) is
      Count   : constant Positive := Lines'Length;
      Samples : Real_Array (-Order .. 2 * Count - 1) := [others => 0.0];
   begin
      Transform_Four (Core, Lines, Samples (0 .. Count - 1));
      Synthesise (Damped (Shaped_By), Samples, 0, 2 * Count);
      Result := Samples (0 .. Result'Length - 1);
   end Make_Correction;

   --  Add the ringing of speech, and its mirror image, under the slopes that the transform behind it lacks.
   procedure Add_Ringing (Item : State; Core : Tables; Count : Positive; To : in out Real_Array) is
      Middle : constant Positive := 1 + Core.Lines / 8;
   begin
      for I in 0 .. Count - 1 loop
         To (To'First + I) := To (To'First + I)
           + Item.Ringing (Middle + I) * (1.0 - Rise (Count + I, 2 * Count) ** 2)
           + Item.Ringing (Middle - 1 - I) * Rise (Count - 1 - I, 2 * Count) * Rise (Count + I, 2 * Count);
      end loop;
   end Add_Ringing;

   procedure Correct (Item : State; Core : Tables; Given : Correction; Count : Positive; Result : out Real_Array) is
      Gain  : constant Long_Float := 10.0 ** (Long_Float (Given.Gain) / 28.0);
      Lines : constant Real_Array (0 .. Count - 1) := [for I in 0 .. Count - 1 => Gain * Long_Float (Given.Lines (I))];
   begin
      Make_Correction (Core, Lines, Item.Last_Filter, Result);
      Add_Ringing (Item, Core, Count, Result);
   end Correct;

   ------------------
   -- Filter codes --
   ------------------

   --  The sets of a frame: number 0 belongs to its beginning, K to the end of quarter K.
   type Set_List is array (0 .. 4) of Frequencies;

   --  Which set another is coded from.
   type Prediction_Kind is (Alone, Middle, Near, Far);

   --  Add a coded difference to Set.
   procedure Refine (Bits : in out USAC_Bits.Reader; Data : Byte_Array; Kind : Prediction_Kind; Books : Prediction_Kind;
                     Set : in out Frequencies)
   is
      Weight : constant Long_Float := (case Kind is when Alone => 60.0, when Middle => 65.0, when Near => 64.0,
                                                    when Far => 63.0) / 400.0;
      type Book_Pair is array (0 .. 1) of Natural;
      Number : Book_Pair;
      Value  : USAC_Lattice.Point;
      Before : constant Frequencies := Set;
      Gap    : constant := 50.0;
      Bound  : Long_Float;

      function Distance (I : Positive) return Long_Float is
        (Long_Float'Max (0.0, (if I > Order then Band else Before (I)) - (if I = 1 then 0.0 else Before (I - 1))));
   begin
      if Books = Middle then
         for N of Number loop
            N := USAC_Lattice.Unary (Bits, Data);
         end loop;
      else
         for N of Number loop
            N := 2 + Get (Bits, Data, 2);
         end loop;
         for N of Number loop
            if N > 4 then
               N := USAC_Lattice.Unary (Bits, Data);
               if Books = Near then
                  N := (if N = 0 then 0 else N + 3);
               else
                  N := (case N is when 0 => 5, when 2 => 6, when 3 => 0, when others => N + 3);
               end if;
            end if;
         end loop;
      end if;
      for Half in Number'Range loop
         if Number (Half) > USAC_Lattice.Max_Book then
            Bits.Overrun := True;
            return;
         end if;
         USAC_Lattice.Read (Bits, Data, Number (Half), Value);
         for I in Value'Range loop
            Set (8 * Half + I + 1) := Set (8 * Half + I + 1)
              + Long_Float (Value (I)) * Weight * Sqrt (Distance (8 * Half + I + 1) * Distance (8 * Half + I + 2));
         end loop;
      end loop;
      --  Keep them apart.
      Bound := Gap;
      for Value of Set loop
         Value := Long_Float'Max (Value, Bound);
         Bound := Value + Gap;
      end loop;
      Bound := Band - Gap;
      for Value of reverse Set loop
         Value := Long_Float'Min (Value, Bound);
         Bound := Value - Gap;
      end loop;
   end Refine;

   type Mode_List is array (1 .. 4) of Quarter_Mode;

   procedure Read_Sets
     (Bits     : in out USAC_Bits.Reader;
      Data     : Byte_Array;
      Modes    : Mode_List;
      Starting : Boolean;
      Sets     : in out Set_List)
   is
      procedure Read_Alone (Set : out Frequencies) is
         Index : constant Natural := Get (Bits, Data, 8);
      begin
         Set := [for I in Frequencies'Range => T.Absolute_Frequencies (Index, I)];
         Refine (Bits, Data, Alone, Alone, Set);
      end Read_Alone;
   begin
      Read_Alone (Sets (4));
      if Starting then
         if Flag (Bits, Data) then
            Sets (0) := Sets (4);
            Refine (Bits, Data, Far, Alone, Sets (0));
         else
            Read_Alone (Sets (0));
         end if;
      end if;
      if Modes (1) < 3 then
         if Flag (Bits, Data) then
            Sets (2) := Sets (4);
            Refine (Bits, Data, Far, Alone, Sets (2));
         else
            Read_Alone (Sets (2));
         end if;
      end if;
      if Modes (1) < 2 then
         if not Flag (Bits, Data) then
            Sets (1) := Sets (2);
            Refine (Bits, Data, Near, Near, Sets (1));
         elsif not Flag (Bits, Data) then
            Read_Alone (Sets (1));
         else
            Sets (1) := Between (Sets (0), Sets (2), 0.5);
         end if;
      end if;
      if Modes (3) < 2 then
         if not Flag (Bits, Data) then
            Sets (3) := Between (Sets (2), Sets (4), 0.5);
            Refine (Bits, Data, Middle, Middle, Sets (3));
         elsif not Flag (Bits, Data) then
            Read_Alone (Sets (3));
         else
            Sets (3) := (if Flag (Bits, Data) then Sets (4) else Sets (2));
            Refine (Bits, Data, Near, Near, Sets (3));
         end if;
      end if;
   end Read_Sets;

   ------------
   -- Speech --
   ------------

   subtype Sub_Samples is Real_Array (0 .. Sub_Frame - 1);

   --  What a part of 64 samples coded as speech holds.
   type Speech_Part is record
      Lag      : Natural range 0 .. 511 := 0;
      Unsmooth : Boolean := False;   --  the prediction from the past keeps its high frequencies
      Code     : Sub_Samples := [others => 0.0];
      Gain     : Natural range 0 .. 127 := 0;
   end record;
   type Part_List is array (0 .. 3) of Speech_Part;

   --  What a quarter holds, in either coding.
   type Quarter is record
      Repair : Correction;
      Energy : Natural range 0 .. 3 := 0;
      Parts  : Part_List;
      Noise  : Natural range 0 .. 7 := 0;
      Gain   : Natural range 0 .. 127 := 0;
   end record;
   type Quarter_List is array (1 .. 4) of Quarter;

   --  The pulses, by the bits they take: 20, 28, 36, 44, 52, 64, 12 and 16.
   procedure Read_Code (Bits : in out USAC_Bits.Reader; Data : Byte_Array; Kind : Natural; Code : out Sub_Samples) is
      procedure Put (Index : Natural; Count, Track : Natural) is
         Found : AMR_Wideband.Pulses := [others => 0];
         Place : Natural := 0;
         To    : Natural;
      begin
         AMR_Wideband.Read_Pulses (Index, 4, 0, Count, Found, Place);
         for K in 0 .. Count - 1 loop
            To := Found (K) mod 16 * 4 + Track;
            Code (To) := Code (To) + (if Found (K) < 16 then 1.0 else -1.0);
         end loop;
      end Put;

      Upper : array (0 .. 3) of Natural;
      Free  : Natural;   --  the track without a pulse
      Track : Natural;
   begin
      Code := [others => 0.0];
      case Kind is
         when 0 .. 4 =>
            for K in 0 .. 3 loop
               declare
                  Count : constant Positive := (case Kind is when 0 => 1, when 1 => (if K < 2 then 2 else 1),
                                                             when 2 => 2, when 3 => (if K < 2 then 3 else 2),
                                                             when others => 3);
               begin
                  Put (Get (Bits, Data, 4 * Count + 1), Count, K);
               end;
            end loop;
         when 5 =>
            for Value of Upper loop
               Value := Get (Bits, Data, 2);
            end loop;
            for K in 0 .. 3 loop
               Put (Upper (K) * 2 ** 14 + Get (Bits, Data, 14), 4, K);
            end loop;
         when 6 =>
            for K in 0 .. 1 loop
               Track := 2 * Get (Bits, Data, 1) + K;
               Put (Get (Bits, Data, 5), 1, Track);
            end loop;
         when others =>
            Free := (if Flag (Bits, Data) then 3 else 1);
            for K in 0 .. 3 loop
               if K /= Free then
                  Put (Get (Bits, Data, 5), 1, K);
               end if;
            end loop;
      end case;
   end Read_Code;

   ------------
   -- Decode --
   ------------

   Origin : constant := Longest_Lag + Max_Delay;   --  room for the past before a frame

   --  Subtract, below the pitch, what does not repeat with it: Samples from Start on, Count of them, go to Output from
   --  index 0 on, a part of 64 samples later. Ahead is how many samples exist behind the last part.
   procedure Filter_Bass
     (Samples      : Real_Array;
      Start, Count : Integer;
      Ahead        : Integer;
      Lags         : Lag_List;
      Gains        : Gain_List;
      Memory       : in out Real_Array;
      Output       : out Real_Array)
   is
      Before : constant := 96;
      Noise  : Real_Array (0 .. Bass_Reach + 2 * Sub_Frame - 1);
      Lag    : Natural;
      Gain   : Long_Float;
      Energy, Product, Other : Long_Float;
      Place  : Integer;
      Both   : Integer;   --  the samples for which one a lag later exists
   begin
      for K in 0 .. Count - 1 loop
         Output (Output'First + K) := Samples (Start - Sub_Frame + K);
      end loop;
      for Part in 0 .. Count / Sub_Frame - 1 loop
         Place := Start + Part * Sub_Frame;
         Lag := Lags (Part);
         Gain := Long_Float'Max (0.0, Long_Float'Min (1.0, Gains (Part)));
         Noise (Bass_Reach + Sub_Frame .. Noise'Last) := [others => 0.0];
         if Gain > 0.0 then
            --  Half the lag, when the signal repeats with that as well.
            Energy := 0.01;
            Product := 0.01;
            Other := 0.01;
            for K in Place - Before .. Place + Sub_Frame - 1 loop
               Energy := Energy + Samples (K) ** 2;
               Product := Product + Samples (K) * Samples (K - Lag / 2);
               Other := Other + Samples (K - Lag / 2) ** 2;
            end loop;
            if Product > 0.95 * Sqrt (Energy * Other) then
               Lag := Lag / 2;
            end if;
            Both := Integer'Max (0, Integer'Min (Sub_Frame, Count + Ahead - Lag - Part * Sub_Frame));
            if Both > 0 then
               Energy := 0.01;
               Other := 0.01;
               for K in Place .. Place + Both - 1 loop
                  Energy := Energy + Samples (K) ** 2;
                  Other := Other + Samples (K + Lag) ** 2;
               end loop;
               Gain := Long_Float'Min (Gain, Sqrt (Energy / Other));
            end if;
            for K in 0 .. Sub_Frame - 1 loop
               Noise (Bass_Reach + Sub_Frame + K) := 0.5 * Gain
                 * (Samples (Place + K)
                    - (if K < Both then 0.5 * Samples (Place + K - Lag) + 0.5 * Samples (Place + K + Lag)
                       else Samples (Place + K - Lag)));
            end loop;
         end if;
         Noise (0 .. Bass_Reach + Sub_Frame - 1) := Memory;
         Memory := Noise (Sub_Frame .. Bass_Reach + 2 * Sub_Frame - 1);
         for K in 0 .. Sub_Frame - 1 loop
            declare
               Sum : Long_Float := T.Bass_Filter (0) * Noise (Bass_Reach + K);
            begin
               for J in 1 .. Bass_Reach loop
                  Sum := Sum + T.Bass_Filter (J) * (Noise (Bass_Reach + K - J) + Noise (Bass_Reach + K + J));
               end loop;
               Output (Output'First + Part * Sub_Frame + K) := Output (Output'First + Part * Sub_Frame + K) - Sum;
            end;
         end loop;
      end loop;
   end Filter_Bass;

   --  How strongly Samples repeat after Lag, for the postfilter; only where a gain was sent.
   procedure Measure_Gains (Samples : Real_Array; Start : Integer; Count : Natural; Lags : Lag_List;
                            Gains : in out Gain_List)
   is
      Product, Energy : Long_Float;
   begin
      for Part in 0 .. Count - 1 loop
         if Gains (Part) > 0.0 then
            Product := 0.0;
            Energy := 1.0E-6;
            for K in Start + Part * Sub_Frame .. Start + (Part + 1) * Sub_Frame - 1 loop
               Product := Product + Samples (K) * Samples (K - Lags (Part));
               Energy := Energy + Samples (K - Lags (Part)) ** 2;
            end loop;
            Gains (Part) := Product / Energy;
         end if;
      end loop;
   end Measure_Gains;

   --  The delay of the postfilter in parts, and in samples.
   function Delay_Parts (Core : Tables) return Positive is (Core.Lines / 128 - 1);
   function Delay_Of (Core : Tables) return Positive is (Delay_Parts (Core) * Sub_Frame);

   procedure Enter (Item : out State; Core : Tables; Overlap : in out Real_Array; After_Short : Boolean) is
      Half  : constant Positive := Core.Lines / 2;
      Slope : constant Positive := (if After_Short then Core.Lines / 16 else Core.Lines / 8);   --  half its length
      Reach : constant Positive := Core.Lines / 8;
   begin
      Item := (others => <>);
      Item.Last_Mode := (if After_Short then -2 else -1);
      Item.Old_Lines := [for I in Frequencies'Range => 375.0 * Long_Float (I)];
      Item.Old_Pairs := [for I in Frequencies'Range =>
                           Cos (Ada.Numerics.Pi * Long_Float (I) / Long_Float (Order + 1))];
      for I in 0 .. 2 * Slope - 1 loop
         Overlap (Half - Slope + I) := Overlap (Half - Slope + I) * Rise (2 * Slope - 1 - I, 2 * Slope);
      end loop;
      Overlap (Half + Slope .. Core.Lines - 1) := [others => 0.0];
      Item.Ringing (Reach - Slope .. Reach + Slope) := Overlap (Half - Slope - 1 .. Half + Slope - 1);
   end Enter;

   procedure Decode
     (Item        : in out State;
      Core        : Tables;
      Bits        : in out USAC_Bits.Reader;
      Data        : Byte_Array;
      Independent : Boolean;
      Context     : in out USAC_Spectrum.Coder_Context;
      Seed        : in out Interfaces.Unsigned_32;
      Entered     : Boolean;
      After_Short : Boolean;
      Before      : Real_Array;
      Overlap     : in out Real_Array;
      Output      : out Real_Array;
      Valid       : out Boolean)
   is
      Length  : constant Positive := Core.Lines;
      Quart   : constant Positive := Length / 4;
      Reach_F : constant Positive := Length / 8;             --  of a correction
      Parts   : constant Positive := Quart / Sub_Frame;      --  in a quarter: 4 or 3
      Late    : constant Positive := Delay_Parts (Core);

      Kind     : constant Natural := Get (Bits, Data, 3);    --  how many pulses speech has
      Code     : constant Natural := Get (Bits, Data, 5);
      Modes    : Mode_List;
      Bass     : Boolean;
      Starting : Boolean;
      Repaired : Boolean;
      Quarters : Quarter_List;
      Levels   : USAC_Spectrum.Level_List (0 .. Max_Frame - 1) := [others => 0];
      First_Repair : Correction;                             --  behind a frame of the frequency domain
      Repair_Reach : Positive := Reach_F;
      Sets     : Set_List := [others => [others => 0.0]];
      Lags     : Lag_List := [others => Sub_Frame];
      Gains    : Gain_List := [others => 0.0];

      --  At the lowest rates lags are shorter than the filter that reads around them, so it looks ahead by up to 16.
      Excitation : Real_Array (-(Longest_Lag + Reach) .. Max_Frame + 16) := [others => 0.0];
      Synthesis  : Real_Array (-Origin .. Max_Frame + 128 - 1) := [others => 0.0];

      procedure Read_Quarters is
         Q         : Positive := 1;
         Last      : Integer := Item.Last_Mode;
         First_TCX : Boolean := True;
         Reset     : Boolean;
         Count     : Positive;
      begin
         while Q <= 4 loop
            if (if Q = 1 then not Starting and then Repaired
                else (Last = 0 and then Modes (Q) > 0) or else (Last > 0 and then Modes (Q) = 0))
            then
               Read_Correction (Bits, Data, Reach_F, False, Quarters (Q).Repair);
            end if;
            if Modes (Q) = 0 then
               Quarters (Q).Energy := Get (Bits, Data, 2);
               for P in 0 .. Parts - 1 loop
                  declare
                     Part : Speech_Part renames Quarters (Q).Parts (P);
                  begin
                     Part.Lag := Get (Bits, Data, (if P = 0 or else (Parts = 4 and then P = 2) then 9 else 6));
                     Part.Unsmooth := Flag (Bits, Data);
                     Read_Code (Bits, Data, Kind, Part.Code);
                     Part.Gain := Get (Bits, Data, 7);
                  end;
               end loop;
               Last := 0;
               Q := Q + 1;
            else
               Quarters (Q).Noise := Get (Bits, Data, 3);
               Quarters (Q).Gain := Get (Bits, Data, 7);
               Reset := First_TCX and then (Independent or else Flag (Bits, Data));
               First_TCX := False;
               Count := 2 ** Natural (Modes (Q) - 1);
               USAC_Spectrum.Fit (Context, Count * Quart, Reset);
               USAC_Spectrum.Read_Window
                 (Bits, Data, Context, Count * Quart,
                  Levels ((Q - 1) * Quart .. (Q - 1 + Count) * Quart - 1), Valid);
               if not Valid then
                  return;
               end if;
               Last := Integer (Modes (Q));
               Q := Q + Count;
            end if;
         end loop;
      end Read_Quarters;

      --  Bring the output of the frequency domain before this frame into the histories that speech predicts from.
      procedure Take_Over is
         Same    : constant Filter := To_Filter (Item.Old_Pairs);
         Longer  : constant Boolean := Modes (1) = 0 and then Quart /= 256;
         First   : constant Integer := (if Longer then (-3) * Quart else (-2) * Quart);
         Past    : Real_Array (First - Order .. -1) := [others => 0.0];
         Kept    : Natural;
      begin
         Item.Old_Filter := Same;
         Item.Last_Filter := Same;
         if Modes (1) = 0 then
            declare
               Gain   : constant Long_Float := 10.0 ** (Long_Float (First_Repair.Gain) / 28.0);
               Lines  : constant Real_Array (0 .. Repair_Reach - 1) :=
                 [for I in 0 .. Repair_Reach - 1 => Gain * Long_Float (First_Repair.Lines (I))];
               Result : Real_Array (0 .. 2 * Repair_Reach - 1);
            begin
               Make_Correction (Core, Lines, Same, Result);
               for I in 0 .. Repair_Reach - 1 loop
                  Overlap (Length / 2 - Repair_Reach + I) := Overlap (Length / 2 - Repair_Reach + I) + Result (I);
               end loop;
               Overlap (Length / 2 .. Length / 2 + Repair_Reach - 1) := [others => 0.0];
            end;
         end if;
         for K in First .. -1 loop
            Past (K) := (if K >= (-2) * Quart then Overlap (2 * Quart + K) else Before (Before'Length + 2 * Quart + K));
            if K >= (-2) * Quart then
               Synthesis (K) := Past (K);
            end if;
         end loop;
         for K in reverse First + 1 .. -1 loop
            Past (K) := Past (K) - Emphasis * Past (K - 1);
         end loop;
         Kept := Integer'Min
           ((if Modes (1) /= 0 and then (Quart = 256 or else Modes (2) /= 0) then Quart
             elsif Longer then 3 * Quart else 2 * Quart),
            Longest_Lag + Reach);
         Take_Residual (Same, Past, (-Kept), Kept, Excitation, (-Kept));
      end Take_Over;

      --  The excitation of the Reach_F samples before Place, from the synthesis there.
      procedure Renew_Excitation (Place : Integer) is
         Lifted : Real_Array (Place - Reach_F - Order .. Place - 1);
         Split  : constant Natural := Reach_F mod Sub_Frame;
      begin
         for K in Lifted'Range loop
            Lifted (K) := Synthesis (K) - Emphasis * Synthesis (K - 1);
         end loop;
         --  Two parts of 64 samples, or one of 32 and one of 64.
         declare
            One : constant Positive := (if Split = 0 then Sub_Frame else Split);
         begin
            Take_Residual (Item.Old_Filter, Lifted, Place - Reach_F, One, Excitation, Place - Reach_F);
            Take_Residual (Item.Last_Filter, Lifted, Place - Reach_F + One, Reach_F - One, Excitation,
                           Place - Reach_F + One);
         end;
      end Renew_Excitation;

      --  Far beyond any sound, and far from where numbers end.
      function Bounded (Value : Long_Float) return Long_Float is
        (Long_Float'Max (-1.0E+12, Long_Float'Min (1.0E+12, Value)));

      --  A quarter coded as speech.
      procedure Decode_Speech (Q : Positive; New_Pairs : Frequencies; Steadiness : Long_Float) is
         Given   : Quarter renames Quarters (Q);
         Place   : constant Integer := (Q - 1) * Quart;
         Extra   : constant Integer := ((Core.Rate * 34) + 6_400) / 12_800 - 34;
         Least   : constant Integer := 34 + Extra;
         Halves  : constant Integer := 128 - Extra;   --  from here on lags are coded in halves
         Wholes  : constant Integer := 160;
         Most    : constant Integer := 231 + 6 * Extra;
         From    : Integer := 0;
         Lag     : Integer := 0;
         Quarter_Lag : Integer := 0;
         Filtered : Real_Array (-Order .. Quart + 127) := [others => 0.0];   --  before the high frequencies are lowered
         By      : Filter;
         Before_By : Filter := Item.Last_Filter;
         Code    : Sub_Samples;
         Pitch_Gain, Code_Gain, Smooth, Energy, Other, Voice, Low : Long_Float;
      begin
         if Item.Last_Mode > 0 then
            --  Complete the overlap of the transform before.
            declare
               Lines  : Real_Array (0 .. Reach_F - 1) :=
                 [for I in 0 .. Reach_F - 1 => Item.Repair_Gain * Long_Float (Given.Repair.Lines (I))
                                                 * 2.0 / Long_Float (Reach_F)];
               Result : Real_Array (0 .. Reach_F - 1);
               Whole  : Real_Array (0 .. 2 * Reach_F - 1);
            begin
               for I in 0 .. Reach_F / 4 - 1 loop
                  Lines (I) := Lines (I) * Item.Repair_Curve (I);
               end loop;
               Make_Correction (Core, Lines, Item.Old_Filter, Whole);
               Result := Whole (0 .. Reach_F - 1);
               for I in Result'Range loop
                  Synthesis (Place - Reach_F + I) := Synthesis (Place - Reach_F + I) + Result (I);
               end loop;
               Renew_Excitation (Place);
            end;
         end if;
         for I in -Order .. -1 loop
            Filtered (I) := Synthesis (Place + I) - Emphasis * Synthesis (Place + I - 1);
         end loop;

         for P in 0 .. Parts - 1 loop
            declare
               Part  : Speech_Part renames Given.Parts (P);
               Start : constant Integer := Place + P * Sub_Frame;
               Index : Integer := Part.Lag;
               Sum   : Long_Float;
               Enhanced : Sub_Samples;
            begin
               --  The lag, in quarters of a sample.
               if P = 0 or else (Parts = 4 and then P = 2) then
                  if Index < (Halves - Least) * 4 then
                     Lag := Least + Index / 4;
                     Quarter_Lag := Index mod 4;
                  elsif Index < (Halves - Least) * 4 + (Wholes - Halves) * 2 then
                     Index := Index - (Halves - Least) * 4;
                     Lag := Halves + Index / 2;
                     Quarter_Lag := 2 * (Index mod 2);
                  else
                     Lag := Index + Wholes - (Halves - Least) * 4 - (Wholes - Halves) * 2;
                     Quarter_Lag := 0;
                  end if;
                  From := Integer'Max (Lag - 8, Least);
                  if From + 15 > Most then
                     From := Most - 15;
                  end if;
               else
                  Lag := From + Index / 4;
                  Quarter_Lag := Index mod 4;
               end if;
               Lag := Integer'Min (Lag, Longest_Lag);

               --  What the past predicts: one sample more than the part has.
               declare
                  Phase : constant Natural := (-Quarter_Lag) mod 4;
                  Near  : Integer := Start - Lag - (if Quarter_Lag > 0 then 1 else 0);
               begin
                  for K in Start .. Start + Sub_Frame loop
                     Sum := 0.0;
                     for J in 0 .. 15 loop
                        Sum := Sum + Excitation (Near - J) * T.Lag_Filter (4 * J + Phase)
                          + Excitation (Near + 1 + J) * T.Lag_Filter (4 * J + 4 - Phase);
                     end loop;
                     Excitation (K) := Sum;
                     Near := Near + 1;
                  end loop;
               end;
               if not Part.Unsmooth then
                  Enhanced := [for K in 0 .. Sub_Frame - 1 =>
                                 0.18 * Excitation (Start + K - 1) + 0.64 * Excitation (Start + K)
                                 + 0.18 * Excitation (Start + K + 1)];
                  Excitation (Start .. Start + Sub_Frame - 1) := Enhanced;
               end if;

               --  The pulses, lifted at high frequencies and repeated with the lag.
               Code := Part.Code;
               for K in reverse 1 .. Sub_Frame - 1 loop
                  Code (K) := Code (K) - 0.3 * Code (K - 1);
               end loop;
               for K in Lag + (if Quarter_Lag > 2 then 1 else 0) .. Sub_Frame - 1 loop
                  Code (K) := Code (K) + 0.85 * Code (K - Lag - (if Quarter_Lag > 2 then 1 else 0));
               end loop;

               Energy := 0.01;
               for V of Code loop
                  Energy := Energy + V ** 2;
               end loop;
               Pitch_Gain := T.Codebook_Gains (Part.Gain, 1);
               Code_Gain := T.Codebook_Gains (Part.Gain, 2)
                 * 10.0 ** ((12.0 * Long_Float (Given.Energy) + 18.0) / 20.0)
                 / Sqrt (Energy / Long_Float (Sub_Frame));

               Energy := 0.0;
               Other := 0.0;
               for K in Code'Range loop
                  Energy := Energy + Excitation (Start + K) ** 2;
                  Other := Other + Code (K) ** 2;
               end loop;
               Energy := Energy * Pitch_Gain ** 2;
               Other := Other * Code_Gain ** 2;
               Voice := (Energy - Other) / (Energy + Other + 0.01);
               for K in Code'Range loop
                  Enhanced (K) := Pitch_Gain * Excitation (Start + K);
                  --  Damaged gains can make it grow with every lag.
                  Excitation (Start + K) := Bounded (Enhanced (K) + Code_Gain * Code (K));
               end loop;
               Lags (Late + (Q - 1) * Parts + P) :=
                 Integer'Min (Lag + (if Quarter_Lag > 2 then 1 else 0), Integer'Min (Most, Longest_Lag));
               Gains (Late + (Q - 1) * Parts + P) := Pitch_Gain;

               --  Steady noise gets a steady gain, and voices fewer low frequencies from the pulses.
               Smooth := Code_Gain;
               if Smooth < Item.Threshold then
                  Smooth := Long_Float'Min (Smooth * 1.19, Item.Threshold);
               else
                  Smooth := Long_Float'Max (Smooth / 1.19, Item.Threshold);
               end if;
               Item.Threshold := Smooth;
               declare
                  Share : constant Long_Float := Steadiness * 0.5 * (1.0 - Voice);
               begin
                  Code_Gain := Share * Smooth + (1.0 - Share) * Code_Gain;
               end;
               Low := 0.125 * (1.0 + Voice);
               for K in Code'Range loop
                  Enhanced (K) := Enhanced (K) + Code_Gain
                    * (Code (K) - Low * ((if K > 0 then Code (K - 1) else 0.0)
                                         + (if K < Code'Last then Code (K + 1) else 0.0)));
               end loop;

               By := To_Filter (Between (Item.Old_Pairs, New_Pairs,
                                         (Long_Float (P) + 0.5) / Long_Float (Parts)));
               Filtered (P * Sub_Frame .. (P + 1) * Sub_Frame - 1) := Enhanced;
               Synthesise (By, Filtered, P * Sub_Frame, Sub_Frame);
               Before_By := By;
            end;
         end loop;

         --  What rings on behind the quarter.
         By := To_Filter (New_Pairs);
         Synthesise (By, Filtered, Quart, 128);
         for K in 0 .. Quart + Reach_F - 1 loop
            Synthesis (Place + K) := Bounded (Filtered (K) + Emphasis * Synthesis (Place + K - 1));
         end loop;
         Item.Ringing := [others => 0.0];
         Item.Ringing (0 .. 2 * Reach_F) := Synthesis (Place + Quart - 1 - Reach_F .. Place + Quart + Reach_F - 1);
         Synthesis (Place + Quart .. Place + Quart + Reach_F - 1) := [others => 0.0];
         Item.Old_Filter := Before_By;
         Item.Last_Filter := By;
      end Decode_Speech;

      --  One, two or four quarters coded by a transform.
      procedure Decode_Transform (Q, Count : Positive; New_Pairs : Frequencies) is
         Size    : constant Positive := Count * Quart;
         Points  : constant Positive := Length / 16;         --  of the shaping curves
         Place   : constant Integer := (Q - 1) * Quart;
         Slope   : constant Positive := (if Item.Last_Mode = -2 then Length / 16 else Reach_F);   --  half its length
         Lines   : Real_Array (0 .. Size - 1) :=
           [for K in 0 .. Size - 1 => Long_Float (Levels ((Q - 1) * Quart + K))];
         Noise   : constant Long_Float := 0.0625 * Long_Float (8 - Quarters (Q).Noise);
         Curve   : Real_Array (0 .. Size / 32 - 1);
         New_By  : constant Filter := To_Filter (New_Pairs);
         Old_By  : constant Filter := To_Filter (Item.Old_Pairs);
         Sum, Largest, Part, Gain : Long_Float;
         First   : Natural;
         Time    : Real_Array (0 .. Size + 2 * Reach_F - 1);

         --  The amplitude of a damped filter's inverse at the middle of band K.
         function Response (By : Filter; K : Natural) return Long_Float is
            Angle  : constant Long_Float := Ada.Numerics.Pi * (Long_Float (K) + 0.5) / Long_Float (Points);
            Re, Im : Long_Float := 0.0;
         begin
            for I in By'Range loop
               Re := Re + By (I) * Cos (Angle * Long_Float (I));
               Im := Im - By (I) * Sin (Angle * Long_Float (I));
            end loop;
            return 1.0 / Sqrt (Re ** 2 + Im ** 2);
         end Response;
      begin
         First := Size / 6;
         while First < Size loop
            declare
               Last : constant Natural := Natural'Min (Size, First + 8) - 1;
            begin
               if (for all K in First .. Last => Lines (K) = 0.0) then
                  for K in First .. Last loop
                     Lines (K) := Noise * USAC_Spectrum.Random_Sign (Seed);
                  end loop;
               end if;
               First := Last + 1;
            end;
         end loop;

         --  The encoder lifted weak low frequencies.
         Largest := 0.01;
         for B in Curve'Range loop
            Sum := 0.01;
            for K in 8 * B .. 8 * B + 7 loop
               Sum := Sum + Lines (K) ** 2;
            end loop;
            Curve (B) := Sum;
            Largest := Long_Float'Max (Largest, Sum);
         end loop;
         Part := 0.1;
         for B in Curve'Range loop
            Part := Long_Float'Max (Part, Sqrt (Curve (B) / Largest));
            Curve (B) := Part;
            for K in 8 * B .. 8 * B + 7 loop
               Lines (K) := Lines (K) * Part;
            end loop;
         end loop;

         Sum := 0.01;
         for V of Lines loop
            Sum := Sum + V ** 2;
         end loop;
         Gain := 10.0 ** (Long_Float (Quarters (Q).Gain) / 28.0) * Long_Float (Size) / (2.0 * Sqrt (Sum));

         --  Shape the lines from the old filter's response to the new one's.
         declare
            Damped_Old : constant Filter := Damped (Old_By);
            Damped_New : constant Filter := Damped (New_By);
            G1, G2     : Long_Float;
            Memory     : Long_Float := 0.0;
         begin
            for B in 0 .. Points - 1 loop
               G1 := Response (Damped_Old, B);
               G2 := Response (Damped_New, B);
               for K in B * (Size / Points) .. (B + 1) * (Size / Points) - 1 loop
                  Memory := (2.0 * G1 * G2 * Lines (K) + (G2 - G1) * Memory) / (G1 + G2);
                  Lines (K) := Memory;
               end loop;
            end loop;
         end;
         declare
            Whole : Real_Array (0 .. 2 * Size - 1);
         begin
            Transform (Core, Lines, Whole);
            for K in Time'Range loop
               Time (K) := Whole (Size / 2 - Reach_F + K) * 2.0 / Long_Float (Size) * Gain;
            end loop;
         end;
         Item.Repair_Gain := Gain * 0.5 * Sqrt (Long_Float (Reach_F) / Long_Float (Size));
         for I in 0 .. Reach_F / 4 - 1 loop
            Item.Repair_Curve (I) := Curve (I * Size / (8 * Reach_F));
         end loop;

         for I in 0 .. 2 * Slope - 1 loop
            Time (Reach_F - Slope + I) := Time (Reach_F - Slope + I) * Rise (I, 2 * Slope);
         end loop;
         Time (0 .. Reach_F - Slope - 1) := [others => 0.0];
         if Item.Last_Mode = 0 then
            declare
               Repair : Real_Array (0 .. Reach_F - 1) :=
                 [for I in 0 .. Reach_F - 1 => Item.Repair_Gain * Long_Float (Quarters (Q).Repair.Lines (I))
                                                 * 2.0 / Long_Float (Reach_F)];
               Result : Real_Array (0 .. 2 * Reach_F - 1);
            begin
               for I in 0 .. Reach_F / 4 - 1 loop
                  Repair (I) := Repair (I) * Item.Repair_Curve (I);
               end loop;
               Make_Correction (Core, Repair, Old_By, Result);
               Add_Ringing (Item, Core, Reach_F, Result);
               for I in Result'Range loop
                  Time (Reach_F + I) := Time (Reach_F + I) + Result (I);
               end loop;
            end;
         else
            if Item.Last_Mode > 0 then
               for I in 0 .. 2 * Reach_F - 1 loop
                  Item.Ringing (1 + I) := Item.Ringing (1 + I) * Rise (2 * Reach_F - 1 - I, 2 * Reach_F);
               end loop;
            end if;
            for I in Reach_F - Slope .. Reach_F + Slope - 1 loop
               Time (I) := Time (I) + Item.Ringing (1 + I);
            end loop;
            for I in Reach_F - Slope .. Reach_F - 1 loop
               Synthesis (Place - Reach_F + I) := Time (I);
            end loop;
         end if;
         Item.Ringing := [others => 0.0];
         Item.Ringing (0 .. 2 * Reach_F) := Time (Size - 1 .. Size + 2 * Reach_F - 1);
         for I in 0 .. 2 * Reach_F - 1 loop
            Time (Size + I) := Time (Size + I) * Rise (2 * Reach_F - 1 - I, 2 * Reach_F);
         end loop;
         if Item.Last_Mode /= 0 then
            Renew_Excitation (Place);
         end if;
         Synthesis (Place .. Place + Size - 1) := Time (Reach_F .. Reach_F + Size - 1);
         declare
            Lifted : Real_Array (Place - Order .. Place + Size - 1);
         begin
            for K in Lifted'Range loop
               Lifted (K) := Synthesis (K) - Emphasis * Synthesis (K - 1);
            end loop;
            Take_Residual (New_By, Lifted, Place, Size, Excitation, Place);
         end;
         Item.Old_Filter := New_By;
         Item.Last_Filter := New_By;
      end Decode_Transform;

      Q     : Positive := 1;
      Count : Positive;
   begin
      Output := [others => 0.0];
      Valid := True;
      if Code > 25 then
         Valid := False;
         return;
      end if;
      Modes :=
        (case Code is
            when 25       => [others => 3],
            when 24       => [others => 2],
            when 20 .. 23 => [Quarter_Mode (Code mod 2), Quarter_Mode (Code / 2 mod 2), 2, 2],
            when 16 .. 19 => [2, 2, Quarter_Mode (Code mod 2), Quarter_Mode (Code / 2 mod 2)],
            when others   => [Quarter_Mode (Code mod 2), Quarter_Mode (Code / 2 mod 2), Quarter_Mode (Code / 4 mod 2),
                              Quarter_Mode (Code / 8)]);
      Bass := Flag (Bits, Data);
      Starting := not Flag (Bits, Data);
      Repaired := Flag (Bits, Data);
      Read_Quarters;
      if not Valid then
         return;
      end if;
      if not Starting then
         Sets (0) := To_Lines (Item.Old_Pairs);
      end if;
      Read_Sets (Bits, Data, Modes, Starting, Sets);
      if Starting and then Repaired then
         Repair_Reach := (if Flag (Bits, Data) then Length / 16 else Reach_F);
         Read_Correction (Bits, Data, Repair_Reach, True, First_Repair);
      end if;
      if Bits.Overrun then
         Valid := False;
         return;
      end if;

      for I in 0 .. Late - 1 loop
         Lags (I) := Item.Lags (I);
         Gains (I) := Item.Gains (I);
      end loop;
      Excitation (Item.Excitation'Range) := Item.Excitation;
      Synthesis (Item.Synthesis'Range) := Item.Synthesis;
      if Starting then
         Item.Old_Lines := Sets (0);
         Item.Old_Pairs := To_Pairs (Sets (0));
         if Modes (1) = 0 or else Modes (2) = 0 or else (Modes (3) = 0 and then Quart /= 256) then
            Take_Over;
         end if;
      end if;

      while Q <= 4 loop
         Count := (if Modes (Q) = 0 then 1 else 2 ** Natural (Modes (Q) - 1));
         declare
            New_Lines : constant Frequencies := Sets (Q - 1 + Count);
            New_Pairs : constant Frequencies := To_Pairs (New_Lines);
            First     : constant Natural := Late + (Q - 1) * Parts;
            Change    : Long_Float := 0.0;
         begin
            if Item.Last_Mode = 0 and then Modes (Q) > 0 and then (Q > 1 or else Item.Bass_Filtered) then
               --  The postfilter fades out over the transform's beginning.
               Lags (First .. First + 1) := [others => Lags (First - 1)];
               Gains (First .. First + 1) := [others => Gains (First - 1)];
            end if;
            for I in Frequencies'Range loop
               Change := Change + (New_Lines (I) - Item.Old_Lines (I)) ** 2;
            end loop;
            if Modes (Q) = 0 then
               Decode_Speech
                 (Q, New_Pairs, Long_Float'Max (0.0, Long_Float'Min (1.0, 1.25 - Change / 400_000.0)));
               if Item.Last_Mode /= 0 and then Bass then
                  Lags (First - 1) := Lags (First);
                  Gains (First - 1) := Gains (First);
                  if Item.Last_Mode /= -2 then
                     Lags (First - 2) := Lags (First);
                     Gains (First - 2) := Gains (First);
                  end if;
               end if;
            else
               Decode_Transform (Q, Count, New_Pairs);
            end if;
            Item.Last_Mode := Integer (Modes (Q));
            Item.Old_Pairs := New_Pairs;
            Item.Old_Lines := New_Lines;
         end;
         Q := Q + Count;
      end loop;

      Item.Excitation := Excitation (Length - Item.Excitation'Length .. Length - 1);
      Item.Synthesis := Synthesis (Length - Item.Synthesis'Length .. Length - 1);
      if not Bass then
         for I in (if Modes (1) /= 0 and then Item.Bass_Filtered then 2 else 0) .. 4 * Parts - 1 loop
            Gains (Late + I) := 0.0;
         end loop;
      end if;
      for I in 0 .. Late - 1 loop
         Item.Lags (I) := Lags (4 * Parts + I);
         Item.Gains (I) := Gains (4 * Parts + I);
      end loop;
      Item.Bass_Filtered := Bass;
      Measure_Gains (Synthesis, -Delay_Of (Core), 4 * Parts, Lags, Gains);
      Filter_Bass (Synthesis, -Delay_Of (Core), Length, Delay_Of (Core) - (if Modes (4) = 0 then 0 else Reach_F),
                   Lags, Gains, Item.Bass_Noise, Output);

      if Entered then
         declare
            Slope : constant Positive := (if After_Short then Length / 16 else Reach_F);
            Edge  : constant Positive := Length / 2 - Slope - (if Modes (1) = 0 then Sub_Frame else 0);
         begin
            Output (0 .. Edge - 1) := [others => 0.0];
            Overlap (Edge .. (if Modes (1) = 0 then Length / 2 else Length) - 1) := [others => 0.0];
         end;
      end if;
   end Decode;

   procedure Leave (Item : State; Core : Tables; Overlap : out Real_Array) is
      Half    : constant Positive := Core.Lines / 2;
      Reach_F : constant Positive := Core.Lines / 8;
   begin
      Overlap := [others => 0.0];
      for K in 0 .. Half - Reach_F - 1 loop
         Overlap (K) := Item.Synthesis (K - Half);
      end loop;
      Overlap (Half - Reach_F .. Half + Reach_F - 1) := Item.Ringing (1 .. 2 * Reach_F);
   end Leave;

   procedure Finish_Bass (Item : in out State; Core : Tables; Short : Boolean; Samples : in out Real_Array) is
      Late   : constant Positive := Delay_Parts (Core);
      Half   : constant Positive := Core.Lines / 2;
      Length : constant Positive := Half + 3 * Sub_Frame;
      Whole  : Real_Array (-Longest_Lag .. Core.Lines - Sub_Frame - 1);   --  from the postfilter's place on
      Lags   : Lag_List := [others => Sub_Frame];
      Gains  : Gain_List := [others => 0.0];
      Result : Real_Array (0 .. Length - 1);
   begin
      --  Samples (0) is one part behind the postfilter's place in the synthesis.
      for K in Whole'Range loop
         Whole (K) := (if K >= -Sub_Frame then Samples (K + Sub_Frame)
                       else Item.Synthesis (K - Delay_Of (Core)));
      end loop;
      Lags (0 .. Late - 1) := Item.Lags (0 .. Late - 1);
      Gains (0 .. Late - 1) := Item.Gains (0 .. Late - 1);
      if Item.Last_Mode = 0 then
         Lags (Late) := Lags (Late - 1);
         Gains (Late) := Gains (Late - 1);
         if not Short then
            Lags (Late + 1) := Lags (Late);
            Gains (Late + 1) := Gains (Late);
         end if;
      end if;
      Measure_Gains (Whole, 0, Late + 2, Lags, Gains);
      Filter_Bass (Whole, 0, Length, Core.Lines - Half - 4 * Sub_Frame, Lags, Gains, Item.Bass_Noise, Result);
      Samples (0 .. Length - 1) := Result;
   end Finish_Bass;

end Audiolib.Internal.USAC_Speech;
