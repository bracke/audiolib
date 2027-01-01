with Interfaces;

package body Audiolib.Internal.USAC_Stereo_Parameters is

   use USAC_Bits;
   use type Interfaces.Unsigned_64;
   subtype Large is Interfaces.Unsigned_64;

   Smoothing_Times : constant array (0 .. 3) of Positive := [64, 128, 256, 512];

   --  How many ways there are to choose Part of Whole things; with 64 slots at most 32 are chosen.
   type Choice_Table is array (Natural range 0 .. Max_Slots, Natural range 0 .. 32) of Large;
   function Choices return Choice_Table is
   begin
      return Result : Choice_Table := [others => [others => 0]] do
         for Whole in Result'Range (1) loop
            Result (Whole, 0) := 1;
            for Part in 1 .. Natural'Min (Whole, Result'Last (2)) loop
               Result (Whole, Part) := Result (Whole - 1, Part - 1) + Result (Whole - 1, Part);
            end loop;
         end loop;
      end return;
   end Choices;
   Ways : constant Choice_Table := Choices;

   procedure Read_Setting
     (Bits     : in out USAC_Bits.Reader;
      Data     : Byte_Array;
      Residual : Boolean;
      Item     : out Setting;
      Valid    : out Boolean)
   is
      Code   : Natural;
      Filter : Natural;
      Bands  : Positive;
   begin
      Item := (others => <>);
      Code := Get (Bits, Data, 3);
      Item.Gain := Get (Bits, Data, 3);
      Item.Shaping := Shaping_Tool'Val (Get (Bits, Data, 2));
      Filter := Get (Bits, Data, 2);
      Valid := Code in Resolution and then Filter <= 2;
      if not Valid then
         return;
      end if;
      Item.Bands := Code;
      Item.Filter := Filter;
      Bands := Band_Counts (Code);
      Item.Detailed := Flag (Bits, Data);
      Item.Phases := Flag (Bits, Data);
      Code := (if Flag (Bits, Data) then Get (Bits, Data, 5) else Phase_Counts (Item.Bands));
      Valid := Code <= Bands;
      Item.Phase_Bands := Natural'Min (Code, Bands);
      if Residual then
         Item.Residual := True;
         Code := Get (Bits, Data, 5);
         Valid := Valid and then Code <= Bands;
         Item.Residual_Bands := Natural'Min (Code, Bands);
         Item.Phase_Bands := Natural'Max (Item.Phase_Bands, Item.Residual_Bands);
         Item.Rotated := Flag (Bits, Data);
      end if;
      if Item.Shaping = Sent_Envelopes then
         Item.Fine_Envelope := Flag (Bits, Data);
      end if;
   end Read_Setting;

   --  The next value of the code at Root. Escape is set for the value that stands for none.
   procedure Read_Value
     (Bits : in out Reader; Data : Byte_Array; Root : Tree; Value : out Natural; Escape : out Boolean)
   is
      Node : Integer := 0;
   begin
      loop
         Node := Nodes (Root + Node) (Get (Bits, Data, 1));
         exit when Node <= 0;
      end loop;
      Escape := Node = 0;
      Value := (if Node < 0 then -1 - Node else 0);
   end Read_Value;

   function Next_Value (Bits : in out Reader; Data : Byte_Array; Root : Tree) return Natural is
      Value  : Natural;
      Escape : Boolean;
   begin
      Read_Value (Bits, Data, Root, Value, Escape);
      return Value;
   end Next_Value;

   --  Values of a set, or of two that are coded together. A few places more than bands, as the pairs are read whole.
   type Value_List is array (0 .. 31) of Integer;
   type Value_Lists is array (1 .. 2) of Value_List;

   --  Numbers below Levels, in groups that share a codeword, the last of a group in its lowest digit.
   type Number_List is array (0 .. 2 * 32 - 1) of Natural;
   procedure Read_Numbers
     (Bits : in out Reader; Data : Byte_Array; Count : Natural; Levels : Positive; Numbers : out Number_List)
   is
      Longest : constant Positive :=
        (case Levels is
           when 3      => 5,
           when 7      => 6,
           when 11     => 2,
           when 13     => 4,
           when 19     => 4,
           when others => 1);
      First   : Natural := 0;
      Length  : Positive;
      Width   : Natural;
      Code    : Natural;
   begin
      Numbers := [others => 0];
      while First < Count loop
         Length := Positive'Min (Longest, Count - First);
         Width := 0;
         while 2 ** Width < Levels ** Length loop
            Width := Width + 1;
         end loop;
         Code := Get (Bits, Data, Width);
         for K in reverse First .. First + Length - 1 loop
            Numbers (K) := Code mod Levels;
            Code := Code / Levels;
         end loop;
         First := First + Length;
      end loop;
   end Read_Numbers;

   --  Count single differences from place First.
   procedure Read_Singles
     (Bits  : in out Reader;
      Data  : Byte_Array;
      Kind  : Quantity;
      Way   : Direction;
      First : Natural;
      Last  : Integer;
      List  : in out Value_List) is
   begin
      for K in First .. Last loop
         List (K) := Next_Value (Bits, Data, Single_Trees (Kind, Way));
         if Kind /= Phase and then List (K) /= 0 and then Flag (Bits, Data) then
            List (K) := -List (K);
         end if;
      end loop;
   end Read_Singles;

   type Couple is array (1 .. 2) of Integer;
   type Couple_List is array (0 .. 31) of Couple;

   --  Undo the folding of a pair of differences between -Bound and Bound, or for phases 0 and Bound.
   procedure Unfold (Bits : in out Reader; Data : Byte_Array; Kind : Quantity; Bound : Positive; Item : in out Couple)
   is
      Sum        : constant Integer := Item (1) + Item (2);
      Difference : constant Integer := Item (1) - Item (2);
   begin
      Item := (if Sum > Bound then [2 * Bound + 1 - Sum, -Difference] else [Sum, Difference]);
      if Kind /= Phase and then Item (1) + Item (2) /= 0 and then Flag (Bits, Data) then
         Item := [-Item (1), -Item (2)];
      end if;
      if Item (1) /= Item (2) and then Flag (Bits, Data) then
         Item := [Item (2), Item (1)];
      end if;
   end Unfold;

   --  Count pairs, after the first values that are coded on their own.
   procedure Read_Pairs
     (Bits         : in out Reader;
      Data         : Byte_Array;
      Kind         : Quantity;
      Way          : Direction;
      Over         : Pairing;
      Count        : Natural;
      First, Other : Boolean;
      Heads        : in out Couple;
      List         : out Couple_List)
   is
      Code    : Natural := Next_Value (Bits, Data, Range_Tree);
      Bound   : Positive;
      Value   : Natural;
      Escape  : Boolean;
      Escaped : array (Couple_List'Range) of Boolean := [others => False];
      Open    : Natural := 0;
      Numbers : Number_List;
   begin
      List := [others => [0, 0]];
      if Kind = Phase then
         Code := (if Code = 0 then 3 else Code - 1);
      end if;
      Bound := 2 * Code + (if Kind = Level then 3 else 1);
      if First then
         Heads (1) := Next_Value (Bits, Data, First_Trees (Kind));
      end if;
      if Other then
         Heads (2) := Next_Value (Bits, Data, First_Trees (Kind));
      end if;
      for K in 0 .. Count - 1 loop
         Read_Value (Bits, Data, Pair_Trees (Kind, Way, Over, Code), Value, Escape);
         if Escape then
            Escaped (K) := True;
            Open := Open + 1;
         else
            List (K) := [Value / 16, Value mod 16];
            Unfold (Bits, Data, Kind, Bound, List (K));
         end if;
      end loop;
      if Open > 0 then
         Read_Numbers (Bits, Data, 2 * Open, 2 * Bound + 1, Numbers);
         Open := 0;
         for K in 0 .. Count - 1 loop
            if Escaped (K) then
               List (K) := [Numbers (2 * Open) - Bound, Numbers (2 * Open + 1) - Bound];
               Open := Open + 1;
            end if;
         end loop;
      end if;
   end Read_Pairs;

   type Direction_List is array (1 .. 2) of Direction;

   --  The differences of Lists sets of Count values. Mixed is set when the first values of both are coded on their
   --  own although one has differences in time.
   procedure Read_Differences
     (Bits  : in out Reader;
      Data  : Byte_Array;
      Kind  : Quantity;
      Ways  : Direction_List;
      Lists : Positive;
      Count : Natural;
      Item  : out Value_Lists;
      Mixed : out Boolean)
   is
      Pairs : Couple_List;
      Heads : Couple := [0, 0];
      Start : Natural;
      Whole : Natural;
   begin
      Item := [others => [others => 0]];
      Mixed := False;
      if not Flag (Bits, Data) then
         for L in 1 .. Lists loop
            Start := 0;
            if Ways (L) = In_Frequency then
               Item (L) (0) := Next_Value (Bits, Data, First_Trees (Kind));
               Start := 1;
            end if;
            Read_Singles (Bits, Data, Kind, Ways (L), Start, Count - 1, Item (L));
         end loop;
      elsif Lists = 2 and then Flag (Bits, Data) then
         declare
            Alone : constant Boolean := Ways (1) = In_Frequency or else Ways (2) = In_Frequency;
            Way   : constant Direction :=
              (if Ways (1) = In_Time or else Ways (2) = In_Time then In_Time else In_Frequency);
         begin
            Mixed := Ways (1) /= Ways (2);
            Start := (if Alone then 1 else 0);
            Read_Pairs
              (Bits, Data, Kind, Way, Two_Sets, Integer'Max (Count - Start, 0), Alone, Alone, Heads, Pairs);
            for L in 1 .. 2 loop
               if Alone then
                  Item (L) (0) := Heads (L);
               end if;
               for K in Start .. Count - 1 loop
                  Item (L) (K) := Pairs (K - Start) (L);
               end loop;
            end loop;
         end;
      else
         for L in 1 .. Lists loop
            Start := (if Ways (L) = In_Frequency then 1 else 0);
            Whole := Integer'Max (Count - Start, 0) / 2;
            Read_Pairs (Bits, Data, Kind, Ways (L), Two_Bands, Whole, Start = 1, False, Heads, Pairs);
            if Start = 1 then
               Item (L) (0) := Heads (1);
            end if;
            for K in 0 .. Whole - 1 loop
               Item (L) (Start + 2 * K) := Pairs (K) (1);
               Item (L) (Start + 2 * K + 1) := Pairs (K) (2);
            end loop;
            Read_Singles (Bits, Data, Kind, Ways (L), Start + 2 * Whole, Count - 1, Item (L));
         end loop;
      end if;
   end Read_Differences;

   --  The values of a set, or of two that are coded together: Count of them each. Before holds those they can be
   --  coded as differences to, when Back is set.
   procedure Read_Values
     (Bits   : in out Reader;
      Data   : Byte_Array;
      Kind   : Quantity;
      Coarse : Boolean;
      Back   : Boolean;
      Before : Value_List;
      Lists  : Positive;
      Count  : Natural;
      Item   : out Value_Lists)
   is
      Levels  : constant Positive :=
        (case Kind is
           when Level     => (if Coarse then 15 else 31),
           when Coherence => (if Coarse then 4 else 8),
           when Phase     => (if Coarse then 8 else 16));
      Offset  : constant Natural := (if Kind /= Level then 0 elsif Coarse then 7 else 15);
      Halved  : constant Boolean := Kind = Phase and then not Coarse;    --  the lowest bits come last, on their own
      Ways    : Direction_List := [others => In_Frequency];
      Mixed   : Boolean;
      Forward : Boolean := False;
      Changes : Value_Lists;
      Numbers : Number_List;

      procedure Add_Up (L : Positive) is
      begin
         Item (L) (0) := Changes (L) (0);
         for K in 1 .. Count - 1 loop
            Item (L) (K) := Item (L) (K - 1) + Changes (L) (K);
         end loop;
      end Add_Up;

      procedure Apply (L : Positive; Base : Value_List; Sign : Integer) is
      begin
         for K in 0 .. Count - 1 loop
            Item (L) (K) := (if Mixed and then K = 0 then Changes (L) (0) else Base (K) + Sign * Changes (L) (K));
         end loop;
      end Apply;
   begin
      Item := [others => [others => 0]];
      if Flag (Bits, Data) then
         Read_Numbers (Bits, Data, Lists * Count, Levels, Numbers);
         for K in 0 .. Lists * Count - 1 loop
            Item (1 + K mod Lists) (K / Lists) := Numbers (K) - Offset;
         end loop;
         return;
      end if;
      if (Lists = 2 or else Back) and then Flag (Bits, Data) then
         Ways (1) := In_Time;
      end if;
      if Lists = 2 and then (Ways (1) = In_Frequency or else Back) and then Flag (Bits, Data) then
         Ways (2) := In_Time;
      end if;
      Read_Differences (Bits, Data, Kind, Ways, Lists, Count, Changes, Mixed);
      if Lists = 2 and then Ways (1) = In_Time then
         Forward := not Back or else (Ways (2) = In_Frequency and then Flag (Bits, Data));
      end if;
      if Forward then
         Add_Up (2);
         Apply (1, Item (2), -1);
      else
         if Ways (1) = In_Frequency then
            Add_Up (1);
         else
            declare
               Base : Value_List := Before;
            begin
               for Value of Base loop
                  Value := (Value + Offset) / (if Halved then 2 else 1);
               end loop;
               Apply (1, Base, 1);
            end;
         end if;
         if Lists = 2 then
            if Ways (2) = In_Frequency then
               Add_Up (2);
            else
               Apply (2, Item (1), 1);
            end if;
         end if;
      end if;
      for L in 1 .. Lists loop
         for K in 0 .. Count - 1 loop
            Item (L) (K) := (if Halved then 2 * Item (L) (K) + Get (Bits, Data, 1) else Item (L) (K) - Offset);
         end loop;
      end loop;
   end Read_Values;

   --  The first bands of groups of 2 ** Code or so of Bands bands; the group after the last starts at Bands.
   type Group_List is array (0 .. 32) of Natural;
   procedure Group (Code : Natural; Bands : Natural; Count : out Natural; First : out Group_List) is
      Stride : constant Positive := Strides (Code);
      Shift  : Natural := 1;
   begin
      Count := (Bands - 1) / Stride + 1;
      First := [others => 0];
      for K in 1 .. Count loop
         First (K) := First (K - 1) + Stride;
      end loop;
      while Count > 0 and then First (Count) > Bands loop
         for K in Shift .. Count loop
            First (K) := First (K) - 1;
         end loop;
         Shift := (if Shift < Count then Shift + 1 else 1);
      end loop;
   end Group;

   procedure Refine (Kind : Quantity; List : in out Step_List) is
   begin
      for Value of List loop
         Value := Integer'Max (-32, Integer'Min (32, Value)) * 2;
         if Kind = Level and then abs Value = 14 then
            Value := (if Value < 0 then -15 else 15);
         end if;
      end loop;
   end Refine;

   procedure Coarsen (List : in out Step_List) is
   begin
      for Value of List loop
         Value := Value / 2;
      end loop;
   end Coarsen;

   type Set_Mode is (Default_Values, Same_Values, Between, Sent);
   type Mode_List is array (Set_Index) of Set_Mode;

   --  Read one quantity for all sets.
   procedure Read_Sets
     (Past        : in out History;
      Bits        : in out Reader;
      Data        : Byte_Array;
      Using       : Setting;
      Kind        : Quantity;
      Bands       : Natural;
      Independent : Boolean;
      Item        : in out Frame;
      Valid       : out Boolean)
   is
      Modes    : Mode_List := [others => Default_Values];
      Coarse   : Coarse_List := [others => False];
      Steps    : Step_List renames Past.Steps (Kind);
      Values   : Value_Lists := [others => [others => 0]];
      Pending  : Boolean := False;                     --  the second of two that were coded together is still to come
      Together : Boolean;
      Sent_As  : Boolean := False;
      Stride   : Natural;
      Count    : Natural := 0;
      Lists    : Natural := 0;                         --  how many have been sent
      First    : Group_List := [others => 0];
      Before   : Value_List;
      Lowest   : Integer;
      Highest  : Integer;

      procedure Spread (List : Value_List) is
         Value : Integer;
      begin
         for K in 0 .. Count - 1 loop
            Value := List (K);
            if Kind = Phase then
               Value := Value mod (if Sent_As then 8 else 16);
            elsif Value not in Lowest .. Highest then
               Valid := False;
               Value := Integer'Max (Lowest, Integer'Min (Highest, Value));
            end if;
            for Band in First (K) .. First (K + 1) - 1 loop
               Steps (Band) := Value;
            end loop;
         end loop;
      end Spread;
   begin
      Valid := True;
      for S in 1 .. Item.Count loop
         Modes (S) := Set_Mode'Val (Get (Bits, Data, 2));
         if (Modes (S) = Between and then (S = Item.Count or else Using.Residual))
           or else (S = 1 and then Independent and then Modes (S) = Same_Values)
           or else (S = 1 and then Independent and then Modes (S) = Between)
         then
            Valid := False;
            return;
         end if;
      end loop;
      for S in 1 .. Item.Count loop
         case Modes (S) is
            when Default_Values =>
               Steps := [others => 0];
               Past.Coarse (Kind) := False;

            when Same_Values | Between =>
               null;

            when Sent =>
               Lists := Lists + 1;
               if Pending then
                  Pending := False;
                  Past.Coarse (Kind) := Sent_As;
                  Spread (Values (2));
               else
                  Together := Flag (Bits, Data);
                  Sent_As := Flag (Bits, Data);
                  Stride := Get (Bits, Data, 2);
                  if Sent_As and then not Past.Coarse (Kind) then
                     Coarsen (Steps);
                  elsif Past.Coarse (Kind) and then not Sent_As then
                     Refine (Kind, Steps);
                  end if;
                  Past.Coarse (Kind) := Sent_As;
                  Lowest := (if Kind /= Level then 0 elsif Sent_As then -7 else -15);
                  Highest := (if Kind = Level then -Lowest elsif Sent_As then 3 else 7);
                  Group (Stride, Bands, Count, First);
                  Before := [others => 0];
                  for K in 0 .. Count - 1 loop
                     Before (K) := Steps (First (K));
                  end loop;
                  Read_Values
                    (Bits, Data, Kind, Sent_As, not (Independent and then S = 1), Before,
                     (if Together then 2 else 1), Count, Values);
                  Spread (Values (1));
                  Pending := Together;
               end if;
               if Kind = Phase then
                  Past.Sent_Coarse (Lists) := Sent_As;
               end if;
         end case;
         Item.Sets (S).Steps (Kind) := Steps;
         Coarse (S) := Past.Coarse (Kind);
      end loop;
      if Pending then
         Valid := False;                               --  the second set never came
      end if;
      for S in 1 .. Item.Count loop
         if Coarse (S) then
            Refine (Kind, Item.Sets (S).Steps (Kind));
         end if;
         if Kind = Phase then
            Item.Sets (S).Coarse_Phases := Past.Sent_Coarse (S);
         end if;
      end loop;
      --  Between two sets that were sent the values change evenly.
      for S in 1 .. Item.Count loop
         if Modes (S) = Between then
            declare
               Left  : constant Set_Index := Set_Index'Max (S - 1, 1);
               Right : Set_Index := S + 1;
               From  : Natural;
               Place : Natural;
               Width : Positive;
               A, B  : Integer;
            begin
               while Modes (Right) = Between loop
                  Right := Right + 1;
               end loop;
               --  The left end is the last set before that is not in between, or the first set.
               declare
                  Start : Set_Index := Left;
               begin
                  while Start > 1 and then Modes (Start) = Between loop
                     Start := Start - 1;
                  end loop;
                  From := (if S = 1 then 0 else Item.Sets (Start).Slot);
                  Width := Positive'Max (1, Item.Sets (Right).Slot - From);
                  Place := Item.Sets (S).Slot - From;
                  for Band in 0 .. Bands - 1 loop
                     A := Item.Sets (Start).Steps (Kind) (Band);
                     B := Item.Sets (Right).Steps (Kind) (Band);
                     if Kind = Phase then
                        if B - A > 8 then
                           A := A + 16;
                        elsif A - B > 8 then
                           B := B + 16;
                        end if;
                     end if;
                     A := A + Place * (B - A) / Width;
                     Item.Sets (S).Steps (Kind) (Band) := (if Kind = Phase then A mod 16 else A);
                  end loop;
               end;
            end;
         end if;
      end loop;
      if Kind = Phase then
         for S in 1 .. Item.Count loop
            for Value of Item.Sets (S).Steps (Phase) loop
               Value := Value mod 16;
            end loop;
         end loop;
      end if;
   end Read_Sets;

   --  How the changes of the sets are smoothed.
   procedure Read_Smoothing
     (Past : in out History; Bits : in out Reader; Data : Byte_Array; Using : Setting; Item : in out Frame)
   is
      type Mode_Numbers is array (Set_Index) of Natural range 0 .. 3;
      Mode  : Mode_Numbers := [others => 0];
      Bands : constant Positive := Band_Counts (Using.Bands);
      Count : Natural;
      First : Group_List;
      On    : Boolean;
   begin
      for S in 1 .. Item.Count loop
         if Using.Detailed then
            Mode (S) := Get (Bits, Data, 2);
         end if;
         case Mode (S) is
            when 0 =>
               Past.Slowed := [others => False];
               Past.Time := 256;

            when 1 =>
               null;

            when 2 | 3 =>
               Past.Time := Smoothing_Times (Get (Bits, Data, 2));
               Past.Slowed := [others => True];
               if Mode (S) = 3 then
                  Group (Get (Bits, Data, 2), Bands, Count, First);
                  for K in 0 .. Count - 1 loop
                     On := Flag (Bits, Data);
                     for Band in First (K) .. First (K + 1) - 1 loop
                        Past.Slowed (Band) := On;
                     end loop;
                  end loop;
               end if;
         end case;
         Item.Sets (S).Slowed := Past.Slowed;
         Item.Sets (S).Time := Past.Time;
      end loop;
   end Read_Smoothing;

   --  Which slots go past the filters: a number says which of the ways to choose them it is.
   procedure Read_Transients
     (Bits : in out Reader; Data : Byte_Array; Slots : Positive; Item : in out Frame)
   is
      Count  : Natural := Get (Bits, Data, (if Slots = 32 then 4 else 5)) + 1;
      Last   : constant Large := Ways (Slots, Count) - 1;
      Width  : Natural := 0;
      Number : Large := 0;
   begin
      while Width < 63 and then Interfaces.Shift_Right (Last, Width) /= 0 loop
         Width := Width + 1;
      end loop;
      while Width > 0 loop
         declare
            Part : constant Positive := Positive'Min (Width, 16);
         begin
            Number := Interfaces.Shift_Left (Number, Part) or Large (Get (Bits, Data, Part));
            Width := Width - Part;
         end;
      end loop;
      for Slot in reverse 0 .. Slots - 1 loop
         exit when Count = 0;
         if Count > Slot or else Number >= Ways (Slot, Count) then
            Item.Transients (Slot) := True;
            if Count <= Slot then
               Number := Number - Ways (Slot, Count);
            end if;
            Count := Count - 1;
         end if;
      end loop;
      for Slot in 0 .. Slots - 1 loop
         if Item.Transients (Slot) then
            Item.Turns (Slot) := Get (Bits, Data, 3);
         end if;
      end loop;
   end Read_Transients;

   procedure Read_Shaping
     (Bits : in out Reader; Data : Byte_Array; Using : Setting; Slots : Positive; Item : in out Frame)
   is
      Value : Natural;
      Place : Natural;
   begin
      if Using.Shaping = No_Shaping or else not Flag (Bits, Data) then
         return;
      end if;
      if Using.Shaping = Separate_Transients then
         Read_Transients (Bits, Data, Slots, Item);
         return;
      end if;
      for On of Item.Shaped loop
         On := Flag (Bits, Data);
      end loop;
      if Using.Shaping = Sent_Envelopes then
         for C in Item.Shaped'Range loop
            Place := 0;
            while Item.Shaped (C) and then Place < Slots loop
               Value := Next_Value (Bits, Data, Shape_Tree);
               for Slot in Place .. Natural'Min (Place + Value mod 16, Slots - 1) loop
                  Item.Curves (C) (Slot) := Value / 16;
               end loop;
               Place := Place + Value mod 16 + 1;
            end loop;
         end loop;
      end if;
   end Read_Shaping;

   procedure Read
     (Past        : in out History;
      Bits        : in out USAC_Bits.Reader;
      Data        : Byte_Array;
      Using       : Setting;
      Slots       : Positive;
      Independent : Boolean;
      Item        : out Frame;
      Valid       : out Boolean)
   is
      Bands  : constant Positive := Band_Counts (Using.Bands);
      Start  : constant History := Past;
      Placed : Boolean := False;
      Alone  : Boolean;

      --  Go on with the last values.
      procedure Give_Up is
      begin
         Past := Start;
         Item := (others => <>);
         Item.Sets (1).Slot := Slots - 1;
         Item.Sets (1).Steps := Past.Steps;
         for Kind in Quantity loop
            if Past.Coarse (Kind) then
               Refine (Kind, Item.Sets (1).Steps (Kind));
            end if;
         end loop;
         Item.Turned := Using.Phases;
         Valid := False;
      end Give_Up;
   begin
      Item := (others => <>);
      if Using.Detailed then
         Placed := Flag (Bits, Data);
         Item.Count := Get (Bits, Data, 3) + 1;
      end if;
      for S in 1 .. Item.Count loop
         Item.Sets (S).Slot :=
           (if Placed then Get (Bits, Data, (if Slots = 32 then 5 else 6))
            else (Slots * S + Item.Count - 1) / Item.Count - 1);
         if S > 1 and then Item.Sets (S).Slot <= Item.Sets (S - 1).Slot then
            Give_Up;
            return;
         end if;
      end loop;
      Alone := Independent or else Flag (Bits, Data);
      Read_Sets (Past, Bits, Data, Using, Level, Bands, Alone, Item, Valid);
      if Valid then
         Read_Sets (Past, Bits, Data, Using, Coherence, Bands, Alone, Item, Valid);
      end if;
      if Valid and then Using.Phases then
         Item.Turned := Flag (Bits, Data);
         if Item.Turned then
            Item.Smooth_Phases := Flag (Bits, Data);
            Read_Sets (Past, Bits, Data, Using, Phase, Using.Phase_Bands, Alone, Item, Valid);
         end if;
      end if;
      if not Item.Turned then
         Past.Steps (Phase) := [others => 0];
      end if;
      if Valid then
         Read_Smoothing (Past, Bits, Data, Using, Item);
         Read_Shaping (Bits, Data, Using, Slots, Item);
      end if;
      if not Valid or else Bits.Overrun then
         Give_Up;
         return;
      end if;
      if Item.Sets (Item.Count).Slot < Slots - 1 then
         Item.Sets (Item.Count + 1) := Item.Sets (Item.Count);
         Item.Count := Item.Count + 1;
         Item.Sets (Item.Count).Slot := Slots - 1;
      end if;
   end Read;

end Audiolib.Internal.USAC_Stereo_Parameters;
