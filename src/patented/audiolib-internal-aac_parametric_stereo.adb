with Ada.Numerics.Long_Elementary_Functions;
with Audiolib.Internal.AAC_Extension_Tables;

package body Audiolib.Internal.AAC_Parametric_Stereo is

   use Ada.Numerics;
   use Ada.Numerics.Long_Elementary_Functions;
   use AAC_Extension_Bits;
   package T renames AAC_Extension_Tables;

   Half_Length : constant := Look_Ahead;   --  the splitting filters have 13 taps

   --------------
   -- Mappings --
   --------------

   --  The value of band Band of 34 from those of 20, and the other way round.
   function To_34 (From : Parameters; Band : Parameter_Band) return Integer is
     (case Band is
         when 0       => From (0),
         when 1       => (From (0) + From (1)) / 2,
         when 2       => From (1),
         when 3       => From (2),
         when 4       => (From (2) + From (3)) / 2,
         when 5       => From (3),
         when 6 | 7   => From (4),
         when 8 | 9   => From (5),
         when 10 | 11 => From (Band - 4),
         when 12 | 13 => From (8),
         when 14 | 15 => From (9),
         when 16 .. 19 => From (Band - 6),
         when 20 .. 27 => From (Band / 2 + 4),
         when 28 .. 31 => From (18),
         when 32 | 33 => From (19));

   function To_20 (From : Parameters; Band : Parameter_Band) return Integer is
     (case Band is
         when 0        => (2 * From (0) + From (1)) / 3,
         when 1        => (From (1) + 2 * From (2)) / 3,
         when 2        => (2 * From (3) + From (4)) / 3,
         when 3        => (From (4) + 2 * From (5)) / 3,
         when 4        => (From (6) + From (7)) / 2,
         when 5        => (From (8) + From (9)) / 2,
         when 6 | 7    => From (Band + 4),
         when 8        => (From (12) + From (13)) / 2,
         when 9        => (From (14) + From (15)) / 2,
         when 10 .. 13 => From (Band + 6),
         when 14 .. 17 => (From (2 * Band - 8) + From (2 * Band - 7)) / 2,
         when 18       => (From (28) + From (29) + From (30) + From (31)) / 4,
         when 19       => (From (32) + From (33)) / 2,
         when others   => 0);

   --  The Count values of a set spread over the bands in use.
   function Spread (From : Parameters; Count : Natural; Many : Boolean) return Parameters is
      --  5 and 10 values stand for two bands of 20 each.
      Twenty : constant Parameters :=
        (if Count in 5 | 10 then [for B in Parameter_Band => (if B < 2 * Count then From (B / 2) else 0)] else From);
   begin
      if Many then
         return (if Count in 17 | 34 then From else [for B in Parameter_Band => To_34 (Twenty, B)]);
      else
         return (if Count in 17 | 34 then [for B in Parameter_Band => To_20 (From, B)] else Twenty);
      end if;
   end Spread;

   function Scaled (Factor : Long_Float; Item : Mix) return Mix is
     (Factor * Item.Left_Signal, Factor * Item.Right_Signal, Factor * Item.Left_Copy, Factor * Item.Right_Copy);
   function "+" (Left, Right : Mix) return Mix is
     (Left.Left_Signal + Right.Left_Signal, Left.Right_Signal + Right.Right_Signal,
      Left.Left_Copy + Right.Left_Copy, Left.Right_Copy + Right.Right_Copy);

   --  The mixes of a frame's end for the other number of bands.
   function Respread (From : Mix_List; Many : Boolean) return Mix_List is
      Result : Mix_List;
      function Mean (A, B : Natural) return Mix is (Scaled (0.5, From (A) + From (B)));
      function Third (Twice, Once : Natural) return Mix is
        (Scaled (1.0 / 3.0, Scaled (2.0, From (Twice)) + From (Once)));
   begin
      for B in Parameter_Band loop
         if Many then
            Result (B) :=
              (case B is
                  when 0        => From (0),
                  when 1        => Mean (0, 1),
                  when 2 | 3    => From (B - 1),
                  when 4        => Mean (2, 3),
                  when 5        => From (3),
                  when 6 | 7    => From (4),
                  when 8 | 9    => From (5),
                  when 10 | 11  => From (B - 4),
                  when 12 | 13  => From (8),
                  when 14 | 15  => From (9),
                  when 16 .. 19 => From (B - 6),
                  when 20 .. 27 => From (B / 2 + 4),
                  when 28 .. 31 => From (18),
                  when others   => From (19));
         elsif B < 20 then
            Result (B) :=
              (case B is
                  when 0        => Third (0, 1),
                  when 1        => Third (2, 1),
                  when 2        => Third (3, 4),
                  when 3        => Third (5, 4),
                  when 4        => Mean (6, 7),
                  when 5        => Mean (8, 9),
                  when 6 | 7    => From (B + 4),
                  when 8        => Mean (12, 13),
                  when 9        => Mean (14, 15),
                  when 10 .. 13 => From (B + 6),
                  when 14 .. 17 => Mean (2 * B - 8, 2 * B - 7),
                  when 18       => Scaled (0.5, Mean (28, 29) + Mean (30, 31)),
                  when others   => Mean (32, 33));
         end if;
      end loop;
      return Result;
   end Respread;

   ------------
   -- Tables --
   ------------

   type Tap_List is array (0 .. Half_Length) of Long_Float;
   type Split_Filter is array (Natural range <>, Natural range <>) of Complex;

   --  Count bands made from a prototype by shifting it in frequency.
   function Shifted (Taps : Tap_List; Count : Positive) return Split_Filter is
     [for Q in 0 .. Count - 1 => [for N in 0 .. 2 * Half_Length =>
        Taps (Half_Length - abs (N - Half_Length))
        * Complex'(Cos (2.0 * Pi * (Long_Float (Q) + 0.5) * Long_Float (N - Half_Length) / Long_Float (Count)),
                   -Sin (2.0 * Pi * (Long_Float (Q) + 0.5) * Long_Float (N - Half_Length) / Long_Float (Count)))]];

   Split_8_First : constant Split_Filter (0 .. 7, 0 .. 12) := Shifted
     ([0.00746082949812, 0.02270420949825, 0.04546865930473, 0.07266113929591, 0.09885108575264, 0.11793710567217,
       0.125], 8);
   Split_12      : constant Split_Filter (0 .. 11, 0 .. 12) := Shifted
     ([0.04081179924692, 0.03812810994926, 0.05144908135699, 0.06399831151592, 0.07428313801106, 0.08100347892914,
       0.08333333333333], 12);
   Split_8       : constant Split_Filter (0 .. 7, 0 .. 12) := Shifted
     ([0.01565675600122, 0.03752716391991, 0.05417891378782, 0.08417044116767, 0.10307344158036, 0.12222452249753,
       0.125], 8);
   Split_4       : constant Split_Filter (0 .. 3, 0 .. 12) := Shifted
     ([-0.05908211155639, -0.04871498374946, 0.0, 0.07778723915851, 0.16486303567403, 0.23279856662996, 0.25], 4);
   Half_Taps     : constant Tap_List :=
     [0.0, 0.01899487526049, 0.0, -0.07293139167538, 0.0, 0.30596630545168, 0.5];

   --  Level differences in decibels: the coarse ones -7 .. 7, and the fine ones -15 .. 15.
   type Decibel_List is array (Natural range <>) of Long_Float;
   Coarse_Decibels : constant Decibel_List := [0.0, 2.0, 4.0, 7.0, 10.0, 14.0, 18.0, 25.0];
   Fine_Decibels   : constant Decibel_List :=
     [0.0, 2.0, 4.0, 6.0, 8.0, 10.0, 13.0, 16.0, 19.0, 22.0, 25.0, 30.0, 35.0, 40.0, 45.0, 50.0];
   Correlations    : constant Decibel_List := [1.0, 0.937, 0.84118, 0.60092, 0.36764, 0.0, -0.589, -1.0];

   --  The mix, without phases, for a level step and a likeness step.
   function Plain_Mix (Fine, Second_Rule : Boolean; Level : Integer; Likeness : Natural) return Mix is
      Size  : constant Natural :=
        Natural'Min (abs Level, (if Fine then Fine_Decibels'Last else Coarse_Decibels'Last));
      Gain  : constant Long_Float := (if Fine then Fine_Decibels (Size) else Coarse_Decibels (Size));
      Ratio : constant Long_Float := 10.0 ** ((if Level < 0 then -Gain else Gain) / 20.0);
      Alike : constant Long_Float := Correlations (Likeness);
      Root  : constant Long_Float := Sqrt (2.0);
      function Real (X : Long_Float) return Complex is (X, 0.0);
   begin
      if not Second_Rule then
         declare
            C1    : constant Long_Float := Root / Sqrt (1.0 + Ratio * Ratio);
            C2    : constant Long_Float := Ratio * C1;
            Alpha : constant Long_Float := 0.5 * Arccos (Alike);
            Beta  : constant Long_Float := Alpha * (C1 - C2) / Root;
         begin
            return (Real (C2 * Cos (Beta + Alpha)), Real (C1 * Cos (Beta - Alpha)),
                    Real (C2 * Sin (Beta + Alpha)), Real (C1 * Sin (Beta - Alpha)));
         end;
      else
         declare
            Rho   : constant Long_Float := Long_Float'Max (Alike, 0.05);
            First : constant Long_Float := 0.5 * Arctan (2.0 * Ratio * Rho, Ratio * Ratio - 1.0);
            Alpha : constant Long_Float := (if First < 0.0 then First + Pi / 2.0 else First);
            Sum   : constant Long_Float := Ratio + 1.0 / Ratio;
            Mu    : constant Long_Float :=
              Sqrt (Long_Float'Max (0.0, 1.0 + (4.0 * Rho * Rho - 4.0) / (Sum * Sum)));
            Gamma : constant Long_Float := Arctan (Sqrt (Long_Float'Max (0.0, (1.0 - Mu) / (1.0 + Mu))));
         begin
            return (Real (Root * Cos (Alpha) * Cos (Gamma)), Real (Root * Sin (Alpha) * Cos (Gamma)),
                    Real (-Root * Sin (Alpha) * Sin (Gamma)), Real (Root * Cos (Alpha) * Sin (Gamma)));
         end;
      end if;
   end Plain_Mix;

   type Mix_Table is array (Boolean, Boolean, Integer range -15 .. 15, 0 .. 7) of Mix;
   Plain_Mixes : constant Mix_Table :=
     [for Fine in Boolean => [for Rule in Boolean => [for Level in -15 .. 15 => [for Like in 0 .. 7 =>
        Plain_Mix (Fine, Rule, Level, Like)]]]];

   type Turn_List is array (Eighth) of Complex;
   Turns : constant Turn_List :=
     [for K in Eighth => (Cos (Long_Float (K) * Pi / 4.0), Sin (Long_Float (K) * Pi / 4.0))];

   --  The middle of subband K in bands, for the fractional delays.
   type Centre_List is array (Natural range <>) of Integer;
   Centres_20 : constant Centre_List := [-3, -1, 1, 3, 5, 7, 10, 14, 18, 22];                --  in eighths
   Centres_34 : constant Centre_List :=                                                      --  in twenty-fourths
     [2, 6, 10, 14, 18, 22, 26, 30, 34, -10, -6, -2, 51, 57, 15, 21, 27, 33, 39, 45, 54, 66, 78, 42, 102, 66, 78, 90,
      102, 114, 126, 90];

   function Centre (Many : Boolean; K : Subband) return Long_Float is
     (if Many then
        (if K in Centres_34'Range then Long_Float (Centres_34 (K)) / 24.0 else Long_Float (K) - 26.5)
      else (if K in Centres_20'Range then Long_Float (Centres_20 (K)) / 8.0 else Long_Float (K) - 6.5));

   function Turned (Many : Boolean; K : Subband; Part : Long_Float) return Complex is
     (Cos (Pi * Part * Centre (Many, K)), -Sin (Pi * Part * Centre (Many, K)));

   type Link_Numbers is array (1 .. Links) of Long_Float;
   Link_Fractions : constant Link_Numbers := [0.43, 0.75, 0.347];
   Link_Gains     : constant Link_Numbers := [0.65143905753106, 0.56471812200776, 0.48954165955695];
   type Turn_Table is array (Boolean, 0 .. Max_Passed - 1) of Complex;
   type Link_Turn_Table is array (Boolean, 0 .. Max_Passed - 1, 1 .. Links) of Complex;
   First_Turns : constant Turn_Table :=
     [for Many in Boolean => [for K in 0 .. Max_Passed - 1 => Turned (Many, K, 0.39)]];
   Link_Turns  : constant Link_Turn_Table :=
     [for Many in Boolean => [for K in 0 .. Max_Passed - 1 => [for M in 1 .. Links =>
        Turned (Many, K, Link_Fractions (M))]]];

   -------------
   -- Reading --
   -------------

   procedure Reset (Item : in out State) is
   begin
      Item.Started := False;
      Item.Has_Level := False;
      Item.Has_Likeness := False;
      Item.Has_More := False;
      Item.Has_Phase := False;
      Item.Fine_Level := False;
      Item.Second_Rule := False;
      Item.Level_Count := 0;
      Item.Like_Count := 0;
      Item.Phase_Count := 0;
      Item.Many_Bands := False;
      Item.Were_Many := False;
      Item.Fresh := False;
      Item.Sets := 0;
      Item.Ends := [others => 0];
      Item.Levels := [others => [others => 0]];
      Item.Likeness := [others => [others => 0]];
      Item.Phases := [others => [others => 0]];
      Item.Overalls := [others => [others => 0]];
      Item.Mixes := [others => <>];
      Item.Phase_Past := [others => <>];
      Item.Overall_Past := [others => <>];
      Item.Split_Past := [others => [others => <>]];
      Item.Delayed := [others => [others => <>]];
      Item.Passed := [others => [others => [others => <>]]];
      Item.Peak := [others => 0.0];
      Item.Smooth := [others => 0.0];
      Item.Fall := [others => 0.0];
   end Reset;

   procedure Read
     (Item : in out State; From : in out AAC_Extension_Bits.Cursor; Data : Byte_Array; Slots : Positive)
   is
      Damaged : Boolean := False;
      Old     : constant Natural := Item.Sets;
      Header  : Boolean;
      Count   : Natural;
      Given   : Natural;

      type Counts is array (0 .. 2) of Natural;
      Band_Counts  : constant Counts := [10, 20, 34];
      Phase_Counts : constant Counts := [5, 11, 17];

      --  Read one set. Values are differences to the last set, or from band to band.
      procedure Read_Set
        (Values    : in out Parameter_Sets;
         Set       : Positive;
         Bands     : Natural;
         In_Time   : T.Step_Code;
         In_Bands  : T.Step_Code;
         Low, High : Integer;
         Around    : Boolean := False)
      is
         Timed  : constant Boolean := Flag (From, Data);
         Before : constant Positive := (if Set > 1 then Set - 1 else Natural'Max (Old, 1));
         Value  : Integer := 0;
      begin
         for B in 0 .. Bands - 1 loop
            Value := (if Timed then Values (Before) (B) + Step (From, Data, In_Time)
                      else Value + Step (From, Data, In_Bands));
            if Around then
               Value := Value mod 8;
            elsif Value not in Low .. High then
               Damaged := True;
               return;
            end if;
            Values (Set) (B) := Value;
         end loop;
      end Read_Set;

      procedure Read_More is
         Left : Integer := Get (From, Data, 4);
      begin
         if Left = 15 then
            Left := Left + Get (From, Data, 8);
         end if;
         Left := Left * 8;
         while Left > 7 and then not Damaged loop
            declare
               Start : constant Integer := From.Left;
            begin
               if Get (From, Data, 2) = 0 then
                  Item.Has_Phase := Flag (From, Data);
                  if Item.Has_Phase then
                     for Set in 1 .. Count loop
                        Read_Set (Item.Phases, Set, Item.Phase_Count, T.Phase_Time, T.Phase_Band, 0, 7, True);
                        Read_Set (Item.Overalls, Set, Item.Phase_Count, T.Overall_Time, T.Overall_Band, 0, 7, True);
                     end loop;
                  end if;
                  Skip (From, Data, 1);
               end if;
               Left := Left - (Start - From.Left);
            end;
            exit when Overrun (From);
         end loop;
         if Left < 0 then
            Damaged := True;
         else
            Skip (From, Data, Left);
         end if;
      end Read_More;

      procedure Give_Up is
      begin
         Item.Started := False;
         Item.Fresh := False;
         Item.Sets := 0;
         Item.Levels := [others => [others => 0]];
         Item.Likeness := [others => [others => 0]];
         Item.Phases := [others => [others => 0]];
         Item.Overalls := [others => [others => 0]];
      end Give_Up;
   begin
      Header := Flag (From, Data);
      if Header then
         Item.Has_Level := Flag (From, Data);
         if Item.Has_Level then
            Count := Get (From, Data, 3);
            if Count > 5 then
               Give_Up;
               return;
            end if;
            Item.Fine_Level := Count > 2;
            Item.Level_Count := Band_Counts (Count mod 3);
            Item.Phase_Count := Phase_Counts (Count mod 3);
         end if;
         Item.Has_Likeness := Flag (From, Data);
         if Item.Has_Likeness then
            Count := Get (From, Data, 3);
            if Count > 5 then
               Give_Up;
               return;
            end if;
            Item.Second_Rule := Count > 2;
            Item.Like_Count := Band_Counts (Count mod 3);
         end if;
         Item.Has_More := Flag (From, Data);
      end if;

      declare
         Placed : constant Boolean := Flag (From, Data);
         Code   : constant Natural := Get (From, Data, 2);
      begin
         Count := (if Placed then Code + 1 elsif Code = 3 then 4 else Code);
         Item.Ends (0) := 0;
         for Set in 1 .. Count loop
            Given := (if Placed then Get (From, Data, 5) + 1 else Set * Slots / Count);
            if Given < Item.Ends (Set - 1) then
               Give_Up;
               return;
            end if;
            Item.Ends (Set) := Given;
         end loop;
      end;

      if Item.Has_Level then
         for Set in 1 .. Count loop
            if Item.Fine_Level then
               Read_Set (Item.Levels, Set, Item.Level_Count, T.Intensity_Time_Fine, T.Intensity_Band_Fine, -15, 15);
            else
               Read_Set (Item.Levels, Set, Item.Level_Count, T.Intensity_Time_Coarse, T.Intensity_Band_Coarse, -7, 7);
            end if;
         end loop;
      else
         Item.Levels := [others => [others => 0]];
      end if;
      if Item.Has_Likeness then
         for Set in 1 .. Count loop
            Read_Set (Item.Likeness, Set, Item.Like_Count, T.Coherence_Time, T.Coherence_Band, 0, 7);
         end loop;
      else
         Item.Likeness := [others => [others => 0]];
      end if;
      --  Some encoders leave the length out when nothing follows but filling.
      if Item.Has_More and then not Damaged and then (Header or else Count > 0 or else From.Left > 3) then
         Read_More;
      end if;
      if Damaged or else Overrun (From) then
         Give_Up;
         return;
      end if;

      --  The last set holds to the end of the frame.
      if Count = 0 or else Item.Ends (Count) < Slots then
         Given := (if Count > 0 then Count else Old);
         Count := Count + 1;
         if Given > 0 and then Given /= Count then
            Item.Levels (Count) := Item.Levels (Given);
            Item.Likeness (Count) := Item.Likeness (Given);
            Item.Phases (Count) := Item.Phases (Given);
            Item.Overalls (Count) := Item.Overalls (Given);
         end if;
         Item.Ends (Count) := Slots;
      end if;
      if not Item.Has_Phase then
         Item.Phases := [others => [others => 0]];
         Item.Overalls := [others => [others => 0]];
      end if;
      Item.Sets := Count;
      if Item.Has_Level or else Item.Has_Likeness then
         Item.Many_Bands := (Item.Has_Level and then Item.Level_Count = 34)
           or else (Item.Has_Likeness and then Item.Like_Count = 34);
      end if;
      Item.Started := Item.Started or else Header;
      Item.Fresh := True;
   end Read;

   --------------
   -- Applying --
   --------------

   subtype Slot is Natural range 0 .. Max_Slots - 1;
   type Subband_Data is array (Subband, Slot) of Complex;
   type Whole_Gains is array (Parameter_Band, Slot) of Long_Float;

   --  How the subbands are used, for 20 and for 34 parameter bands.
   type Count_Pair is array (Boolean) of Natural;
   Parameter_Bands : constant Count_Pair := [20, 34];
   Phase_Bands     : constant Count_Pair := [11, 17];
   Subbands        : constant Count_Pair := [71, 91];
   Fading_From     : constant Count_Pair := [10, 32];
   Passed_Bands    : constant Count_Pair := [30, 50];
   Short_From      : constant Count_Pair := [42, 62];

   function Parameter_Of (Many : Boolean; K : Subband) return Parameter_Band is
     (if Many then T.Map_34 (K) else T.Map_20 (K));

   procedure Apply
     (Item  : in out State;
      Slots : Positive;
      Top   : Natural;
      Left  : in out AAC_Filterbanks.Spectrum;
      Right : out AAC_Filterbanks.Spectrum)
   is
      Many   : constant Boolean := Item.Many_Bands;
      Signal : Subband_Data;
      Copy   : Subband_Data;
      Whole  : constant Natural := (if Many then 5 else 3);          --  the first band that is not split
      Offset : constant Natural := Subbands (Many) - Bands;           --  its subband is so much further

      --  Split the lowest bands further.
      procedure Split_Bands is
         Window : array (0 .. 4, 0 .. Look_Ahead + Max_Slots + Look_Ahead - 1) of Complex;

         procedure Filter (Band : Natural; First : Subband; By : Split_Filter) is
         begin
            for S in 0 .. Slots - 1 loop
               for Q in By'Range (1) loop
                  declare
                     Sum : Complex;
                  begin
                     for N in By'Range (2) loop
                        Sum := Sum + By (Q, N) * Window (Band, S + N);
                     end loop;
                     Signal (First + Q, S) := Sum;
                  end;
               end loop;
            end loop;
         end Filter;

         --  In two: the lower half goes to subband Low and the upper to High.
         procedure Halve (Band : Natural; Low, High : Subband) is
            Middle, Side : Complex;
         begin
            for S in 0 .. Slots - 1 loop
               Middle := Half_Taps (6) * Window (Band, S + 6);
               Side := (0.0, 0.0);
               for N in 0 .. 2 loop
                  Side := Side + Half_Taps (2 * N + 1)
                    * (Window (Band, S + 2 * N + 1) + Window (Band, S + 11 - 2 * N));
               end loop;
               Signal (Low, S) := Middle + Side;
               Signal (High, S) := Middle - Side;
            end loop;
         end Halve;
      begin
         for B in Window'Range (1) loop
            for S in 0 .. Look_Ahead - 1 loop
               Window (B, S) := Item.Split_Past (B, S);
            end loop;
            for S in Spectrum'Range (1) loop
               Window (B, Look_Ahead + S) := Left (S, B);
            end loop;
            for S in 0 .. Look_Ahead - 1 loop
               Item.Split_Past (B, S) := Window (B, Slots + S);
            end loop;
         end loop;
         if Many then
            Filter (0, 0, Split_12);
            Filter (1, 12, Split_8);
            Filter (2, 20, Split_4);
            Filter (3, 24, Split_4);
            Filter (4, 28, Split_4);
         else
            --  Of the eight parts of the lowest band, four are joined in pairs.
            Filter (0, 10, Split_8_First);
            for S in 0 .. Slots - 1 loop
               Signal (0, S) := Signal (16, S);
               Signal (1, S) := Signal (17, S);
               Signal (2, S) := Signal (10, S);
               Signal (3, S) := Signal (11, S);
               Signal (4, S) := Signal (12, S) + Signal (15, S);
               Signal (5, S) := Signal (13, S) + Signal (14, S);
            end loop;
            Halve (1, Low => 7, High => 6);
            Halve (2, Low => 8, High => 9);
         end if;
         for B in Whole .. Bands - 1 loop
            for S in 0 .. Slots - 1 loop
               Signal (B + Offset, S) := Left (S, B);
            end loop;
         end loop;
      end Split_Bands;

      --  Make a copy unlike the signal: delays and all-pass filters, held back where the level jumps.
      procedure Decorrelate is
         Power : Whole_Gains := [others => [others => 0.0]];
         Gain  : Whole_Gains;

         --  The signal of subband K Back slots before S.
         function Earlier (K : Subband; S : Slot; Back : Positive) return Complex is
           (if S >= Back then Signal (K, S - Back) else Item.Delayed (K, Max_Delay + S - Back)) with Inline;
      begin
         for K in 0 .. Subbands (Many) - 1 loop
            for S in 0 .. Slots - 1 loop
               Power (Parameter_Of (Many, K), S) := Power (Parameter_Of (Many, K), S)
                 + Signal (K, S).Re ** 2 + Signal (K, S).Im ** 2;
            end loop;
         end loop;
         for B in 0 .. Parameter_Bands (Many) - 1 loop
            for S in 0 .. Slots - 1 loop
               Item.Peak (B) := Long_Float'Max (0.76592833836465 * Item.Peak (B), Power (B, S));
               Item.Smooth (B) := Item.Smooth (B) + 0.25 * (Power (B, S) - Item.Smooth (B));
               Item.Fall (B) := Item.Fall (B) + 0.25 * (Item.Peak (B) - Power (B, S) - Item.Fall (B));
               Gain (B, S) := (if 1.5 * Item.Fall (B) > Item.Smooth (B) then Item.Smooth (B) / (1.5 * Item.Fall (B))
                               else 1.0);
            end loop;
         end loop;
         for K in 0 .. Subbands (Many) - 1 loop
            declare
               B : constant Parameter_Band := Parameter_Of (Many, K);
            begin
               if K < Passed_Bands (Many) then
                  declare
                     Fade : constant Long_Float :=
                       Long_Float'Max (0.0, Long_Float'Min (1.0, 1.0 - 0.05 * Long_Float (K - Fading_From (Many))));
                     --  Each link remembers its last inputs; Place (M) holds that of 2 + M slots ago.
                     Value, Kept, Delayed : Complex;
                  begin
                     for S in 0 .. Slots - 1 loop
                        Value := Earlier (K, S, 2) * First_Turns (Many, K);
                        for M in 1 .. Links loop
                           Kept := Value;
                           Delayed := Item.Passed (K, M, (S - M - 2) mod Link_Delay) * Link_Turns (Many, K, M);
                           Value := Delayed - (Link_Gains (M) * Fade) * Kept;
                           Item.Passed (K, M, S mod Link_Delay) := Kept + (Link_Gains (M) * Fade) * Value;
                        end loop;
                        Copy (K, S) := Gain (B, S) * Value;
                     end loop;
                  end;
               else
                  for S in 0 .. Slots - 1 loop
                     Copy (K, S) := Gain (B, S) * Earlier (K, S, (if K < Short_From (Many) then 14 else 1));
                  end loop;
               end if;
               for S in 0 .. Max_Delay - 1 loop
                  Item.Delayed (K, S) := Signal (K, Slots - Max_Delay + S);
               end loop;
            end;
         end loop;
         --  The links count slots from the start of a frame; the next starts at 0 again.
         if Slots mod Link_Delay /= 0 then
            declare
               Turned_Links : Link_Memory;
            begin
               for K in 0 .. Max_Passed - 1 loop
                  for M in 1 .. Links loop
                     for S in 0 .. Link_Delay - 1 loop
                        Turned_Links (K, M, S) := Item.Passed (K, M, (S + Slots) mod Link_Delay);
                     end loop;
                  end loop;
               end loop;
               Item.Passed := Turned_Links;
            end;
         end if;
      end Decorrelate;

      --  The mix at the end of a set.
      function Mix_Of (Level, Likeness : Integer; Phased : Boolean; Phase, Overall : Phase_Memory;
                       Phase_Now, Overall_Now : Eighth) return Mix
      is
         Plain : Mix := Plain_Mixes (Item.Fine_Level, Item.Second_Rule, Level, Likeness);
         function Smoothed (Past : Phase_Memory; Now : Eighth) return Complex is
            Sum : constant Complex := 0.25 * Turns (Past.Older) + 0.5 * Turns (Past.Last) + Turns (Now);
         begin
            return (1.0 / Sqrt (Sum.Re ** 2 + Sum.Im ** 2)) * Sum;
         end Smoothed;
      begin
         if Phased then
            declare
               Both   : constant Complex := Smoothed (Overall, Overall_Now);
               Between : constant Complex := Smoothed (Phase, Phase_Now);
               Other  : constant Complex := Both * Complex'(Between.Re, -Between.Im);
            begin
               Plain := (Plain.Left_Signal * Both, Plain.Right_Signal * Other,
                         Plain.Left_Copy * Both, Plain.Right_Copy * Other);
            end;
         end if;
         return Plain;
      end Mix_Of;

      --  Mix both channels, moving from one set's mix to the next.
      procedure Mix_Channels is
         Ends   : Mix_List;
         function Conjugate (X : Complex) return Complex is (X.Re, -X.Im);
      begin
         for Set in 1 .. Item.Sets loop
            declare
               Level    : constant Parameters := Spread (Item.Levels (Set), Item.Level_Count, Many);
               Likeness : constant Parameters := Spread (Item.Likeness (Set), Item.Like_Count, Many);
               Phase    : constant Parameters := Spread (Item.Phases (Set), Item.Phase_Count, Many);
               Overall  : constant Parameters := Spread (Item.Overalls (Set), Item.Phase_Count, Many);
               From     : constant Natural := Item.Ends (Set - 1);
               Length   : constant Natural := Item.Ends (Set) - From;
            begin
               for B in 0 .. Parameter_Bands (Many) - 1 loop
                  declare
                     Phased : constant Boolean := Item.Has_Phase and then B < Phase_Bands (Many);
                  begin
                     Ends (B) := Mix_Of (Level (B), Likeness (B), Phased, Item.Phase_Past (B), Item.Overall_Past (B),
                                         Phase (B), Overall (B));
                     if Phased then
                        Item.Phase_Past (B) := (Last => Phase (B), Older => Item.Phase_Past (B).Last);
                        Item.Overall_Past (B) := (Last => Overall (B), Older => Item.Overall_Past (B).Last);
                     end if;
                  end;
               end loop;
               if Length > 0 then
                  for K in 0 .. Subbands (Many) - 1 loop
                     declare
                        B      : constant Parameter_Band := Parameter_Of (Many, K);
                        --  These subbands lie below zero.
                        Mirror : constant Boolean := (if Many then K in 9 .. 11 else K <= 1);
                        Old    : Mix := Item.Mixes (B);
                        Grown  : Mix := Ends (B);
                        Part   : Long_Float;
                        Now    : Mix;
                        X, Y   : Complex;
                     begin
                        if Mirror then
                           Old := (Conjugate (Old.Left_Signal), Conjugate (Old.Right_Signal),
                                   Conjugate (Old.Left_Copy), Conjugate (Old.Right_Copy));
                           Grown := (Conjugate (Grown.Left_Signal), Conjugate (Grown.Right_Signal),
                                     Conjugate (Grown.Left_Copy), Conjugate (Grown.Right_Copy));
                        end if;
                        for S in From .. From + Length - 1 loop
                           Part := Long_Float (S - From + 1) / Long_Float (Length);
                           Now := Scaled (1.0 - Part, Old) + Scaled (Part, Grown);
                           X := Signal (K, S);
                           Y := Copy (K, S);
                           Signal (K, S) := Now.Left_Signal * X + Now.Left_Copy * Y;
                           Copy (K, S) := Now.Right_Signal * X + Now.Right_Copy * Y;
                        end loop;
                     end;
                  end loop;
               end if;
               Item.Mixes := Ends;
            end;
         end loop;
      end Mix_Channels;

      procedure Join_Bands (From : Subband_Data; Into : in out Spectrum) is
         procedure Add (Band : Natural; First, Last : Subband) is
         begin
            for S in 0 .. Slots - 1 loop
               Into (S, Band) := (0.0, 0.0);
               for K in First .. Last loop
                  Into (S, Band) := Into (S, Band) + From (K, S);
               end loop;
            end loop;
         end Add;
      begin
         if Many then
            Add (0, 0, 11);
            Add (1, 12, 19);
            Add (2, 20, 23);
            Add (3, 24, 27);
            Add (4, 28, 31);
         else
            Add (0, 0, 5);
            Add (1, 6, 7);
            Add (2, 8, 9);
         end if;
         for B in Whole .. Bands - 1 loop
            for S in 0 .. Slots - 1 loop
               Into (S, B) := From (B + Offset, S);
            end loop;
         end loop;
      end Join_Bands;
   begin
      Right := [others => [others => <>]];
      if not Item.Fresh then
         --  Nothing new: hold the last set.
         if Item.Sets > 1 then
            Item.Levels (1) := Item.Levels (Item.Sets);
            Item.Likeness (1) := Item.Likeness (Item.Sets);
            Item.Phases (1) := Item.Phases (Item.Sets);
            Item.Overalls (1) := Item.Overalls (Item.Sets);
         end if;
         Item.Sets := 1;
         Item.Ends (0) := 0;
         Item.Ends (1) := Slots;
      end if;
      Item.Fresh := False;
      if Many /= Item.Were_Many then
         Item.Mixes := Respread (Item.Mixes, Many);
         Item.Phase_Past := [others => <>];
         Item.Overall_Past := [others => <>];
         Item.Delayed := [others => [others => <>]];
         Item.Passed := [others => [others => [others => <>]]];
         Item.Peak := [others => 0.0];
         Item.Smooth := [others => 0.0];
         Item.Fall := [others => 0.0];
         Item.Were_Many := Many;
      end if;
      for K in Top + Offset .. Subbands (Many) - 1 loop
         for S in 0 .. Max_Delay - 1 loop
            Item.Delayed (K, S) := (0.0, 0.0);
         end loop;
         if K < Max_Passed then
            for M in 1 .. Links loop
               for S in 0 .. Link_Delay - 1 loop
                  Item.Passed (K, M, S) := (0.0, 0.0);
               end loop;
            end loop;
         end if;
      end loop;
      Split_Bands;
      Decorrelate;
      Mix_Channels;
      Join_Bands (Signal, Left);
      Join_Bands (Copy, Right);
   end Apply;

end Audiolib.Internal.AAC_Parametric_Stereo;
