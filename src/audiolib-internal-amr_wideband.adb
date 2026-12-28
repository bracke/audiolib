with Audiolib.Internal.AMR_Wideband_Tables;

package body Audiolib.Internal.AMR_Wideband is

   package T renames Audiolib.Internal.AMR_Wideband_Tables;
   use type Byte_Offset;

   Sub_Samples  : constant := 64;                  --  of a quarter of a frame, at 12.8 kHz
   High_Samples : constant := 80;                  --  and at 16 kHz
   Shortest     : constant := 34;                  --  lag of the pitch
   Longest      : constant := 231;
   Least_Gap    : constant := 128;                 --  between two frequencies: 50 Hz
   Most_Bits    : constant := 477;

   --  Where the order of a rate starts in T.Bit_Order, and how many bits it has.
   Order_Start : constant array (0 .. 8) of Natural := [0, 132, 309, 562, 847, 1_164, 1_529, 1_926, 2_387];
   Bit_Count   : constant array (0 .. 9) of Natural := [132, 177, 253, 285, 317, 365, 397, 461, 477, 35];

   --  How many bits of a frame its first quarter ends at.
   First_Part  : constant array (0 .. 8) of Natural := [63, 81, 100, 108, 116, 128, 136, 152, 156];

   --  How far the new prediction counts in each quarter of a frame.
   New_Share   : constant Words (0 .. 3) := [14_746, 26_214, 31_457, 32_767];

   subtype Sub_Frame is Words (0 .. Sub_Samples - 1);
   subtype High_Frame is Words (0 .. High_Samples - 1);
   subtype Predictor is Words (0 .. Order);
   type Longs is array (Natural range <>) of Long;

   type Frame_Class is (Good, Lost, Bad, Noise_First, Noise_Update, Noise_Bad, Nothing);

   ---------------------
   -- Bits of a frame --
   ---------------------

   type Bit_Row is array (0 .. Most_Bits - 1) of Natural range 0 .. 1;

   type Frame_Bits is record
      Bit  : Bit_Row := [others => 0];
      Next : Natural := 0;
   end record;

   --  Put the bits of a frame in the order in which they are read.
   function Sorted (Kind : Frame_Kind; Data : Byte_Array) return Frame_Bits is
      Result : Frame_Bits;
   begin
      if Kind <= 9 then
         for K in 0 .. Bit_Count (Kind) - 1 loop
            Result.Bit (if Kind = 9 then K else T.Bit_Order (Order_Start (Kind) + K)) :=
              Natural (Data (Data'First + Byte_Offset (K / 8))) / 2 ** (7 - K mod 8) mod 2;
         end loop;
      end if;
      return Result;
   end Sorted;

   --  The next Count bits as a number.
   function Take (Bits : in out Frame_Bits; Count : Positive) return Natural is
      Result : Natural := 0;
   begin
      for K in 1 .. Count loop
         Result := Result * 2 + (if Bits.Next < Most_Bits then Bits.Bit (Bits.Next) else 0);
         Bits.Next := Bits.Next + 1;
      end loop;
      return Result;
   end Take;

   --  Whether the first Count bits are those of the frame that puts a decoder back to its start (TS 26.173, 7).
   function Is_Homing (Bits : Frame_Bits; Rate : Natural; Count : Positive) return Boolean is
      --  At the highest rate the gains of the upper band do not count.
      function Counts (K : Natural) return Boolean is
        (Rate < 8
         or else (case K / 15 is
                     when 10     => K mod 15 not in 2 .. 5,
                     when 17     => K mod 15 not in 2 .. 6,
                     when 24     => K mod 15 not in 7 .. 10,
                     when others => K < 473));
      Limit : constant Natural := (if Rate = 8 then Most_Bits else Count);
   begin
      return
        (for all K in 0 .. Limit - 1 =>
           not Counts (K) or else Bits.Bit (K) = T.Homing (Rate * 32 + K / 15) / 2 ** (14 - K mod 15) mod 2);
   end Is_Homing;

   -----------------
   -- Frequencies --
   -----------------

   --  Keep the frequencies in order and apart.
   procedure Keep_Apart (Row : in out Pair_Row) is
      Least : Word := Least_Gap;
   begin
      for K in 0 .. Order - 2 loop
         Row (K) := Word'Max (Row (K), Least);
         Least := Add (Row (K), Least_Gap);
      end loop;
   end Keep_Apart;

   --  Add a row of a table of vectors to Row, from First.
   procedure Add_Vector (Row : in out Pair_Row; First : Natural; Table : Words; Size, Index : Natural) is
   begin
      for K in 0 .. Size - 1 loop
         Row (First + K) := Add (Row (First + K), Table (Index * Size + K));
      end loop;
   end Add_Vector;

   Carry : constant := 10_923;   --  how much of the last frame's residual is expected again

   procedure Read_Frequencies
     (Item : in out State; Bits : in out Frame_Bits; Rate : Natural; Is_Bad : Boolean; Row : out Pair_Row)
   is
      Low    : constant Natural := Take (Bits, 8);
      High   : constant Natural := Take (Bits, 8);
      Middle : Pair_Row;
      Kept   : Word;
      Sum    : Long;
   begin
      Row := [others => 0];
      if not Is_Bad then
         Add_Vector (Row, 0, T.Stage_1_Low, 9, Low);
         Add_Vector (Row, 9, T.Stage_1_High, 7, High);
         if Rate = 0 then
            Add_Vector (Row, 0, T.Short_2_A, 5, Take (Bits, 7));
            Add_Vector (Row, 5, T.Short_2_B, 4, Take (Bits, 7));
            Add_Vector (Row, 9, T.Short_2_C, 7, Take (Bits, 6));
         else
            Add_Vector (Row, 0, T.Stage_2_A, 3, Take (Bits, 6));
            Add_Vector (Row, 3, T.Stage_2_B, 3, Take (Bits, 7));
            Add_Vector (Row, 6, T.Stage_2_C, 3, Take (Bits, 7));
            Add_Vector (Row, 9, T.Stage_2_D, 3, Take (Bits, 5));
            Add_Vector (Row, 12, T.Stage_2_E, 4, Take (Bits, 5));
         end if;
         for K in Row'Range loop
            Kept := Row (K);
            Row (K) := Add (Add (Kept, T.Mean_Pairs (K)), Times (Carry, Item.Old_Residual (K)));
            Item.Old_Residual (K) := Kept;
         end loop;
         Item.Frequencies (1 .. 2) := Item.Frequencies (0 .. 1);
         Item.Frequencies (0) := Row;
      else
         Bits.Next := Bits.Next + (if Rate = 0 then 20 else 30);
         for K in Row'Range loop
            Sum := Product (T.Mean_Pairs (K), 8_192);
            for Old of Item.Frequencies loop
               Sum := Plus (Sum, Old (K), 8_192);
            end loop;
            Middle (K) := Rounded (Sum);
            Row (K) := Add (Times (29_491, Item.Old_Frequency (K)), Times (32_768 - 29_491, Middle (K)));
            Item.Old_Residual (K) :=
              Shift (Sub (Row (K), Add (Middle (K), Times (Item.Old_Residual (K), Carry))), -1);
         end loop;
      end if;
      Keep_Apart (Row);
   end Read_Frequencies;

   --  Frequencies to their cosines.
   function To_Pairs (Frequency : Words) return Words is
      Result : Words := Frequency;
      Index  : Natural;
   begin
      Result (Result'Last) := Shift (Result (Result'Last), 1);
      for Value of Result loop
         Index := Integer'Max (0, Integer'Min (127, Shift (Value, -7)));
         Value :=
           Add (T.Cosines (Index),
                Low (Shift_Long (Product (Sub (T.Cosines (Index + 1), T.Cosines (Index)), Value mod 128), -8)));
      end loop;
      return Result;
   end To_Pairs;

   --  Multiply the factors that every other cosine from First on gives.
   procedure Expand (Pairs : Words; First : Natural; Result : out Longs; Unit : Word) is
      Value : Word;
   begin
      Result := [others => 0];
      Result (0) := Product (4_096, Unit);
      Result (1) := Product (Pairs (First), -Unit / 4);
      for K in 2 .. Result'Last loop
         Value := Pairs (First + 2 * (K - 1));
         Result (K) := Result (K - 2);
         for J in reverse 2 .. K loop
            Result (J) :=
              Add_Long
                (Sub_Long (Result (J), Shift_Long (Times_Long (Split (Result (J - 1)), Value), 1)), Result (J - 2));
         end loop;
         Result (1) := Minus (Result (1), Value, Unit / 4);
      end loop;
   end Expand;

   --  The predictor that the cosines describe, of the order Pairs'Length. Where Fitted, it is scaled down when a
   --  coefficient does not fit; its first one tells by how much.
   function To_Predictor (Pairs : Words; Fitted : Boolean) return Words is
      Size    : constant Positive := Pairs'Length;
      Half    : constant Positive := Size / 2;
      Last    : constant Word := Pairs (Pairs'Last);
      Unit    : constant Word := (if Half > 8 then 256 else 1_024);
      Even    : Longs (0 .. Half);
      Odd     : Longs (0 .. Half - 1);
      Result  : Words (0 .. Size);
      Biggest : Long := 1;
      Down    : Natural := 0;
   begin
      Expand (Pairs, 0, Even, Unit);
      Expand (Pairs, 1, Odd, Unit);
      if Half > 8 then
         for Value of Even loop
            Value := Shift_Long (Value, 2);
         end loop;
         for Value of Odd loop
            Value := Shift_Long (Value, 2);
         end loop;
      end if;
      for K in reverse 2 .. Half - 1 loop
         Odd (K) := Sub_Long (Odd (K), Odd (K - 2));
      end loop;
      for K in 0 .. Half - 1 loop
         Even (K) := Add_Long (Even (K), Times_Long (Split (Even (K)), Last));
         Odd (K) := Sub_Long (Odd (K), Times_Long (Split (Odd (K)), Last));
      end loop;
      if Fitted then
         for K in 1 .. Half - 1 loop
            Biggest := Long'Max (Biggest, abs Long'Max (-Long'Last, Add_Long (Even (K), Odd (K))));
            Biggest := Long'Max (Biggest, abs Long'Max (-Long'Last, Sub_Long (Even (K), Odd (K))));
         end loop;
         Down := Integer'Max (0, 4 - Room_Long (Biggest));
      end if;
      Result (0) := 4_096 / 2 ** Down;
      for K in 1 .. Half - 1 loop
         Result (K) := Low (Shift_Down_Rounded (Add_Long (Even (K), Odd (K)), 12 + Down));
         Result (Size - K) := Low (Shift_Down_Rounded (Sub_Long (Even (K), Odd (K)), 12 + Down));
      end loop;
      Result (Half) :=
        Low (Shift_Down_Rounded (Add_Long (Even (Half), Times_Long (Split (Even (Half)), Last)), 12 + Down));
      Result (Size) := Shift_Down_Rounded (Last, 3 + Down);
      return Result;
   end To_Predictor;

   --  Old and Recent mixed for a quarter of a frame.
   function Between (Old, Recent : Pair_Row; Quarter : Natural) return Pair_Row is
      Share : constant Word := New_Share (Quarter);
   begin
      return [for K in Pair_Row'Range =>
                Rounded (Plus (Product (Old (K), 32_767 - Share), Recent (K), Share))];
   end Between;

   --  Guess the frequencies of the band above 6.4 kHz from those below, for a predictor at 16 kHz.
   function Extended (Frequency : Pair_Row) return Words is
      Result : Words (0 .. High_Order - 1) := [others => 0];
      Gaps   : Words (0 .. Order - 3);
      Likes  : Longs (0 .. 2) := [others => 0];
      Mean   : Word;
      Sum    : Long := 0;
      Up     : Integer;
      Lag    : Positive;
      Reach  : Word;
      Now    : Word;
      Up_Now : Integer;
      Factor : Word;
   begin
      Result (0 .. Order - 2) := Frequency (0 .. Order - 2);
      Result (High_Order - 1) := Frequency (Order - 1);
      for K in Gaps'Range loop
         Gaps (K) := Sub (Result (K + 1), Result (K));
      end loop;
      for K in 2 .. Gaps'Last loop
         Sum := Plus (Sum, Gaps (K), 2_731);
      end loop;
      Mean := Rounded (Sum);
      Reach := 0;
      for Gap of Gaps loop
         Reach := Word'Max (Reach, Gap);
      end loop;
      Up := Room (Reach);
      for Gap of Gaps loop
         Gap := Shift (Gap, Up);
      end loop;
      Mean := Shift (Mean, Up);
      --  The lag at which the gaps resemble themselves most.
      for L in Likes'Range loop
         for K in 7 .. Gaps'Last loop
            declare
               Pair : constant Halves := Split (Product (Sub (Gaps (K), Mean), Sub (Gaps (K - 2 - L), Mean)));
            begin
               Likes (L) := Add_Long (Likes (L), Times_Long (Pair, Pair));
            end;
         end loop;
      end loop;
      Lag := (if Likes (0) > Likes (1) then 1 else 2);
      if Likes (2) > Likes (Lag - 1) then
         Lag := 3;
      end if;
      for K in Order - 1 .. High_Order - 2 loop
         Result (K) := Add (Result (K - 1), Sub (Result (K - 1 - Lag), Result (K - 2 - Lag)));
      end loop;
      --  Stretch what was guessed to where the band ends.
      Now := Add (Times (Sub (Result (2), Add (Result (4), Result (3))), 5_461), 20_390);
      Now := Sub (Word'Min (Now, 19_456), Result (Order - 2));
      Reach := Sub (Result (High_Order - 2), Result (Order - 2));
      Up := Room (Reach);
      Up_Now := Room (Now) - 1;
      Factor := Quotient (Shift (Now, Up_Now), Shift (Reach, Up));
      Up := Up - Up_Now;
      for K in Order - 1 .. High_Order - 2 loop
         Gaps (K - (Order - 1)) := Shift (Times (Sub (Result (K), Result (K - 1)), Factor), Up);
      end loop;
      for K in 1 .. High_Order - 1 - Order loop
         if Sub (Add (Gaps (K), Gaps (K - 1)), 1_280) < 0 then
            if Gaps (K) > Gaps (K - 1) then
               Gaps (K - 1) := Sub (1_280, Gaps (K));
            else
               Gaps (K) := Sub (1_280, Gaps (K - 1));
            end if;
         end if;
      end loop;
      for K in Order - 1 .. High_Order - 2 loop
         Result (K) := Add (Result (K - 1), Gaps (K - (Order - 1)));
      end loop;
      for K in 0 .. High_Order - 2 loop
         Result (K) := Times (Result (K), 26_214);
      end loop;
      return To_Pairs (Result);
   end Extended;

   --  A predictor with its resonances damped by Factor.
   function Damped (Filter : Words; Factor : Word) return Words is
      Result : Words := Filter;
      Now    : Word := Factor;
   begin
      for K in 1 .. Filter'Last loop
         Result (K) := Rounded (Product (Filter (K), Now));
         Now := Rounded (Product (Now, Factor));
      end loop;
      return Result;
   end Damped;

   ------------
   -- Pulses --
   ------------

   --  Pulse positions of one track; 16 is added to a negative one.
   type Pulses is array (0 .. 5) of Natural range 0 .. 31;

   --  The bits From .. From + Count - 1 of Index.
   function Part (Index, From, Count : Natural) return Natural is (Index / 2 ** From mod 2 ** Count);

   --  Read Count pulses from the lowest bits of Index (TS 26.190, 5.8.2).
   --  @param Index The bits.
   --  @param Width The bits of a position.
   --  @param First Added to every position.
   --  @param Count How many.
   --  @param Into Receives them from Place on.
   --  @param Place Where the next one goes; moved on.
   procedure Read_Pulses
     (Index : Natural; Width, First : Natural; Count : Positive; Into : in out Pulses; Place : in out Natural)
   is
      Half   : constant Natural := 2 ** (Width - 1);
      Spread : Natural;

      procedure Put (Position : Natural; Negative : Boolean) is
      begin
         Into (Place) := Position + (if Negative then 16 else 0);
         Place := Place + 1;
      end Put;

      --  Four pulses, of which at least two lie in the same half.
      procedure Four_Close (Within, Base : Natural) is
      begin
         Read_Pulses
           (Part (Index, 0, 2 * Within - 1), Within - 1,
            Base + Part (Index, 2 * Within - 1, 1) * 2 ** (Within - 1), 2, Into, Place);
         Read_Pulses (Part (Index, 2 * Within, 2 * Within + 1), Within, Base, 2, Into, Place);
      end Four_Close;
   begin
      case Count is
         when 1 =>
            Put (First + Part (Index, 0, Width), Part (Index, Width, 1) = 1);
         when 2 =>
            declare
               One      : constant Natural := Part (Index, Width, Width);
               Other    : constant Natural := Part (Index, 0, Width);
               Negative : constant Boolean := Part (Index, 2 * Width, 1) = 1;
            begin
               --  Their order says whether the signs differ.
               Put (First + One, Negative);
               Put (First + Other, (if Other < One then not Negative else Negative));
            end;
         when 3 =>
            Read_Pulses
              (Part (Index, 0, 2 * Width - 1), Width - 1, First + Part (Index, 2 * Width - 1, 1) * Half, 2,
               Into, Place);
            Read_Pulses (Part (Index, 2 * Width, Width + 1), Width, First, 1, Into, Place);
         when 4 =>
            case Part (Index, 4 * Width - 2, 2) is
               when 0 =>
                  Four_Close (Width - 1, First + Part (Index, 4 * Width - 3, 1) * Half);
               when 1 =>
                  Read_Pulses (Index / 2 ** (3 * Width - 2), Width - 1, First, 1, Into, Place);
                  Read_Pulses (Index, Width - 1, First + Half, 3, Into, Place);
               when 2 =>
                  Read_Pulses (Index / 2 ** (2 * Width - 1), Width - 1, First, 2, Into, Place);
                  Read_Pulses (Index, Width - 1, First + Half, 2, Into, Place);
               when others =>
                  Read_Pulses (Index / 2 ** Width, Width - 1, First, 3, Into, Place);
                  Read_Pulses (Index, Width - 1, First + Half, 1, Into, Place);
            end case;
         when 5 =>
            Read_Pulses
              (Index / 2 ** (2 * Width + 1), Width - 1, First + Part (Index, 5 * Width - 1, 1) * Half, 3, Into, Place);
            Read_Pulses (Index, Width, First, 2, Into, Place);
         when others =>
            Spread := Part (Index, 6 * Width - 5, 1) * Half;
            case Part (Index, 6 * Width - 4, 2) is
               when 0 =>
                  Read_Pulses (Index / 2 ** Width, Width - 1, First + Spread, 5, Into, Place);
                  Read_Pulses (Index, Width - 1, First + Spread, 1, Into, Place);
               when 1 =>
                  Read_Pulses (Index / 2 ** Width, Width - 1, First + Spread, 5, Into, Place);
                  Read_Pulses (Index, Width - 1, First + Half - Spread, 1, Into, Place);
               when 2 =>
                  Read_Pulses (Index / 2 ** (2 * Width - 1), Width - 1, First + Spread, 4, Into, Place);
                  Read_Pulses (Index, Width - 1, First + Half - Spread, 2, Into, Place);
               when others =>
                  Read_Pulses (Index / 2 ** (3 * Width - 2), Width - 1, First, 3, Into, Place);
                  Read_Pulses (Index, Width - 1, First + Half, 3, Into, Place);
            end case;
      end case;
   end Read_Pulses;

   --  Read the pulses of a quarter of a frame.
   procedure Read_Code (Bits : in out Frame_Bits; Rate : Natural; Code : out Sub_Frame) is

      procedure Put_Track (Index : Natural; Count : Positive; Track : Natural) is
         Found : Pulses := [others => 0];
         Place : Natural := 0;
         Where_To : Natural;
      begin
         Read_Pulses (Index, 4, 0, Count, Found, Place);
         for K in 0 .. Count - 1 loop
            Where_To := Found (K) mod 16 * 4 + Track;
            Code (Where_To) := Code (Where_To) + (if Found (K) < 16 then 512 else -512);
         end loop;
      end Put_Track;

      Upper : array (0 .. 3) of Natural;
      Index : Natural;
   begin
      Code := [others => 0];
      case Rate is
         when 0 =>
            Index := Take (Bits, 12);
            Code (Part (Index, 6, 5) * 2) := (if Part (Index, 11, 1) = 0 then 512 else -512);
            Code (Part (Index, 0, 5) * 2 + 1) := (if Part (Index, 5, 1) = 0 then 512 else -512);
         when 1 =>
            for Track in 0 .. 3 loop
               Put_Track (Take (Bits, 5), 1, Track);
            end loop;
         when 2 =>
            for Track in 0 .. 3 loop
               Put_Track (Take (Bits, 9), 2, Track);
            end loop;
         when 3 =>
            for Track in 0 .. 1 loop
               Put_Track (Take (Bits, 13), 3, Track);
            end loop;
            for Track in 2 .. 3 loop
               Put_Track (Take (Bits, 9), 2, Track);
            end loop;
         when 4 =>
            for Track in 0 .. 3 loop
               Put_Track (Take (Bits, 13), 3, Track);
            end loop;
         when 5 =>
            for Value of Upper loop
               Value := Take (Bits, 2);
            end loop;
            for Track in 0 .. 3 loop
               Put_Track (Upper (Track) * 2 ** 14 + Take (Bits, 14), 4, Track);
            end loop;
         when 6 =>
            for Track in 0 .. 3 loop
               Upper (Track) := Take (Bits, (if Track < 2 then 10 else 2));
            end loop;
            for Track in 0 .. 1 loop
               Put_Track (Upper (Track) * 2 ** 10 + Take (Bits, 10), 5, Track);
            end loop;
            for Track in 2 .. 3 loop
               Put_Track (Upper (Track) * 2 ** 14 + Take (Bits, 14), 4, Track);
            end loop;
         when others =>
            for Value of Upper loop
               Value := Take (Bits, 11);
            end loop;
            for Track in 0 .. 3 loop
               Put_Track (Upper (Track) * 2 ** 11 + Take (Bits, 11), 6, Track);
            end loop;
      end case;
   end Read_Code;

   -----------
   -- Pitch --
   -----------

   --  The past excitation Lag samples and Quarters quarters of one ago.
   procedure Predict_Pitch (Excitation : in out Words; First, Lag : Integer; Quarters : Integer) is
      Phase : constant Natural := (-Quarters) mod 4;
      From  : Integer := First - Lag - (if Quarters > 0 then 1 else 0) - 15;
      Sum   : Long;
   begin
      for K in First .. First + Sub_Samples loop
         Sum := 0;
         for J in 0 .. 31 loop
            Sum := Plus (Sum, Excitation (From + J), T.Pitch_Filter (3 - Phase + 4 * J));
         end loop;
         Excitation (K) := Rounded (Shift_Long (Sum, 1));
         From := From + 1;
      end loop;
   end Predict_Pitch;

   function Smallest (Row : Words) return Word is
     (Row'Reduce (Word'Min, Word'Last));

   function Largest (Row : Words) return Word is
     (Row'Reduce (Word'Max, Word'First));

   function In_Order (Row : Words) return Words is
      Result : Words := Row;
      Kept   : Word;
   begin
      for K in Result'First + 1 .. Result'Last loop
         for J in reverse Result'First + 1 .. K loop
            exit when Result (J - 1) <= Result (J);
            Kept := Result (J);
            Result (J) := Result (J - 1);
            Result (J - 1) := Kept;
         end loop;
      end loop;
      return Result;
   end In_Order;

   function Median (Row : Words) return Word is (In_Order (Row) (Row'First + 2));

   --  Choose a lag where the received one cannot be trusted (TS 26.191).
   procedure Conceal_Lag (Item : in out State; Lag : in out Word; Unusable : Boolean) is
      Gains  : Words renames Item.Gains.Sound_Pitch;
      Lags   : Words renames Item.Lags;
      Low    : constant Word := Smallest (Lags);
      High   : constant Word := Largest (Lags);
      Weak   : constant Word := Smallest (Gains);
      Voiced : constant Boolean := Gains (4) > 8_192 and then Gains (3) > 8_192;
      Steady : constant Boolean := High - Low < 10;

      function Guess return Word is
         Row  : constant Words := In_Order (Lags);
         Wide : constant Word := Word'Min (40, Row (4) - Row (2));
      begin
         Next_Random (Item.Lag_Seed);
         return Add (Times (Row (2) + Row (3) + Row (4), 10_923), Times (Wide / 2, Item.Lag_Seed));
      end Guess;

      Middle : Word;
   begin
      if not Unusable then
         Middle := Times (Lags'Reduce ("+", 0), 6_554);
         if (Steady and then Lag > Low - 5 and then Lag - High < 5)
           or else (Voiced and then Lag - Lags (0) in -9 .. 9)
           or else (Weak < 6_554 and then Gains (4) = Weak and then Lag > Low and then Lag < High)
           or else (High - Low < 70 and then Lag > Low and then Lag < High)
           or else (Lag > Middle and then Lag < High)
         then
            return;
         end if;
      end if;
      if Weak > 8_192 and then Steady then
         Lag := (if Unusable then Item.Old_Lag else Lags (0));
      elsif Voiced then
         Lag := Lags (0);
      else
         Lag := Guess;
      end if;
      Lag := Word'Max (Low, Word'Min (High, Lag));
   end Conceal_Lag;

   -----------
   -- Gains --
   -----------

   procedure Push (Row : in out Words; Value : Word) is
   begin
      Row (Row'First .. Row'Last - 1) := Row (Row'First + 1 .. Row'Last);
      Row (Row'Last) := Value;
   end Push;

   procedure Push_Front (Row : in out Words; Value : Word) is
   begin
      Row (Row'First + 1 .. Row'Last) := Row (Row'First .. Row'Last - 1);
      Row (Row'First) := Value;
   end Push_Front;

   procedure Read_Gains
     (Item     : in out State;
      Index    : Natural;
      Short    : Boolean;
      Code     : Sub_Frame;
      Is_Bad   : Boolean;
      Unusable : Boolean;
      Pitch    : out Word;
      Gain     : out Long)
   is
      Fade_Pitch_Unusable : constant Words (0 .. 6) := [32_767, 31_130, 29_491, 24_576, 7_537, 1_638, 328];
      Fade_Code_Unusable  : constant Words (0 .. 6) := [32_767, 16_384, 8_192, 8_192, 8_192, 4_915, 3_277];
      Fade_Pitch          : constant Words (0 .. 6) := [32_767, 32_113, 31_457, 24_576, 7_537, 1_638, 328];
      Fade_Code           : constant Words (0 .. 6) :=
        [32_767, 32_113, 32_113, 32_113, 32_113, 32_113, 22_938];
      Expect              : constant Words (0 .. 3) := [4_096, 3_277, 2_458, 1_638];
      G          : Gain_History renames Item.Gains;
      Exponent   : Integer;
      Sum        : Long := Scaled_Sum (Code, Code, Exponent);
      Innovation : Word;      --  one over the size of the code
      Energy     : Word;
      Base       : Word;
      Parts      : Halves;
      Factor     : Word;
      Limit      : Long;
   begin
      Exponent := Exponent - 24;
      Invert_Root (Sum, Exponent);
      Innovation := High (Shift_Long (Sum, Exponent - 3));
      if Is_Bad then
         G.Pitch := Word'Min (Median (G.Pitches), 15_565);
         Pitch := Times ((if Unusable then Fade_Pitch_Unusable (Item.Damage) else Fade_Pitch (Item.Damage)), G.Pitch);
         G.Code := Median (G.Codes);
         if Item.Quiet_Frames <= 2 then
            G.Code := Times ((if Unusable then Fade_Code_Unusable (Item.Damage) else Fade_Code (Item.Damage)), G.Code);
         end if;
         Sum := 0;
         for Value of G.Energy loop
            Sum := Plus (Sum, Value, 8_192);
         end loop;
         Energy := Word'Max (Sub (High (Sum), 3_072), -14_336);
         Push_Front (G.Energy, Energy);
         Push (G.Codes, G.Code);
         Push (G.Pitches, G.Pitch);
         Gain := Product (G.Code, Innovation);
         return;
      end if;
      Sum := Shift_Long (As_High (30), 8);
      for K in Expect'Range loop
         Sum := Plus (Sum, Expect (K), G.Energy (K));
      end loop;
      Parts := Split (Shift_Long (Product (High (Sum), 5_443), -8));
      Base := Low (Power (14, Parts.Lower));
      Exponent := Parts.Upper - 14;
      Pitch := (if Short then T.Gains_6 (2 * Index) else T.Gains_7 (2 * Index));
      Factor := (if Short then T.Gains_6 (2 * Index + 1) else T.Gains_7 (2 * Index + 1));
      Gain := Shift_Long (Product (Factor, Base), Exponent + 4);
      if Item.Was_Bad then
         Limit := Product (G.Last_Code, 5_120);
         if Gain > Limit and then Gain > 6_553_600 then
            Gain := Limit;
         end if;
      end if;
      G.Code := Rounded (Shift_Long (Gain, 3));
      G.Pitch := Pitch;
      G.Last_Code := G.Code;
      Push (G.Codes, G.Code);
      Push (G.Pitches, G.Pitch);
      Push (G.Sound_Pitch, G.Pitch);
      Gain := Shift_Long (Times_Long (Split (Gain), Innovation), 3);
      Parts := Logarithm (Factor);
      Parts.Upper := Parts.Upper - 11;
      Push_Front (G.Energy, Low (Shift_Long (Times_Long (Parts, 24_660), -3)));
   end Read_Gains;

   --  How voiced the excitation is: 1 for the pitch alone, -1 for the code alone.
   function Voicing (Excitation : Sub_Frame; Pitch : Word; Code : Sub_Frame; Gain : Word) return Word is
      Up_1, Up_2, Up : Integer;
      Size_1 : Word := High (Scaled_Sum (Excitation, Excitation, Up_1));
      Size_2 : Word;
      Square : constant Long := Product (Pitch, Pitch);
      Value  : Word;
   begin
      Up_1 := Up_1 + 6;
      Up := Room_Long (Square);
      Size_1 := Times (Size_1, High (Shift_Long (Square, Up)));
      Up_1 := Up_1 - Up - 10;
      Size_2 := High (Scaled_Sum (Code, Code, Up_2));
      Up := Room (Gain);
      Value := Shift (Gain, Up);
      Size_2 := Times (Size_2, Times (Value, Value));
      Up_2 := Up_2 - 2 * Up;
      Up := Up_1 - Up_2;
      Size_1 := Shift (Size_1, -(if Up >= 0 then 1 else 1 - Up));
      Size_2 := Shift (Size_2, -(if Up >= 0 then Up + 1 else 1));
      Value := Sub (Size_1, Size_2);
      Size_1 := Add (Add (Size_1, Size_2), 1);
      return (if Value >= 0 then Quotient (Value, Size_1) else -Quotient (-Value, Size_1));
   end Voicing;

   --  Spread the pulses where the pitch is weak and the rate low.
   procedure Spread_Pulses
     (Item : in out Spreading; Gain, Pitch : Word; Weaker : Natural; Code : in out Sub_Frame)
   is
      Strength : Integer := (if Pitch < 9_830 then 0 elsif Pitch < 14_746 then 1 else 2);
      Few      : Natural := 0;
      Wide     : Words (0 .. 2 * Sub_Samples - 1) := [others => 0];
   begin
      Push_Front (Item.Pitches, Pitch);
      if Sub (Sub (Gain, Item.Code), Shift (Item.Code, 1)) > 0 then
         Strength := Integer'Min (2, Strength + 1);
      else
         for Old of Item.Pitches loop
            if Old < 9_830 then
               Few := Few + 1;
            end if;
         end loop;
         if Few > 2 then
            Strength := 0;
         end if;
         if Strength - Item.Strength > 1 then
            Strength := Strength - 1;
         end if;
      end if;
      Item.Code := Gain;
      Item.Strength := Strength;
      Strength := Strength + Weaker;
      if Strength < 2 then
         for K in Code'Range loop
            if Code (K) /= 0 then
               for J in 0 .. Sub_Samples - 1 loop
                  Wide (K + J) :=
                    Add (Wide (K + J),
                         Times_Rounded (Code (K),
                                        (if Strength = 0 then T.Spread_Strong (J) else T.Spread_Weak (J))));
               end loop;
            end if;
         end loop;
         for K in Code'Range loop
            Code (K) := Add (Wide (K), Wide (K + Sub_Samples));
         end loop;
      end if;
   end Spread_Pulses;

   --  Give Row the loudness of Model.
   procedure Match_Loudness (Model : Sub_Frame; Row : in out Sub_Frame) is
      Sum      : Long := 0;
      Exponent : Integer;
      Up       : Natural;
      Loud     : Word;
      Factor   : Word := 0;
   begin
      for Value of Row loop
         Sum := Plus (Sum, Shift (Value, -2), Shift (Value, -2));
      end loop;
      if Sum = 0 then
         return;
      end if;
      Exponent := Room_Long (Sum) - 1;
      Loud := Rounded (Shift_Long (Sum, Exponent));
      Sum := 0;
      for Value of Model loop
         Sum := Plus (Sum, Shift (Value, -2), Shift (Value, -2));
      end loop;
      if Sum /= 0 then
         Up := Room_Long (Sum);
         Sum := Shift_Long (Quotient (Loud, Rounded (Shift_Long (Sum, Up))), 7);
         Factor := Rounded (Shift_Long (Inverse_Root (Shift_Long (Sum, Up - Exponent)), 9));
      end if;
      for Value of Row loop
         Value := High (Shift_Long (Product (Value, Factor), 2));
      end loop;
   end Match_Loudness;

   ---------------
   -- Synthesis --
   ---------------

   --  A filter of the second order.
   procedure Pass
     (Row : in out Words; Memory : in out Second_Order; In_Side, Middle, Back_1, Back_2 : Word; Up, More : Natural)
   is
      Now, Before : Word;
      Sum         : Long;
   begin
      for Value of Row loop
         Before := Memory.In_2;
         Memory.In_2 := Memory.In_1;
         Memory.In_1 := Value;
         Now := Value;
         Sum := Plus (Plus (16_384, Memory.Out_1.Lower, Back_1), Memory.Out_2.Lower, Back_2);
         Sum := Shift_Long (Sum, -15);
         Sum := Plus (Plus (Sum, Memory.Out_1.Upper, Back_1), Memory.Out_2.Upper, Back_2);
         Sum := Plus (Plus (Plus (Sum, Now, In_Side), Memory.In_2, Middle), Before, In_Side);
         Sum := Shift_Long (Sum, Up);
         Memory.Out_2 := Memory.Out_1;
         Memory.Out_1 := Split (Sum);
         Value := Rounded (Shift_Long (Sum, More));
      end loop;
   end Pass;

   --  A filter without feedback.
   procedure Convolve (Row : in out Words; Memory : in out Words; Filter : Words; Down : Natural) is
      Whole : Words (0 .. Memory'Length + Row'Length - 1);
      Sum   : Long;
   begin
      Whole (0 .. Memory'Length - 1) := Memory;
      for K in Row'Range loop
         Whole (Memory'Length + K) := Shift (Row (K), -Down);
      end loop;
      for K in Row'Range loop
         Sum := 0;
         for J in Filter'Range loop
            Sum := Plus (Sum, Whole (K + J), Filter (J));
         end loop;
         Row (K) := Rounded (Sum);
      end loop;
      Memory := Whole (Row'Length .. Whole'Last);
   end Convolve;

   --  The feedback of a predictor.
   procedure Predict (Filter : Words; Row : in out Words; Memory : in out Words) is
      Size  : constant Positive := Filter'Last;
      Whole : Words (-Size .. Row'Last);
      Up    : constant Integer := Room (Filter (0)) + 1;
      First : constant Word := Shift (Filter (0), -1);
      Sum   : Long;
   begin
      Whole (-Size .. -1) := Memory;
      for K in Row'Range loop
         Sum := Product (Row (K), First);
         for J in 1 .. Size loop
            Sum := Minus (Sum, Filter (J), Whole (K - J));
         end loop;
         Whole (K) := Rounded (Shift_Long (Sum, Up));
         Row (K) := Whole (K);
      end loop;
      Memory := Whole (Row'Last - Size + 1 .. Row'Last);
   end Predict;

   --  Turn a quarter of the excitation into sound at 16 kHz.
   --  @param Item The stream.
   --  @param Filter The predictor.
   --  @param Excited The excitation; changed.
   --  @param Scaled By how many bits it is moved up.
   --  @param Upper_Gain The gain of the upper band that was sent, or -1 for none.
   --  @param Frequency The frequencies of this quarter, for the lowest rate.
   --  @param Is_Speech Whether speech is decoded, not comfort noise.
   --  @param Output The samples.
   procedure Synthesise
     (Item       : in out State;
      Filter     : Predictor;
      Excited    : in out Sub_Frame;
      Scaled     : Integer;
      Upper_Gain : Integer;
      Frequency  : Pair_Row;
      Is_Speech  : Boolean;
      Output     : out High_Frame)
   is
      Sent_Gains : constant Words (0 .. 15) :=
        [3_624, 4_673, 5_597, 6_479, 7_425, 8_378, 9_324, 10_264, 11_210, 12_206, 13_391, 14_844, 16_770, 19_655,
         24_289, 32_728];
      Upper, Lower : Words (-Order .. Sub_Samples - 1);
      Sound        : Sub_Frame;
      Band         : High_Frame;
      Up           : constant Integer := Room (Filter (0)) + 1;
      First        : constant Word := Shift (Filter (0), -(4 + Scaled));
      Sum          : Long;
      Loud, Size   : Word;
      Loud_Up      : Integer;
      Size_Up      : Integer;
      Factor       : Word;
   begin
      Upper (-Order .. -1) := Item.Memory_Upper;
      Lower (-Order .. -1) := Item.Memory_Lower;
      for K in Excited'Range loop
         Sum := 0;
         for J in 1 .. Order loop
            Sum := Minus (Sum, Lower (K - J), Filter (J));
         end loop;
         Sum := Plus (Shift_Long (Sum, -12), Excited (K), First);
         for J in 1 .. Order loop
            Sum := Minus (Sum, Upper (K - J), Filter (J));
         end loop;
         Sum := Shift_Long (Sum, Up);
         Upper (K) := High (Sum);
         Lower (K) := Low (Minus (Shift_Long (Sum, -4), Upper (K), 2_048));
      end loop;
      Item.Memory_Upper := Upper (Sub_Samples - Order .. Sub_Samples - 1);
      Item.Memory_Lower := Lower (Sub_Samples - Order .. Sub_Samples - 1);
      for K in Sound'Range loop
         Sum := Shift_Long (Plus (As_High (Upper (K)), Lower (K), 8), 3);
         Item.Emphasis := Rounded (Shift_Long (Plus (Sum, Item.Emphasis, 11_141), 1));
         Sound (K) := Item.Emphasis;
      end loop;
      Pass (Sound, Item.Pass_50, 4_053, -8_106, 16_211, -8_021, 2, 1);
      --  Five samples for four.
      declare
         Whole : constant Words (0 .. 23 + Sub_Samples) := Item.Up_Past & Sound;
         Place : Natural;
      begin
         for K in Output'Range loop
            Place := K * 4 / 5;
            Sum := 0;
            for J in 0 .. 23 loop
               Sum := Plus (Sum, Whole (Place + 1 + J), T.Up_Filter (4 - K * 4 mod 5 + 5 * J));
            end loop;
            Output (K) := Rounded (Shift_Long (Sum, 1));
         end loop;
         Item.Up_Past := Whole (Sub_Samples .. Whole'Last);
      end;
      --  Noise as loud as the excitation.
      for Value of Band loop
         Next_Random (Item.High_Seed);
         Value := Shift (Item.High_Seed, -3);
      end loop;
      Scale (Excited, -3);
      Loud := High (Scaled_Sum (Excited, Excited, Loud_Up));
      Loud_Up := Loud_Up - 2 * (Scaled - 3);
      Size := High (Scaled_Sum (Band, Band, Size_Up));
      if Size > Loud then
         Size := Shift (Size, -1);
         Size_Up := Size_Up + 1;
      end if;
      Sum := As_High (Quotient (Size, Loud));
      Size_Up := Size_Up - Loud_Up;
      Invert_Root (Sum, Size_Up);
      Factor := High (Shift_Long (Sum, Size_Up + 1));
      for Value of Band loop
         Value := Times (Value, Factor);
      end loop;
      --  The more the sound leans to low tones, the quieter the noise.
      Pass (Sound, Item.Pass_400, 915, -1_830, 29_280, -14_160, 1, 0);
      Sum := 1;
      for Value of Sound loop
         Sum := Plus (Sum, Value, Value);
      end loop;
      Loud_Up := Room_Long (Sum);
      Loud := High (Shift_Long (Sum, Loud_Up));
      Sum := 1;
      for K in 1 .. Sub_Samples - 1 loop
         Sum := Plus (Sum, Sound (K), Sound (K - 1));
      end loop;
      Factor := 32_767 - Quotient (High (Shift_Long (Sum, Loud_Up)), Loud);
      Factor :=
        (if Item.Quiet_Frames > 0 then Times (32_767, Shift (Times (Factor, 20_480), 1)) else Times (32_767, Factor));
      if Factor /= 0 then
         Factor := Factor + 1;
      end if;
      Factor := Word'Max (Factor, 3_277);
      for Value of Band loop
         Value :=
           (if Upper_Gain >= 0 then Shift (Times (Value, Sent_Gains (Upper_Gain)), 1) else Times (Value, Factor));
      end loop;
      if Item.Rate = 0 and then Is_Speech then
         Predict (Damped (To_Predictor (Extended (Frequency), False), 29_491), Band, Item.High_Memory);
      else
         declare
            Memory : Words := Item.High_Memory (-Order .. -1);
         begin
            Predict (Damped (Filter, 19_661), Band, Memory);
            Item.High_Memory (-Order .. -1) := Memory;
         end;
      end if;
      Convolve (Band, Item.Band_Past, T.Band_Filter, 2);
      if Item.Rate = 8 then
         Convolve (Band, Item.Low_Past, T.Low_Filter, 0);
      end if;
      for K in Output'Range loop
         Output (K) := Add (Output (K), Band (K));
      end loop;
   end Synthesise;

   -------------------
   -- Comfort noise --
   -------------------

   --  Decide what the listener gets for a frame (TS 26.193).
   procedure Choose_Reception (Item : in out Comfort_Noise; Class : Frame_Class; Shown : out Reception) is
      Sent_Quiet : Boolean;
   begin
      if Class in Noise_First | Noise_Update | Noise_Bad
        or else (Item.Shown /= Speech and then Class in Nothing | Bad | Lost)
      then
         Shown := (if Item.Shown = Fading and then Class in Noise_Bad | Noise_First | Lost | Nothing then Fading
                   else Noise);
         Item.Since_Last := Add (Item.Since_Last, 1);
         if Class /= Noise_Update and then Item.Since_Last > 50 then
            Shown := Fading;
         end if;
      else
         Shown := Speech;
         Item.Since_Last := 0;
      end if;
      if not Item.Updated and then Class = Noise_Update then
         Item.Elapsed := 0;
      end if;
      Item.Elapsed := Add (Item.Elapsed, 1);
      Item.Averaged := False;
      Sent_Quiet :=
        Class in Noise_First | Noise_Update | Noise_Bad
        or else (Class = Nothing and then (Item.Shown /= Speech or else Item.Quiet_Frames >= 7));
      if not Sent_Quiet then
         Item.Hangover := 7;
      elsif Item.Elapsed > 30 then
         Item.Averaged := True;
         Item.Elapsed := 0;
         Item.Hangover := 0;
      elsif Item.Hangover = 0 then
         Item.Elapsed := 0;
      else
         Item.Hangover := Item.Hangover - 1;
      end if;
      if Shown /= Speech then
         Item.Described := Class in Noise_First | Noise_Update | Noise_Bad;
         Item.Valid := Class = Noise_Update;
         if Class = Noise_Bad then
            Item.Averaged := False;
         end if;
      end if;
   end Choose_Reception;

   --  Shake the frequencies and the loudness of noise that is not stationary.
   procedure Dither (Item : in out Comfort_Noise; Frequency : in out Pair_Row; Loudness : in out Long) is

      function Shake return Word is
         First : Word;
      begin
         Next_Random (Item.Dither_Seed);
         First := Shift (Item.Dither_Seed, -1);
         Next_Random (Item.Dither_Seed);
         return Add (First, Shift (Item.Dither_Seed, -1));
      end Shake;

      Value : Word;
   begin
      Loudness := Long'Max (0, Add_Long (Loudness, Product (Shake, 75)));
      Frequency (0) := Word'Max (Least_Gap, Add (Frequency (0), Times_Rounded (Shake, 256)));
      for K in 1 .. Order - 2 loop
         Value := Add (Frequency (K), Times_Rounded (Shake, 256 + 2 * K));
         Frequency (K) :=
           (if Sub (Value, Frequency (K - 1)) < 448 then Add (Frequency (K - 1), 448) else Value);
      end loop;
      Frequency (Order - 2) := Word'Min (Frequency (Order - 2), 16_384);
   end Dither;

   subtype Whole_Frame is Words (0 .. 4 * Sub_Samples - 1);

   --  Make the excitation and the frequencies of comfort noise.
   procedure Make_Noise
     (Item      : in out Comfort_Noise;
      Bits      : in out Frame_Bits;
      Shown     : Reception;
      Excited   : out Whole_Frame;
      Frequency : out Pair_Row)
   is
      Gone     : Word;
      Loudness : Long;
      Parts    : Halves;
      Level    : Long;
      Size     : Long;
      Up       : Integer;
      More     : Integer;
      Factor   : Word;
   begin
      if Item.Averaged and then Item.Described then
         declare
            Next : constant Natural := (Item.Latest + 1) mod 8;
            Sums : Longs (0 .. Order - 1) := [others => 0];
         begin
            Item.Frequencies (Next) := Item.Frequencies (Item.Latest);
            Item.Loudnesses (Next) := Item.Loudnesses (Item.Latest);
            Item.Loudness := 0;
            for K in Item.Frequencies'Range loop
               Item.Loudness := Add (Item.Loudness, Item.Loudnesses (K));
               for J in Sums'Range loop
                  Sums (J) := Sums (J) + Item.Frequencies (K) (J);
               end loop;
            end loop;
            Item.Loudness := Word'Max (0, Add (Shift (Item.Loudness, -1), 1_024));
            for J in Sums'Range loop
               Item.Frequency (J) := Low (Shift_Long (Sums (J), -3));
            end loop;
         end;
      end if;
      if Item.Described then
         Item.Old_Frequency := Item.Frequency;
         Item.Old_Loudness := Item.Loudness;
         if Item.Valid then
            Gone := Word'Min (Item.Since_Last, 32);
            Item.Period := (if Gone >= 2 then Quotient (1_024, Shift (Gone, 10)) else 2 ** 14);
            Item.Frequency := [others => 0];
            Add_Vector (Item.Frequency, 0, T.Noise_A, 2, Take (Bits, 6));
            Add_Vector (Item.Frequency, 2, T.Noise_B, 3, Take (Bits, 6));
            Add_Vector (Item.Frequency, 5, T.Noise_C, 3, Take (Bits, 6));
            Add_Vector (Item.Frequency, 8, T.Noise_D, 4, Take (Bits, 5));
            Add_Vector (Item.Frequency, 12, T.Noise_E, 4, Take (Bits, 5));
            Add_Vector (Item.Frequency, 0, T.Noise_Mean, Order, 0);
            Keep_Apart (Item.Frequency);
            Item.Loudness := Times (Shift (Take (Bits, 6), 9), 12_483);
            Item.Dithered := Take (Bits, 1) = 1;
            if not Item.Updated or else Item.Shown = Speech then
               Item.Old_Frequency := Item.Frequency;
               Item.Old_Loudness := Item.Loudness;
            end if;
            Item.Since_Last := 0;
         end if;
      end if;
      --  Pass over to the new noise bit by bit.
      Factor := Shift (Word'Min (1_024, Times (Shift (Item.Since_Last, 10), Item.Period)), 4);
      Loudness := Plus (Product (Factor, Item.Loudness), 16_384 - Factor, Item.Old_Loudness);
      for K in Frequency'Range loop
         Frequency (K) :=
           Shift (Add (Times (Factor, Item.Frequency (K)), Times (16_384 - Factor, Item.Old_Frequency (K))), 1);
      end loop;
      if Item.Dithered then
         Dither (Item, Frequency, Loudness);
      end if;
      Loudness := Shift_Long (Loudness, -9);
      Parts.Upper := High (Loudness);
      Parts.Lower := Low (Shift_Long (Loudness - As_High (Parts.Upper), -1));
      Level := Power (Add (Parts.Upper, 15), Parts.Lower);
      Up := Room_Long (Level);
      Level := Shift_Long (Level, Up);
      for Value of Excited loop
         Next_Random (Item.Seed);
         Value := Shift (Item.Seed, -4);
      end loop;
      Size := Scaled_Sum (Excited, Excited, More);
      Invert_Root (Size, More);
      Factor := Times (High (Level), High (Size));
      More := More + 15 - Up + 4;
      for Value of Excited loop
         Value := Shift (Times (Value, Factor), More);
      end loop;
      if Shown = Fading then
         Gone := Word'Min (Item.Since_Last, 32);
         Item.Period := Quotient (1_024, Shift ((if Gone <= 0 then 8 else Gone), 10));
         Item.Since_Last := 0;
         Item.Old_Loudness := Item.Loudness;
         Item.Loudness := Sub (Item.Loudness, 64);
      end if;
      if Item.Described and then (Item.Valid or else Item.Averaged) then
         Item.Since_Last := 0;
         Item.Updated := True;
      end if;
   end Make_Noise;

   ------------
   -- Frames --
   ------------

   procedure Start (Item : out State; Passed : Natural := 0) is
   begin
      Item := (others => <>);
      --  One number for each sample of a frame; the generator comes round after 1024 frames.
      for K in 1 .. Passed mod 1_024 * Frame_Samples loop
         Next_Random (Item.High_Seed);
      end loop;
   end Start;

   --  Decode a frame of speech, or conceal one.
   procedure Decode_Speech
     (Item     : in out State;
      Bits     : in out Frame_Bits;
      Is_Bad   : Boolean;
      Unusable : Boolean;
      Output   : out Words)
   is
      Rate      : constant Natural := Item.Rate;
      Short     : constant Boolean := Rate <= 1;       --  6.60 and 8.85 kbit/s send less about the pitch
      Quiet     : constant Boolean := Take (Bits, 1) = 0;
      Frequency : Pair_Row;
      Old       : constant Pair_Row := Item.Old_Frequency;
      Pairs     : Pair_Row;
      Filters   : array (0 .. 3) of Predictor;
      Stable    : Word;
      Sum       : Long := 0;
      E         : Words (-Past .. 4 * Sub_Samples) := [others => 0];
      Lag       : Word := 0;
      Quarters  : Integer := 0;
      Least     : Integer := Shortest;
      Scaled    : Integer := 0;
   begin
      if not Is_Bad then
         Item.Quiet_Frames := (if Quiet then Add (Item.Quiet_Frames, 1) else 0);
         Item.Noise.Quiet_Frames := (if Quiet then Add (Item.Noise.Quiet_Frames, 1) else 0);
      elsif Item.Noise.Quiet_Frames > 0 then
         Item.Noise.Quiet_Frames := Add (Item.Noise.Quiet_Frames, 1);
      end if;
      E (-Past .. -1) := Item.Excitation;
      Read_Frequencies (Item, Bits, Rate, Is_Bad, Frequency);
      Pairs := To_Pairs (Frequency);
      if Item.First then
         Item.First := False;
         Item.Old_Pairs := Pairs;
      end if;
      for Q in 0 .. 2 loop
         declare
            Share : constant Word := New_Share (Q);
         begin
            Filters (Q) :=
              To_Predictor
                (Pair_Row'[for K in Pair_Row'Range =>
                   Rounded (Plus (Product (Item.Old_Pairs (K), 32_768 - Share), Pairs (K), Share))],
                 False);
         end;
      end loop;
      Filters (3) := To_Predictor (Pairs, False);
      Item.Old_Pairs := Pairs;
      --  How little the spectrum moved.
      for K in 0 .. Order - 2 loop
         declare
            Moved : constant Word := Sub (Frequency (K), Old (K));
         begin
            Sum := Plus (Sum, Moved, Moved);
         end;
      end loop;
      Stable := Word'Max (0, Shift (Sub (20_480, Times (High (Shift_Long (Sum, 8)), 26_214)), 1));
      Item.Old_Frequency := Frequency;

      for Quarter in 0 .. 3 loop
         declare
            First      : constant Natural := Quarter * Sub_Samples;
            Index      : Natural;
            Smooth     : Boolean;
            Code       : Sub_Frame;
            Excited    : Sub_Frame;
            Sharp      : Sub_Frame := [others => 0];
            Pitch      : Word;
            Gain       : Long;
            Code_Gain  : Word;
            Parts      : Halves;
            Sharpening : Word := 0;
            Voice      : Word;
            Factor     : Word;
            Limit      : Integer;
            Biggest    : Word := 1;
            Threshold  : Long;
            Upper_Gain : Integer := -1;
         begin
            --  The lag of the pitch.
            if Quarter = 0 or else (Quarter = 2 and then Rate > 0) then
               if Short then
                  Index := Take (Bits, 8);
                  if Index < 116 then
                     Lag := Shortest + Index / 2;
                     Quarters := 2 * (Index mod 2);
                  else
                     Lag := Index - 24;
                     Quarters := 0;
                  end if;
               else
                  Index := Take (Bits, 9);
                  if Index < 376 then
                     Lag := Shortest + Index / 4;
                     Quarters := Index mod 4;
                  elsif Index < 440 then
                     Lag := 128 + (Index - 376) / 2;
                     Quarters := 2 * (Index mod 2);
                  else
                     Lag := Index - 280;
                     Quarters := 0;
                  end if;
               end if;
               Least := Integer'Min (Integer'Max (Lag - 8, Shortest), Longest - 15);
            elsif Short then
               Index := Take (Bits, 5);
               Lag := Least + Index / 2;
               Quarters := 2 * (Index mod 2);
            else
               Index := Take (Bits, 6);
               Lag := Least + Index / 4;
               Quarters := Index mod 4;
            end if;
            if Is_Bad then
               Conceal_Lag (Item, Lag, Unusable);
               Quarters := 0;
            end if;
            Predict_Pitch (E, First, Lag, Quarters);
            Smooth := not Unusable and then (Short or else Take (Bits, 1) = 0);
            if Smooth then
               for K in Code'Range loop
                  Code (K) :=
                    Rounded
                      (Plus (Plus (Product (5_898, E (First + K - 1)), 20_972, E (First + K)),
                             5_898, E (First + K + 1)));
               end loop;
               E (First .. First + Sub_Samples - 1) := Code;
            end if;

            --  The pulses, made sharper with the pitch and the last voicing.
            if Unusable then
               for Value of Code loop
                  Next_Random (Item.Code_Seed);
                  Value := Shift (Item.Code_Seed, -3);
               end loop;
            else
               Read_Code (Bits, Rate, Code);
            end if;
            for K in reverse 1 .. Code'Last loop
               Code (K) := Rounded (Minus (As_High (Code (K)), Code (K - 1), Item.Tilt));
            end loop;
            for K in Lag + (if Quarters > 2 then 1 else 0) .. Code'Last loop
               Code (K) :=
                 Rounded (Plus (As_High (Code (K)), Code (K - Lag - (if Quarters > 2 then 1 else 0)), 27_853));
            end loop;
            Read_Gains (Item, Take (Bits, (if Short then 6 else 7)), Short, Code, Is_Bad, Unusable, Pitch, Gain);

            --  Keep the excitation as large as it goes.
            Limit := Integer'Min (Smallest (Item.Scales), 8);
            Sum := Gain;
            Scaled := 0;
            while Sum < 16#0800_0000# and then Scaled < Limit loop
               Sum := Shift_Long (Sum, 1);
               Scaled := Scaled + 1;
            end loop;
            Code_Gain := Rounded (Sum);
            Scale (E (First - Past .. First + Sub_Samples - 1), Scaled - Item.Scale_Now);
            Item.Scale_Now := Scaled;
            if not Is_Bad then
               Push_Front (Item.Lags, Lag);
               Item.Old_Lag := Lag;
            end if;
            Excited := E (First .. First + Sub_Samples - 1);
            Scale (Excited, -3);
            if Short then
               Sharpening := Shift (Pitch, 1);
               if Sharpening > 16_384 then
                  for K in Sharp'Range loop
                     Sharp (K) :=
                       Rounded (Shift_Long (Product (Times (Excited (K), Sharpening), Pitch), -1));
                  end loop;
               end if;
            end if;
            Voice := Voicing (Excited, Pitch, Code, Code_Gain);
            Item.Tilt := Add (Shift (Voice, -2), 8_192);
            Excited := E (First .. First + Sub_Samples - 1);
            for K in Code'Range loop
               Sum := Plus (Shift_Long (Product (Code (K), Code_Gain), 5), E (First + K), Pitch);
               E (First + K) := Rounded (Shift_Long (Sum, 1));
               Biggest := Word'Max (Biggest, abs Word'Max (-Word'Last, E (First + K)));
            end loop;
            Push_Front (Item.Scales, Room (Biggest) + Scaled - 1);

            --  Smooth the gain where the sound is steady and noisy.
            Parts := Split (Gain);
            Spread_Pulses (Item.Spread, Parts.Upper, Pitch, Natural'Min (Rate, 2), Code);
            Factor := Times (Stable, Sub (16_384, Shift (Voice, -1)));
            Threshold := Gain;
            if Threshold < Item.Code_Threshold then
               Threshold :=
                 Long'Min (Add_Long (Threshold, Times_Long (Parts, 6_226)), Item.Code_Threshold);
            else
               Threshold := Long'Max (Times_Long (Parts, 27_536), Item.Code_Threshold);
            end if;
            Item.Code_Threshold := Threshold;
            Gain := Add_Long (Times_Long (Parts, Sub (32_767, Factor)), Times_Long (Split (Threshold), Factor));

            --  Lift the upper tones of the pulses.
            Factor := Add (Shift (Voice, -3), 4_096);
            declare
               Lifted : Sub_Frame;
            begin
               for K in Code'Range loop
                  Sum := As_High (Code (K));
                  if K < Code'Last then
                     Sum := Minus (Sum, Code (K + 1), Factor);
                  end if;
                  if K > 0 then
                     Sum := Minus (Sum, Code (K - 1), Factor);
                  end if;
                  Lifted (K) := Rounded (Sum);
               end loop;
               Code_Gain := Rounded (Shift_Long (Gain, Scaled));
               for K in Excited'Range loop
                  Sum := Plus (Shift_Long (Product (Lifted (K), Code_Gain), 5), Excited (K), Pitch);
                  Excited (K) := Rounded (Shift_Long (Sum, 1));
               end loop;
            end;
            if Sharpening > 16_384 then
               for K in Sharp'Range loop
                  Sharp (K) := Add (Sharp (K), Excited (K));
               end loop;
               Match_Loudness (Excited, Sharp);
               Excited := Sharp;
            end if;
            if Rate > 0 then
               Item.High_Memory (-High_Order .. -Order - 1) := [others => 0];
            end if;
            if Rate = 8 then
               Index := Take (Bits, 4);
               if not Is_Bad then
                  Upper_Gain := Index;
               end if;
            end if;
            Synthesise
              (Item, Filters (Quarter), Excited, Scaled, Upper_Gain, Between (Old, Frequency, Quarter), True,
               Output (Quarter * High_Samples .. Quarter * High_Samples + High_Samples - 1));
         end;
      end loop;

      Item.Excitation := E (4 * Sub_Samples - Past .. 4 * Sub_Samples - 1);
      Scale (E (0 .. 4 * Sub_Samples - 1), -Scaled);
      --  Comfort noise may have to start from this frame.
      Item.Noise.Latest := (Item.Noise.Latest + 1) mod 8;
      Item.Noise.Frequencies (Item.Noise.Latest) := Frequency;
      Sum := 0;
      for K in 0 .. 4 * Sub_Samples - 1 loop
         Sum := Plus (Sum, E (K), E (K));
      end loop;
      declare
         Loudness : constant Halves := Logarithm (Shift_Long (Sum, -1));
      begin
         Item.Noise.Loudnesses (Item.Noise.Latest) :=
           Sub (Add (Shift (Loudness.Upper, 7), Shift (Loudness.Lower, -8)), 1_024);
      end;
   end Decode_Speech;

   procedure Decode
     (Item   : in out State;
      Kind   : Frame_Kind;
      Intact : Boolean;
      Data   : Byte_Array;
      Output : out Words)
   is
      Bits     : Frame_Bits := Sorted (Kind, Data);
      Class    : constant Frame_Class :=
        (case Kind is
            when 0 .. 8 => (if Intact then Good else Bad),
            when 9      =>
              (if not Intact then Noise_Bad
               elsif Natural (Data (Data'Last)) / 16 mod 2 = 1 then Noise_Update
               else Noise_First),
            when 14     => Lost,
            when others => Nothing);
      Is_Bad   : constant Boolean := Class in Bad | Lost | Nothing;
      Homing   : Boolean := False;
      Shown    : Reception;
   begin
      if Kind <= 8 then
         Item.Rate := Kind;
         if Item.At_Start then
            Homing := Is_Homing (Bits, Kind, First_Part (Kind));
         end if;
      end if;
      if Homing then
         Output := [others => 8];
      else
         Choose_Reception (Item.Noise, Class, Shown);
         if Item.Noise.Shown /= Speech then
            Item.Damage := 5;
            Item.Was_Bad := Item.Noise.Shown = Fading;
         else
            Item.Damage := (if Is_Bad then Integer'Min (6, Item.Damage + 1) else Item.Damage / 2);
         end if;
         if Shown = Speech then
            Decode_Speech (Item, Bits, Is_Bad, Class in Lost | Nothing, Output);
         else
            declare
               Excited   : Whole_Frame;
               Frequency : Pair_Row;
               Filter    : Predictor;
            begin
               Make_Noise (Item.Noise, Bits, Shown, Excited, Frequency);
               Filter := To_Predictor (To_Pairs (Frequency), True);
               for Quarter in 0 .. 3 loop
                  Synthesise
                    (Item, Filter, Excited (Quarter * Sub_Samples .. Quarter * Sub_Samples + Sub_Samples - 1), 0,
                     (if Item.Rate = 8 and then not Is_Bad then 1 else -1), Frequency, False,
                     Output (Quarter * High_Samples .. Quarter * High_Samples + High_Samples - 1));
               end loop;
               Item.Excitation := [others => 0];
               Item.Old_Residual := [others => 0];
               Item.Old_Lag := 64;
               Item.First := True;
               Item.Code_Threshold := 0;
               Item.Tilt := 0;
               Item.Spread := (others => <>);
               Item.Scale_Now := 8;
               Item.Scales := [others => 8];
               Item.Old_Frequency := Frequency;
            end;
         end if;
         Item.Was_Bad := Is_Bad;
         Item.Noise.Shown := Shown;
         for Value of Output loop
            Value := Value - Value mod 4;
         end loop;
      end if;
      if Kind <= 8 and then not Item.At_Start then
         Homing := Is_Homing (Bits, Kind, Bit_Count (Kind));
      end if;
      if Homing then
         Start (Item);
         Item.Rate := Natural'Min (Kind, 8);
      end if;
      Item.At_Start := Homing;
   end Decode;

end Audiolib.Internal.AMR_Wideband;
