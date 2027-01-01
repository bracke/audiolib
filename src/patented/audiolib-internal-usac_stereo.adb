with Ada.Numerics.Long_Elementary_Functions;

package body Audiolib.Internal.USAC_Stereo is

   use Ada.Numerics.Long_Elementary_Functions;

   Pi     : constant := Ada.Numerics.Pi;

   --  Energies below this count as silence.
   Quiet : constant := 1.0E-9 * 32_768.0 ** 2;

   Gains : constant array (0 .. 7) of Long_Float :=
     [1.0, 1.189_207, 1.414_213, 1.681_792, 2.0, 2.378_414, 2.828_427, 4.0];

   Level_Steps : constant array (0 .. 15) of Long_Float :=
     [0.0, 2.0, 4.0, 6.0, 8.0, 10.0, 13.0, 16.0, 19.0, 22.0, 25.0, 30.0, 35.0, 40.0, 45.0, 150.0];
   Coherence_Steps : constant array (0 .. 7) of Long_Float :=
     [1.0, 0.937, 0.841_18, 0.600_92, 0.367_64, 0.0, -0.589, -0.99];

   function Level_Of (Steps : Integer) return Long_Float is
     (if Steps < 0 then -Level_Steps (Integer'Min (-Steps, 15)) else Level_Steps (Integer'Min (Steps, 15)));

   function Energy (Item : Complex) return Long_Float is (Item.Re ** 2 + Item.Im ** 2) with Inline;

   --  The band of 64 that a split band belongs to.
   function Whole_Band (Band : Split_Band) return Natural is
     (case Band is
         when 0 .. 5 => 0,
         when 6 .. 7 => 1,
         when 8 .. 9 => 2,
         when others => Band - 7);

   ----------------
   -- The filters --
   ----------------

   type Filter_Index is range 0 .. 3;
   Orders : constant array (Filter_Index) of Positive := [10, 8, 3, 2];
   Delayed : constant array (Filter_Index) of Positive := [11, 10, 5, 2];

   --  The first bands of the second, third and fourth filter, for the three ways to use them.
   type Border_List is array (1 .. 3) of Natural;
   Borders : constant array (0 .. 2) of Border_List := [[2, 14, 23], [2, 49, 64], [0, 14, 64]];

   subtype Reflection_List is Real_Array (0 .. Max_Order - 1);
   Reflections : constant array (Filter_Index) of Reflection_List :=
     [[-0.613_5, -0.381_9, -0.233_1, -0.146_7, -0.007_4, 0.028_1, 0.106_1, -0.291_4, 0.157_6, 0.089_8],
      [-0.287_4, -0.073_2, 0.100_0, -0.112_1, 0.082_2, 0.020_2, -0.052_1, -0.122_1, 0.0, 0.0],
      [0.135_8, -0.037_3, 0.035_7, others => 0.0],
      [0.035_2, -0.013_0, others => 0.0]];

   subtype Tap_List is Real_Array (0 .. Max_Order);
   type Tap_Lists is array (Filter_Index) of Tap_List;

   function Make_Taps return Tap_Lists is
      Before : Tap_List;
   begin
      return Result : Tap_Lists := [others => [0 => 1.0, others => 0.0]] do
         for F in Filter_Index loop
            for N in 1 .. Orders (F) loop
               Before := Result (F);
               for K in 1 .. N - 1 loop
                  Result (F) (K) := Before (K) + Reflections (F) (N - 1) * Before (N - K);
               end loop;
               Result (F) (N) := Reflections (F) (N - 1);
            end loop;
         end loop;
      end return;
   end Make_Taps;
   Taps_Of : constant Tap_Lists := Make_Taps;

   function Filter_Of (Way : Natural; Band : Split_Band) return Filter_Index is
      Result : Filter_Index := 0;
   begin
      for K in Border_List'Range loop
         exit when Whole_Band (Band) < Borders (Way) (K);
         Result := Result + 1;
      end loop;
      return Result;
   end Filter_Of;

   ----------------------
   -- The lowest bands --
   ----------------------

   Eighths : constant Real_Array (0 .. Taps - 1) :=
     [0.007_460_829_498_12, 0.022_704_209_498_25, 0.045_468_659_304_73, 0.072_661_139_295_91, 0.098_851_085_752_64,
      0.117_937_105_672_17, 0.125, 0.117_937_105_672_17, 0.098_851_085_752_64, 0.072_661_139_295_91,
      0.045_468_659_304_73, 0.022_704_209_498_25, 0.007_460_829_498_12];
   Halves : constant Real_Array (0 .. Taps - 1) :=
     [0.0, 0.018_994_875_260_49, 0.0, -0.072_931_391_675_38, 0.0, 0.305_966_305_451_68, 0.5, 0.305_966_305_451_68,
      0.0, -0.072_931_391_675_38, 0.0, 0.018_994_875_260_49, 0.0];

   --  The filters that split band 0 in eight.
   type Turning_Taps is array (0 .. 7, 0 .. Taps - 1) of Complex;
   function Make_Turning return Turning_Taps is
      Angle : Long_Float;
   begin
      return Result : Turning_Taps do
         for Q in Result'Range (1) loop
            for N in Result'Range (2) loop
               Angle := Pi * Long_Float (N - 6) / 8.0 * Long_Float (1 + 2 * Q);
               Result (Q, N) := (Eighths (N) * Cos (Angle), -Eighths (N) * Sin (Angle));
            end loop;
         end loop;
      end return;
   end Make_Turning;
   Turning : constant Turning_Taps := Make_Turning;

   --  Split a slot: the lowest three bands are split further, and come out six slots late.
   procedure Split_Low (Past : in out Low_Past; Row : Band_Row; Gain : Long_Float; Result : out Split_Row) is
      Eighth : array (0 .. 7) of Complex := [others => (0.0, 0.0)];
      Even   : Complex;
      Odd    : Complex;
   begin
      for B in Past'Range (1) loop
         for N in 0 .. Taps - 2 loop
            Past (B, N) := Past (B, N + 1);
         end loop;
         Past (B, Taps - 1) := Gain * Row (B);
      end loop;
      for Q in Eighth'Range loop
         for N in 0 .. Taps - 1 loop
            Eighth (Q) := Eighth (Q) + Turning (Q, N) * Past (0, N);
         end loop;
      end loop;
      Result (0) := Eighth (6);
      Result (1) := Eighth (7);
      Result (2) := Eighth (0);
      Result (3) := Eighth (1);
      Result (4) := Eighth (2) + Eighth (5);
      Result (5) := Eighth (3) + Eighth (4);
      for B in 1 .. 2 loop
         Even := (0.0, 0.0);
         Odd := (0.0, 0.0);
         for N in 0 .. Taps - 1 loop
            if N mod 2 = 0 then
               Even := Even + Halves (N) * Past (B, N);
            else
               Odd := Odd + Halves (N) * Past (B, N);
            end if;
         end loop;
         Result (4 + 2 * B) := (if B = 1 then Even - Odd else Even + Odd);
         Result (5 + 2 * B) := (if B = 1 then Even + Odd else Even - Odd);
      end loop;
      for B in 10 .. Split_Band'Last loop
         Result (B) := Gain * Row (B - 7);
      end loop;
   end Split_Low;

   procedure Join_Low (Item : Split_Row; Row : out Band_Row) is
   begin
      Row := [others => (0.0, 0.0)];
      for B in 0 .. 9 loop
         Row (Whole_Band (B)) := Row (Whole_Band (B)) + Item (B);
      end loop;
      for B in 10 .. Split_Band'Last loop
         Row (B - 7) := Item (B);
      end loop;
   end Join_Low;

   -----------------
   -- The mixture --
   -----------------

   --  Without phases or a residual: the two channels are turned apart by the angle that gives their coherence.
   function Turned_Apart (Level, Coherence : Long_Float) return Mixture is
      Ratio : constant Long_Float := 10.0 ** (Level / 20.0);
      Left  : constant Long_Float := Ratio / Sqrt (1.0 + Ratio ** 2);
      Right : constant Long_Float := 1.0 / Sqrt (1.0 + Ratio ** 2);
      Alpha : constant Long_Float := 0.5 * Arccos (Coherence);
      Beta  : constant Long_Float := Arctan (Tan (Alpha) * (Right - Left) / (Right + Left));
   begin
      return
        (Input    => 1.0,
         Direct   => [(Left * Cos (Alpha + Beta), 0.0), (Right * Cos (Beta - Alpha), 0.0)],
         Made_Up  => [Left * Sin (Alpha + Beta), Right * Sin (Beta - Alpha)],
         Residual => [0.0, 0.0]);
   end Turned_Apart;

   --  With a residual: the coded channel predicts the difference of the two, and the rest is Coded or made up.
   function Predicted (Level, Coherence : Long_Float; Phase_Step : Natural; Coded : Boolean) return Mixture is
      Most   : constant := 1.2;
      Ratio  : constant Long_Float := 10.0 ** (Level / 20.0);
      Power  : constant Long_Float := Ratio ** 2 + 1.0;
      Common : constant Long_Float := 2.0 * Ratio * Coherence;
      Angle  : constant Long_Float := Long_Float (Phase_Step) * Pi / 8.0;
      Sum    : Long_Float;
      Weight : Long_Float;
      Real   : Long_Float;
      Other  : Long_Float;
      Rest   : Long_Float;
   begin
      if Level = 0.0 and then Coherence = 1.0 and then Phase_Step = 8 then
         Weight := 0.5 / Most;
         return
           (Input    => 1.0,
            Direct   => [(Weight, 0.0), ((if Coded then Weight else -Weight), 0.0)],
            Made_Up  => [0.0, 0.0],
            Residual => (if Coded then [Weight, -Weight] else [0.0, 0.0]));
      end if;
      Sum := Long_Float'Max (Power + Common * Cos (Angle), 1.0E-12);
      Weight := 0.5 / Long_Float'Min (Most, Sqrt (Power / Sum));
      Real := Weight * (1.0 - Ratio ** 2) / Sum;
      Other := -Weight * Common * Sin (Angle) / Sum;
      Rest := 2.0 * Ratio * Sqrt (1.0 - Coherence ** 2) * Weight / Sum;
      return
        (Input    => 1.0,
         Direct   => [(Weight - Real, -Other), (Weight + Real, Other)],
         Made_Up  => (if Coded then [0.0, 0.0] else [Rest, -Rest]),
         Residual => (if Coded then [Weight, -Weight] else [0.0, 0.0]));
   end Predicted;

   --  Phases are often exactly half a circle apart, and then rounding decides which way round they change. So they are
   --  calculated as the reference decoder does it, in single precision and in its order.
   Circle_Single : constant Float := 2.0 * Float (Pi);

   function Wrapped (Angle : Float) return Float is
      Result : Float := Angle;
   begin
      while Result < 0.0 loop
         Result := Result + Circle_Single;
      end loop;
      while Result >= Circle_Single loop
         Result := Result - Circle_Single;
      end loop;
      return Result;
   end Wrapped;

   --  The phases of the two channels against the coded one.
   function Turns_Of (Level, Coherence : Long_Float; Phase_Step : Natural) return Angle_Pair is
      Ratio  : constant Float := Float (10.0 ** (Level / 20.0));
      Power  : constant Float := Ratio * Ratio + 1.0;
      Common : constant Float := 2.0 * Float (Coherence) * Ratio;
      Angle  : constant Float := Float (Long_Float (Phase_Step) * Pi / 8.0);
      Sine   : constant Float := Float (Sin (Long_Float (Angle)));
      Cosine : constant Float := Float (Cos (Long_Float (Angle)));
      Part   : Float;
      Second : Float;
      Turn   : Float := 0.0;
   begin
      if Level /= 0.0 or else Phase_Step /= 8 then
         Part := (Power + Common * Cosine) / (Power + Common) + 1.0E-9;
         Second := Float (Sqrt (Sqrt (Long_Float (Part))));
         Turn := Float (Arctan (Long_Float (Second * Sine),
                                Long_Float ((2.0 - Second) * Ratio + Second * Cosine)));
      end if;
      return [Wrapped (Turn), Wrapped (Turn - Angle)];
   end Turns_Of;

   type Mixture_Sets is array (Set_Index) of Mixture_List;
   type Angle_Sets is array (Set_Index) of Angle_List;

   function Blend (From, To : Mixture; Part : Long_Float) return Mixture is
      Rest   : constant Long_Float := 1.0 - Part;
      Result : Mixture;
   begin
      Result.Input := Rest * From.Input + Part * To.Input;
      for C in 1 .. 2 loop
         Result.Direct (C) := Rest * From.Direct (C) + Part * To.Direct (C);
         Result.Made_Up (C) := Rest * From.Made_Up (C) + Part * To.Made_Up (C);
         Result.Residual (C) := Rest * From.Residual (C) + Part * To.Residual (C);
      end loop;
      return Result;
   end Blend;

   --  Angle moved by a whole circle to within half a circle of Near.
   function Closest (Angle, Near : Float) return Float is
     (if Near - Angle > Float (Pi) then Angle + Circle_Single
      elsif Angle - Near > Float (Pi) then Angle - Circle_Single
      else Angle);

   --  The slots from the set before to set S.
   function Span (Now : Frame; S : Set_Index) return Positive is
     (if S = 1 then Now.Sets (1).Slot + 1 else Now.Sets (S).Slot - Now.Sets (S - 1).Slot);

   procedure Smooth_Turns (Item : in out Element; Turns : in out Angle_Sets) is
      Part  : Float;
      Fresh : Angle_Pair;
      Off   : Float;
   begin
      if not Item.Now.Smooth_Phases then
         Item.Smooth := Turns (Item.Now.Count);
         return;
      end if;
      for S in 1 .. Item.Now.Count loop
         Part := Float (Span (Item.Now, S)) / 128.0;
         for Band in 0 .. Band_Counts (Item.Using.Bands) - 1 loop
            for C in 1 .. 2 loop
               Fresh (C) := Closest (Turns (S) (Band) (C), Item.Smooth (Band) (C));
               Item.Smooth (Band) (C) := Part * Fresh (C) + (1.0 - Part) * Item.Smooth (Band) (C);
            end loop;
            Off := Closest (Fresh (1) - Fresh (2) - (Item.Smooth (Band) (1) - Item.Smooth (Band) (2)), 0.0);
            if abs Off > (if Item.Now.Sets (S).Coarse_Phases then 50.0 else 25.0) * Float (Pi) / 180.0 then
               Item.Smooth (Band) := Fresh;
            end if;
            for Angle of Item.Smooth (Band) loop
               Angle := Wrapped (Angle);
            end loop;
         end loop;
         Turns (S) := Item.Smooth;
      end loop;
   end Smooth_Turns;

   procedure Make_Mixtures (Item : in out Element; Mixtures : out Mixture_Sets; Turns : out Angle_Sets) is
      Using     : Setting renames Item.Using;
      Level     : Long_Float;
      Coherence : Long_Float;
      Step      : Natural;
      Part      : Long_Float;
   begin
      Turns := [others => [others => [0.0, 0.0]]];
      for S in 1 .. Item.Now.Count loop
         for Band in 0 .. Band_Counts (Using.Bands) - 1 loop
            Level := Level_Of (Item.Now.Sets (S).Steps (USAC_Stereo_Tables.Level) (Band));
            Coherence := Coherence_Steps
              (Integer'Max (0, Integer'Min (7, Item.Now.Sets (S).Steps (USAC_Stereo_Tables.Coherence) (Band))));
            Step := (if Band < Using.Phase_Bands and then Item.Now.Turned
                     then Item.Now.Sets (S).Steps (Phase) (Band) mod 16 else 0);
            if Using.Residual then
               Mixtures (S) (Band) := Predicted (Level, Coherence, Step, Band < Using.Residual_Bands);
            else
               Mixtures (S) (Band) := Turned_Apart (Level, Coherence);
               if Item.Now.Turned and then Band < Using.Phase_Bands then
                  Turns (S) (Band) := Turns_Of (Level, Coherence, Step);
               end if;
            end if;
            if Item.Now.Sets (S).Slowed (Band) and then Band >= Using.Residual_Bands then
               Part := Long_Float (Span (Item.Now, S)) / Long_Float (Item.Now.Sets (S).Time);
               Mixtures (S) (Band) :=
                 Blend ((if S = 1 then Item.Last (Band) else Mixtures (S - 1) (Band)), Mixtures (S) (Band), Part);
            end if;
         end loop;
      end loop;
      Smooth_Turns (Item, Turns);
   end Make_Mixtures;

   -------------------------
   -- What is made up --
   -------------------------

   --  Filter a slot, and follow the energies of what goes in.
   procedure Make_Up (Item : in out Element; Input : Split_Row; Output : out Split_Row) is
      Coming, Going : Band_Energies := [others => 0.0];
      Gain          : Band_Energies := [others => 1.0];
      Value         : Complex;
      Made          : Complex;
      F             : Filter_Index;
      Order         : Positive;
      Place         : Natural;
   begin
      for B in Split_Band loop
         F := Filter_Of (Item.Using.Filter, B);
         Order := Orders (F);
         Place := Item.Place mod Delayed (F);
         Value := Item.Delays (B) (Place);
         Item.Delays (B) (Place) := Input (B);
         Made := Item.Filters (B) (0) + Taps_Of (F) (Order) * Value;
         for K in 1 .. Order loop
            Item.Filters (B) (K - 1) := Item.Filters (B) (K)
              + Taps_Of (F) (Order - K) * Value - Taps_Of (F) (K) * Made;
         end loop;
         Output (B) := Made;
         Coming (Finest_Band (B)) := Coming (Finest_Band (B)) + Energy (Input (B));
         Going (Finest_Band (B)) := Going (Finest_Band (B)) + Energy (Made);
      end loop;
      Item.Place := (Item.Place + 1) mod (11 * 10);
      for P in Parameter_Band loop
         Item.Direct (P) := 0.8 * Item.Direct (P) + 0.2 * Coming (P);
         Item.Reverb (P) := 0.8 * Item.Reverb (P) + 0.2 * Going (P);
         if Item.Reverb (P) > 1.5 * Item.Direct (P) then
            Gain (P) := Sqrt (1.5 * Item.Direct (P) / (Item.Reverb (P) + Quiet));
         end if;
         if Item.Direct (P) > 1.5 * Item.Reverb (P) then
            Gain (P) := Long_Float'Min (2.0, Sqrt (Item.Direct (P) / (1.5 * Item.Reverb (P) + Quiet)));
         end if;
      end loop;
      for B in Split_Band loop
         Output (B) := Gain (Finest_Band (B)) * Output (B);
      end loop;
   end Make_Up;

   -----------------------
   -- Shaping in time --
   -----------------------

   --  Let the energy of what is made up follow that of the two channels.
   procedure Compare_Energies (Item : in out Element; Direct : Split_Rows; Made : in out Split_Rows) is
      Most   : constant := 2.82;
      Sums   : Energies := [others => 0.0];
      Rows   : array (1 .. 2) of Band_Row;
      Seconds : array (1 .. 2) of Band_Row;
      Scale  : Long_Float;
      Band   : Natural;
   begin
      if Item.Since = 32 then
         Item.Since := 1;
         Item.Compared := Item.Running;
      else
         Item.Since := Item.Since + 1;
      end if;
      for C in 1 .. 2 loop
         Join_Low (Direct (C), Rows (C));
         Join_Low (Made (C), Seconds (C));
      end loop;
      for B in 1 .. Shaped_Band'Last loop
         Sums (0) := Sums (0) + (Pass_Band (B) * Flatness (B)) ** 2 * Energy (Rows (1) (B) + Rows (2) (B));
         for C in 1 .. 2 loop
            Sums (C) := Sums (C) + (Pass_Band (B) * Flatness (B)) ** 2 * Energy (Seconds (C) (B));
         end loop;
      end loop;
      for K in Energies'Range loop
         Item.Running (K) := 0.95 * Item.Running (K) + 0.05 * Sums (K);
         Sums (K) := Sums (K) / (Item.Compared (K) + Quiet);
      end loop;
      for C in 1 .. 2 loop
         Scale := 0.1 + 0.9 * Sqrt (Sums (0) / (Sums (C) + 1.0E-9));
         Scale := Long_Float'Max (1.0 / Most, Long_Float'Min (Most, Scale));
         Item.Scales (C) := 0.45 * Scale + 0.55 * Item.Scales (C);
         if Item.Now.Shaped (C) then
            for B in Split_Band loop
               Band := Whole_Band (B);
               Made (C) (B) := (Item.Scales (C) * (if Band < 9 then Pass_Band (Band) else 1.0)) * Made (C) (B);
            end loop;
         end if;
      end loop;
   end Compare_Energies;

   --  How loud a slot is compared with those before, over the middle bands.
   procedure Follow (State : in out Envelope_State; Row : Split_Row; Loudness : out Long_Float) is
      Slow : constant Long_Float := Exp (-64.0 / (0.4 * 44_100.0));
      Fast : constant Long_Float := Exp (-64.0 / (0.04 * 44_100.0));
      Now  : Part_Energies := [others => 0.0];
      Sum  : Long_Float := 0.0;
      Part : Natural;
   begin
      --  Bands 10 to 18 of 20: the last three are of several split bands.
      for B in 12 .. 41 loop
         Part :=
           (case B is
               when 12 .. 15 => B - 12,
               when 16 .. 17 => 4,
               when 18 .. 20 => 5,
               when 21 .. 24 => 6,
               when 25 .. 29 => 7,
               when others   => 8);
         Now (Part) := Now (Part) + Energy (Row (B));
      end loop;
      for P in Now'Range loop
         State.Parts (P) := (1.0 - Slow) * Now (P) + Slow * State.Parts (P);
         Sum := Sum + Now (P);
      end loop;
      State.Whole := (1.0 - Slow) * Sum / Long_Float (Envelope_Bands) + Slow * State.Whole;
      Sum := 0.0;
      for P in Now'Range loop
         Sum := Sum + Now (P) * State.Whole / (State.Parts (P) + Quiet);
      end loop;
      State.Mean := (1.0 - Fast) * Sum + Fast * State.Mean;
      Loudness := Sqrt (Sum / (State.Mean + Quiet));
   end Follow;

   --  Give the two channels the envelopes that were sent, relative to that of the coded one.
   procedure Follow_Envelopes
     (Item : in out Element; Slot : Slot_Index; Coded : Split_Row; Direct : in out Split_Rows; Made : Split_Rows)
   is
      First    : constant := 6;
      Original : Long_Float;
      Loudness : Long_Float;
      Wanted   : Long_Float;
      Factor   : Long_Float;
      Dry, Wet : Long_Float;
      Both     : Split_Row;
   begin
      Follow (Item.Curves (0), Coded, Original);
      for C in 1 .. 2 loop
         for B in Split_Band loop
            Both (B) := Direct (C) (B) + Made (C) (B);
         end loop;
         Follow (Item.Curves (C), Both, Loudness);
         if Item.Now.Shaped (C) then
            Wanted := 2.0 ** (Long_Float (Item.Now.Curves (C) (Slot))
                              / (if Item.Using.Fine_Envelope then 3.0 else 2.0) - 1.0) * Original;
            Factor := Wanted / (Loudness + 1.0E-9);
            Dry := 0.0;
            Wet := 0.0;
            for B in First .. Split_Band'Last loop
               Dry := Dry + Energy (Direct (C) (B));
               Wet := Wet + Energy (Made (C) (B));
            end loop;
            Factor := Factor + Sqrt (Wet / (Dry + Quiet)) * (Factor - 1.0);
            Factor := Long_Float'Max (0.25, Long_Float'Min (4.0, Factor));
            for B in First .. Split_Band'Last loop
               Direct (C) (B) := Factor * Direct (C) (B);
            end loop;
         end if;
      end loop;
   end Follow_Envelopes;

   ----------------
   -- The stages --
   ----------------

   procedure Start
     (Item  : in out Element;
      Using : Setting;
      Slots : Positive;
      Width : AAC_Filterbanks.Split_Width) is
   begin
      Item.Using := Using;
      Item.Slots := Slots;
      Item.Width := Width;
      Reset (Item);
   end Start;

   procedure Reset (Item : in out Element) is
      Blank : History;
   begin
      Item.Past := Blank;
      Item.Now := (others => <>);
      Item.Now.Sets (1).Slot := Item.Slots - 1;
      Item.Last := [others => (others => <>)];
      Item.Last_Turn := [others => [others => 0.0]];
      Item.Smooth := [others => [others => 0.0]];
      Item.Low := [others => [others => [others => (0.0, 0.0)]]];
      Item.Delays := [others => [others => (0.0, 0.0)]];
      Item.Filters := [others => [others => (0.0, 0.0)]];
      Item.Place := 0;
      Item.Direct := [others => 0.0];
      Item.Reverb := [others => 0.0];
      Item.Running := [others => 0.0];
      Item.Compared := [others => 32_768.0 ** 2];
      Item.Scales := [others => 1.0];
      Item.Since := 0;
      Item.Curves := [others => (others => <>)];
      Item.Held := [others => [others => [others => (0.0, 0.0)]]];
      declare
         Fresh : Splitters;
      begin
         Item.Splitting := Fresh;
      end;
   end Reset;

   procedure Read
     (Item        : in out Element;
      Bits        : in out USAC_Bits.Reader;
      Data        : Byte_Array;
      Independent : Boolean;
      Valid       : out Boolean) is
   begin
      USAC_Stereo_Parameters.Read
        (Item.Past, Bits, Data, Item.Using, Item.Slots, Independent, Item.Now, Valid);
   end Read;

   procedure Make (Item : in out Element; Coded, Second : Band_Rows; Left, Right : out Band_Rows) is
      First_Made : constant := 7;     --  the first split band whose transients go past the filters
      Merged     : constant := 12;    --  and the first that is shaped in time
      Mixtures   : Mixture_Sets;
      Turns      : Angle_Sets;
      Current    : Mixture_List;
      Turn       : array (Parameter_Band) of Weights := [others => [others => (1.0, 0.0)]];
      Set        : Set_Index := 1;
      Before     : Integer := -1;
      Part       : Long_Float;
      From, To   : Float;
      Between    : Long_Float;
      Input      : Split_Row;
      Rest       : Split_Row := [others => (0.0, 0.0)];
      Used       : Split_Row;
      Fed        : Split_Row;
      Made       : Split_Row;
      Transient  : Complex;
      Direct     : Split_Rows;
      Wet        : Split_Rows;
      Weight     : Complex;
      Band       : Parameter_Band;
   begin
      Make_Mixtures (Item, Mixtures, Turns);
      for S in 0 .. Item.Slots - 1 loop
         if S > Item.Now.Sets (Set).Slot then
            Before := Item.Now.Sets (Set).Slot;
            Set := Set + 1;
         end if;
         Part := Long_Float (S - Before) / Long_Float (Item.Now.Sets (Set).Slot - Before);
         for P in 0 .. Band_Counts (Item.Using.Bands) - 1 loop
            Current (P) :=
              Blend ((if Set = 1 then Item.Last (P) else Mixtures (Set - 1) (P)), Mixtures (Set) (P), Part);
            for C in 1 .. 2 loop
               if Item.Using.Phases and then not Item.Using.Residual then
                  From := (if Set = 1 then Item.Last_Turn (P) (C) else Turns (Set - 1) (P) (C));
                  To := Turns (Set) (P) (C);
                  Between := (1.0 - Part) * Long_Float (Closest (From, To)) + Part * Long_Float (To);
                  Turn (P) (C) := (Cos (Between), Sin (Between));
               end if;
            end loop;
         end loop;
         Split_Low (Item.Low (1), Coded (Coded'First + S), Gains (Item.Using.Gain), Input);
         if Item.Using.Residual then
            Split_Low (Item.Low (2), Second (Second'First + S), Gains (Item.Using.Gain), Rest);
         end if;
         for B in Split_Band loop
            Used (B) := Current (Coarser_Band (Item.Using.Bands, Finest_Band (B))).Input * Input (B);
         end loop;
         Fed := Used;
         if Item.Now.Transients (S) then
            for B in First_Made .. Split_Band'Last loop
               Fed (B) := (0.0, 0.0);
            end loop;
         end if;
         Make_Up (Item, Fed, Made);
         if Item.Now.Transients (S) then
            Transient :=
              (Cos (Long_Float (Item.Now.Turns (S)) * Pi / 4.0), Sin (Long_Float (Item.Now.Turns (S)) * Pi / 4.0));
            for B in First_Made .. Split_Band'Last loop
               Made (B) := Made (B) + Transient * Used (B);
            end loop;
         end if;
         for B in Split_Band loop
            Band := Coarser_Band (Item.Using.Bands, Finest_Band (B));
            for C in 1 .. 2 loop
               Weight := Current (Band).Direct (C) * Turn (Band) (C);
               if B < 2 then
                  Weight.Im := -Weight.Im;       --  these are of negative frequencies
               end if;
               Direct (C) (B) := Weight * Used (B) + Current (Band).Residual (C) * Rest (B);
               Weight := Current (Band).Made_Up (C) * Turn (Band) (C);
               if B < 2 then
                  Weight.Im := -Weight.Im;
               end if;
               Wet (C) (B) := Weight * Made (B);
            end loop;
         end loop;
         if Item.Using.Shaping = Sent_Envelopes then
            Follow_Envelopes (Item, S, Input, Direct, Wet);
         end if;
         for C in 1 .. 2 loop
            for B in 0 .. Merged - 1 loop
               Direct (C) (B) := Direct (C) (B) + Wet (C) (B);
               Wet (C) (B) := (0.0, 0.0);
            end loop;
         end loop;
         if Item.Using.Shaping = Compared_Energies then
            Compare_Energies (Item, Direct, Wet);
         end if;
         for C in 1 .. 2 loop
            for B in Merged .. Split_Band'Last loop
               Direct (C) (B) := Direct (C) (B) + Wet (C) (B);
            end loop;
         end loop;
         Join_Low (Direct (1), Left (Left'First + S));
         Join_Low (Direct (2), Right (Right'First + S));
      end loop;
      Item.Last := Mixtures (Item.Now.Count);
      Item.Last_Turn := Turns (Item.Now.Count);
   end Make;

   procedure Make (Item : in out Element; Coded, Second : AAC_Filterbanks.Real_Array; Left, Right : out Band_Rows) is
      Rows : array (1 .. 2) of Band_Rows (0 .. Item.Slots - 1) := [others => [others => [others => (0.0, 0.0)]]];
      Re   : Low_Slot := [others => 0.0];
      Im   : Low_Slot := [others => 0.0];
   begin
      for C in 1 .. (if Item.Using.Residual then 2 else 1) loop
         for S in 0 .. Item.Slots - 1 loop
            declare
               First : constant Natural := S * Item.Width;
            begin
               if C = 1 then
                  Split (Item.Splitting (C), Item.Width,
                         Coded (Coded'First + First .. Coded'First + First + Item.Width - 1), Re, Im);
               else
                  Split (Item.Splitting (C), Item.Width,
                         Second (Second'First + First .. Second'First + First + Item.Width - 1), Re, Im);
               end if;
            end;
            Rows (C) (S) := Item.Held (C) (S mod Ahead);
            for B in 0 .. Item.Width - 1 loop
               if B < 3 then
                  Rows (C) (S) (B) := (Re (B), Im (B));
               else
                  Item.Held (C) (S mod Ahead) (B) := (Re (B), Im (B));
               end if;
            end loop;
         end loop;
         --  Slot 0 of the next frame takes what waited first.
         declare
            Turned : Low_Slots;
         begin
            for K in Turned'Range loop
               Turned (K) := Item.Held (C) ((K + Item.Slots) mod Ahead);
            end loop;
            Item.Held (C) := Turned;
         end;
      end loop;
      Make (Item, Rows (1), Rows (2), Left, Right);
   end Make;

end Audiolib.Internal.USAC_Stereo;
