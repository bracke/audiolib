with Audiolib.Descriptions;
with Ada.Numerics.Long_Elementary_Functions;
with Ada.Unchecked_Deallocation;
with Interfaces;

package body Audiolib.Internal.Encoders.AAC is

   use Ada.Numerics.Long_Elementary_Functions;
   use AAC_Tables;
   use type Internal.AAC.Element_Kind;

   Pi : constant := Ada.Numerics.Pi;

   procedure Free is new Ada.Unchecked_Deallocation (Channel_States, Channels_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Element_States, Elements_Access);

   --  The lines of every channel to the power of 3/4, without their signs.
   type Channel_Lines is array (Positive range <>) of Line_Values;
   type Lines_Access is access Channel_Lines;
   procedure Free is new Ada.Unchecked_Deallocation (Channel_Lines, Lines_Access);

   ---------------------
   -- Codes and scales --
   ---------------------

   type Codeword is record
      Value : Interfaces.Unsigned_32 := 0;
      Size  : Natural := 0;
   end record;
   type Codeword_List is array (Natural range 0 .. 288) of Codeword;
   type Codeword_Table is array (Spectral_Book) of Codeword_List;

   --  The codewords of a canonical code, by symbol.
   function Words (Code : Prefix_Code) return Codeword_List is
      use Interfaces;
      Result : Codeword_List;
      Next   : Unsigned_32 := 0;
      Place  : Natural := 0;
   begin
      for Size in Code_Length loop
         Next := 2 * Next;
         for K in 1 .. Code.Counts (Size) loop
            Result (Code.Symbols (Place)) := (Next, Size);
            Next := Next + 1;
            Place := Place + 1;
         end loop;
      end loop;
      return Result;
   end Words;

   Spectral : constant Codeword_Table :=
     [Words (Code_1), Words (Code_2), Words (Code_3), Words (Code_4), Words (Code_5), Words (Code_6), Words (Code_7),
      Words (Code_8), Words (Code_9), Words (Code_10), Words (Code_11)];
   Scaling  : constant Codeword_List := Words (Scale_Code);

   --  The largest value each book holds; the last one has escapes.
   Largest : constant array (Spectral_Book) of Positive := [1, 1, 2, 2, 4, 4, 7, 7, 12, 12, 8_191];

   type Power_Table is array (Natural range 0 .. 8_191) of Long_Float;
   Powers : constant Power_Table := [for K in Power_Table'Range => Long_Float (K) ** (4.0 / 3.0)];

   --  For a scale factor, the factor of the lines to the power of 3/4, and the size of a step.
   type Factor_Table is array (Natural range 0 .. 255) of Long_Float;
   Down : constant Factor_Table := [for S in Factor_Table'Range => 2.0 ** (-0.1875 * Long_Float (S - 100))];
   Step : constant Factor_Table := [for S in Factor_Table'Range => 2.0 ** (0.25 * Long_Float (S - 100))];

   --  What is added before cutting off: a little less than a half, as small values are more frequent. Smaller numbers
   --  turn more lines into zeros, which can be the cheaper way to the same noise.
   Rounding : constant array (Manner) of Long_Float := [0.405_4, 0.28, 0.16];

   subtype Level_List is Real_Array (0 .. Length - 1);

   --  The bits that Count values from First need in a book. The book holds them.
   function Size_In (Levels : Real_Array; First, Count : Natural; Book : Spectral_Book) return Natural is
      Per    : constant Positive := (if Book <= 4 then 4 else 2);
      Signed : constant Boolean := Bias (Book) > 0;
      Total  : Natural := 0;
      Place  : Natural := First;
      Symbol : Natural;
      Value  : Integer;
   begin
      while Place < First + Count loop
         Symbol := 0;
         for K in 0 .. Per - 1 loop
            Value := Integer (Levels (Place + K));
            if Signed then
               Symbol := Symbol * Radix (Book) + (Value + Bias (Book));
            else
               Value := abs Value;
               if Value > 0 then
                  Total := Total + 1;
                  if Book = 11 and then Value >= 16 then
                     declare
                        Left : Natural := Value / 32;
                     begin
                        Total := Total + 5;
                        while Left > 0 loop
                           Total := Total + 2;
                           Left := Left / 2;
                        end loop;
                     end;
                     Value := 16;
                  end if;
               end if;
               Symbol := Symbol * Radix (Book) + Value;
            end if;
         end loop;
         Total := Total + Spectral (Book) (Symbol).Size;
         Place := Place + Per;
      end loop;
      return Total;
   end Size_In;

   --  The fewest bits for values up to Peak: the smallest pair of books that holds them, or the next one.
   function Least_Size (Levels : Real_Array; First, Count : Natural; Peak : Natural) return Natural is
      Book : Spectral_Book := 1;
      Best : Natural;
   begin
      while Largest (Book) < Peak loop
         Book := Book + 2;
      end loop;
      Best := Size_In (Levels, First, Count, Book);
      for Other in Book + 1 .. Natural'Min (Book + 2, 11) loop
         Best := Natural'Min (Best, Size_In (Levels, First, Count, Other));
      end loop;
      return Best;
   end Least_Size;

   -------------
   -- Windows --
   -------------

   Long_Sine  : constant Real_Array := [for K in 0 .. Length - 1 => Sin (Pi / 4_096.0 * Long_Float (2 * K + 1))];
   Short_Sine : constant Real_Array := [for K in 0 .. Length / 8 - 1 => Sin (Pi / 512.0 * Long_Float (2 * K + 1))];

   Flat : constant := Length * 7 / 16;

   function Long_Weight (Sequence : Window_Sequence; K : Natural) return Long_Float is
      Edge : constant Natural := (if K < Length then K else 2 * Length - 1 - K);
   begin
      return
        (if Sequence /= (if K < Length then Long_Stop else Long_Start) then Long_Sine (Edge)
         elsif Edge < Flat then 0.0
         elsif Edge < Flat + Length / 8 then Short_Sine (Edge - Flat)
         else 1.0);
   end Long_Weight;

   --  The spectrum of the blocks 0 and 1 of a channel, window after window.
   procedure Transform (Item : AAC_Encoder; Blocks : Block_History; Sequence : Window_Sequence; Lines : out Line_Values)
   is
      function Sound (K : Natural) return Long_Float is
        (if K < Length then Blocks (0) (K) else Blocks (1) (K - Length)) with Inline;
   begin
      if Sequence = Eight_Short then
         for W in 0 .. 7 loop
            declare
               Part : Real_Array (0 .. Length / 4 - 1);
            begin
               for K in Part'Range loop
                  Part (K) := 65_536.0 * Sound (Flat + W * Length / 8 + K)
                    * Short_Sine (if K < Length / 8 then K else Length / 4 - 1 - K);
               end loop;
               Item.Short_Plan.Forward (Part, Lines (W * Length / 8 .. (W + 1) * Length / 8 - 1));
            end;
         end loop;
      else
         declare
            Whole : Real_Array (0 .. 2 * Length - 1);
         begin
            for K in Whole'Range loop
               Whole (K) := 65_536.0 * Sound (K) * Long_Weight (Sequence, K);
            end loop;
            Item.Long_Plan.Forward (Whole, Lines);
         end;
      end if;
   end Transform;

   --  Look for sudden rises in the newest block of a channel.
   procedure Find_Attacks (State : in out Channel_State) is
   begin
      for Part in 0 .. 7 loop
         Hearing.Follow (State.Ear, State.Blocks (2) (Part * Length / 8 .. (Part + 1) * Length / 8 - 1),
                         State.Attacks (2) (Part));
      end loop;
   end Find_Attacks;

   --  Whether blocks First and First + 1 need short windows.
   function Sudden (State : Channel_State; First : Natural) return Boolean is
     ((for some P in 4 .. 7 => State.Attacks (First) (P))
      or else (First + 1 <= 2 and then (for some P in 0 .. 4 => State.Attacks (First + 1) (P))));

   -----------------------
   -- Bands and hearing --
   -----------------------

   function Edge (Class : Rate_Class; Short : Boolean; Band : Natural) return Natural is
     (if Short then Short_Bands (Class, Band) else Long_Bands (Class, Band));

   --  Number the units for windows in groups.
   procedure Lay_Out (Class : Rate_Class; Form : in out Layout) is
      Place : Natural := 0;
   begin
      Form.Units := 0;
      for G in 0 .. Form.Groups - 1 loop
         for B in 0 .. Form.Bands - 1 loop
            Form.Starts (Form.Units) := Place;
            Place := Place + Form.Lengths (G) * (Edge (Class, Form.Short, B + 1) - Edge (Class, Form.Short, B));
            Form.Units := Form.Units + 1;
         end loop;
      end loop;
      Form.Starts (Form.Units) := Place;
   end Lay_Out;

   --  Put the lines of short windows into the order of the units.
   procedure Arrange (Class : Rate_Class; Form : Layout; Lines : in out Line_Values) is
      Given  : constant Line_Values := Lines;
      Window : Natural := 0;
      Place  : Natural := 0;
   begin
      for G in 0 .. Form.Groups - 1 loop
         for B in 0 .. Form.Bands - 1 loop
            for W in Window .. Window + Form.Lengths (G) - 1 loop
               for K in Edge (Class, True, B) .. Edge (Class, True, B + 1) - 1 loop
                  Lines (Place) := Given (W * Length / 8 + K);
                  Place := Place + 1;
               end loop;
            end loop;
         end loop;
         Window := Window + Form.Lengths (G);
      end loop;
   end Arrange;

   --  The energy of every unit and the noise that the sound hides there.
   procedure Listen (Item : AAC_Encoder; Form : Layout; State : in out Channel_State) is
      Rate   : constant Long_Float := Long_Float (Item.Want.Sample_Rate);
      Lines  : constant Positive := (if Form.Short then Length / 8 else Length);

      function Middle (Band : Natural) return Long_Float is
        (0.25 * Rate / Long_Float (Lines)
         * Long_Float (Edge (Item.Class, Form.Short, Band) + Edge (Item.Class, Form.Short, Band + 1)));
   begin
      for G in 0 .. Form.Groups - 1 loop
         declare
            subtype Band_Values is Real_Array (0 .. Form.Bands - 1);
            Energy, Logs, Widths, Middles, Quiet, Allowed : Band_Values := [others => 0.0];
            Flat                                          : Hearing.Flags (Band_Values'Range);
            U                                             : Natural;
         begin
            for B in Band_Values'Range loop
               U := G * Form.Bands + B;
               for K in Form.Starts (U) .. Form.Starts (U + 1) - 1 loop
                  Energy (B) := Energy (B) + State.Lines (K) ** 2;
                  Logs (B) := Logs (B) + Log (State.Lines (K) ** 2 + 1.0);
               end loop;
               Widths (B) := Long_Float (Form.Starts (U + 1) - Form.Starts (U));
               Middles (B) := Middle (B);
               Quiet (B) := Long_Float (Form.Lengths (G)) * Hearing.Silence (Middles (B), Lines, 32_768.0);
            end loop;
            Hearing.Hide (Energy, Logs, Widths, Middles, Quiet, Allowed, Flat);
            for B in Band_Values'Range loop
               State.Energy (G * Form.Bands + B) := Energy (B);
               State.Allowed (G * Form.Bands + B) := Allowed (B);
               State.Noisy (G * Form.Bands + B) := Flat (B);
            end loop;
         end;
      end loop;
      --  Noise must not be heard before the sound that hides it.
      if Form.Short then
         State.Before_Set := False;
      else
         for U in 0 .. Form.Units - 1 loop
            declare
               Now : constant Long_Float := State.Allowed (U);
            begin
               if State.Before_Set then
                  State.Allowed (U) := Long_Float'Max (Long_Float'Min (Now, 4.0 * State.Before (U)), 0.05 * Now);
               end if;
               State.Before (U) := Now;
            end;
         end loop;
         State.Before_Set := True;
      end if;
      for U in 0 .. Form.Units - 1 loop
         State.Price (U) := 1.0 / State.Allowed (U);
      end loop;
   end Listen;

   -------------------------
   -- Temporal noise shaping --
   -------------------------

   type Coefficients is array (Natural range 0 .. Max_Order) of Long_Float;

   Angle : constant := Pi / 2.0;

   function Reflection (Index : Integer) return Long_Float is
     (Sin (Long_Float (Index) * Angle / (if Index >= 0 then 7.5 else 8.5)));

   --  How much louder the loudest parts of the long block are than its usual parts, without its low sounds: the mean of
   --  their energies divided by the geometric mean. It is 1 for sound that goes on evenly.
   function Unevenness (State : Channel_State) return Long_Float is
      Parts : constant := 32;
      Size  : constant := 2 * Length / Parts;
      Last  : Long_Float := State.Blocks (0) (0);
      Now   : Long_Float;
      Part  : Long_Float;
      Sum   : Long_Float := 0.0;
      Logs  : Long_Float := 0.0;
   begin
      for P in 0 .. Parts - 1 loop
         Part := 1.0E-9;
         for K in P * Size .. (P + 1) * Size - 1 loop
            Now := (if K < Length then State.Blocks (0) (K) else State.Blocks (1) (K - Length));
            Part := Part + ((Now - Last) * Long_Sine (if K < Length then K else 2 * Length - 1 - K)) ** 2;
            Last := Now;
         end loop;
         --  The window itself is uneven: take its shape out again.
         Part := Part / Sin (Pi * (Long_Float (P) + 0.5) / Long_Float (Parts)) ** 2;
         Sum := Sum + Part;
         Logs := Logs + Log (Part);
      end loop;
      return Sum / Long_Float (Parts) / Exp (Logs / Long_Float (Parts));
   end Unevenness;

   --  Predict each line from those below it, if that takes much away: then the noise follows the sound in time.
   procedure Shape (Item : AAC_Encoder; Form : Layout; State : in out Channel_State) is
      Rate   : constant Long_Float := Long_Float (Item.Want.Sample_Rate);
      Limit  : constant Natural := Natural'Min (Form.Bands, TNS_Long_Limit (Item.Class));
      First  : Natural := 0;
      Order  : constant Positive := 8;
      Sums   : array (Natural range 0 .. Max_Order) of Long_Float := [others => 0.0];
      Direct : Coefficients := [1.0, others => 0.0];
      Mirror : Coefficients;
      Even   : Line_Values := [others => 0.0];
      Left   : Long_Float;
      Uneven : constant Long_Float := Unevenness (State);
      K_M    : Long_Float;
      Index  : Integer;
   begin
      State.Order := 0;
      while First < Limit
        and then Long_Float (Form.Starts (First)) * 0.5 * Rate / Long_Float (Length) < 1_500.0
      loop
         First := First + 1;
      end loop;
      if Limit < First + 4 then
         return;
      end if;
      for B in First .. Limit - 1 loop
         for K in Form.Starts (B) .. Form.Starts (B + 1) - 1 loop
            Even (K) := State.Lines (K)
              / Sqrt (State.Energy (B) / Long_Float (Form.Starts (B + 1) - Form.Starts (B)) + 1.0);
         end loop;
      end loop;
      for Lag in 0 .. Order loop
         for K in Form.Starts (First) + Lag .. Form.Starts (Limit) - 1 loop
            Sums (Lag) := Sums (Lag) + Even (K) * Even (K - Lag);
         end loop;
         Sums (Lag) := Sums (Lag) * Exp (-0.5 * (0.012 * Long_Float (Lag)) ** 2);
      end loop;
      Left := Sums (0) * 1.000_1 + 1.0E-9;
      for M in 1 .. Order loop
         K_M := 0.0;
         for K in 0 .. M - 1 loop
            K_M := K_M + Direct (K) * Sums (M - K);
         end loop;
         K_M := Long_Float'Max (-0.98, Long_Float'Min (0.98, -K_M / Left));
         Index := Integer (Arcsin (K_M) * (if K_M >= 0.0 then 7.5 else 8.5) / Angle);
         State.Filter (M) := Index;
         K_M := Reflection (Index);
         Mirror := Direct;
         for K in 1 .. M loop
            Direct (K) := Mirror (K) + K_M * Mirror (M - K);
         end loop;
         Left := Left * (1.0 - K_M * K_M);
         if Index /= 0 then
            State.Order := M;
         end if;
      end loop;
      Left := (Sums (0) + 1.0E-9) / Long_Float'Max (Left, 1.0E-9);
      --  Pure tones can be predicted as well, but noise that follows an even sound hides no better.
      if Left < 1.5 or else Uneven < 1.2 or else Left > Uneven ** 2 then
         State.Order := 0;
         return;
      end if;
      State.Filter_End := First;
      declare
         Given : constant Line_Values := State.Lines;
         Sum   : Long_Float;
      begin
         for K in Form.Starts (First) .. Form.Starts (Limit) - 1 loop
            Sum := Given (K);
            for N in 1 .. Natural'Min (State.Order, K - Form.Starts (First)) loop
               Sum := Sum + Direct (N) * Given (K - N);
            end loop;
            State.Lines (K) := Sum;
         end loop;
      end;
      --  The noise grows where the filter brings the sound back, but mostly under the sound.
      for B in First .. Limit - 1 loop
         State.Energy (B) := 0.0;
         for K in Form.Starts (B) .. Form.Starts (B + 1) - 1 loop
            State.Energy (B) := State.Energy (B) + State.Lines (K) ** 2;
         end loop;
         State.Price (B) := State.Price (B) * Sqrt (Left);
         State.Noisy (B) := False;
      end loop;
   end Shape;

   ------------
   -- Stereo --
   ------------

   --  Turn left and right into their half sum and half difference where that takes fewer bits.
   procedure Mix (Form : Layout; Element : in out Element_State; Left, Right : in out Channel_State) is
      function Need (Energy, Price : Long_Float) return Long_Float is (Log (1.0 + Energy * Price, 2.0));

      Sum, Difference, Common : Long_Float;
      A, B                    : Long_Float;
   begin
      Element.Any_Mixed := False;
      Element.All_Mixed := Form.Units > 0;
      for U in 0 .. Form.Units - 1 loop
         Sum := 0.0;
         Difference := 0.0;
         for K in Form.Starts (U) .. Form.Starts (U + 1) - 1 loop
            Sum := Sum + (Left.Lines (K) + Right.Lines (K)) ** 2;
            Difference := Difference + (Left.Lines (K) - Right.Lines (K)) ** 2;
         end loop;
         Sum := 0.25 * Sum;
         Difference := 0.25 * Difference;
         --  Noise in either of the two is heard in both channels.
         Common := Left.Price (U) + Right.Price (U);
         Element.Mid_Side (U) := Need (Sum, Common) + Need (Difference, Common)
           < Need (Left.Energy (U), Left.Price (U)) + Need (Right.Energy (U), Right.Price (U));
         if Element.Mid_Side (U) then
            Element.Any_Mixed := True;
            for K in Form.Starts (U) .. Form.Starts (U + 1) - 1 loop
               A := Left.Lines (K);
               B := Right.Lines (K);
               Left.Lines (K) := 0.5 * (A + B);
               Right.Lines (K) := 0.5 * (A - B);
            end loop;
            Left.Energy (U) := Sum;
            Right.Energy (U) := Difference;
            Left.Price (U) := Common;
            Right.Price (U) := Common;
            Left.Noisy (U) := False;
            Right.Noisy (U) := False;
         else
            Element.All_Mixed := False;
         end if;
      end loop;
   end Mix;

   ----------------
   -- Quantising --
   ----------------

   --  Quantise a unit into Levels with a scale factor; Peak is the largest value.
   procedure Quantise
     (Lines : Line_Values; Form : Layout; Unit : Natural; Scale : Natural; How : Manner;
      Raised : Real_Array; Levels : in out Real_Array; Peak : out Natural; Noise : out Long_Float)
   is
      Factor : constant Long_Float := Down (Scale);
      Size   : constant Long_Float := Step (Scale);
      Value  : Natural;
      Error  : Long_Float;
   begin
      Peak := 0;
      Noise := 0.0;
      for K in Form.Starts (Unit) .. Form.Starts (Unit + 1) - 1 loop
         Value := Natural'Min (Natural (Long_Float'Floor (Raised (K) * Factor + Rounding (How))), 8_191);
         Peak := Natural'Max (Peak, Value);
         Error := abs Lines (K) - Powers (Value) * Size;
         Noise := Noise + Error * Error;
         Levels (K) := (if Lines (K) < 0.0 then -Long_Float (Value) else Long_Float (Value));
      end loop;
   end Quantise;

   Sound_Floor : constant := 1.0E-3;

   --  Find the largest scale factor that leaves anything of each unit.
   procedure Prepare (Form : Layout; State : in out Channel_State; Raised : out Line_Values) is
      Peak : Long_Float;
   begin
      Raised := [others => 0.0];
      for U in 0 .. Form.Units - 1 loop
         Peak := 0.0;
         for K in Form.Starts (U) .. Form.Starts (U + 1) - 1 loop
            Raised (K) := (abs State.Lines (K)) ** 0.75;
            Peak := Long_Float'Max (Peak, Raised (K));
         end loop;
         State.Tried (U) := 0;
         State.Finished (U) := Peak < Sound_Floor;
         State.Top (U) :=
           (if Peak < Sound_Floor then 0
            else Integer'Max (0, Integer'Min (255, 100 + Integer
              (Long_Float'Floor (16.0 / 3.0 * Log (Peak / (1.0 - Rounding (0)), 2.0))))));
      end loop;
   end Prepare;

   --  Decide scale factors and units to leave out or to replace, for a price of noise.
   procedure Decide
     (Item : AAC_Encoder; Form : Layout; State : in out Channel_State; Raised : Line_Values; Factor : Long_Float)
   is
      None    : constant := 256;
      Never   : constant Long_Float := 1.0E30;
      Beam    : constant Long_Float := 22.0;
      Pace    : constant Positive := (if Item.Want.Effort = Fast then 2 else 1);
      type Cost_List is array (Natural range 0 .. None) of Long_Float;
      --  From: the scale factor before; Way: left out, filled with noise, or coded.
      type Choice is (Left_Out, Filled, Coded);
      type From_Table is array (Unit_Index, Natural range 0 .. None) of Natural range 0 .. None;
      type Way_Table is array (Unit_Index, Natural range 0 .. None) of Choice;
      From    : From_Table;
      Way     : Way_Table;
      Manners : constant Manner := (case Item.Want.Effort is when Fast => 0, when Normal => 1, when Best => 2);
      Chosen  : Manner;
      type Manner_Table is array (Unit_Index, Natural range 0 .. None) of Manner;
      Rounded : Manner_Table;
      Now     : Cost_List := [others => Never];
      Next    : Cost_List;
      Low     : Natural := None;     --  the scale factors that have a cost, without None
      High    : Integer := -1;
      Least   : Long_Float := 0.0;
      Levels  : Level_List := [others => 0.0];
      Peak    : Natural;
      Scale   : Natural;
      Price   : Long_Float;
      Skip    : Long_Float;
      Best    : Long_Float;
      Origin  : Natural;
      Cost    : Long_Float;
      Other   : Long_Float;
      How     : Choice;
      New_Low : Natural;
      New_High : Integer;
   begin
      Now (None) := 0.0;
      for U in 0 .. Form.Units - 1 loop
         Price := Factor * State.Price (U);
         Skip := State.Energy (U) * Price;
         How := Left_Out;
         if State.Noisy (U) and then Factor * 3.0 + 6.0 < Skip then
            Skip := Factor * 3.0 + 6.0;
            How := Filled;
         end if;
         --  Try finer steps until less noise is worth no bit.
         while not State.Finished (U)
           and then (State.Tried (U) = 0 or else State.Noise (U, State.Tried (U) - 1, 0) * Price > 0.7)
         loop
            Scale := Natural'Max (State.Top (U) - Pace * State.Tried (U), 0);
            for M in reverse 0 .. Manners loop
               Quantise (State.Lines, Form, U, Scale, M, Raised, Levels, Peak, State.Noise (U, State.Tried (U), M));
               State.Bits (U, State.Tried (U), M) :=
                 Least_Size (Levels, Form.Starts (U), Form.Starts (U + 1) - Form.Starts (U), Peak);
            end loop;
            State.Tried (U) := State.Tried (U) + 1;
            State.Finished (U) := Scale < Pace or else State.Tried (U) = Max_Trials
              or else Raised (Form.Starts (U) .. Form.Starts (U + 1) - 1)'Length = 0
              or else Peak >= 4_000;
         end loop;
         Next := [others => Never];
         New_Low := None;
         New_High := -1;
         --  Leave it out: the running scale factor stays.
         for S in Low .. High loop
            if Now (S) < Least + Beam then
               Next (S) := Now (S) + Skip;
               From (U, S) := S;
               Way (U, S) := How;
               New_Low := Natural'Min (New_Low, S);
               New_High := Integer'Max (New_High, S);
            end if;
         end loop;
         if Now (None) < Never then
            Next (None) := Now (None) + Skip;
            From (U, None) := None;
            Way (U, None) := How;
         end if;
         for T in 0 .. State.Tried (U) - 1 loop
            Scale := Natural'Max (State.Top (U) - Pace * T, 0);
            Best := Now (None) + 1.0;
            Origin := None;
            for S in Integer'Max (Low, Scale - 60) .. Integer'Min (High, Scale + 60) loop
               if Now (S) < Least + Beam then
                  Cost := Now (S) + Long_Float (Scaling (Scale - S + 60).Size);
                  if Cost < Best then
                     Best := Cost;
                     Origin := S;
                  end if;
               end if;
            end loop;
            Chosen := 0;
            Cost := Long_Float (State.Bits (U, T, 0)) + State.Noise (U, T, 0) * Price;
            for M in 1 .. Manners loop
               Other := Long_Float (State.Bits (U, T, M)) + State.Noise (U, T, M) * Price;
               if Other < Cost then
                  Cost := Other;
                  Chosen := M;
               end if;
            end loop;
            Cost := Cost + Best;
            if Cost < Next (Scale) then
               Next (Scale) := Cost;
               From (U, Scale) := Origin;
               Way (U, Scale) := Coded;
               Rounded (U, Scale) := Chosen;
               New_Low := Natural'Min (New_Low, Scale);
               New_High := Integer'Max (New_High, Scale);
            end if;
         end loop;
         Now := Next;
         Low := New_Low;
         High := New_High;
         Least := Now (None);
         for S in Low .. High loop
            Least := Long_Float'Min (Least, Now (S));
         end loop;
      end loop;
      Origin := None;
      for S in Low .. High loop
         if Now (S) < Now (Origin) then
            Origin := S;
         end if;
      end loop;
      for U in reverse 0 .. Form.Units - 1 loop
         State.Coded (U) := Way (U, Origin) = Coded;
         State.Filled (U) := Way (U, Origin) = Filled;
         State.Scales (U) := (if State.Coded (U) then Origin else 0);
         State.Manners (U) := (if State.Coded (U) then Rounded (U, Origin) else 0);
         Origin := From (U, Origin);
      end loop;
      State.Levels := [others => 0.0];
      for U in 0 .. Form.Units - 1 loop
         if State.Coded (U) then
            Quantise (State.Lines, Form, U, State.Scales (U), State.Manners (U), Raised, State.Levels, Peak, Price);
         end if;
      end loop;
   end Decide;

   Noise_Book : constant := 13;

   --  Choose the books, so that few changes of them have to be told.
   procedure Choose_Books (Form : Layout; State : in out Channel_State) is
      Change : constant Long_Float := (if Form.Short then 7.0 else 9.0);
      type Book_Costs is array (Natural range 0 .. 13) of Long_Float;
      type Book_Table is array (Unit_Index) of Natural range 0 .. 13;
      type Origin_Table is array (Unit_Index, Natural range 0 .. 13) of Natural range 0 .. 13;
      Never  : constant Long_Float := 1.0E30;
      Now    : Book_Costs;
      Next   : Book_Costs;
      Origin : Origin_Table := [others => [others => 0]];
      Best   : Natural range 0 .. 13;
      Peak   : Natural;
      Own    : Long_Float;
      Chosen : Book_Table := [others => 0];
      First, Count, U : Natural;
      Low    : Integer := Integer'Last;
      High   : Integer := Integer'First;
      Far    : Boolean;
   begin
      for K in 0 .. Form.Units - 1 loop
         if State.Coded (K) then
            Low := Integer'Min (Low, State.Scales (K));
            High := Integer'Max (High, State.Scales (K));
         end if;
      end loop;
      --  Scale factors change by up to 60 from one unit to the next that has a book. When some are further apart, no
      --  unit with one may go without a book, even if it is silent: it may be the step between two others.
      Far := High > Low and then High - Low > 60;
      for G in 0 .. Form.Groups - 1 loop
         Now := [others => 0.0];
         Best := 0;
         for B in 0 .. Form.Bands - 1 loop
            U := G * Form.Bands + B;
            First := Form.Starts (U);
            Count := Form.Starts (U + 1) - First;
            Peak := 0;
            for K in First .. First + Count - 1 loop
               Peak := Natural'Max (Peak, Natural (abs State.Levels (K)));
            end loop;
            for Book in Book_Costs'Range loop
               Own :=
                 (if State.Filled (U) then (if Book = Noise_Book then 0.0 else Never)
                  elsif Book >= 12 then Never
                  elsif Book = 0 then (if Peak = 0 and then not (Far and then State.Coded (U)) then 0.0 else Never)
                  elsif Peak > Largest (Book) then Never
                  --  A silent unit within a book costs its codes and an unchanged scale factor.
                  else Long_Float (Size_In (State.Levels, First, Count, Book))
                    + (if State.Coded (U) then 0.0 else 1.0));
               if Own >= Never then
                  Next (Book) := Never;
               elsif B > 0 and then Now (Book) <= Now (Best) + Change then
                  Next (Book) := Now (Book) + Own;
                  Origin (U, Book) := Book;
               else
                  Next (Book) := Now (Best) + Own + Change;
                  Origin (U, Book) := Best;
               end if;
            end loop;
            Now := Next;
            Best := 0;
            for Book in Book_Costs'Range loop
               if Now (Book) < Now (Best) then
                  Best := Book;
               end if;
            end loop;
         end loop;
         for B in reverse 0 .. Form.Bands - 1 loop
            U := G * Form.Bands + B;
            Chosen (U) := Best;
            Best := Origin (U, Best);
         end loop;
      end loop;
      for K in 0 .. Form.Units - 1 loop
         State.Books (K) := Chosen (K);
      end loop;
   end Choose_Books;

   -------------
   -- Writing --
   -------------

   procedure Put (Output : in out Bit_Writers.Writer; Value, Count : Natural) is
   begin
      Output.Put (Interfaces.Unsigned_64 (Value), Count);
   end Put;

   procedure Put (Output : in out Bit_Writers.Writer; Word : Codeword) is
   begin
      Output.Put (Interfaces.Unsigned_64 (Word.Value), Word.Size);
   end Put;

   procedure Put_Lines (Output : in out Bit_Writers.Writer; Levels : Real_Array; First, Count : Natural;
                        Book : Spectral_Book) is
      Per    : constant Positive := (if Book <= 4 then 4 else 2);
      Place  : Natural := First;
      Symbol : Natural;
      Value  : Integer;
   begin
      while Place < First + Count loop
         Symbol := 0;
         for K in 0 .. Per - 1 loop
            Value := Integer (Levels (Place + K));
            Symbol := Symbol * Radix (Book)
              + (if Bias (Book) > 0 then Value + Bias (Book)
                 elsif Book = 11 then Natural'Min (abs Value, 16) else abs Value);
         end loop;
         Put (Output, Spectral (Book) (Symbol));
         if Bias (Book) = 0 then
            for K in 0 .. Per - 1 loop
               Value := Integer (Levels (Place + K));
               if Value /= 0 then
                  Put (Output, Boolean'Pos (Value < 0), 1);
               end if;
            end loop;
            for K in 0 .. Per - 1 loop
               Value := abs Integer (Levels (Place + K));
               if Book = 11 and then Value >= 16 then
                  declare
                     Width : Natural := 4;
                  begin
                     while 2 ** (Width + 1) <= Value loop
                        Width := Width + 1;
                     end loop;
                     Output.Put_Run (Width - 4, One => True);
                     Put (Output, 0, 1);
                     Put (Output, Value - 2 ** Width, Width);
                  end;
               end if;
            end loop;
         end if;
         Place := Place + Per;
      end loop;
   end Put_Lines;

   procedure Put_Window (Output : in out Bit_Writers.Writer; Element : Element_State) is
      Form : Layout renames Element.Form;
   begin
      Put (Output, 0, 1);
      Put (Output, Window_Sequence'Pos (Element.Sequence), 2);
      Put (Output, 0, 1);
      if Form.Short then
         Put (Output, Form.Bands, 4);
         for G in 0 .. Form.Groups - 1 loop
            if G > 0 then
               Put (Output, 0, 1);
            end if;
            Output.Put_Run (Form.Lengths (G) - 1, One => True);
         end loop;
      else
         Put (Output, Form.Bands, 6);
         Put (Output, 0, 1);
      end if;
   end Put_Window;

   --  The energy that stands for a unit filled with noise.
   function Noise_Level (Form : Layout; State : Channel_State; Unit : Natural) return Integer is
     (Integer (2.0 * Log (State.Energy (Unit) / Long_Float (Form.Lengths (Unit / Form.Bands)) + 1.0, 2.0)));

   procedure Put_Stream (Output : in out Bit_Writers.Writer; Class : Rate_Class; Element : Element_State;
                         State : Channel_State; Shared : Boolean) is
      Form   : Layout renames Element.Form;
      Width  : constant Positive := (if Form.Short then 3 else 5);
      Escape : constant Positive := 2 ** Width - 1;
      Scale  : Integer := -1;
      Energy : Integer := 0;
      Global : Natural;
      First  : Boolean := True;
      Start  : Natural;
      Run    : Natural;
      U      : Natural;
   begin
      for K in 0 .. Form.Units - 1 loop
         if State.Coded (K) then
            Scale := State.Scales (K);
            exit;
         end if;
      end loop;
      if Scale < 0 then
         Scale := 100;
      end if;
      Global := Scale;
      Energy := Scale - 90;
      Put (Output, Scale, 8);
      if not Shared then
         Put_Window (Output, Element);
      end if;
      for G in 0 .. Form.Groups - 1 loop
         Start := 0;
         while Start < Form.Bands loop
            Run := 1;
            while Start + Run < Form.Bands
              and then State.Books (G * Form.Bands + Start + Run) = State.Books (G * Form.Bands + Start)
            loop
               Run := Run + 1;
            end loop;
            Put (Output, State.Books (G * Form.Bands + Start), 4);
            Start := Start + Run;
            while Run >= Escape loop
               Put (Output, Escape, Width);
               Run := Run - Escape;
            end loop;
            Put (Output, Run, Width);
         end loop;
      end loop;
      for K in 0 .. Form.Units - 1 loop
         if State.Books (K) = Noise_Book then
            declare
               Level : constant Integer := Noise_Level (Form, State, K);
            begin
               if First then
                  Energy := Energy + Integer'Max (-256, Integer'Min (255, Level - Energy));
                  Put (Output, Energy - (Global - 90) + 256, 9);
                  First := False;
               else
                  Put (Output, Scaling (Integer'Max (-60, Integer'Min (60, Level - Energy)) + 60));
                  Energy := Energy + Integer'Max (-60, Integer'Min (60, Level - Energy));
               end if;
            end;
         elsif State.Books (K) > 0 then
            declare
               Wanted : constant Integer := (if State.Coded (K) then State.Scales (K) else Scale);
            begin
               Put (Output, Scaling (Wanted - Scale + 60));
               Scale := Wanted;
            end;
         end if;
      end loop;
      Put (Output, 0, 1);
      if State.Order > 0 then
         Put (Output, 1, 1);
         Put (Output, 1, 2);
         Put (Output, 1, 1);
         --  The decoder counts from the topmost band of the rate, and leaves out those it does not have.
         Put (Output, Long_Count (Class) - State.Filter_End, 6);
         Put (Output, State.Order, 5);
         Put (Output, 0, 2);
         for K in 1 .. State.Order loop
            Put (Output, State.Filter (K) mod 16, 4);
         end loop;
      else
         Put (Output, 0, 1);
      end if;
      Put (Output, 0, 1);
      for G in 0 .. Form.Groups - 1 loop
         for B in 0 .. Form.Bands - 1 loop
            U := G * Form.Bands + B;
            if State.Books (U) in Spectral_Book then
               Put_Lines (Output, State.Levels, Form.Starts (U), Form.Starts (U + 1) - Form.Starts (U),
                          State.Books (U));
            end if;
         end loop;
      end loop;
   end Put_Stream;

   --------------
   -- A packet --
   --------------

   function Width_Of (Item : AAC_Encoder; E : Positive) return Positive is
     (if Item.Config.Elements (E).Kind = Internal.AAC.Pair then 2 else 1);

   --  The number of an element among those of its kind.
   function Number_Of (Item : AAC_Encoder; E : Positive) return Natural is
      Result : Natural := 0;
   begin
      for K in 1 .. E - 1 loop
         if Item.Config.Elements (K).Kind = Item.Config.Elements (E).Kind then
            Result := Result + 1;
         end if;
      end loop;
      return Result;
   end Number_Of;

   --  Windows, spectra, hearing and stereo of the block that begins with Blocks (0).
   procedure Analyse (Item : in out AAC_Encoder) is
      Rate  : constant Long_Float := Long_Float (Item.Want.Sample_Rate);
      Per   : constant Long_Float := Long_Float (Item.Want.Bit_Rate) / Long_Float (Item.Want.Channels);
      --  What a rate of bits is enough for.
      Reach : constant Long_Float :=
        Long_Float'Min (0.5 * Rate,
                        (if Per >= 96_000.0 then 20_000.0
                         elsif Per >= 64_000.0 then 17_000.0 + (Per - 64_000.0) * 3_000.0 / 32_000.0
                         elsif Per >= 32_000.0 then 12_000.0 + (Per - 32_000.0) * 5_000.0 / 32_000.0
                         else Long_Float'Max (4_000.0, Per * 0.375)));
   begin
      for E in Item.Elements'Range loop
         declare
            Element : Element_State renames Item.Elements (E);
            First   : constant Positive := Item.Config.Elements (E).First;
            Last    : constant Positive := First + Width_Of (Item, E) - 1;
            Deep    : constant Boolean := Item.Config.Elements (E).Kind = Internal.AAC.Low_Frequency;
            Form    : Layout renames Element.Form;
            After   : constant Boolean := Element.Sequence in Long_Start | Eight_Short;
            Now     : constant Boolean :=
              not Deep and then (for some C in First .. Last => Sudden (Item.Channels (C), 0));
            Later   : constant Boolean :=
              not Deep and then (for some C in First .. Last => Sudden (Item.Channels (C), 1));
         begin
            Element.Sequence :=
              (if Now or else (After and then Later) or else Element.Sequence = Long_Start then Eight_Short
               elsif Later then Long_Start elsif After then Long_Stop else Only_Long);
            Form := (Short => Element.Sequence = Eight_Short, others => <>);
            Form.Bands := 1;
            while Form.Bands < (if Form.Short then Short_Count (Item.Class) else Long_Count (Item.Class))
              and then Long_Float (Edge (Item.Class, Form.Short, Form.Bands)) * 0.5 * Rate
                / Long_Float (if Form.Short then Length / 8 else Length) < (if Deep then 250.0 else Reach)
            loop
               Form.Bands := Form.Bands + 1;
            end loop;
            for C in First .. Last loop
               Transform (Item, Item.Channels (C).Blocks, Element.Sequence, Item.Channels (C).Lines);
            end loop;
            if Form.Short then
               --  Windows with much the same sound share their scale factors.
               declare
                  type Levels_Of is array (0 .. 7, 0 .. 15) of Long_Float;
                  Loud  : Levels_Of;
                  Apart : Long_Float;
               begin
                  Form.Lengths := [1, others => 0];
                  for W in 1 .. 7 loop
                     Apart := 0.0;
                     for C in First .. Last loop
                        for V in W - 1 .. W loop
                           for B in 0 .. Form.Bands - 1 loop
                              Loud (V, B) := 1.0E4;
                              for K in Edge (Item.Class, True, B) .. Edge (Item.Class, True, B + 1) - 1 loop
                                 Loud (V, B) := Loud (V, B) + Item.Channels (C).Lines (V * Length / 8 + K) ** 2;
                              end loop;
                           end loop;
                        end loop;
                        for B in 0 .. Form.Bands - 1 loop
                           Apart := Apart + abs Log (Loud (W, B) / Loud (W - 1, B)) * 4.34;
                        end loop;
                     end loop;
                     if Apart / Long_Float (Form.Bands * (Last - First + 1)) < 5.0 then
                        Form.Lengths (Form.Groups - 1) := Form.Lengths (Form.Groups - 1) + 1;
                     else
                        Form.Groups := Form.Groups + 1;
                        Form.Lengths (Form.Groups - 1) := 1;
                     end if;
                  end loop;
               end;
            end if;
            Lay_Out (Item.Class, Form);
            for C in First .. Last loop
               if Form.Short then
                  Arrange (Item.Class, Form, Item.Channels (C).Lines);
               end if;
               Listen (Item, Form, Item.Channels (C));
               Item.Channels (C).Order := 0;
               if not Form.Short and then not Deep and then Item.Want.Effort /= Fast then
                  Shape (Item, Form, Item.Channels (C));
               end if;
               if Per > 56_000.0 then
                  Item.Channels (C).Noisy := [others => False];
               end if;
            end loop;
            Element.Any_Mixed := False;
            Element.All_Mixed := False;
            if Last > First then
               Mix (Form, Element, Item.Channels (First), Item.Channels (Last));
            end if;
         end;
      end loop;
   end Analyse;

   --  Write the block with a price of noise.
   procedure Put_Block (Item : in out AAC_Encoder; Raised : Channel_Lines; Factor : Long_Float;
                        Output : in out Bit_Writers.Writer) is
   begin
      for E in Item.Elements'Range loop
         declare
            Element : Element_State renames Item.Elements (E);
            Kind    : constant Internal.AAC.Element_Kind := Item.Config.Elements (E).Kind;
            First   : constant Positive := Item.Config.Elements (E).First;
            Last    : constant Positive := First + Width_Of (Item, E) - 1;
         begin
            for C in First .. Last loop
               Decide (Item, Element.Form, Item.Channels (C), Raised (C), Factor);
               Choose_Books (Element.Form, Item.Channels (C));
            end loop;
            Put (Output, (case Kind is when Internal.AAC.Single => 0, when Internal.AAC.Pair => 1,
                          when Internal.AAC.Low_Frequency => 3), 3);
            Put (Output, Number_Of (Item, E), 4);
            if Last > First then
               Put (Output, 1, 1);
               Put_Window (Output, Element);
               if not Element.Any_Mixed then
                  Put (Output, 0, 2);
               elsif Element.All_Mixed then
                  Put (Output, 2, 2);
               else
                  Put (Output, 1, 2);
                  for U in 0 .. Element.Form.Units - 1 loop
                     Put (Output, Boolean'Pos (Element.Mid_Side (U)), 1);
                  end loop;
               end if;
            end if;
            for C in First .. Last loop
               Put_Stream (Output, Item.Class, Element, Item.Channels (C), Shared => Last > First);
            end loop;
         end;
      end loop;
      Put (Output, 7, 3);
      Output.Align;
   end Put_Block;

   --  The price that takes about the average, as found with music at 48 to 256 kbit/s. Sound that needs less does not
   --  go far beyond it: noise that nobody hears is not worth making smaller.
   function Usual_Factor (Item : AAC_Encoder) return Long_Float is
      Bits : constant Long_Float := Item.Average / Long_Float (Length * Item.Want.Channels);
   begin
      return Long_Float'Min (5.8 * Bits, 3.2 * Bits + 4.7);
   end Usual_Factor;

   --  The packet of the block that begins with Blocks (0).
   procedure Encode_Block (Item : in out AAC_Encoder; Output : in out Bit_Writers.Writer) is
      Most   : constant Long_Float :=
        Long_Float'Min (Item.Average + Item.Saved, 6_144.0 * Long_Float (Item.Want.Channels));
      Raised : Lines_Access := new Channel_Lines (Item.Channels'Range);
      Price  : Long_Float;
      Low    : Long_Float;
      High   : Long_Float;
      Used   : Long_Float;
      Silent : Boolean;

      procedure Try (At_Price : Long_Float) is
      begin
         Output.Start;
         Put_Block (Item, Raised.all, 2.0 ** At_Price, Output);
         Used := Long_Float (Output.Length_In_Bits);
      end Try;
   begin
      Analyse (Item);
      for E in Item.Elements'Range loop
         for C in Item.Config.Elements (E).First .. Item.Config.Elements (E).First + Width_Of (Item, E) - 1 loop
            Prepare (Item.Elements (E).Form, Item.Channels (C), Raised (C));
         end loop;
      end loop;
      Silent := (for all C of Item.Channels.all => (for all K of C.Lines => abs K < 100.0));
      --  A full reservoir makes noise a little dearer, an empty one cheaper.
      Price := Item.Factor + 1.2 * (Item.Saved / Item.Room - 0.7);
      Try (Price);
      if Used > Most then
         High := Price;
         Low := Price - 24.0;
         for Round in 1 .. 8 loop
            Price := 0.5 * (Low + High);
            Try (Price);
            if Used > Most then
               High := Price;
            else
               Low := Price;
            end if;
         end loop;
         Try (Low);
      end if;
      if not Silent then
         Item.Settled := Item.Settled + 1;
         Item.Factor := Long_Float'Min
           (Item.Factor + (if Item.Settled < 30 then 0.4 else 0.08)
              * Long_Float'Max (-2.0, Long_Float'Min (1.0, (Item.Average - Used) / Item.Average)),
            Usual_Factor (Item) + 3.0);
      end if;
      Item.Saved := Long_Float'Max (0.0, Long_Float'Min (Item.Room, Item.Saved + Item.Average - Used));
      Item.Coded := Item.Coded + 1;
      Free (Raised);
   exception
      when others =>
         Free (Raised);
         raise;
   end Encode_Block;

   ------------------
   -- The interface --
   ------------------

   overriding procedure Finalize (Item : in out AAC_Encoder) is
   begin
      Free (Item.Channels);
      Free (Item.Elements);
   end Finalize;

   --  The bits of a pair of loudspeakers and of a single one.
   function Bit (Where : Descriptions.Speaker_Position) return Natural is
     (2 ** Descriptions.Speaker_Position'Pos (Where));

   function Has (Mask : Natural; Where : Descriptions.Speaker_Position) return Boolean is
     (Mask / Bit (Where) mod 2 = 1);

   function Can_State (Mask : Natural) return Boolean is
      use Descriptions;
      type Few is array (1 .. 3) of Speaker_Position;
      Left : Natural := Mask;
   begin
      for Where of Few'(Front_Center, Descriptions.Low_Frequency, Back_Center) loop
         if Has (Mask, Where) then
            Left := Left - Bit (Where);
         end if;
      end loop;
      for Pair in 1 .. 4 loop
         declare
            One : constant Speaker_Position :=
              (case Pair is when 1 => Front_Left, when 2 => Front_Left_Of_Center, when 3 => Side_Left,
                            when others => Back_Left);
            Two : constant Speaker_Position := Speaker_Position'Succ (One);
         begin
            if Has (Mask, One) and then Has (Mask, Two) then
               Left := Left - Bit (One) - Bit (Two);
            end if;
         end;
      end loop;
      --  The outermost pair of the front is always read as left and right.
      return Mask > 0 and then Left = 0 and then (Has (Mask, Front_Left) or else not Has (Mask, Front_Left_Of_Center));
   end Can_State;

   function Configured (Rate, Channels, Mask : Natural) return Byte_Array is
      use Descriptions;
      Output : Bit_Writers.Writer;
      Rates  : constant array (Natural range 0 .. 11) of Positive :=
        [96_000, 88_200, 64_000, 48_000, 44_100, 32_000, 24_000, 22_050, 16_000, 12_000, 11_025, 8_000];
      Index  : Natural := 0;
      Pairs  : Natural := 0;
      Lone   : Natural := 0;

      --  7.1 with loudspeakers at the sides and in the back has a number, which more players know than a program.
      Around : constant Boolean :=
        Mask = Bit (Front_Left) + Bit (Front_Right) + Bit (Front_Center) + Bit (Descriptions.Low_Frequency)
          + Bit (Side_Left) + Bit (Side_Right) + Bit (Back_Left) + Bit (Back_Right);

      function Count (Where : Speaker_Position) return Natural is (Boolean'Pos (Has (Mask, Where)));

      procedure Put_Element (Where : Speaker_Position; Pair : Boolean) is
      begin
         if Has (Mask, Where) then
            Put (Output, Boolean'Pos (Pair), 1);
            Put (Output, (if Pair then Pairs else Lone), 4);
            if Pair then
               Pairs := Pairs + 1;
            else
               Lone := Lone + 1;
            end if;
         end if;
      end Put_Element;
   begin
      for K in Rates'Range loop
         if Rates (K) = Rate then
            Index := K;
         end if;
      end loop;
      Output.Start;
      Put (Output, 2, 5);
      Put (Output, Index, 4);
      Put (Output, (if Around then 12 elsif Mask = 0 then Layout_Number (Channels) else 0), 4);
      Put (Output, 0, 3);
      if Mask > 0 and then not Around then
         --  A program configuration element: the elements of the front, the sides and the back.
         Put (Output, 0, 4);
         Put (Output, 1, 2);
         Put (Output, Index, 4);
         Put (Output, Count (Front_Center) + Count (Front_Left_Of_Center) + Count (Front_Left), 4);
         Put (Output, Count (Side_Left), 4);
         Put (Output, Count (Back_Left) + Count (Back_Center), 4);
         Put (Output, Count (Descriptions.Low_Frequency), 2);
         Put (Output, 0, 10);
         Put_Element (Front_Center, False);
         Put_Element (Front_Left_Of_Center, True);
         Put_Element (Front_Left, True);
         Put_Element (Side_Left, True);
         Put_Element (Back_Left, True);
         Put_Element (Back_Center, False);
         if Has (Mask, Descriptions.Low_Frequency) then
            Put (Output, 0, 4);
         end if;
         Output.Align;
         Put (Output, 0, 8);
      end if;
      return Output.Data;
   end Configured;

   overriding procedure Configure (Item : in out AAC_Encoder; Want : Plan) is
      Result : Internal.AAC.Problem;
   begin
      Finalize (Item);
      Item.Want := Want;
      Internal.AAC.Parse_Configuration (Setup (Item), Item.Config, Result);
      Item.Class := Item.Config.Class;
      Item.Channels := new Channel_States (1 .. Want.Channels);
      Item.Elements := new Element_States (1 .. Item.Config.Count);
      Item.Long_Plan.Prepare (2 * Length);
      Item.Short_Plan.Prepare (Length / 4);
      Item.Given := 0;
      Item.Coded := 0;
      Item.Settled := 0;
      Item.Average := Long_Float (Want.Bit_Rate) * Long_Float (Length) / Long_Float (Want.Sample_Rate);
      Item.Factor := Usual_Factor (Item);
      Item.Room := Long_Float'Max (6_144.0 * Long_Float (Want.Channels) - Item.Average, Item.Average);
      Item.Saved := 0.7 * Item.Room;
   end Configure;

   --  Move the blocks one place and take the next.
   procedure Take (Item : in out AAC_Encoder; Input : Channel_Rooms; Frames : Natural) is
   begin
      for C in Item.Channels'Range loop
         declare
            State : Channel_State renames Item.Channels (C);
         begin
            State.Blocks (0) := State.Blocks (1);
            State.Blocks (1) := State.Blocks (2);
            State.Attacks (0) := State.Attacks (1);
            State.Attacks (1) := State.Attacks (2);
            State.Blocks (2) := [others => 0.0];
            for K in 0 .. Frames - 1 loop
               State.Blocks (2) (K) := Input (C).Values (K);
            end loop;
            Find_Attacks (State);
         end;
      end loop;
   end Take;

   overriding procedure Encode
     (Item   : in out AAC_Encoder;
      Input  : Channel_Rooms;
      Frames : Positive;
      Output : in out Bit_Writers.Writer) is
   begin
      Take (Item, Input, Frames);
      Item.Given := Item.Given + 1;
      if Item.Given > 1 then
         Encode_Block (Item, Output);
      end if;
   end Encode;

   overriding procedure Continue
     (Item : in out AAC_Encoder; Final : Boolean; Output : in out Bit_Writers.Writer; Done : out Boolean)
   is
      None : constant Channel_Rooms (1 .. 0) := [others => <>];
   begin
      Done := not Final or else Item.Given = 0 or else Item.Coded > Item.Given;
      if not Done then
         Take (Item, None, 0);
         Encode_Block (Item, Output);
      end if;
   end Continue;

   overriding function Setup (Item : AAC_Encoder) return Byte_Array is
     (Configured (Item.Want.Sample_Rate, Item.Want.Channels, (if Item.Want.Mask_Known then Item.Want.Mask else 0)));

end Audiolib.Internal.Encoders.AAC;
