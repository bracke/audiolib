with Audiolib.Internal.AMR_Narrowband_Tables;

package body Audiolib.Internal.AMR_Narrowband is

   package T renames Audiolib.Internal.AMR_Narrowband_Tables;
   use type Byte_Offset;
   use type Interfaces.Unsigned_32;

   Sub_Samples   : constant := 40;       --  of a quarter of a frame
   Shortest      : constant := 20;       --  lag of the pitch
   Shortest_12   : constant := 18;       --  and at 12.2 kbit/s
   Longest       : constant := 143;
   Least_Gap     : constant := 205;      --  between two frequencies: 50 Hz
   Sharpest      : constant := 13_017;   --  how much of the pitch the pulses repeat at most
   Most_Numbers  : constant := 57;
   Most_Bits     : constant := 244;
   Least_Energy  : constant := -14_336;
   Least_Energy_12 : constant := -2_381;
   Noise_Kind    : constant := 8;

   --  Where a kind of frame starts in T.Bit_Order and in T.Widths, and how many bits and numbers it has.
   Order_Start  : constant array (0 .. 7) of Natural := [0, 95, 198, 316, 450, 598, 757, 961];
   Bit_Count    : constant array (0 .. 8) of Natural := [95, 103, 118, 134, 148, 159, 204, 244, 35];
   Number_Start : constant array (0 .. 8) of Natural := [0, 17, 36, 55, 74, 93, 116, 155, 212];
   Number_Count : constant array (0 .. 8) of Natural := [17, 19, 19, 19, 19, 23, 39, 57, 5];

   --  How many numbers of a frame its first quarter ends at.
   First_Part   : constant array (0 .. 7) of Natural := [7, 7, 7, 7, 7, 8, 12, 18];

   subtype Speech_Rate is Natural range 0 .. 7;
   subtype Lowest_Rate is Speech_Rate range 0 .. 2;   --  4.75, 5.15 and 5.9 kbit/s, which need the most help
   Rate_475 : constant Speech_Rate := 0;
   Rate_515 : constant Speech_Rate := 1;
   Rate_59  : constant Speech_Rate := 2;
   Rate_67  : constant Speech_Rate := 3;
   Rate_74  : constant Speech_Rate := 4;
   Rate_795 : constant Speech_Rate := 5;
   Rate_102 : constant Speech_Rate := 6;
   Rate_122 : constant Speech_Rate := 7;

   subtype Sub_Frame is Words (0 .. Sub_Samples - 1);
   subtype Predictor is Words (0 .. Order);
   type Predictors is array (0 .. 3) of Predictor;

   type Frame_Class is (Good, Bad, Noise_First, Noise_Update, Noise_Bad, Nothing);

   ------------------------
   -- Numbers of a frame --
   ------------------------

   type Number_Row is array (0 .. Most_Numbers - 1) of Word;

   type Numbers is record
      Item : Number_Row := [others => 0];
      Next : Natural := 0;
   end record;

   --  Read the numbers of a frame.
   function Read (Kind : Natural; Data : Byte_Array) return Numbers is
      Bit    : array (0 .. Most_Bits - 1) of Natural range 0 .. 1 := [others => 0];
      Result : Numbers;
      Next   : Natural := 0;
   begin
      for K in 0 .. Bit_Count (Kind) - 1 loop
         Bit (if Kind = Noise_Kind then K else T.Bit_Order (Order_Start (Kind) + K)) :=
           Natural (Data (Data'First + Byte_Offset (K / 8))) / 2 ** (7 - K mod 8) mod 2;
      end loop;
      for K in 0 .. Number_Count (Kind) - 1 loop
         for Unused in 1 .. T.Widths (Number_Start (Kind) + K) loop
            Result.Item (K) := 2 * Result.Item (K) + Bit (Next);
            Next := Next + 1;
         end loop;
      end loop;
      return Result;
   end Read;

   --  The next number.
   function Take (From : in out Numbers) return Word is
   begin
      return Result : constant Word := From.Item (From.Next) do
         From.Next := From.Next + 1;
      end return;
   end Take;

   --  Whether the first Count numbers are those of the frame that puts a decoder back to its start (TS 26.073, 7).
   function Is_Homing (Frame : Numbers; Rate : Speech_Rate; Count : Positive) return Boolean is
     (for all K in 0 .. Count - 1 => Frame.Item (K) = T.Homing (Number_Start (Rate) + K));

   --  The middle one of an odd count of numbers.
   function Median (Row : Words) return Word is
      Sorted : Words := Row;
      Kept   : Word;
      Place  : Integer;
   begin
      for K in Sorted'First + 1 .. Sorted'Last loop
         Kept := Sorted (K);
         Place := K;
         while Place > Sorted'First and then Sorted (Place - 1) > Kept loop
            Sorted (Place) := Sorted (Place - 1);
            Place := Place - 1;
         end loop;
         Sorted (Place) := Kept;
      end loop;
      return Sorted (Sorted'First + Sorted'Length / 2);
   end Median;

   -----------------
   -- Frequencies --
   -----------------

   --  Keep the frequencies in order and apart.
   procedure Keep_Apart (Row : in out Pair_Row) is
      Least : Word := Least_Gap;
   begin
      for Item of Row loop
         Item := Word'Max (Item, Least);
         Least := Add (Item, Least_Gap);
      end loop;
   end Keep_Apart;

   --  The cosines of the frequencies.
   function Cosines (Row : Pair_Row) return Pair_Row is
      Result : Pair_Row;
      Index  : Natural;
   begin
      for K in Row'Range loop
         --  Only a damaged stream has frequencies above the last one.
         Index := Integer'Max (0, Integer'Min (63, Shift (Row (K), -8)));
         Result (K) :=
           Add
             (T.Cosines (Index),
              Low (Shift_Long (Product (Sub (T.Cosines (Index + 1), T.Cosines (Index)), Row (K) mod 256), -9)));
      end loop;
      return Result;
   end Cosines;

   --  The frequencies that have these cosines.
   function Frequencies (Row : Pair_Row) return Pair_Row is
      Result : Pair_Row;
      Index  : Natural := 63;
   begin
      for K in reverse Row'Range loop
         while Index > 0 and then T.Cosines (Index) < Row (K) loop
            Index := Index - 1;
         end loop;
         Result (K) :=
           Add
             (Rounded (Shift_Long (Product (Sub (Row (K), T.Cosines (Index)), T.Slopes (Index)), 3)), 256 * Index);
      end loop;
      return Result;
   end Frequencies;

   --  Three rows of a table of vectors as one row.
   function Three (A : Words; I : Natural; B : Words; J : Natural; C : Words; K : Natural) return Pair_Row is
     (A (3 * I .. 3 * I + 2) & B (3 * J .. 3 * J + 2) & C (4 * K .. 4 * K + 3));

   --  What is expected of the frequencies of a frame.
   function Expected (Item : Speech_Memory; Rate : Speech_Rate) return Pair_Row is
     (if Rate = Rate_122
      then [for K in Pair_Row'Range => Add (T.Mean_Frequencies_12 (K), Times (Item.Old_Residual (K), 21_299))]
      else [for K in Pair_Row'Range =>
              Add (T.Mean_Frequencies (K), Times (Item.Old_Residual (K), T.Expected_Again (K)))]);

   --  The frequencies of a lost frame: the last ones, moved towards the mean.
   procedure Conceal_Frequencies (Item : in out Speech_Memory; Rate : Speech_Rate; Row : out Pair_Row) is
      Guess : constant Pair_Row := Expected (Item, Rate);
      Mean  : constant Pair_Row := (if Rate = Rate_122 then T.Mean_Frequencies_12 else T.Mean_Frequencies);
      Keep  : constant Word := (if Rate = Rate_122 then 31_128 else 29_491);
   begin
      for K in Row'Range loop
         Row (K) :=
           Add (Times (Item.Old_Frequency (K), Keep), Times (Mean (K), (if Rate = Rate_122 then 1_639 else 3_277)));
         Item.Old_Residual (K) := Sub (Row (K), Guess (K));
      end loop;
   end Conceal_Frequencies;

   --  Read the cosines at the end of a frame, and at 12.2 kbit/s those in its middle.
   procedure Read_Pairs
     (Item   : in out Speech_Memory;
      Frame  : in out Numbers;
      Rate   : Speech_Rate;
      Is_Bad : Boolean;
      Middle : out Pair_Row;
      Pairs  : out Pair_Row)
   is
      Row   : Pair_Row;
      First : Pair_Row := [others => 0];
   begin
      if Rate = Rate_122 then
         declare
            I     : constant Natural := 4 * Take (Frame);
            J     : constant Natural := 4 * Take (Frame);
            Both  : constant Natural := Take (Frame);
            L     : constant Natural := 4 * Take (Frame);
            M     : constant Natural := 4 * Take (Frame);
            K     : constant Natural := 4 * (Both / 2);
            Sign  : constant Integer := 1 - 2 * (Both mod 2);
            Guess : constant Pair_Row := Expected (Item, Rate);
         begin
            if Is_Bad then
               Conceal_Frequencies (Item, Rate, Row);
               First := Row;
            else
               for H in 0 .. 1 loop
                  First (H) := T.Pairs_1 (I + H);
                  First (2 + H) := T.Pairs_2 (J + H);
                  First (4 + H) := Sign * T.Pairs_3 (K + H);
                  First (6 + H) := T.Pairs_4 (L + H);
                  First (8 + H) := T.Pairs_5 (M + H);
                  Row (H) := T.Pairs_1 (I + 2 + H);
                  Row (2 + H) := T.Pairs_2 (J + 2 + H);
                  Row (4 + H) := Sign * T.Pairs_3 (K + 2 + H);
                  Row (6 + H) := T.Pairs_4 (L + 2 + H);
                  Row (8 + H) := T.Pairs_5 (M + 2 + H);
               end loop;
               Item.Old_Residual := Row;
               for H in Row'Range loop
                  First (H) := Add (First (H), Guess (H));
                  Row (H) := Add (Row (H), Guess (H));
               end loop;
            end if;
            Keep_Apart (First);
            Middle := Cosines (First);
         end;
      else
         declare
            I     : constant Natural := Take (Frame);
            J     : constant Natural := Take (Frame);
            K     : constant Natural := Take (Frame);
            Guess : constant Pair_Row := Expected (Item, Rate);
         begin
            if Is_Bad then
               Conceal_Frequencies (Item, Rate, Row);
            else
               Row :=
                 (case Rate is
                     when Rate_475 | Rate_515 => Three (T.First_Three, I, T.Middle_Three, 2 * J, T.Last_Four_515, K),
                     when Rate_795            => Three (T.First_Three_795, I, T.Middle_Three, J, T.Last_Four, K),
                     when others              => Three (T.First_Three, I, T.Middle_Three, J, T.Last_Four, K));
               Item.Old_Residual := Row;
               for H in Row'Range loop
                  Row (H) := Add (Row (H), Guess (H));
               end loop;
            end if;
            Middle := [others => 0];
         end;
      end if;
      Keep_Apart (Row);
      Item.Old_Frequency := Row;
      Pairs := Cosines (Row);
   end Read_Pairs;

   --  The filter that has these cosines.
   function To_Predictor (Pairs : Pair_Row) return Predictor is
      type Polynomial is array (0 .. 5) of Long;

      function Multiplied (From : Natural) return Polynomial is
         F    : Polynomial := [others => 0];
         Pair : Word;
      begin
         F (0) := Product (4_096, 2_048);
         F (1) := Minus (0, Pairs (From), 512);
         for I in 2 .. 5 loop
            Pair := Pairs (From + 2 * (I - 1));
            F (I) := F (I - 2);
            for J in reverse 2 .. I loop
               F (J) :=
                 Sub_Long (Add_Long (F (J), F (J - 2)), Shift_Long (Times_Long (Split (F (J - 1)), Pair), 1));
            end loop;
            F (1) := Minus (F (1), Pair, 512);
         end loop;
         return F;
      end Multiplied;

      F1     : Polynomial := Multiplied (0);
      F2     : Polynomial := Multiplied (1);
      Result : Predictor := [0 => 4_096, others => 0];
   begin
      for I in reverse 1 .. 5 loop
         F1 (I) := Add_Long (F1 (I), F1 (I - 1));
         F2 (I) := Sub_Long (F2 (I), F2 (I - 1));
      end loop;
      for I in 1 .. 5 loop
         Result (I) := Low (Shift_Down_Rounded (Add_Long (F1 (I), F2 (I)), 13));
         Result (Order + 1 - I) := Low (Shift_Down_Rounded (Sub_Long (F1 (I), F2 (I)), 13));
      end loop;
      return Result;
   end To_Predictor;

   --  Between Old and Now, Quarter quarters of the way.
   function Between (Old, Now : Pair_Row; Quarter : Natural) return Pair_Row is
     (case Quarter is
         when 1      =>
           [for K in Old'Range => Add (Sub (Old (K), Shift (Old (K), -2)), Shift (Now (K), -2))],
         when 2      =>
           [for K in Old'Range => Add (Shift (Old (K), -1), Shift (Now (K), -1))],
         when 3      =>
           [for K in Old'Range => Add (Shift (Old (K), -2), Sub (Now (K), Shift (Now (K), -2)))],
         when others => Now);

   --  The filters of the four quarters of a frame.
   function To_Predictors (Old, Middle, Now : Pair_Row; Rate : Speech_Rate) return Predictors is
     (if Rate = Rate_122
      then
        [To_Predictor (Between (Old, Middle, 2)),
         To_Predictor (Middle),
         To_Predictor (Between (Middle, Now, 2)),
         To_Predictor (Now)]
      else [for K in 0 .. 3 => To_Predictor (Between (Old, Now, K + 1))]);

   -------------
   -- Filters --
   -------------

   --  Speech from its excitation: 1 / A. Before is what the filter gave last.
   --  @param A The filter.
   --  @param Input The excitation.
   --  @param Before The last samples given before.
   --  @param Output Receives the speech.
   --  @param Clipped Receives whether a number was too large on the way.
   procedure Synthesize
     (A : Predictor; Input : Words; Before : Pair_Row; Output : out Words; Clipped : out Boolean)
   is
      Row : Words (-Order .. Input'Length - 1) := [others => 0];
      Sum : Long;

      procedure Keep (X : Long_Long_Integer) is
      begin
         Sum := Clip_Long (X);
         Clipped := Clipped or else Long_Long_Integer (Sum) /= X;
      end Keep;

   begin
      Clipped := False;
      Row (-Order .. -1) := Before;
      for K in 0 .. Input'Length - 1 loop
         Sum := Product (Input (Input'First + K), A (0));
         for J in 1 .. Order loop
            Keep (Long_Long_Integer (Sum) - Long_Long_Integer (Product (A (J), Row (K - J))));
         end loop;
         Keep (Long_Long_Integer (Sum) * 8);
         Keep (Long_Long_Integer (Sum) + 16#8000#);
         Row (K) := High (Sum);
      end loop;
      Output := Row (0 .. Input'Length - 1);
   end Synthesize;

   --  The other way round: the excitation that gives X. X is longer than Output by Order samples before it.
   procedure Remove_Prediction (A : Predictor; X : Words; Output : out Words) is
      Sum : Long;
      At_X : Integer;
   begin
      for K in Output'Range loop
         At_X := X'First + Order + (K - Output'First);
         Sum := Product (X (At_X), A (0));
         for J in 1 .. Order loop
            Sum := Plus (Sum, A (J), X (At_X - J));
         end loop;
         Output (K) := Rounded (Shift_Long (Sum, 3));
      end loop;
   end Remove_Prediction;

   --  The energy of X, divided by 16.
   function Energy (X : Words) return Long is
      Sum : Long := 0;
   begin
      for Item of X loop
         Sum := Plus (Sum, Item, Item);
      end loop;
      if Sum < Long'Last then
         return Shift_Long (Sum, -4);
      end if;
      Sum := 0;
      for Item of X loop
         Sum := Plus (Sum, Shift (Item, -2), Shift (Item, -2));
      end loop;
      return Sum;
   end Energy;

   --  What Row must be multiplied with to be as loud as Model.
   --  @param Model The row that sets the loudness.
   --  @param Row The row to change.
   --  @param Is_Silent Receives whether Row is silent, so that nothing helps.
   --  @return The gain in steps of 1 / 4096.
   function Matching_Gain (Model, Row : Words; Is_Silent : out Boolean) return Word is
      Sum : Long := Energy (Row);
      Up  : Integer;
      Gain_Out, Gain_In : Word;
   begin
      Is_Silent := Sum = 0;
      if Is_Silent then
         return 0;
      end if;
      Up := Room_Long (Sum) - 1;
      Gain_Out := Rounded (Shift_Long (Sum, Up));
      Sum := Energy (Model);
      if Sum = 0 then
         return 0;
      end if;
      Gain_In := Rounded (Shift_Long (Sum, Room_Long (Sum)));
      Up := Up - Room_Long (Sum);
      Sum := Shift_Long (Shift_Long (Quotient (Gain_Out, Gain_In), 7), -Up);
      return Rounded (Shift_Long (Shift_Long (Inverse_Root (Sum), -1), 9));
   end Matching_Gain;

   ------------
   -- Pulses --
   ------------

   Untangled : constant array (0 .. 7) of Natural := [0, 1, 3, 2, 5, 6, 4, 7];

   --  Read the pulses of a quarter of a frame.
   procedure Read_Pulses (Frame : in out Numbers; Rate : Speech_Rate; Quarter : Natural; Code : out Sub_Frame) is

      --  Where the two pulses at the two lowest rates start, for each half of the choice and each quarter.
      Starts : constant array (0 .. 15) of Natural := [0, 2, 0, 3, 0, 2, 0, 3, 1, 3, 2, 4, 1, 4, 1, 4];

      procedure Set (Places : Words; Signs : Word) is
      begin
         for K in Places'Range loop
            Code (Places (K)) := (if Signs / 2 ** (K - Places'First) mod 2 = 1 then 8_191 else -8_192);
         end loop;
      end Set;

      --  Two pulses on a track of their own; the sign of the second one follows from their order.
      procedure Set_Two (First, Second : Natural; Size : Word) is
      begin
         Code (First) := Size;
         Code (Second) := Add (Code (Second), (if Second < First then -Size else Size));
      end Set_Two;

      Index, Signs : Word;
   begin
      Code := [others => 0];
      case Rate is
         when Rate_475 | Rate_515 =>
            Index := Take (Frame);
            Signs := Take (Frame);
            declare
               Row : constant Natural := 8 * (Index / 64 mod 2) + 2 * Quarter;
            begin
               Set ([Index mod 8 * 5 + Starts (Row), Index / 8 mod 8 * 5 + Starts (Row + 1)], Signs);
            end;

         when Rate_59 =>
            Index := Take (Frame);
            Signs := Take (Frame);
            declare
               Second : constant Natural := Index / 16 mod 4;
            begin
               Set
                 ([Index / 2 mod 8 * 5 + 1 + 2 * (Index mod 2),
                   Index / 64 mod 8 * 5 + (if Second = 3 then 4 else Second)],
                  Signs);
            end;

         when Rate_67 =>
            Index := Take (Frame);
            Signs := Take (Frame);
            Set
              ([Index mod 8 * 5,
                Index / 16 mod 8 * 5 + 1 + 2 * (Index / 8 mod 2),
                Index / 256 mod 8 * 5 + 2 + 2 * (Index / 128 mod 2)],
               Signs);

         when Rate_74 | Rate_795 =>
            Index := Take (Frame);
            Signs := Take (Frame);
            Set
              ([Untangled (Index mod 8) * 5,
                Untangled (Index / 8 mod 8) * 5 + 1,
                Untangled (Index / 64 mod 8) * 5 + 2,
                Untangled (Index / 1_024 mod 8) * 5 + 3 + Index / 512 mod 2],
               Signs);

         when Rate_102 =>
            declare
               Sign  : Words (0 .. 3);
               Place : Words (0 .. 7);

               --  Three places in 0 .. 9 from ten bits.
               procedure Unpack (Number : Word; A, B, C : Natural) is
                  Upper : constant Natural := Natural'Min (Number / 8, 124);
                  Lower : constant Natural := Number mod 8;
               begin
                  Place (A) := 2 * (Upper mod 25 mod 5) + Lower mod 2;
                  Place (B) := 2 * (Upper mod 25 / 5) + Lower / 2 mod 2;
                  Place (C) := 2 * (Upper / 25) + Lower / 4;
               end Unpack;

            begin
               for K in Sign'Range loop
                  Sign (K) := Take (Frame);
               end loop;
               Unpack (Take (Frame), 0, 4, 1);
               Unpack (Take (Frame), 2, 6, 5);
               Index := Take (Frame);
               declare
                  Upper : constant Natural := (Index / 4 * 25 + 12) / 32;
               begin
                  Place (3) := 2 * (if Upper / 5 mod 2 = 1 then 4 - Upper mod 5 else Upper mod 5) + Index mod 2;
                  Place (7) := 2 * (Upper / 5) + Index / 2 mod 2;
               end;
               for K in Sign'Range loop
                  Set_Two (4 * Place (K) + K, 4 * Place (K + 4) + K, (if Sign (K) = 0 then 8_191 else -8_191));
               end loop;
            end;

         when Rate_122 =>
            for K in 0 .. 4 loop
               Index := Frame.Item (Frame.Next + K);
               Set_Two
                 (5 * Untangled (Index mod 8) + K,
                  5 * Untangled (Frame.Item (Frame.Next + K + 5) mod 8) + K,
                  (if Index / 8 mod 2 = 0 then 4_096 else -4_096));
            end loop;
            Frame.Next := Frame.Next + 10;
      end case;
   end Read_Pulses;

   -----------
   -- Gains --
   -----------

   --  Remember the energy of the pulses.
   procedure Keep_Energy (Item : in out State; Energy_12, Energy : Word) is
   begin
      Item.Code_Energies (1 .. 3) := Item.Code_Energies (0 .. 2);
      Item.Code_Energies (0) := Energy;
      Item.Code_Energies_12 (1 .. 3) := Item.Code_Energies_12 (0 .. 2);
      Item.Code_Energies_12 (0) := Energy_12;
   end Keep_Energy;

   --  The gain of the pulses that is expected from the quarters before, as a binary logarithm.
   function Expected_Gain (Item : State; Rate : Speech_Rate; Code : Sub_Frame) return Halves is
      Share    : constant Words (0 .. 3) := [5_571, 4_751, 2_785, 1_556];
      Share_12 : constant Words (0 .. 3) := [44, 37, 22, 12];
      Sum      : Long := 0;
      Level    : Halves;
   begin
      for X of Code loop
         Sum := Plus (Sum, X, X);
      end loop;
      if Rate = Rate_122 then
         Level := Logarithm (Product (Rounded (Sum), 26_214));
         Level.Upper := Sub (Level.Upper, 30);
         Sum := 783_741;
         for K in Share_12'Range loop
            Sum := Plus (Sum, Item.Code_Energies_12 (K), Share_12 (K));
         end loop;
         return Split (Shift_Long (Sub_Long (Sum, Joined (Level)), -1));
      end if;
      Sum := Times_Long (Logarithm (Sum), -24_660);
      Sum :=
        (case Rate is
            when Rate_795 => Plus (Sum, 17_062, 64),
            when Rate_74  => Plus (Sum, 32_588, 32),
            when Rate_67  => Plus (Sum, 32_268, 32),
            when others   => Plus (Sum, 16_678, 64));
      Sum := Shift_Long (Sum, 10);
      for K in Share'Range loop
         Sum := Plus (Sum, Share (K), Item.Code_Energies (K));
      end loop;
      return Split (Shift_Long (Product (High (Sum), (if Rate = Rate_74 then 5_439 else 5_443)), -8));
   end Expected_Gain;

   --  Read the gain of the pulses alone.
   procedure Read_Code_Gain
     (Item : in out State; Rate : Speech_Rate; Index : Natural; Code : Sub_Frame; Gain : out Word)
   is
      Level : constant Halves := Expected_Gain (Item, Rate, Code);
   begin
      if Rate = Rate_122 then
         Gain :=
           Shift (Times (Shift (Low (Power (Level.Upper, Level.Lower)), 4), T.Code_Gains (3 * Index)), 1);
      else
         Gain :=
           High
             (Shift_Long (Product (T.Code_Gains (3 * Index), Low (Power (14, Level.Lower))), Level.Upper - 9));
      end if;
      Keep_Energy (Item, T.Code_Gains (3 * Index + 1), T.Code_Gains (3 * Index + 2));
   end Read_Code_Gain;

   --  Read both gains together. At 4.75 kbit/s one number serves two quarters, and Is_Second tells which it is.
   procedure Read_Gains
     (Item      : in out State;
      Rate      : Speech_Rate;
      Index     : Natural;
      Is_Second : Boolean;
      Code      : Sub_Frame;
      Pitch     : out Word;
      Gain      : out Word)
   is
      Row   : Words (0 .. 3);
      Level : Halves;
   begin
      case Rate is
         when Rate_67 | Rate_74 | Rate_102 => Row := T.Gains_High (4 * Index .. 4 * Index + 3);
         when Rate_475                     =>
            declare
               From : constant Natural := 4 * Index + (if Is_Second then 2 else 0);
            begin
               Row (0 .. 1) := T.Gains_475 (From .. From + 1);
            end;
            Level := Logarithm (Row (1));
            Level.Upper := Level.Upper - 12;
            Row (2) := Add (Shift_Down_Rounded (Level.Lower, 5), Shift (Level.Upper, 10));
            Row (3) := Rounded (Shift_Long (Times_Long (Level, 24_660), 13));
         when others                       => Row := T.Gains_Low (4 * Index .. 4 * Index + 3);
      end case;
      Pitch := Row (0);
      Level := Expected_Gain (Item, Rate, Code);
      Gain := High (Shift_Long (Product (Row (1), Low (Power (14, Level.Lower))), Level.Upper - 10));
      Keep_Energy (Item, Row (2), Row (3));
   end Read_Gains;

   --  The gain of the pitch in a lost frame.
   function Concealed_Pitch (Item : Speech_Memory) return Word is
      Down : constant Words (0 .. 6) := [32_767, 32_112, 32_112, 26_214, 9_830, 6_553, 6_553];
   begin
      return Times (Word'Min (Median (Item.Pitches), Item.Past_Pitch), Down (Item.Damage));
   end Concealed_Pitch;

   --  The gain of the pulses in a lost frame.
   procedure Conceal_Code (Item : in out State; Gain : out Word) is
      Down : constant Words (0 .. 6) := [32_767, 32_112, 32_112, 32_112, 32_112, 32_112, 22_937];

      function Mean (Row : Words; Least : Word) return Word is
         Sum : Word := 0;
      begin
         for X of Row loop
            Sum := Add (Sum, X);
         end loop;
         return Word'Max (Times (Sum, 8_192), Least);
      end Mean;

   begin
      Gain :=
        Times (Word'Min (Median (Item.Speaking.Codes), Item.Speaking.Past_Code), Down (Item.Speaking.Damage));
      Keep_Energy
        (Item, Mean (Item.Code_Energies_12, Least_Energy_12), Mean (Item.Code_Energies, Least_Energy));
   end Conceal_Code;

   --  Remember the gain of the pitch, which after a lost frame may not be larger than before it.
   procedure Keep_Pitch (Item : in out Speech_Memory; Is_Bad : Boolean; Gain : in out Word) is
   begin
      if not Is_Bad then
         if Item.Was_Bad then
            Gain := Word'Min (Gain, Item.Sound_Pitch);
         end if;
         Item.Sound_Pitch := Gain;
      end if;
      Item.Past_Pitch := Word'Min (Gain, 16_384);
      Item.Pitches (0 .. 3) := Item.Pitches (1 .. 4);
      Item.Pitches (4) := Item.Past_Pitch;
   end Keep_Pitch;

   --  Remember the gain of the pulses, likewise.
   procedure Keep_Code (Item : in out Speech_Memory; Is_Bad : Boolean; Gain : in out Word) is
   begin
      if not Is_Bad then
         if Item.Was_Bad then
            Gain := Word'Min (Gain, Item.Sound_Code);
         end if;
         Item.Sound_Code := Gain;
      end if;
      Item.Past_Code := Gain;
      Item.Codes (0 .. 3) := Item.Codes (1 .. 4);
      Item.Codes (4) := Gain;
   end Keep_Code;

   --  The gain of the pulses as the listener shall hear it: evened out where the spectrum stands still.
   --  @param Item What is remembered of the speech.
   --  @param Mean The mean frequencies.
   --  @param Rate The rate.
   --  @param Gain The gain that was sent.
   --  @param Now The frequencies of this quarter.
   --  @param Is_Bad Whether the frame is lost.
   --  @param Result Receives the gain.
   procedure Even_Out
     (Item   : in out Speech_Memory;
      Mean   : Pair_Row;
      Rate   : Speech_Rate;
      Gain   : Word;
      Now    : Pair_Row;
      Is_Bad : Boolean;
      Result : out Word)
   is
      Moved    : Word := 0;
      Mix      : Word := 8_192;
      Sum      : Long := 0;
      Average  : Word;
      Is_Lossy : constant Boolean := (Is_Bad or else Item.Was_Bad) and then Item.In_Noise and then Rate in Lowest_Rate;
   begin
      Item.Code_Gains (0 .. 5) := Item.Code_Gains (1 .. 6);
      Item.Code_Gains (6) := Gain;
      for K in Now'Range loop
         declare
            Apart : constant Word := Clip (abs Sub (Mean (K), Now (K)));
            Up_1  : constant Integer := Room (Apart) - 1;
            Up_2  : constant Integer := Room (Mean (K));
         begin
            Moved :=
              Add
                (Moved,
                 Shift (Quotient (Shift (Apart, Up_1), Shift (Mean (K), Up_2)), -(2 + Up_1 - Up_2)));
         end;
      end loop;
      Item.Changing := (if Moved > 5_325 then Add (Item.Changing, 1) else 0);
      if Item.Changing > 10 then
         Item.Steady := 0;
      end if;
      Result := Gain;
      if Rate <= Rate_67 or else Rate = Rate_102 then
         Mix :=
           Word'Max
             (0, Sub (Moved, (if Is_Lossy and then Item.Unvoiced > 1 then 4_506 else 3_277)));
         Mix := (if Mix > 2_048 or else Item.Steady < 40 or else Moved > 5_325 then 8_192 else 4 * Mix);
         for K in (if Is_Lossy then 0 else 2) .. 6 loop
            Sum := Plus (Sum, (if Is_Lossy then 4_681 else 6_554), Item.Code_Gains (K));
         end loop;
         Average := Rounded (Sum);
         Result :=
           Rounded
             (Shift_Long (Minus (Plus (Product (Mix, Gain), 8_192, Average), Mix, Average), 2));
      end if;
      Item.Steady := Add (Item.Steady, 1);
   end Even_Out;

   ----------------
   -- Excitation --
   ----------------

   --  The past, Lag samples and Sixths sixths of one ago, which becomes the first part of the excitation.
   procedure Repeat_Past (Row : in out Words; Lag, Sixths : Integer) is
      Part : Integer := -Sixths;
      From : Integer := -Lag;
      Sum  : Long;
   begin
      if Part < 0 then
         Part := Part + 6;
         From := From - 1;
      end if;
      for K in 0 .. Sub_Samples - 1 loop
         Sum := 0;
         for J in 0 .. 9 loop
            Sum := Plus (Sum, Row (From + K - J), T.Pitch_Filter (Part + 6 * J));
            Sum := Plus (Sum, Row (From + K + 1 + J), T.Pitch_Filter (6 - Part + 6 * J));
         end loop;
         Row (K) := Rounded (Sum);
      end loop;
   end Repeat_Past;

   --  Read the lag of the pitch.
   --  @param Item What is remembered of the speech; the lag of the quarter before is in Old_Lag.
   --  @param Index The number that was sent.
   --  @param Rate The rate.
   --  @param Is_Whole Whether the number states the lag itself and not its distance from the last one.
   --  @param Lag Receives the lag in samples.
   --  @param Sixths Receives the sixths of a sample to go with it.
   procedure Read_Lag
     (Item : Speech_Memory; Index : Natural; Rate : Speech_Rate; Is_Whole : Boolean; Lag, Sixths : out Integer)
   is
      First : Integer;
      Near  : Integer;
   begin
      if Rate = Rate_122 then
         if Is_Whole then
            if Index < 463 then
               Lag := (Index + 5) / 6 + 17;
               Sixths := Index - 6 * Lag + 105;
            else
               Lag := Index - 368;
               Sixths := 0;
            end if;
         else
            First := Integer'Min (Integer'Max (Item.Old_Lag - 5, Shortest_12), Longest - 9);
            Lag := (Index + 5) / 6 - 1;
            Sixths := Index - 3 - 6 * Lag;
            Lag := Lag + First;
         end if;
         return;
      end if;
      if Is_Whole then
         if Index < 197 then
            Lag := (Index + 2) / 3 + 19;
            Sixths := Index - 3 * Lag + 58;
         else
            Lag := Index - 112;
            Sixths := 0;
         end if;
      else
         declare
            Below : constant Positive := (if Rate = Rate_795 then 10 else 5);
            Span  : constant Positive := (if Rate = Rate_795 then 19 else 9);
         begin
            First := Integer'Min (Integer'Max (Item.Old_Lag - Below, Shortest), Longest - Span);
         end;
         if Rate in Rate_475 .. Rate_67 then
            Near := First + 5;
            Sixths := 0;
            if Index < 4 then
               Lag := Near - 5 + Index;
            elsif Index < 12 then
               Lag := (Index - 2) / 3 - 2;
               Sixths := Index - 9 - 3 * Lag;
               Lag := Lag + Near;
            else
               Lag := Index - 11 + Near;
            end if;
         else
            Lag := (Index + 2) / 3 - 1;
            Sixths := Index - 2 - 3 * Lag;
            Lag := Lag + First;
         end if;
      end if;
      Sixths := 2 * Sixths;
   end Read_Lag;

   --  Put both parts of the excitation together, spreading single pulses where the pitch is weak (TS 26.090, 6.1).
   procedure Spread_Pulses
     (Item   : in out Spreading;
      Rate   : Speech_Rate;
      Row    : in out Sub_Frame;
      Gain   : Word;
      Pitch  : Word;
      Code   : Sub_Frame;
      Share  : Word;
      Up     : Natural;
      Locked : Boolean)
   is
      Strength : Integer := (if Pitch >= 14_746 then 2 elsif Pitch > 9_830 then 1 else 0);
      Weak     : Natural := 0;
      Spread   : Sub_Frame := [others => 0];
   begin
      Item.Pitches (1 .. 4) := Item.Pitches (0 .. 3);
      Item.Pitches (0) := Pitch;
      if Gain > Rounded (Shift_Long (Product (Item.Code, 16_384), 2)) then
         Item.Onset := 2;
      elsif Item.Onset > 0 then
         Item.Onset := Item.Onset - 1;
      end if;
      if Item.Onset = 0 then
         for X of Item.Pitches loop
            Weak := Weak + (if X < 9_830 then 1 else 0);
         end loop;
         if Weak > 2 then
            Strength := 0;
         end if;
         if Strength > Item.Strength + 1 then
            Strength := Strength - 1;
         end if;
      elsif Strength < 2 then
         Strength := Strength + 1;
      end if;
      if Gain < 10 then
         Strength := 2;
      end if;
      if Locked then
         Strength := 0;
      end if;
      Item.Strength := Strength;
      Item.Code := Gain;
      if Rate in Rate_74 | Rate_102 | Rate_122 or else Strength = 2 then
         Spread := Code;
      else
         for Pulse in Code'Range loop
            if Code (Pulse) /= 0 then
               for K in Spread'Range loop
                  declare
                     Place : constant Natural := (K - Pulse) mod Sub_Samples;
                     Shape : constant Word :=
                       (if Rate = Rate_795
                        then (if Strength = 0 then T.Spread_Strong_795 (Place) else T.Spread_Weak_795 (Place))
                        else (if Strength = 0 then T.Spread_Strong (Place) else T.Spread_Weak (Place)));
                  begin
                     Spread (K) := Add (Spread (K), Times (Code (Pulse), Shape));
                  end;
               end loop;
            end if;
         end loop;
      end if;
      for K in Row'Range loop
         Row (K) := Rounded (Shift_Long (Plus (Product (Row (K), Share), Spread (K), Gain), Up));
      end loop;
   end Spread_Pulses;

   --  The square root of the energy of X.
   function Loudness (X : Sub_Frame) return Word is
      --  The square root of 1 / 4 to 1 in steps of 1 / 64.
      Roots : constant Words (0 .. 48) :=
        [16_384, 16_888, 17_378, 17_854, 18_318, 18_770, 19_212, 19_644, 20_066, 20_480, 20_886, 21_283, 21_674,
         22_058, 22_435, 22_806, 23_170, 23_530, 23_884, 24_232, 24_576, 24_915, 25_249, 25_580, 25_905, 26_227,
         26_545, 26_859, 27_170, 27_477, 27_780, 28_081, 28_378, 28_672, 28_963, 29_251, 29_537, 29_819, 30_099,
         30_377, 30_652, 30_924, 31_194, 31_462, 31_727, 31_991, 32_252, 32_511, 32_767];
      Sum   : Long := 0;
      Up    : Natural;
      Index : Natural;
   begin
      for Item of X loop
         Sum := Plus (Sum, Item, Item);
      end loop;
      Sum := Shift_Long (Sum, -1);
      if Sum = 0 then
         return 0;
      end if;
      Up := 2 * (Room_Long (Sum) / 2);
      Sum := Shift_Long (Shift_Long (Sum, Up), -9);
      Index := High (Sum) - 16;
      Sum := Minus (As_High (Roots (Index)), Roots (Index) - Roots (Index + 1), Shift_Long (Sum, -1) mod 2 ** 15);
      return Low (Shift_Long (Shift_Long (Sum, -(Up / 2 + 15)), -2));
   end Loudness;

   --  Keep an excitation that was guessed as loud as those before it, in a noisy place.
   procedure Hold_Loudness (Row : in out Sub_Frame; Loud : Word; Levels : Words; Unvoiced : Word; Was_Bad : Boolean)
   is
      Average : Word := Median (Levels);
      Before  : constant Word :=
        Word'Min (Shift (Add (Levels (Levels'Last - 1), Levels (Levels'Last)), -1), Levels (Levels'Last));
      Limit   : Word;
      Up      : Natural;
      Factor  : Long;
   begin
      if Loud < Average and then Loud > 5 then
         Limit := Shift (Before, 2);
         if Unvoiced < 7 or else Was_Bad then
            Limit := Sub (Limit, Before);
         end if;
         Average := Word'Min (Average, Limit);
         Up := Room (Loud);
         Factor := Shift_Long (Product (Average, Quotient (16_383, Shift (Loud, Up))), Up - 20);
         Factor := Long'Min (Factor, 32_767);
         for X of Row loop
            X := Low (Shift_Long (Product (Low (Factor), X), -11));
         end loop;
      end if;
   end Hold_Loudness;

   --  Look whether the speaker is in a noisy place, and whether the voice is on.
   procedure Watch_Noise (Item : in out Speech_Memory; Speech : Words) is
      Sum         : Long := 0;
      Now         : Word;
      Floor       : Word;
      Most, Later : Word := Word'First;
      Limit       : Word;
      Is_Voiced   : Boolean;
   begin
      for X of Speech loop
         Sum := Plus (Sum, X, X);
      end loop;
      Now := High (Shift_Long (Sum, 2));
      Floor := Shift (Item.Energies'Reduce (Word'Min, Word'Last), 4);
      for K in Item.Energies'Range loop
         if K < 56 then
            Most := Word'Max (Most, Item.Energies (K));
         end if;
         if K >= 40 then
            Later := Word'Max (Later, Item.Energies (K));
         end if;
      end loop;
      Item.Noise_Frames :=
        (if Most > 20 and then Now < 17_578 and then Now > 20 and then (Now < Floor or else Later < 1_953)
         then Word'Min (Item.Noise_Frames + 1, 30)
         else 0);
      Item.In_Noise := Item.Noise_Frames > 1;
      Item.Energies (0 .. 58) := Item.Energies (1 .. 59);
      Item.Energies (59) := Now;
      Limit := (if Item.Noise_Frames > 15 then 16_383 elsif Item.Noise_Frames > 8 then 15_565 else 13_926);
      Is_Voiced :=
        Median (if Item.Noise_Frames > 20 then Item.Pitch_Gains else Item.Pitch_Gains (4 .. 8)) > Limit;
      Item.Unvoiced := (if Is_Voiced then 0 else Word'Min (Item.Unvoiced + 1, 10));
   end Watch_Noise;

   -------------------
   -- Comfort noise --
   -------------------

   --  The next Count bits of the generator of noise.
   procedure Next_Bits (Seed : in out Interfaces.Unsigned_32; Count : Positive; Bits : out Natural) is
      Bit : Interfaces.Unsigned_32;
   begin
      Bits := 0;
      for Unused in 1 .. Count loop
         Bits := 2 * Bits + Natural (Seed mod 2);
         Bit := (Seed xor Interfaces.Shift_Right (Seed, 28)) and 1;
         Seed := Interfaces.Shift_Right (Seed, 1) or Interfaces.Shift_Left (Bit, 30);
      end loop;
   end Next_Bits;

   --  How much the filter A makes louder, negative, in steps of 1 / 4096 of a doubling and halved.
   function Prediction_Gain (A : Predictor) return Word is
      Row, Next : Pair_Row := A (1 .. Order);
      Reflected : Pair_Row := [others => 0];
      Rest      : Word := Word'Last;
      Level     : Halves;
   begin
      Reduce : for I in reverse Row'Range loop
         if Clip (abs Row (I)) >= 4_096 then
            Reflected := [others => 0];
            exit Reduce;
         end if;
         Reflected (I) := Shift (Row (I), 3);
         declare
            Left   : constant Long := Sub_Long (Long'Last, Product (Reflected (I), Reflected (I)));
            Up     : constant Natural := Room_Long (Left);
            Factor : constant Word := Quotient (16_384, Rounded (Shift_Long (Left, Up)));
            Sum    : Long;
         begin
            for J in 0 .. I - 1 loop
               Sum :=
                 Shift_Down_Rounded
                   (Product (Factor, Rounded (Minus (As_High (Row (J)), Reflected (I), Row (I - J - 1)))), 15 - Up);
               if abs Long_Long_Integer (Sum) > 32_767 then
                  Reflected := [others => 0];
                  exit Reduce;
               end if;
               Next (J) := Low (Sum);
            end loop;
            Row (0 .. I - 1) := Next (0 .. I - 1);
         end;
      end loop Reduce;
      for X of Reflected loop
         Rest := Times (Rest, Sub (Word'Last, Times (X, X)));
      end loop;
      Level := Logarithm (Rest);
      return Shift (Sub (0, Add (Shift (Sub (Level.Upper, 15), 12), Shift (Level.Lower, -3))), -1);
   end Prediction_Gain;

   --  What the loudness of the noise is changed by, for the rate that the speech had.
   Adjustments : constant Words (0 .. 7) := [-1_023, -878, -732, -586, -440, -294, -148, 0];

   --  Take the noise from the last eight frames of speech.
   procedure Average_Noise (Noise : in out Comfort_Noise; Rate : Speech_Rate) is
      Scales : constant Pair_Row := [20_000, 20_000, 20_000, 20_000, 20_000, 18_000, 16_384, 8_192, 0, 0];
      Next   : constant Natural := (Noise.Latest + 1) mod 8;
      Row    : Pair_Row;
      Sum    : Long;
      Away   : Word;
   begin
      Noise.Adjustment := Adjustments (Rate);
      Noise.Frequencies (Next) := Noise.Frequencies (Noise.Latest);
      Noise.Loudnesses (Next) := Noise.Loudnesses (Noise.Latest);
      Noise.Loudness := 0;
      for X of Noise.Loudnesses loop
         Noise.Loudness := Add (Noise.Loudness, Shift (X, -3));
      end loop;
      Noise.Loudness := Sub (Noise.Loudness, Noise.Adjustment);
      for K in Row'Range loop
         Sum := 0;
         for X of Noise.Frequencies loop
            Sum := Sum + X (K);
         end loop;
         Row (K) := Low (Shift_Long (Sum, -3));
         for J in Noise.Frequencies'Range loop
            Away := Times (Sub (Noise.Frequencies (J) (K), Row (K)), Scales (K));
            declare
               Size : Word := Clip (abs Away);
            begin
               if Size > 655 then
                  Size := Word'Min (655 + (Size - 655) / 4, 1_310);
               end if;
               Noise.Deviations (J) (K) := (if Away < 0 then -Size else Size);
            end;
         end loop;
      end loop;
      Noise.Pairs := Cosines (Row);
   end Average_Noise;

   --  Take the noise from the frame that describes it.
   procedure Read_Noise (Item : in out State; Frame : Numbers) is
      Noise  : Comfort_Noise renames Item.Noise;
      Frames : constant Word := Word'Min (Noise.Since_Last, 32);
      Base   : constant Natural := Order * Frame.Item (0);
      Row    : Pair_Row :=
        Three
          (T.First_Three, Frame.Item (1), T.Middle_Three, Frame.Item (2), T.Last_Four, Frame.Item (3));
   begin
      Noise.Since_Last := 0;
      Noise.Period := (if Frames >= 2 then Quotient (1_024, Shift (Frames, 10)) else 2 ** 14);
      for K in Row'Range loop
         Row (K) := Add (Row (K), Add (T.Mean_Frequencies (K), T.Noise_Residuals (Base + K)));
      end loop;
      Keep_Apart (Row);
      Item.Speaking.Old_Frequency := Row;
      Item.Speaking.Old_Residual := [others => 0];
      Noise.Pairs := Cosines (Row);
      Noise.Loudness := (if Frame.Item (4) = 0 then Word'First else Sub (Shift (Frame.Item (4), 9), 5_120));
      if not Noise.Updated or else Noise.Shown = Speech then
         Noise.Old_Pairs := Noise.Pairs;
         Noise.Old_Loudness := Noise.Loudness;
      end if;
   end Read_Noise;

   --  Fill a frame with noise.
   --  @param Item The stream.
   --  @param Frame The numbers of the frame, where it describes the noise.
   --  @param Rate The rate that the speech had.
   --  @param Shown Whether the noise stays or fades.
   --  @param Speech Receives the samples.
   --  @param Filter Receives the filter of the whole frame.
   procedure Make_Noise
     (Item   : in out State;
      Frame  : Numbers;
      Rate   : Speech_Rate;
      Shown  : Reception;
      Speech : out Words;
      Filter : out Predictor)
   is
      Noise  : Comfort_Noise renames Item.Noise;
      Now    : Word;
      Level  : Long;
      Row    : Pair_Row;
      Varied : Pair_Row;
      Change : Word;
      Choice : Natural;
      Gain   : Word;
      Around : Predictor;
      Code   : Sub_Frame;
      Bits   : Natural;
      Unused : Boolean;
   begin
      if Noise.Averaged and then Noise.Described then
         Average_Noise (Noise, Rate);
      end if;
      if Noise.Described then
         Noise.Old_Pairs := Noise.Pairs;
         Noise.Old_Loudness := Noise.Loudness;
         if Noise.Valid then
            Read_Noise (Item, Frame);
         end if;
         Now := Word'Max (Word'Min (Sub (Shift (Noise.Loudness, -1), 9_000), 0), -14_436);
         Item.Code_Energies := [others => Now];
         Item.Code_Energies_12 := [others => Times (5_443, Now)];
      end if;
      Noise.Adjustment :=
        Add (Times (Noise.Adjustment, 29_491), Shift (Times (Shift (Adjustments (Rate), 5), 3_277), -5));

      --  Between the description before and the last one.
      Now := Shift (Word'Min (Times (Shift (Add (1, Noise.Since_Last), 10), Noise.Period), 1_024), 4);
      Level := Plus (Product (Now, Noise.Loudness), 16_384 - Now, Noise.Old_Loudness);
      for K in Row'Range loop
         Row (K) := Shift (Add (Times (Now, Noise.Pairs (K)), Times (16_384 - Now, Noise.Old_Pairs (K))), 1);
      end loop;

      --  The spectrum varies as it did in the last frames of speech, unless it had marked peaks.
      Change := Sub (4_096, Times (Sub (Noise.Mean_Gain, 2_457), 9_830));
      Change := Shift (Word'Max (Word'Min (Change, 4_096), 0), 3);
      Next_Bits (Noise.Seed, 3, Choice);
      Row := Frequencies (Row);
      for K in Row'Range loop
         Varied (K) := Add (Row (K), Times (Change, Noise.Deviations (Choice) (K)));
      end loop;
      Keep_Apart (Row);
      Keep_Apart (Varied);
      Item.Speaking.Old_Frequency := Row;
      Filter := To_Predictor (Cosines (Row));
      Around := To_Predictor (Cosines (Varied));

      Gain := Prediction_Gain (Filter);
      Noise.Mean_Gain := Add (Times (29_491, Noise.Mean_Gain), Times (3_277, Gain));
      Level := Add_Long (Shift_Long (Level, -10), 4 * 65_536);
      Level := Sub_Long (Level, Shift_Long (Gain, 4));
      Level := Add_Long (Level, Shift_Long (Noise.Adjustment, 5));
      Gain := Low (Power (High (Level), Low (Shift_Long (Sub_Long (Level, As_High (High (Level))), -1))));
      for Quarter in 0 .. 3 loop
         Code := [others => 0];
         for K in 0 .. 9 loop
            Next_Bits (Noise.Seed, 2, Choice);
            Next_Bits (Noise.Seed, 1, Bits);
            Code (10 * Choice + K) := Times (Gain, (if Bits = 1 then 4_096 else -4_096));
         end loop;
         declare
            From : constant Natural := Speech'First + Quarter * Sub_Samples;
         begin
            Synthesize (Around, Code, Item.Memory, Speech (From .. From + Sub_Samples - 1), Unused);
            Item.Memory := Speech (From + Sub_Samples - Order .. From + Sub_Samples - 1);
         end;
      end loop;
      Item.Speaking.Changing := 20;
      Item.Speaking.Steady := 0;

      if Shown = Fading then
         Noise.Period :=
           Quotient
             (1_024, Shift ((if Noise.Since_Last <= 0 then 8 else Word'Min (Noise.Since_Last, 32)), 10));
         Noise.Since_Last := 0;
         Noise.Old_Pairs := Noise.Pairs;
         Noise.Old_Loudness := Noise.Loudness;
         Noise.Loudness := Sub (Noise.Loudness, 256);
      end if;
      if Noise.Described and then (Noise.Valid or else Noise.Averaged) then
         Noise.Since_Last := 0;
         Noise.Updated := True;
      end if;
   end Make_Noise;

   --  Remember a frame of speech, from which noise may have to be made.
   procedure Keep_Speech (Noise : in out Comfort_Noise; Row : Pair_Row; Speech : Words) is
      Sum   : Long := 0;
      Level : Halves;
   begin
      for X of Speech loop
         Sum := Plus (Sum, X, X);
      end loop;
      Level := Logarithm (Sum);
      Noise.Latest := (Noise.Latest + 1) mod 8;
      Noise.Frequencies (Noise.Latest) := Row;
      Noise.Loudnesses (Noise.Latest) := Sub (Add (Shift (Level.Upper, 10), Shift (Level.Lower, -5)), 8_521);
   end Keep_Speech;

   --  What the listener gets for a frame of this class.
   procedure Receive (Noise : in out Comfort_Noise; Class : Frame_Class; Shown : out Reception) is
      Is_Noise : constant Boolean := Class in Noise_First | Noise_Update | Noise_Bad;
   begin
      if Is_Noise or else (Noise.Shown /= Speech and then Class in Nothing | Bad) then
         Shown :=
           (if Noise.Shown = Fading and then Class in Noise_Bad | Noise_First | Nothing then Fading
            else AMR_Narrowband.Noise);
         Noise.Since_Last := Add (Noise.Since_Last, 1);
         if Class /= Noise_Update and then Noise.Since_Last > 50 then
            Shown := Fading;
         end if;
      else
         Shown := Speech;
         Noise.Since_Last := 0;
      end if;
      if not Noise.Updated and then Class = Noise_Update then
         Noise.Elapsed := 0;
      end if;
      Noise.Elapsed := Add (Noise.Elapsed, 1);
      Noise.Averaged := False;
      if Is_Noise or else (Class = Nothing and then Shown /= Speech) then
         if Noise.Elapsed > 30 then
            Noise.Averaged := True;
            Noise.Elapsed := 0;
            Noise.Hangover := 0;
         elsif Noise.Hangover = 0 then
            Noise.Elapsed := 0;
         else
            Noise.Hangover := Noise.Hangover - 1;
         end if;
      else
         Noise.Hangover := 7;
      end if;
      if Shown /= Speech then
         Noise.Described := Is_Noise;
         Noise.Valid := Class = Noise_Update;
         if Class = Noise_Bad then
            Noise.Averaged := False;
         end if;
      end if;
   end Receive;

   ------------
   -- Speech --
   ------------

   --  Decode a quarter of a frame of speech.
   procedure Decode_Quarter
     (Item      : in out State;
      Frame     : in out Numbers;
      Rate      : Speech_Rate;
      Is_Bad    : Boolean;
      Quarter   : Natural;
      Joint     : in out Word;
      Filter    : Predictor;
      Before    : Pair_Row;
      Output    : out Sub_Frame)
   is
      Now        : Speech_Memory renames Item.Speaking;
      Is_Whole   : constant Boolean := Quarter = 0 or else (Quarter = 2 and then Rate not in Rate_475 | Rate_515);
      Is_Second  : constant Boolean := Quarter mod 2 = 1;
      Row        : Words (-Past .. Sub_Samples - 1) := Now.Excitation & Sub_Frame'(others => 0);
      Lag        : Integer;
      Sixths     : Integer;
      Code       : Sub_Frame;
      Sharp      : Word;
      Pitch      : Word;
      Gain       : Word;
      Heard_Gain : Word;
      Heard      : Sub_Frame;
      Strong     : Sub_Frame := [others => 0];
      Share      : Word;
      Up         : Positive;
      Loud       : Word;
      Clipped    : Boolean;
      Index      : Natural;

      --  A lost quarter in a noisy place, or the one after it, at the lowest rates.
      function Is_Lossy return Boolean is
        ((Is_Bad or else Now.Was_Bad) and then Now.In_Noise and then Rate in Lowest_Rate);

   begin
      Index := Take (Frame);
      Read_Lag (Now, Index, Rate, Is_Whole, Lag, Sixths);
      if Rate = Rate_122 then
         if Is_Bad or else (not Is_Whole and then Index >= 61) then
            Now.Sent_Lag := Lag;
            Lag := Now.Old_Lag;
            Sixths := 0;
         end if;
      else
         Now.Sent_Lag := Lag;
         if Is_Bad then
            if Now.Old_Lag < Longest then
               Now.Old_Lag := Now.Old_Lag + 1;
            end if;
            Lag :=
              (if Now.In_Noise and then Now.Unvoiced > 4 and then Rate in Lowest_Rate then Now.Sent_Lag
               else Now.Old_Lag);
            Sixths := 0;
         end if;
      end if;
      Repeat_Past (Row, Lag, Sixths);

      if Rate = Rate_122 then
         Index := Take (Frame);
         Pitch := (if Is_Bad then Concealed_Pitch (Now) else 4 * (T.Pitch_Gains (Index) / 4));
         Keep_Pitch (Now, Is_Bad, Pitch);
         Sharp := Shift (Pitch, 1);
      else
         Sharp := Shift (Now.Sharpness, 1);
      end if;
      Read_Pulses (Frame, Rate, Quarter, Code);
      for K in Lag .. Code'Last loop
         Code (K) := Add (Code (K), Times (Code (K - Lag), Sharp));
      end loop;

      case Rate is
         when Rate_122 =>
            Index := Take (Frame);

         when Rate_795 =>
            Index := Take (Frame);
            Pitch := (if Is_Bad then Concealed_Pitch (Now) else T.Pitch_Gains (Index));
            Keep_Pitch (Now, Is_Bad, Pitch);
            Index := Take (Frame);

         when others   =>
            if Rate /= Rate_475 or else not Is_Second then
               Joint := Take (Frame);
            end if;
            if Is_Bad then
               Pitch := Concealed_Pitch (Now);
            else
               Read_Gains (Item, Rate, Joint, Is_Second, Code, Pitch, Gain);
            end if;
      end case;
      if Is_Bad then
         Conceal_Code (Item, Gain);
      elsif Rate in Rate_795 | Rate_122 then
         Read_Code_Gain (Item, Rate, Index, Code, Gain);
      end if;
      if Rate not in Rate_795 | Rate_122 then
         Keep_Pitch (Now, Is_Bad, Pitch);
      end if;
      Keep_Code (Now, Is_Bad, Gain);

      Sharp := (if Rate = Rate_122 then Pitch else Word'Min (Pitch, Sharpest));
      if Rate = Rate_102 and then Now.Old_Lag > Sub_Samples + 5 then
         Sharp := Shift (Sharp, -2);
      end if;
      if Rate /= Rate_475 or else Is_Second then
         Now.Sharpness := Word'Min (Pitch, Sharpest);
      end if;
      Sharp := Shift (Sharp, 1);
      if Sharp > 16_384 then
         for K in Strong'Range loop
            Strong (K) :=
              Rounded
                (Shift_Long (Product (Times (Row (K), Sharp), Pitch), (if Rate = Rate_122 then -1 else 0)));
         end loop;
      end if;

      if not Is_Bad then
         Now.Pitch_Gains (0 .. 7) := Now.Pitch_Gains (1 .. 8);
         Now.Pitch_Gains (8) := Pitch;
      end if;
      if Is_Lossy then
         if Pitch > 12_288 then
            Pitch := (Pitch - 12_288) / 2 + 12_288;
         end if;
         Pitch := Word'Min (Pitch, 14_745);
      end if;
      Even_Out
        (Now, Item.Mean_Frequency, Rate, Gain, Between (Before, Now.Old_Frequency, Quarter + 1), Is_Bad, Heard_Gain);
      Share := (if Rate = Rate_122 then Shift (Pitch, -1) else Pitch);
      Up := (if Rate = Rate_122 then 2 else 1);
      Heard := Row (Heard'Range);
      for K in Heard'Range loop
         Row (K) := Rounded (Shift_Long (Plus (Product (Row (K), Share), Code (K), Gain), Up));
      end loop;
      Spread_Pulses
        (Now.Spread, Rate, Heard, Heard_Gain, Pitch, Code, Share, Up,
         Locked => Is_Bad and then Is_Lossy and then Now.Unvoiced > 3);
      Loud := Loudness (Heard);
      if Is_Lossy and then Now.Unvoiced > 5 and then Now.Damage < 4 then
         Hold_Loudness (Heard, Loud, Item.Levels, Now.Unvoiced, Now.Was_Bad);
      end if;
      if not (Now.In_Noise and then (Is_Bad or else Now.Was_Bad) and then Now.Damage < 4) then
         Item.Levels (0 .. 7) := Item.Levels (1 .. 8);
         Item.Levels (8) := Loud;
      end if;

      if Sharp > 16_384 then
         for K in Strong'Range loop
            Strong (K) := Add (Strong (K), Heard (K));
         end loop;
         declare
            Is_Silent : Boolean;
            Level     : constant Word := Matching_Gain (Heard, Strong, Is_Silent);
         begin
            if not Is_Silent then
               for X of Strong loop
                  X := High (Shift_Long (Product (X, Level), 3));
               end loop;
            end if;
         end;
         Synthesize (Filter, Strong, Item.Memory, Output, Clipped);
      else
         Synthesize (Filter, Heard, Item.Memory, Output, Clipped);
      end if;
      if Clipped then
         for X of Row loop
            X := Shift (X, -2);
         end loop;
         for X of Heard loop
            X := Shift (X, -2);
         end loop;
         Synthesize (Filter, Heard, Item.Memory, Output, Clipped);
      end if;
      Item.Memory := Output (Sub_Samples - Order .. Sub_Samples - 1);
      Now.Excitation := Row (Sub_Samples - Past .. Sub_Samples - 1);
      Now.Old_Lag := Lag;
   end Decode_Quarter;

   --  Decode a frame of speech.
   procedure Decode_Speech
     (Item    : in out State;
      Frame   : in out Numbers;
      Rate    : Speech_Rate;
      Is_Bad  : Boolean;
      Speech  : out Words;
      Filters : out Predictors)
   is
      Now    : Speech_Memory renames Item.Speaking;
      Before : constant Pair_Row := Now.Old_Frequency;
      Middle : Pair_Row;
      Pairs  : Pair_Row;
      Joint  : Word := 0;
   begin
      Now.Damage :=
        (if Is_Bad then Natural'Min (Now.Damage + 1, 6) elsif Now.Damage = 6 then 5 else 0);
      if Item.Noise.Shown /= AMR_Narrowband.Speech then
         Now.Damage := 5;
         Now.Was_Bad := Item.Noise.Shown = Fading;
      end if;
      Read_Pairs (Now, Frame, Rate, Is_Bad, Middle, Pairs);
      Filters := To_Predictors (Item.Old_Pairs, Middle, Pairs, Rate);
      Item.Old_Pairs := Pairs;
      for Quarter in 0 .. 3 loop
         declare
            From : constant Natural := Speech'First + Quarter * Sub_Samples;
         begin
            Decode_Quarter
              (Item, Frame, Rate, Is_Bad, Quarter, Joint, Filters (Quarter), Before,
               Speech (From .. From + Sub_Samples - 1));
         end;
      end loop;
      Watch_Noise (Now, Speech);
      Keep_Speech (Item.Noise, Now.Old_Frequency, Speech);
      Now.Was_Bad := Is_Bad;
   end Decode_Speech;

   --  Move the mean frequencies towards those of the frame.
   procedure Keep_Mean (Item : in out State) is
   begin
      for K in Pair_Row'Range loop
         Item.Mean_Frequency (K) :=
           Rounded
             (Plus
                (Minus (As_High (Item.Mean_Frequency (K)), 5_243, Item.Mean_Frequency (K)),
                 5_243, Item.Speaking.Old_Frequency (K)));
      end loop;
   end Keep_Mean;

   ----------------
   -- After that --
   ----------------

   --  Bring out the peaks of the spectrum, where noise is masked (TS 26.090, 6.2.1).
   procedure Bring_Out (Item : in out State; Rate : Speech_Rate; Filters : Predictors; Speech : in out Words) is
      Upper_12 : constant Pair_Row := [22_938, 16_057, 11_240, 7_868, 5_508, 3_856, 2_699, 1_889, 1_322, 925];
      Upper    : constant Pair_Row := [18_022, 9_912, 5_451, 2_998, 1_649, 907, 499, 274, 151, 83];
      Lower_12 : constant Pair_Row := [24_576, 18_432, 13_824, 10_368, 7_776, 5_832, 4_374, 3_281, 2_461, 1_846];

      --  A with its peaks made broader.
      function Broader (A : Predictor; By : Pair_Row) return Predictor is
        [for K in A'Range => (if K = 0 then A (0) else Rounded (Product (A (K), By (K - 1))))];

      Is_High : constant Boolean := Rate in Rate_102 | Rate_122;
      Input   : constant Words (0 .. Order + Speech'Length - 1) := Item.Filter_Input & Speech;
      Above   : Predictor;
      Below   : Predictor;
      Impulse : Words (0 .. 21);
      Row     : Sub_Frame;
      Sum     : Long;
      Loud    : Word;
      Tilt    : Word;
      Last    : Word;
      Gain    : Word;
      Step    : Word;
      Silent  : Boolean;
      Unused  : Boolean;
      From    : Natural;
   begin
      for Quarter in 0 .. 3 loop
         From := Quarter * Sub_Samples;
         Above := Broader (Filters (Quarter), (if Is_High then Upper_12 else Upper));
         Below := Broader (Filters (Quarter), (if Is_High then Lower_12 else Upper_12));
         Remove_Prediction (Above, Input (From .. From + Order + Sub_Samples - 1), Row);

         --  Take back the slope that the filter gives the spectrum.
         Impulse := Above & Words'(11 .. 21 => 0);
         Synthesize (Below, Words'(Impulse), [others => 0], Impulse, Unused);
         Sum := 0;
         for X of Impulse loop
            Sum := Plus (Sum, X, X);
         end loop;
         Loud := High (Sum);
         Sum := 0;
         for K in 0 .. 20 loop
            Sum := Plus (Sum, Impulse (K), Impulse (K + 1));
         end loop;
         Tilt := High (Sum);
         Tilt := (if Tilt <= 0 then 0 else Quotient (Times (Tilt, 26_214), Loud));
         Last := Row (Row'Last);
         for K in reverse Row'Range loop
            Row (K) := Sub (Row (K), Times (Tilt, (if K = 0 then Item.Emphasis else Row (K - 1))));
         end loop;
         Item.Emphasis := Last;
         Synthesize (Below, Sub_Frame'(Row), Item.Filter_Output, Row, Unused);
         Item.Filter_Output := Row (Sub_Samples - Order .. Sub_Samples - 1);

         --  And keep it as loud as it was.
         Step := Matching_Gain (Input (From + Order .. From + Order + Sub_Samples - 1), Row, Silent);
         if Silent then
            Item.Filter_Gain := 0;
         else
            Step := Times (Step, 32_767 - 29_491);
            Gain := Item.Filter_Gain;
            for X of Row loop
               Gain := Add (Times (Gain, 29_491), Step);
               X := High (Shift_Long (Product (X, Gain), 3));
            end loop;
            Item.Filter_Gain := Gain;
         end if;
         Speech (Speech'First + From .. Speech'First + From + Sub_Samples - 1) := Row;
      end loop;
      Item.Filter_Input := Input (Speech'Length .. Speech'Length + Order - 1);
   end Bring_Out;

   --  Take out what lies below 60 Hz, and double the samples, of which 13 bits remain.
   procedure Finish (Item : in out State; Speech : in out Words) is
      Before : Word;
      Sum    : Long;
   begin
      for X of Speech loop
         Before := Item.In_2;
         Item.In_2 := Item.In_1;
         Item.In_1 := X;
         Sum := Add_Long (Times_Long (Item.Pass_1, 15_836), Times_Long (Item.Pass_2, -7_667));
         Sum := Plus (Plus (Plus (Sum, X, 7_699), Item.In_2, -15_398), Before, 7_699);
         Sum := Shift_Long (Sum, 2);
         X := 8 * Shift (Rounded (Shift_Long (Sum, 1)), -3);
         Item.Pass_2 := Item.Pass_1;
         Item.Pass_1 := Split (Sum);
      end loop;
   end Finish;

   -----------
   -- Start --
   -----------

   procedure Start (Item : out State) is
      Fresh : State;
   begin
      Item := Fresh;
   end Start;

   ------------
   -- Decode --
   ------------

   procedure Decode
     (Item   : in out State;
      Kind   : Frame_Kind;
      Intact : Boolean;
      Data   : Byte_Array;
      Output : out Words)
   is
      Class   : Frame_Class;
      Frame   : Numbers;
      Homing  : Boolean := False;
      Shown   : Reception;
      Filters : Predictors;
      Last    : Natural;
   begin
      case Kind is
         when Speech_Rate =>
            Class := (if Intact then Good else Bad);
            Frame := Read (Kind, Data);
            Item.Rate := Kind;

         when Noise_Kind  =>
            Frame := Read (Kind, Data);
            Last := Natural (Data (Data'Last));
            Class :=
              (if not Intact then Noise_Bad elsif Last / 16 mod 2 = 1 then Noise_Update else Noise_First);
            Item.Rate := 4 * (Last / 2 mod 2) + 2 * (Last / 4 mod 2) + Last / 8 mod 2;

         when others      =>
            Class := Nothing;
      end case;

      if Kind in Speech_Rate and then Item.At_Start then
         Homing := Is_Homing (Frame, Kind, First_Part (Kind));
      end if;
      if Homing then
         Output := [others => 8];
      else
         Receive (Item.Noise, Class, Shown);
         if Shown /= Speech then
            Item.Speaking := (others => <>);
            Make_Noise (Item, Frame, Item.Rate, Shown, Output, Filters (0));
            Filters := [others => Filters (0)];
            Item.Old_Pairs := Cosines (Item.Speaking.Old_Frequency);
         else
            if Class = Nothing then
               for K in 0 .. Number_Count (Item.Rate) - 1 loop
                  if K = 0 then
                     Next_Random (Item.Speaking.Seed);
                     Last := Item.Speaking.Seed mod 128;
                  end if;
                  Frame.Item (K) :=
                    T.Replacements (Last + K) mod 2 ** T.Widths (Number_Start (Item.Rate) + K);
               end loop;
            end if;
            Decode_Speech (Item, Frame, Item.Rate, Class /= Good, Output, Filters);
         end if;
         Keep_Mean (Item);
         Item.Noise.Shown := Shown;
         Bring_Out (Item, Item.Rate, Filters, Output);
         Finish (Item, Output);
      end if;

      if Kind in Speech_Rate and then not Item.At_Start then
         Homing := Is_Homing (Frame, Kind, Number_Count (Kind));
      end if;
      if Homing then
         Start (Item);
      end if;
      Item.At_Start := Homing;
   end Decode;

end Audiolib.Internal.AMR_Narrowband;
