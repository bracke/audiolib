with Ada.Numerics.Long_Elementary_Functions;

package body Audiolib.Internal.USAC_Transposer is

   use Ada.Numerics;
   use Ada.Numerics.Long_Elementary_Functions;

   function Turn (Angle : Long_Float) return Complex is (Cos (Angle), Sin (Angle));
   function Power (X : Complex) return Long_Float is (X.Re ** 2 + X.Im ** 2) with Inline;

   -----------
   -- Edges --
   -----------

   procedure Find_Edges
     (Bands : Layout; Quadruple : Boolean; Edges : out Edge_List; Largest : out Positive)
   is
      --  The highest border at or below Goal, or -1 when all are.
      function Below (List : Border_List; Count : Natural; Goal : Natural) return Integer is
      begin
         for K in 0 .. Count loop
            if List (K) > Goal then
               return List (Integer'Max (K - 1, 0));
            end if;
         end loop;
         return -1;
      end Below;

      Start : constant Band_Border := Bands.First;
      Found : Integer;
   begin
      Edges := [others => 0];
      Largest := 4;
      for K in 1 .. (if Quadruple then Edge_List'Length else 4) loop
         Found := Below (Bands.Coarse, Bands.Coarse_Count, K * Start);
         if Found < 0 then
            Edges (K - 1) := Bands.First + Bands.Width;
            Largest := Integer'Min (K, 4);
            exit;
         elsif K * Start - Found <= 3 then
            Edges (K - 1) := Found;
         else
            Edges (K - 1) := Below (Bands.Fine, Bands.Fine_Count, K * Start);
         end if;
      end loop;
   end Find_Edges;

   procedure Set_Layout (Item : in out State; Bands : Layout; Slots, Low_Count : Positive) is
      type Start_List is array (0 .. 32) of Natural;
      Starts : constant Start_List :=
        [0, 0, 0, 0, 0, 0, 0, 2, 2, 2, 4, 4, 4, 4, 4, 6, 6, 6, 8, 8, 8, 8, 8, 10, 10, 10, 12, 12, 12, 12, 12, 12, 12];
   begin
      Item.Quadruple := Low_Count = 16;
      Item.Slots := Slots;
      Item.First := Bands.First;
      Item.Last := Bands.First + Bands.Width;
      Find_Edges (Bands, Item.Quadruple, Item.Edges, Item.Largest);
      Item.Size := 4 * ((Bands.First + 4) / 8 + 1);
      Item.From := Integer'Max (0, Integer'Min (Starts (Bands.First), Low_Count - Item.Size));
      Item.Phases := [others => 0.0];
      Item.Past := [others => 0.0];
      for K in 0 .. 10 * Item.Size - 1 loop
         Item.Join_Window (K) := Tap_Between (Long_Float (K) * 64.0 / Long_Float (Item.Size));
      end loop;
      for K in 0 .. 20 * Item.Size - 1 loop
         Item.Part_Window (K) := Tap_Between (Long_Float (K) * 32.0 / Long_Float (Item.Size));
      end loop;
   end Set_Layout;

   -------------
   -- Filters --
   -------------

   --  Join the lowest bands to a signal of low rate, and part it into bands half as wide.
   procedure Refine (Item : in out State; Low : Low_Rows; First : Natural) is
      Size   : constant Positive := Item.Size;
      Wide   : constant Positive := 2 * Size;
      Joined : Real_Array (0 .. (Item.Slots + 1) * Size - 1) := [others => 0.0];
      Phase  : constant Long_Float := Pi / Long_Float (2 * Size);
      type Table is array (Natural range <>, Natural range <>) of Complex;
      Join_Phases : constant Table (0 .. 2 * Size - 1, 0 .. Size - 1) :=
        [for N in 0 .. 2 * Size - 1 => [for K in 0 .. Size - 1 =>
           (Cos (Phase * (Long_Float (K) + 0.5) * Long_Float (2 * N - Size)) / Long_Float (Size), 0.0)]];
      Part_Phases : constant Table (0 .. 2 * Wide - 1, 0 .. Wide - 1) :=
        [for N in 0 .. 2 * Wide - 1 => [for K in 0 .. Wide - 1 =>
           Turn (Phase / 2.0 * (Long_Float (K) + 0.5) * Long_Float (2 * N - 2 * Wide))]];
      Rotation : constant Table (0 .. 0, 0 .. Size - 1) :=
        [0 => [for K in 0 .. Size - 1 =>
           Turn (Pi / 2.0 * ((Long_Float (Item.From + K) + 0.5) * 191.0 / 64.0 - Long_Float (Item.From)))]];
      Row : Real_Array (0 .. Size - 1);
      Sum : Long_Float;
   begin
      Joined (0 .. Size - 1) := Item.Last_Joined (0 .. Size - 1);
      for S in 0 .. Item.Slots - 1 loop
         for K in Row'Range loop
            Row (K) := Rotation (0, K).Re * Low (First + S, Item.From + K).Re
              + Rotation (0, K).Im * Low (First + S, Item.From + K).Im;
         end loop;
         Item.Phases (2 * Size .. 20 * Size - 1) := Item.Phases (0 .. 18 * Size - 1);
         for N in 0 .. 2 * Size - 1 loop
            Sum := 0.0;
            for K in Row'Range loop
               Sum := Sum + Row (K) * Join_Phases (N, K).Re;
            end loop;
            Item.Phases (N) := Sum;
         end loop;
         for Part in 0 .. 4 loop
            for N in 0 .. Size - 1 loop
               Joined ((S + 1) * Size + N) := Joined ((S + 1) * Size + N)
                 + Item.Phases (4 * Size * Part + N) * Item.Join_Window (2 * Size * Part + N)
                 + Item.Phases (4 * Size * Part + 3 * Size + N) * Item.Join_Window (2 * Size * Part + Size + N);
            end loop;
         end loop;
      end loop;
      Item.Last_Joined (0 .. Size - 1) := Joined (Item.Slots * Size .. (Item.Slots + 1) * Size - 1);

      for S in 0 .. Window - 2 loop
         Item.Input (S) := Item.Input (S + Item.Slots / 2);
      end loop;
      for S in 0 .. Item.Slots / 2 - 1 loop
         Item.Past (Wide .. 10 * Wide - 1) := Item.Past (0 .. 9 * Wide - 1);
         for N in 0 .. Wide - 1 loop
            Item.Past (Wide - 1 - N) := Joined (S * Wide + 1 + N);
         end loop;
         declare
            Folded : Real_Array (0 .. 2 * Wide - 1) := [others => 0.0];
            Target : Band_Row renames Item.Input (S + Window - 1);
         begin
            for Part in 0 .. 4 loop
               for N in Folded'Range loop
                  Folded (N) := Folded (N)
                    + Item.Past (2 * Wide * Part + N) * Item.Part_Window (2 * Wide * Part + N);
               end loop;
            end loop;
            Target := [others => (0.0, 0.0)];
            for N in Folded'Range loop
               for K in 0 .. Wide - 1 loop
                  Target (2 * Item.From + K) := Target (2 * Item.From + K) + Folded (N) * Part_Phases (N, K);
               end loop;
            end loop;
         end;
      end loop;
   end Refine;

   ----------------
   -- Stretching --
   ----------------

   --  A value halfway between two slots.
   function Between (Item : State; Slot, B : Natural) return Complex is
      Angle : constant Long_Float := Pi / 2.0 * (Long_Float (B) + 0.5);
   begin
      return 0.56342741195967
        * (Turn (Angle) * Item.Input (Slot) (B) + Turn (-Angle) * Item.Input (Slot + 1) (B));
   end Between;

   --  Reduce the magnitude to its root of the given order.
   function Compress (X : Complex; Order : Positive) return Complex is
     ((Power (X) + 2.0 ** (-52)) ** (0.5 * (1.0 / Long_Float (Order) - 1.0)) * X);

   function Raise_To (X : Complex; Order : Natural) return Complex is
      Result : Complex := X;
   begin
      for K in 2 .. Order loop
         Result := Result * X;
      end loop;
      return Result;
   end Raise_To;

   --  Band B from the source bands around it, stretched Order times.
   procedure Stretch (Item : in out State; B : Band; Order : Positive) is
      Half   : constant Positive := 7 - Order;       --  slots on each side: 5, 4 or 3
      Gain   : constant Long_Float := (case Order is when 2 => 1.0, when 3 => 1.4142, when others => 2.0) / 3.0;
      Source : constant Natural := 2 * B / Order;
      Rest   : constant Natural := 2 * B - Order * Source;
      --  The band whose magnitude is used beside that whose phase is.
      Beside : constant Natural :=
        (if Order = 4 then (if B mod 2 = 0 then Integer'Max (Source - 1, 0) else Source + 1)
         elsif Order = 3 and then Rest = 2 then Source + 1
         else Source);
      Two    : constant Boolean := Order = 3 and then Rest = 2;

      type Grain is array (Middle - Half .. Middle + Half - 1) of Complex;

      function Take (S : Natural; K : Natural; From : Natural) return Complex is
         Away : constant Integer := Order * (K - Middle);
         Slot : constant Natural := S + Middle + (Away - Away mod 2) / 2;
      begin
         return Compress
           ((if Away mod 2 = 0 then Item.Input (Slot) (From) else Between (Item, Slot, From)), Order);
      end Take;

      Near, Other : Grain;
      Turned      : Complex;
   begin
      for S in 0 .. Item.Slots / 2 - 1 loop
         for K in Grain'Range loop
            Other (K) := Take (S, K, Beside);
            Near (K) := (if Beside = Source then Other (K) else Take (S, K, Source));
         end loop;
         Turned := Raise_To (Near (Middle), Order - 1);
         for K in Grain'Range loop
            Other (K) := Other (K) * Turned;
         end loop;
         if Two then
            Turned := Raise_To (Take (S, Middle, Beside), Order - 1);
            for K in Grain'Range loop
               Other (K) := 0.5 * (Other (K) + Near (K) * Turned);
            end loop;
         end if;
         for K in Grain'Range loop
            Item.Output (2 * S + K) (B) := Item.Output (2 * S + K) (B) + Gain * Other (K);
         end loop;
      end loop;
   end Stretch;

   --  Add the products of two overtones Distance bands apart, where they are stronger than the band itself.
   procedure Add_Products (Item : in out State; B : Band; Order : Positive; Distance : Long_Float) is
      Source : constant Natural := 2 * B / Order;
      Gain   : constant Long_Float := (case Order is when 2 => 5.0, when 3 => 5.6568, when others => 6.0) / 3.0;
      Place  : Long_Float;
      Lower, Upper : Integer;
      Low_Band, High_Band, Share : Natural;
      Best, Value  : Long_Float;
   begin
      for S in 0 .. Item.Slots / 2 - 1 loop
         declare
            Row : Band_Row renames Item.Input (S + Middle);
         begin
            Best := 0.0;
            Share := 0;
            Low_Band := 0;
            High_Band := 0;
            for K in 1 .. Order - 1 loop
               Place := (Long_Float (2 * B + 1) - Long_Float (K) * Distance) / Long_Float (Order);
               Lower := Integer (Long_Float'Truncation (Place));
               Upper := Integer (Long_Float'Truncation (Place + Distance));
               if Lower in Band and then Upper in Band then
                  Value := Long_Float'Min (Power (Row (Lower)), Power (Row (Upper)));
                  if Value > Best then
                     Best := Value;
                     Share := K;
                     Low_Band := Lower;
                     High_Band := Upper;
                  end if;
               end if;
            end loop;
            if Best > Power (Row (Source)) then
               declare
                  --  The one with the larger share gives its phase; the other the two slots that come out.
                  Swapped : constant Boolean := 2 * Share > Order;
                  Fixed   : constant Natural := (if Swapped then High_Band else Low_Band);
                  Moving  : constant Natural := (if Swapped then Low_Band else High_Band);
                  Much    : constant Positive := Integer'Max (Share, Order - Share);
                  Little  : constant Positive := Order - Much;
                  --  How far apart in slots the two are: as far as Order over Little's power says.
                  Step    : constant Long_Float := (if Order = 4 and then Little = 2 then 1.0
                                                    else Long_Float (Order) / 2.0);
                  Early   : constant Complex :=
                    (if Order = 3 then Between (Item, S + Middle - 2, Moving)
                     else Item.Input (S + Middle - Integer (Step)) (Moving));
                  Centre  : constant Complex := Raise_To (Compress (Row (Fixed), Order), Much);
                  Angle   : constant Long_Float :=
                    Pi * (if Swapped then -Step else Step) * Distance * Long_Float (Share * (Order - Share))
                    / Long_Float (Order);
               begin
                  Item.Output (2 * S + Middle - 1) (B) := Item.Output (2 * S + Middle - 1) (B)
                    + Gain * (Turn (Angle) * (Raise_To (Compress (Early, Order), Little) * Centre));
                  Item.Output (2 * S + Middle) (B) := Item.Output (2 * S + Middle) (B)
                    + Gain * (Raise_To (Compress (Row (Moving), Order), Little) * Centre);
               end;
            end if;
         end;
      end loop;
   end Add_Products;

   --  Above the fourth stretch, its bands are repeated.
   procedure Repeat_Last (Item : State; Data : in out Full_Rows; First_Out : Natural) is
      Edges  : Edge_List renames Item.Edges;
      Top    : constant Band_Border := Edges (Item.Largest - 1);
      Width  : constant Integer := Top - (if Item.Largest > 1 then Edges (Item.Largest - 2) else 0);
      Target : Natural;
      Count  : Natural;
      Source : Integer;
   begin
      for P in Item.Largest - 1 .. Edge_List'Last - 1 loop
         exit when Edges (P + 1) = 0;
         Target := Edges (P);
         while Target < Edges (P + 1) loop
            Count := Integer'Min (Width, Edges (P + 1) - Target);
            Source := Top - 1;
            if (Target + Count - 1 + Top - 1) mod 2 = 1 then
               if Count = Width then
                  Count := Count - 1;
               else
                  Source := Source - 1;
               end if;
            end if;
            exit when Count = 0 or else Source < Count - 1;
            for S in First_Out .. First_Out + Item.Slots - 1 loop
               for K in 0 .. Count - 1 loop
                  Data (S) (Target + Count - 1 - K) := Data (S) (Source - K);
               end loop;
            end loop;
            Target := Target + Count;
         end loop;
      end loop;
   end Repeat_Last;

   procedure Apply
     (Item      : in out State;
      Low       : Low_Rows;
      First     : Natural;
      Pitch     : Natural;
      Data      : in out Full_Rows;
      First_Out : Natural)
   is
      Kept     : constant Positive := 2 * (Item.Slots / 2 + Window - 1);
      Distance : constant Long_Float := Long_Float (Pitch) / (if Item.Quadruple then 24.0 else 12.0);
   begin
      Refine (Item, Low, First);
      for S in 0 .. Kept - Item.Slots - 1 loop
         Item.Output (S) := Item.Output (S + Item.Slots);
      end loop;
      for S in Kept - Item.Slots .. Kept - 1 loop
         Item.Output (S) := [others => (0.0, 0.0)];
      end loop;
      for Order in 2 .. Item.Largest loop
         for B in Item.Edges (Order - 2) .. Item.Edges (Order - 1) - 1 loop
            Stretch (Item, B, Order);
            if Distance >= 1.0 then
               Add_Products (Item, B, Order, Distance);
            end if;
         end loop;
      end loop;
      for S in 0 .. Item.Slots - 1 loop
         Data (First_Out + S) := [others => (0.0, 0.0)];
      end loop;
      for B in Item.First .. Item.Last - 1 loop
         declare
            Rotation : constant Complex := Turn (-Pi * 385.0 * (Long_Float (B) + 0.5) / 128.0);
         begin
            for S in 0 .. Item.Slots - 1 loop
               Data (First_Out + S) (B) := Rotation * Item.Output (S) (B);
            end loop;
         end;
      end loop;
      if Item.Quadruple then
         Repeat_Last (Item, Data, First_Out);
      end if;
   end Apply;

end Audiolib.Internal.USAC_Transposer;
