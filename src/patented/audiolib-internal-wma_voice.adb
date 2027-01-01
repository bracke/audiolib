with Ada.Numerics;
with Ada.Numerics.Long_Elementary_Functions;
with Audiolib.Internal.MSB_Bits;
with Audiolib.Internal.Reads;
with Audiolib.Internal.WMA_Codes;
with Audiolib.Internal.WMA_Voice_Tables;
with Interfaces;

package body Audiolib.Internal.WMA_Voice is

   use Ada.Numerics.Long_Elementary_Functions;
   use Audiolib.Internal.Sound_Sinks;
   use Audiolib.Internal.WMA_Sound;
   use Audiolib.Internal.WMA_Voice_Tables;
   use Interfaces;
   use type Byte_Offset;

   subtype Reader is MSB_Bits.Reader;

   Pi : constant Long_Float := Ada.Numerics.Pi;

   --  A sample beyond this comes from a damaged stream only.
   Loudest : constant Long_Float := 64.0;

   Kinds : constant array (Kind_Index) of Frame_Kind :=
     [(0, No_Past, Silence, 0), (1, No_Past, Noise, 0), (1, Gliding, Pitched_Pulses, 0),
      (1, Gliding, Pulses, 2), (1, Gliding, Pulses, 5),
      (2, Gliding, Pulses, 0), (2, Gliding, Pulses, 2), (2, Gliding, Pulses, 5),
      (1, By_Block, Pulses, 0), (1, By_Block, Pulses, 2), (1, By_Block, Pulses, 5),
      (2, By_Block, Pulses, 0), (2, By_Block, Pulses, 2), (2, By_Block, Pulses, 5),
      (3, By_Block, Pulses, 0), (3, By_Block, Pulses, 2), (3, By_Block, Pulses, 5)];

   function Field (From : in out Reader; Data : Byte_Array; Count : Natural) return Natural is
      Value : Unsigned_32;
   begin
      MSB_Bits.Read (From, Data, Count, Value);
      return Natural (Value);
   end Field;

   function One_Bit (From : in out Reader; Data : Byte_Array) return Boolean is (Field (From, Data, 1) = 1);

   --  The number of bits that tell Count values apart.
   function Bits_For (Count : Positive) return Natural is (if Count = 1 then 0 else WMA_Codes.Log_2 (Count - 1) + 1);

   function Product (Left, Right : Real_Array) return Long_Float is
      Sum : Long_Float := 0.0;
   begin
      for K in 0 .. Left'Length - 1 loop
         Sum := Sum + Left (Left'First + K) * Right (Right'First + K);
      end loop;
      return Sum;
   end Product;

   ----------------------------------------------------------------------------------------------------------------
   --  The envelope

   --  Add vectors of a table to Lines; every stage of it holds Sizes vectors.
   type Stage is record
      Bits  : Positive;
      Scale : Long_Float;
      Base  : Long_Float;                                 --  in units of pi
   end record;
   type Stage_List is array (Positive range <>) of Stage;

   procedure Add_Vectors
     (Lines : in out Real_Array; Table : Byte_List; Stages : Stage_List; From : in out Reader; Data : Byte_Array)
   is
      Start : Natural := 0;
   begin
      for S of Stages loop
         declare
            Chosen : constant Natural := Field (From, Data, S.Bits);
         begin
            for K in 0 .. Lines'Length - 1 loop
               Lines (Lines'First + K) := Lines (Lines'First + K) + S.Base * Pi
                 + S.Scale * Long_Float (Table (Start + Chosen * Lines'Length + K));
            end loop;
            Start := Start + 2 ** S.Bits * Lines'Length;
         end;
      end loop;
   end Add_Vectors;

   --  The lines of one frame, less the usual ones.
   procedure Read_Lines (Count : Positive; Lines : out Line_List; From : in out Reader; Data : Byte_Array) is
   begin
      Lines := [others => 0.0];
      if Count = 10 then
         Add_Vectors
           (Lines (0 .. 9), Lines_10,
            [(8, 5.2187144800E-3, -2.15522E-1), (6, 1.4626986422E-3, -6.1646E-2),
             (5, 9.6179549166E-4, -3.3486E-2), (5, 1.1325736225E-3, -5.7408E-2)], From, Data);
      else
         Add_Vectors
           (Lines (0 .. 4), Lines_16_Low,
            [(8, 3.3439586280E-3, -1.27576E-1), (6, 6.9908173703E-4, -2.4292E-2)], From, Data);
         Add_Vectors
           (Lines (5 .. 9), Lines_16_Middle,
            [(7, 3.3216608306E-3, -1.28094E-1), (6, 1.0334960326E-3, -3.2128E-2)], From, Data);
         Add_Vectors (Lines (10 .. 15), Lines_16_High, [(7, 3.1899104283E-3, -1.29816E-1)], From, Data);
      end if;
   end Read_Lines;

   type Group_Lines is array (0 .. Frames_Each - 1) of Line_List;

   function Usual (Item : Voice_Core; Line : Natural) return Long_Float is
     (if Item.Lines = 10 then Usual_10 (Item.Usual_Set * 10 + Line) else Usual_16 (Item.Usual_Set * 16 + Line));

   --  The lines of the three frames of a group: those of the last, and for the others where they lie between the past
   --  and those, corrected.
   procedure Read_Group
     (Item : Voice_Core; Lines : out Group_Lines; From : in out Reader; Data : Byte_Array)
   is
      N     : constant Positive := Item.Lines;
      Share : Natural;
      Rests : Real_Array (0 .. 2 * Max_Lines - 1) := [others => 0.0];

      function Share_Of (Frame, Line : Natural) return Long_Float is
         Place : constant Natural := (2 * Share + Frame) * N + Line;
      begin
         if N = 10 then
            return (if Item.Shares_B then Shares_10_B (Place) else Shares_10_A (Place));
         else
            return (if Item.Shares_B then Shares_16_B (Place) else Shares_16_A (Place));
         end if;
      end Share_Of;
   begin
      Lines := [others => [others => 0.0]];
      Read_Lines (N, Lines (2), From, Data);
      Share := Field (From, Data, 5);
      if N = 10 then
         Add_Vectors
           (Rests (0 .. 19), Rests_10,
            [(7, 2.5807601174E-3, -1.07448E-1), (6, 1.2354460219E-3, -5.2706E-2), (6, 1.1763821673E-3, -5.1634E-2)],
            From, Data);
      else
         Add_Vectors (Rests (0 .. 9), Rests_16_Low, [(7, 1.2232979501E-3, -5.5830E-2)], From, Data);
         Add_Vectors (Rests (10 .. 19), Rests_16_Middle, [(7, 1.4062241527E-3, -5.2908E-2)], From, Data);
         Add_Vectors (Rests (20 .. 31), Rests_16_High, [(7, 1.6114744851E-3, -5.4776E-2)], From, Data);
      end if;
      for L in 0 .. N - 1 loop
         declare
            Middle : constant Long_Float := Usual (Item, L);
            Last   : constant Long_Float := Lines (2) (L);
            Change : constant Long_Float := Item.Old_Lines (L) - Middle - Last;
         begin
            for F in 0 .. 1 loop
               Lines (F) (L) := Middle + Share_Of (F, L) * Change + Last - Rests (2 * L + F);
            end loop;
            Lines (2) (L) := Last + Middle;
         end;
      end loop;
   end Read_Group;

   --  Keep the lines apart and in order, which makes the filter stable.
   procedure Settle (Lines : in out Real_Array) is
      Last : constant Natural := Lines'Last;
   begin
      Lines (0) := Long_Float'Max (Lines (0), 0.0015 * Pi);
      for K in 1 .. Last loop
         Lines (K) := Long_Float'Max (Lines (K), Lines (K - 1) + 0.0125 * Pi);
      end loop;
      Lines (Last) := Long_Float'Min (Lines (Last), 0.9985 * Pi);
      for K in 1 .. Last loop
         declare
            Moved : constant Long_Float := Lines (K);
            Place : Natural := K;
         begin
            while Place > 0 and then Lines (Place - 1) > Moved loop
               Lines (Place) := Lines (Place - 1);
               Place := Place - 1;
            end loop;
            Lines (Place) := Moved;
         end;
      end loop;
   end Settle;

   --  The filter whose lines lie Share of the way from Old to Fresh.
   function Filter_Of (Old, Fresh : Real_Array; Share : Long_Float) return Real_Array is
      N      : constant Positive := Old'Length;
      Middle : constant Positive := N / 2;
      type Polynomial is array (0 .. Max_Lines / 2) of Long_Float;

      --  The product of 1 - 2 cos z + z ** 2 over every other line, from the first or the second one on.
      function Multiplied (First : Natural) return Polynomial is
         Result : Polynomial := [0 => 1.0, others => 0.0];
         Value  : Long_Float;
      begin
         for I in 1 .. Middle loop
            declare
               K : constant Natural := First + 2 * (I - 1);
            begin
               Value := -2.0 * Cos (Old (Old'First + K) + Share * (Fresh (Fresh'First + K) - Old (Old'First + K)));
            end;
            if I = 1 then
               Result (1) := Value;
            else
               --  The polynomial reads the same backwards, so its first half is enough.
               Result (I) := Value * Result (I - 1) + 2.0 * Result (I - 2);
               for J in reverse 2 .. I - 1 loop
                  Result (J) := Result (J) + Value * Result (J - 1) + Result (J - 2);
               end loop;
               Result (1) := Result (1) + Value;
            end if;
         end loop;
         return Result;
      end Multiplied;

      P : constant Polynomial := Multiplied (0);
      Q : constant Polynomial := Multiplied (1);
   begin
      return Result : Real_Array (0 .. N - 1) do
         for K in 0 .. Middle - 1 loop
            declare
               Even : constant Long_Float := P (K + 1) + P (K);
               Odd  : constant Long_Float := Q (K + 1) - Q (K);
            begin
               Result (K) := 0.5 * (Even + Odd);
               Result (N - 1 - K) := 0.5 * (Even - Odd);
            end;
         end loop;
      end return;
   end Filter_Of;

   --  Give Output from First on the envelope: Input plus what the filter makes of the output before.
   procedure Shape
     (Input : Real_Array; Filter : Real_Array; Output : in out Real_Array; First : Integer)
   is
      Value : Long_Float;
   begin
      for K in 0 .. Input'Length - 1 loop
         Value := Input (Input'First + K);
         for T in Filter'Range loop
            Value := Value - Filter (T) * Output (First + K - 1 - T);
         end loop;
         Output (First + K) := Long_Float'Max (-Loudest, Long_Float'Min (Loudest, Value));
      end loop;
   end Shape;

   ----------------------------------------------------------------------------------------------------------------
   --  The last filter

   --  The spectrum of up to 128 real samples: lines 0 .. 64.
   type Spectrum is record
      Re, Im : Real_Array (0 .. 64);
   end record;

   function Make_Turns return Real_Array is
   begin
      return Result : Real_Array (0 .. 127) do
         for K in Result'Range loop
            Result (K) := Cos (2.0 * Pi * Long_Float (K) / 128.0);
         end loop;
      end return;
   end Make_Turns;

   Turns : constant Real_Array := Make_Turns;             --  a cosine; the sine is 32 places later

   function Transformed (Samples : Real_Array) return Spectrum is
      Result : Spectrum := (Re | Im => [others => 0.0]);
   begin
      for L in 0 .. 64 loop
         for K in 0 .. Samples'Length - 1 loop
            Result.Re (L) := Result.Re (L) + Samples (Samples'First + K) * Turns (K * L mod 128);
            Result.Im (L) := Result.Im (L) + Samples (Samples'First + K) * Turns ((K * L + 32) mod 128);
         end loop;
      end loop;
      return Result;
   end Transformed;

   --  The first samples with that spectrum.
   procedure Restore (From : Spectrum; Samples : out Real_Array) is
      Sum : Long_Float;
   begin
      for K in 0 .. Samples'Length - 1 loop
         Sum := 0.5 * (From.Re (0) + (if K mod 2 = 0 then From.Re (64) else -From.Re (64)));
         for L in 1 .. 63 loop
            Sum := Sum + From.Re (L) * Turns (K * L mod 128) + From.Im (L) * Turns ((K * L + 32) mod 128);
         end loop;
         Samples (Samples'First + K) := Sum / 64.0;
      end loop;
   end Restore;

   function Slope (Filter : Real_Array) return Long_Float is
     ((Filter (Filter'First) + Product (Filter (Filter'First .. Filter'Last - 1),
                                        Filter (Filter'First + 1 .. Filter'Last)))
      / (1.0 + Product (Filter, Filter)));

   procedure Tilt (Samples : in out Real_Array; By : Long_Float) is
   begin
      for K in reverse Samples'First + 1 .. Samples'Last loop
         Samples (K) := Samples (K) - By * Samples (K - 1);
      end loop;
   end Tilt;

   --  A filter that lowers the frequencies at which the envelope is weak. It has no phase of its own: with the phase
   --  that belongs to such gains the sound is further from that of the original decoder.
   function Lowering (Item : Voice_Core; Envelope : Real_Array; Noisy : Boolean) return Real_Array is
      Shape   : constant Spectrum := Transformed (Envelope);
      Power   : Real_Array (0 .. 64);
      Highest : Long_Float := -15.0;
      Lowest  : Long_Float := 15.0;
      Result  : Spectrum := (Re | Im => [others => 0.0]);
      Factor  : Long_Float;
      Filter  : Real_Array (0 .. Tail_Size - 1);
   begin
      for L in Power'Range loop
         Power (L) := Log (Long_Float'Max (1.0E-31, Shape.Re (L) ** 2 + Shape.Im (L) ** 2), 10.0);
         Highest := Long_Float'Max (Highest, Power (L));
         Lowest := Long_Float'Min (Lowest, Power (L));
      end loop;
      Factor := (Highest - Lowest) * (if Noisy then 5.0 / 13.0 else 5.0 / 14.7);
      --  From here on Power is by how much, as a logarithm, a frequency is changed.
      for L in Power'Range loop
         declare
            Distance : constant Long_Float :=
              (if Highest > Lowest then (Highest - Power (L)) * 64.0 / (Highest - Lowest) - 1.0 else 0.0);
            Step     : constant Natural := Integer'Max (0, Integer (Long_Float'Unbiased_Rounding (Distance)));
         begin
            Power (L) := Factor * Denoising (Item.Strength * 64 + Natural'Min (63, Step));
         end;
      end loop;
      for L in Power'Range loop
         declare
            --  The gain comes in steps.
            Place : constant Long_Float := Long_Float'Max (0.0, (Power (L) - 0.0295) * 70.570526123);
            Step  : constant Natural := Natural (Long_Float'Floor (Long_Float'Min (Place, 1000.0)));
         begin
            Result.Re (L) := (if Step <= 127 then Powers (Step) else Powers (127) * 1.0331663 ** (Step - 127));
         end;
      end loop;
      Restore (Result, Filter);
      if Item.Level then
         Filter (Filter'Last) := 0.0;
         Tilt (Filter, -1.8 * Slope (Filter (0 .. Tail_Size - 2)));
      end if;
      Factor := Product (Filter, Filter);
      if Factor > 0.0 then
         Factor := 1.0 / Sqrt (Factor);
         for Value of Filter loop
            Value := Value * Factor;
         end loop;
      end if;
      return Filter;
   end Lowering;

   --  Take the past that fits Input best for a part of it. Found is False when none fits.
   procedure Smooth_Pitch
     (Item : Voice_Core; Start : Integer; Pitch : Natural; Output : out Real_Array; Found : out Boolean)
   is
      Input : Real_Array renames Item.Cleared (Start .. Start + Half - 1);
      Best  : Natural := 0;
      Most  : Long_Float := 0.0;
      Now   : Long_Float;
      Share : Long_Float;
      First : constant Positive := Integer'Max (Item.Low, Pitch - 3);
   begin
      Output := [others => 0.0];
      --  At least one place is tried.
      for Back in First .. Integer'Max (First, Integer'Min (Item.High, Pitch + 3)) loop
         Now := Product (Input, Item.Cleared (Start - Back .. Start - Back + Half - 1));
         if Now > Most then
            Most := Now;
            Best := Back;
         end if;
      end loop;
      Found := Best > 0;
      if not Found then
         return;
      end if;
      declare
         Past : Real_Array renames Item.Cleared (Start - Best .. Start - Best + Half - 1);
      begin
         Now := Product (Past, Past);
         Found := Now > 0.0;
         if Found then
            Share := (if Most <= Now then Now / (Now + 0.6 * Most) else 0.625);
            for K in 0 .. Half - 1 loop
               Output (Output'First + K) :=
                 Past (Past'First + K) + Share * (Input (Input'First + K) - Past (Past'First + K));
            end loop;
         end if;
      end;
   end Smooth_Pitch;

   --  Filter the half frame of speech at Start, whose envelope is Filter.
   procedure Finish_Half
     (Item   : in out Voice_Core;
      Start  : Natural;
      Filter : Real_Array;
      Source : Innovation;
      Pitch  : Natural;
      Output : out Real_Array)
   is
      N      : constant Positive := Filter'Length;
      Whole  : Real_Array (0 .. Half + Tail_Size - 1) := [others => 0.0];
      Better : Real_Array (0 .. Half - 1);
      Found  : Boolean := False;
      Value  : Long_Float;
      Before : Long_Float := 0.0;
      After  : Long_Float := 0.0;
   begin
      for K in Start .. Start + Half - 1 loop
         Value := Item.Speech (K);
         for T in Filter'Range loop
            Value := Value + Filter (T) * Item.Speech (K - 1 - T);
         end loop;
         Item.Cleared (K) := Value;
      end loop;
      if Source in Pitched_Pulses | Pulses then
         Smooth_Pitch (Item, Start, Pitch, Better, Found);
      end if;
      if not Found then
         Better := Item.Cleared (Start .. Start + Half - 1);
      end if;
      Shape (Better, Filter, Item.Smooth, 0);
      Item.Smooth (-N .. -1) := Item.Smooth (Half - N .. Half - 1);
      Whole (0 .. Half - 1) := Item.Smooth (0 .. Half - 1);
      if Source /= Silence then
         declare
            Envelope : Real_Array (0 .. N + 1) := [0 => 1.0, others => 0.0];
            Sound    : Spectrum := Transformed (Item.Smooth (0 .. Half - 1));
            Change   : Spectrum;
         begin
            Envelope (1 .. N) := Filter;
            Tilt (Envelope, 0.7 * Slope (Filter));
            Change := Transformed (Lowering (Item, Envelope, Source = Noise));
            for L in 0 .. 64 loop
               Value := Sound.Re (L) * Change.Re (L) - Sound.Im (L) * Change.Im (L);
               Sound.Im (L) := Sound.Im (L) * Change.Re (L) + Sound.Re (L) * Change.Im (L);
               Sound.Re (L) := Value;
            end loop;
            Restore (Sound, Whole);
         end;
      end if;
      for K in Item.Tail'Range loop
         Whole (K) := Whole (K) + Item.Tail (K);
      end loop;
      Item.Tail := (if Source = Silence then [0 .. Tail_Size - 1 => 0.0] else Whole (Half .. Whole'Last));
      --  As loud as before.
      for K in 0 .. Half - 1 loop
         Before := Before + abs Item.Speech (Start + K);
         After := After + abs Whole (K);
      end loop;
      Value := (if After = 0.0 then 0.0 else 0.01 * Before / After);
      for K in 0 .. Half - 1 loop
         Item.Gain := Long_Float'Min (0.99 * Item.Gain + Value, 1.0E6);
         Whole (K) := Whole (K) * Item.Gain;
         if Item.High_Pass then
            declare
               Now : constant Long_Float :=
                 0.93980580475 * Whole (K) + 1.9330735188 * Item.Pass_1 - 0.93589198496 * Item.Pass_2;
            begin
               Whole (K) := Now - 1.99997 * Item.Pass_1 + Item.Pass_2;
               Item.Pass_2 := Item.Pass_1;
               Item.Pass_1 := Now;
            end;
         end if;
         Output (Output'First + K) := Whole (K);
      end loop;
   end Finish_Half;

   ----------------------------------------------------------------------------------------------------------------
   --  The excitation

   --  Where noise begins in the table: not random, but it looks so.
   function Noise_Start (Item : Voice_Core; Block, Size : Natural) return Natural is
      X : Unsigned_64 := Unsigned_64 (Block * 1_877 + Item.Count);
   begin
      if X >= 16#FFFF# then
         X := X - 16#FFFF#;
      end if;
      return Natural (((X * 49_995 / ((X mod 9) * 5 + 6)) and 16#FFFF#) mod Unsigned_64 (1_000 - Size));
   end Noise_Start;

   --  Where the pulses of a pitched frame lie: the first one, and by the pitch the others.
   procedure Read_Places
     (Places : out Pulse_Places; Pitch : Two; From : in out Reader; Data : Byte_Array)
   is
      Code   : Natural := Field (From, Data, 6);
      First  : Integer;
      Offset : Integer;
   begin
      Places := (others => <>);
      if Code >= 54 then
         Places.Wide := True;
         Code := Code + (Code - 54) * 3 + Field (From, Data, 2);
      end if;
      First :=
        (if Code <= 13 then 2 * Code - 11
         elsif Code <= 15 then 32 - Code
         elsif Code <= 30 then Code + 3
         else 2 * Code - 27);
      Places.Reach := (if Integer'Min (Pitch (0), Pitch (1)) > 32 then 24 else 16);
      Offset := First;
      while Offset < 0 loop
         Offset := Offset + Pitch (0);
      end loop;
      Places.Count (0) := (Pitch (0) - 1 + Half - Offset) / Pitch (0);
      Places.First (0) := Offset - Places.Reach / 2;
      Offset := Offset + Places.Count (0) * Pitch (0);
      Places.Count (1) := (Pitch (1) - 1 + Frame_Size - Offset) / Pitch (1);
      Places.First (1) := Offset - (Frame_Size + Places.Reach) / 2;
      --  Pulses spread around their place; those of one before the block can reach into it.
      if First < Half then
         while Places.First (1) - Pitch (1) + Places.Reach > 0 loop
            Places.First (1) := Places.First (1) - Pitch (1);
         end loop;
         if First < 0 then
            while Places.First (0) - Pitch (0) + Places.Reach > 0 loop
               Places.First (0) := Places.First (0) - Pitch (0);
            end loop;
         end if;
      end if;
   end Read_Places;

   subtype Half_Frame is Real_Array (0 .. Half - 1);

   --  Add a pulse at Place, and again every Pitch samples when that is not 0.
   procedure Add_Pulse (Into : in out Half_Frame; Size, Place : Natural; Pitch : Natural; Value : Long_Float) is
      Now : Natural := Place;
   begin
      while Now < Size loop
         Into (Now) := Into (Now) + Value;
         exit when Pitch = 0;
         Now := Now + Pitch;
      end loop;
   end Add_Pulse;

   --  The pulses of a block that follow the pitch: some close together at every beat, and one somewhere else.
   procedure Read_Pitched
     (Places : in out Pulse_Places;
      Block  : Natural;
      Pitch  : Positive;
      Into   : in out Half_Frame;
      From   : in out Reader;
      Data   : Byte_Array;
      Good   : out Boolean)
   is
      Beats : constant Boolean := Places.Count (Block) > 0;
      Value : Natural := Field (From, Data, (if Places.Wide and then Block = 0 then 10 else 12));
      Free  : array (0 .. Half - 1) of Boolean := [others => True];
      Place : Integer;
      Start : Integer;
      Reach : Positive;
      Last  : Natural := 0;
      Left  : Natural;
      Sign  : Long_Float;
   begin
      Good := True;
      if Beats then
         declare
            Many  : constant Positive := (if Places.Reach = 24 then 3 else 4);
            Room  : constant Positive := (if Many = 3 then 8 else 4);
         begin
            for K in reverse 0 .. Many - 1 loop
               Place := (Value mod Room) * Many + K + Places.First (Block);
               Sign := (if Value / Room mod 2 = 1 then -1.0 else 1.0);
               while Place < 0 loop
                  Place := Place + Pitch;
               end loop;
               Add_Pulse (Into, Half, Place, Pitch, Sign);
               Value := Value / (2 * Room);
            end loop;
         end;
      else
         declare
            Code  : constant Natural := Value mod 512 / 2;
            Group : constant Natural :=
              (if Code < 79 then 0 elsif Code < 2 * 78 then 1 elsif Code < 3 * 77 then 2 else 3);
            Apart : constant Positive := 2 * Group + 1;
         begin
            Place := Code + 1 - Group * (78 - Group);
            Sign := (if Value / 512 mod 2 = 1 then -1.0 else 1.0);
            Add_Pulse (Into, Half, Place - Apart, 0, Sign);
            Add_Pulse (Into, Half, Place, 0, (if Value mod 2 = 1 then -Sign else Sign));
         end;
      end if;
      --  The one more lies where none of those can.
      Place := Places.First (Block);
      if Beats then
         while Place + Places.Reach < 1 loop
            Place := Place + Pitch;
         end loop;
      end if;
      Reach := 16;
      if Places.Count (0) > 0 then
         Reach := (if Block = 0 then 32 else 8);
         if Block = 1 and then Beats then
            Place := Places.Next;
         end if;
      end if;
      Start := (if Beats then Place - Reach / 2 else 0);
      if Beats then
         while Place < Half loop
            for K in Integer'Max (0, Place) .. Integer'Min (Half, Place + Places.Reach) - 1 loop
               Free (K) := False;
            end loop;
            Place := Place + Pitch;
         end loop;
      end if;
      Left := Field (From, Data, (if Places.Count (0) > 0 then 5 - 2 * Block else 4)) + 1;
      while Left > 0 loop
         Place := Start;
         while Place < 0 loop
            Place := Place + Pitch;
         end loop;
         if Place >= Half then
            Place := 0;
            while Place < Half and then not Free (Place) loop
               Place := Place + 1;
            end loop;
            if Place = Half then
               Good := False;
               return;
            end if;
         end if;
         if Free (Place) then
            Free (Place) := False;
            Left := Left - 1;
            Last := Place;
         end if;
         Start := Start + 1;
      end loop;
      Add_Pulse (Into, Half, Last, Pitch, (if One_Bit (From, Data) then -1.0 else 1.0));
      Left := (Half - Last) mod Pitch;
      Places.Next := (if Left > 0 then Pitch - Left else 0);
   end Read_Pitched;

   --  Pulses at fixed places, five apart, one or two of each series.
   procedure Read_Pulses
     (Kind  : Frame_Kind;
      Size  : Positive;
      Into  : in out Half_Frame;
      From  : in out Reader;
      Data  : Byte_Array)
   is
      Bits   : constant Positive := 5 - Kind.Blocks_Log;
      Sign   : Long_Float;
      First  : Natural;
      Second : Natural;
   begin
      for Series in 0 .. 4 loop
         Sign := (if One_Bit (From, Data) then 1.0 else -1.0);
         First := Field (From, Data, Bits);
         Add_Pulse (Into, Size, Series + 5 * First, 0, Sign);
         if Series < Kind.Pairs then
            Second := Field (From, Data, Bits);
            Add_Pulse (Into, Size, Series + 5 * Second, 0, (if First < Second then -Sign else Sign));
         end if;
      end loop;
   end Read_Pulses;

   --  The excitation of a block that repeats the past. Quarters is its pitch in quarters of a sample; Glide how much
   --  it changes with every sample when it glides, in 65536ths.
   procedure Read_Block
     (Item     : in out Voice_Core;
      Places   : in out Pulse_Places;
      Kind     : Frame_Kind;
      Block    : Natural;
      Start    : Natural;
      Size     : Positive;
      Quarters : Natural;
      Glide    : Integer;
      From     : in out Reader;
      Data     : Byte_Array)
   is
      Weights : constant Real_Array (0 .. 5) := [0.8169, -0.06545, 0.1726, 0.0185, -0.0359, 0.0458];
      E       : Real_Array renames Item.Excitation;
      Fresh   : Half_Frame := [others => 0.0];
      Good    : Boolean := True;
      Code    : Natural;
      Again   : Long_Float;
      Gain    : Long_Float;
      Shift   : Positive;

      --  The past Back samples before Place, between two samples as the filter from Phase on says.
      function Between
        (Filter : Real_List; Taps, Step : Positive; Phase : Natural; Place : Integer; Back : Positive)
         return Long_Float
      is
         Sum : Long_Float := 0.0;
      begin
         for T in 0 .. Taps - 1 loop
            Sum := Sum + E (Place - Back + T) * Filter (T * Step + Phase)
              + E (Place - Back - T - 1) * Filter ((T + 1) * Step - Phase);
         end loop;
         return Sum;
      end Between;
   begin
      if Kind.Source = Pitched_Pulses then
         Read_Pitched (Places, Block, Quarters / 4, Fresh, From, Data, Good);
      else
         Read_Pulses (Kind, Size, Fresh, From, Data);
      end if;
      if not Good then
         declare
            First : constant Natural := Noise_Start (Item, Block, Size);
         begin
            for K in 0 .. Size - 1 loop
               E (Start + K) := WMA_Voice_Tables.Noise (First + K) * Item.Quiet;
            end loop;
         end;
         MSB_Bits.Skip (From, Data, 8);
         return;
      end if;
      Code := Field (From, Data, 7);
      Again := Pitch_Gains (Code);
      Gain := Exp (Product (Item.Pulse_Past, Weights) - 5.2409161640 + Pulse_Gains (Code));
      Shift := 8 / 2 ** Kind.Blocks_Log;
      for K in reverse Item.Pulse_Past'Range loop
         Item.Pulse_Past (K) :=
           (if K >= Shift then Item.Pulse_Past (K - Shift)
            else Long_Float'Max (-2.9957322736, Long_Float'Min (1.6094379124, Pulse_Gains (Code))));
      end loop;
      if Kind.Past = Gliding then
         declare
            Done : Natural := 0;
         begin
            while Done < Size loop
               declare
                  Exact : constant Integer := Item.Old_Pitch * 2 ** 16 + Glide * (Block * Size + Done);
                  Pitch : constant Positive := (Exact + 16#6FFF#) / 2 ** 16;
                  Phase : constant Integer := (Pitch * 2 ** 16 - Exact) * 8 + 16#5_8000#;
                  --  How long the phase stays.
                  Last  : constant Integer :=
                    (if Glide > 0 then Phase / 2 ** 16 else Phase / 2 ** 16 + 1) * 2 ** 16;
                  Many  : constant Positive :=
                    (if Glide = 0 then Size
                     else Integer'Max (1, Integer'Min ((Phase - Last) / Glide / 8, Size - Done)));
               begin
                  for K in Start + Done .. Start + Done + Many - 1 loop
                     E (K) := Between (Pitch_Filter, 9, 17, Phase / 2 ** 16, K, Pitch);
                  end loop;
                  Done := Done + Many;
               end;
            end loop;
         end;
      else
         for K in Start .. Start + Size - 1 loop
            E (K) :=
              (if Quarters mod 4 = 0 then E (K - Quarters / 4)
               else Between (Block_Filter, 8, 4, Quarters mod 4, K, Quarters / 4));
         end loop;
      end if;
      for K in 0 .. Size - 1 loop
         E (Start + K) := Long_Float'Max (-Loudest, Long_Float'Min
           (Loudest, Again * E (Start + K) + Gain * Fresh (K)));
      end loop;
   end Read_Block;

   ----------------------------------------------------------------------------------------------------------------
   --  Frames and groups

   --  The kind of the next frame: two bits at a time, of which three ones go on.
   procedure Read_Kind
     (Item : Voice_Core; Kind : out Kind_Index; Good : out Boolean; From : in out Reader; Data : Byte_Array)
   is
      Depth : Natural := 0;
      Code  : Natural;
   begin
      loop
         Code := Field (From, Data, 2);
         exit when Code < 3 or else Depth = 6;
         Depth := Depth + 1;
      end loop;
      Good := Item.Kinds (3 * Depth + Code) >= 0;
      Kind := Integer'Max (0, Item.Kinds (3 * Depth + Code));
   end Read_Kind;

   --  The pitch of a block that has one of its own, in quarters of a sample. Code is the last one, for the next.
   procedure Read_Pitch
     (Item     : Voice_Core;
      First    : Boolean;
      Code     : in out Natural;
      Quarters : out Natural;
      From     : in out Reader;
      Data     : Byte_Array)
   is
      Fine   : constant Natural := (Item.Knee_1 - Item.Low) * 4;
      Middle : constant Natural := (Item.Knee_2 - Item.Knee_1) * 2;
      Coarse : constant Natural := Item.High - Item.Knee_2;
      Value  : Natural;
   begin
      Value :=
        (if First then Field (From, Data, Item.Codes_Bits)
         else Code - Item.Span + Field (From, Data, Item.Span_Bits));
      Code := Integer'Max (Item.Span, Integer'Min (Item.Codes - Item.Span, Value));
      if Value < Fine then
         Quarters := Item.Low * 4 + Value;
      elsif Value - Fine < Middle then
         Quarters := Item.Knee_1 * 4 + (Value - Fine) * 2;
      elsif Value - Fine - Middle < Coarse then
         Quarters := (Item.Knee_2 + Value - Fine - Middle) * 4;
      else
         Quarters := (Item.High - 1) * 4;
      end if;
   end Read_Pitch;

   procedure Decode_Frame
     (Item   : in out Voice_Core;
      Number : Natural;
      Old    : Real_Array;
      Fresh  : Real_Array;
      Output : out Real_Array;
      Good   : out Boolean;
      From   : in out Reader;
      Data   : Byte_Array)
   is
      Start    : constant Natural := Number * Frame_Size;
      Index    : Kind_Index;
      Kind     : Frame_Kind;
      Blocks   : Positive;
      Size     : Positive;
      Pitch    : array (0 .. 7) of Natural := [others => 0];
      Now      : Natural := 0;
      Glide    : Integer := 0;
      Code     : Natural := 0;
      Quarters : Natural;
      Places   : Pulse_Places;
   begin
      Output := [others => 0.0];
      Read_Kind (Item, Index, Good, From, Data);
      if not Good then
         return;
      end if;
      Kind := Kinds (Index);
      Blocks := 2 ** Kind.Blocks_Log;
      Size := Frame_Size / Blocks;
      if Kind.Past = Gliding then
         Now := Natural'Min (Item.Low + Field (From, Data, Item.Pitch_Bits), Item.High - 1);
         if Item.Old_Kind = No_Past or else 20 * abs (Now - Item.Old_Pitch) > Now + Item.Old_Pitch then
            Item.Old_Pitch := Now;
         end if;
         for B in 0 .. Blocks - 1 loop
            Pitch (B) := ((2 * B + 1) * Now + (2 * Blocks - 2 * B - 1) * Item.Old_Pitch + Blocks) / (2 * Blocks);
         end loop;
         Glide := (Now - Item.Old_Pitch) * 2 ** 16 / Frame_Size;
      end if;
      if Kind.Source = Silence then
         Item.Quiet := Silence_Gains (Field (From, Data, 8));
      elsif Kind.Source = Pitched_Pulses then
         Read_Places (Places, [Pitch (0), Pitch (1)], From, Data);
      end if;
      for B in 0 .. Blocks - 1 loop
         declare
            First  : constant Natural := Start + B * Size;
            Origin : Natural;
            Gain   : Long_Float;
         begin
            if Kind.Past = No_Past then
               if Kind.Source = Silence then
                  Origin := Noise_Start (Item, B, Size);
                  Gain := Item.Quiet;
               else
                  Origin := Field (From, Data, 8);
                  Gain := Block_Gains (Field (From, Data, 6));
               end if;
               Item.Pulse_Past := [others => 0.0];
               for K in 0 .. Size - 1 loop
                  Item.Excitation (First + K) := WMA_Voice_Tables.Noise (Origin + K) * Gain;
               end loop;
            else
               if Kind.Past = Gliding then
                  Quarters := 4 * Pitch (B);
               else
                  Read_Pitch (Item, B = 0, Code, Quarters, From, Data);
                  Pitch (B) := Quarters / 4;
               end if;
               Read_Block (Item, Places, Kind, B, First, Size, Quarters, Glide, From, Data);
            end if;
            Shape
              (Item.Excitation (First .. First + Size - 1),
               Filter_Of (Old, Fresh, (Long_Float (B) + 0.5) / Long_Float (Blocks)), Item.Speech, First);
         end;
      end loop;
      if Item.Finish then
         for H in 0 .. 1 loop
            Finish_Half
              (Item, Start + H * Half, Filter_Of (Old, Fresh, (if H = 0 then 0.5 else 1.0)), Kind.Source, Pitch (0),
               Output (Output'First + H * Half .. Output'First + (H + 1) * Half - 1));
         end loop;
      else
         Output := Item.Speech (Start .. Start + Frame_Size - 1);
      end if;
      Item.Count := (Item.Count + 1) mod 16#FFFF#;
      Item.Old_Kind := Kind.Past;
      Item.Old_Pitch := (case Kind.Past is when No_Past => 0, when Gliding => Now, when By_Block => Pitch (Blocks - 1));
   end Decode_Frame;

   --  Forget the sound, not the place in the chain of packets.
   procedure Forget (Item : in out Voice_Core) is
   begin
      for K in Item.Old_Lines'Range loop
         Item.Old_Lines (K) := Pi * Long_Float (K + 1) / Long_Float (Item.Lines + 1);
      end loop;
      Item.Count := 0;
      Item.Pulse_Past := [others => 0.0];
      Item.Excitation := [others => 0.0];
      Item.Speech := [others => 0.0];
      Item.Old_Pitch := 40;
      Item.Old_Kind := No_Past;
      Item.Quiet := 0.0;
      Item.Cleared := [others => 0.0];
      Item.Smooth := [others => 0.0];
      Item.Tail := [others => 0.0];
      Item.Gain := 0.0;
      Item.Pass_1 := 0.0;
      Item.Pass_2 := 0.0;
   end Forget;

   --  Three frames.
   procedure Decode_Group
     (Item  : in out Voice_Core;
      From  : in out Reader;
      Data  : Byte_Array;
      Into  : in out Sound_Sinks.Sink;
      Fault : out Problem)
   is
      Count  : Natural := Group_Size;
      Lines  : Group_Lines;
      Output : Real_Array (0 .. Group_Size - 1);
      Good   : Boolean;
      First  : constant Natural := Frames (Into);
   begin
      Fault := No_Problem;
      if not One_Bit (From, Data) then
         --  Music, in the manner of the Pro version. No such stream is known.
         Fault := (if MSB_Bits.Overrun (From) then Damaged else Unknown_Feature);
         return;
      end if;
      if One_Bit (From, Data) then
         Count := Field (From, Data, 12);
         if Count > Group_Size then
            Fault := Damaged;
            return;
         end if;
      end if;
      if Item.Predicted then
         Read_Group (Item, Lines, From, Data);
         for F in Lines'Range loop
            Settle (Lines (F) (0 .. Item.Lines - 1));
         end loop;
      end if;
      for F in Lines'Range loop
         if not Item.Predicted then
            Read_Lines (Item.Lines, Lines (F), From, Data);
            for K in 0 .. Item.Lines - 1 loop
               Lines (F) (K) := Lines (F) (K) + Usual (Item, K);
            end loop;
            Settle (Lines (F) (0 .. Item.Lines - 1));
         end if;
         declare
            Old : constant Line_List := (if F = 0 then Item.Old_Lines else Lines (F - 1));
         begin
            Decode_Frame
              (Item, F, Old (0 .. Item.Lines - 1), Lines (F) (0 .. Item.Lines - 1),
               Output (F * Frame_Size .. (F + 1) * Frame_Size - 1), Good, From, Data);
         end;
         if not Good then
            Fault := Damaged;
            return;
         end if;
      end loop;
      if One_Bit (From, Data) then
         --  Something about the stream that sound does not need.
         MSB_Bits.Skip (From, Data, 10 * (Field (From, Data, 4) + 1));
      end if;
      if MSB_Bits.Overrun (From) then
         Fault := Damaged;
         return;
      end if;
      Item.Old_Lines := Lines (2);
      Item.Speech (-Max_Lines .. -1) := Item.Speech (Group_Size - Max_Lines .. Group_Size - 1);
      Item.Excitation (-Max_History .. -1) := Item.Excitation (Group_Size - Max_History .. Group_Size - 1);
      Item.Cleared (-Max_History .. -1) := Item.Cleared (Group_Size - Max_History .. Group_Size - 1);
      Extend (Into, Count, Good);
      if Good then
         Put (Into, 1, First, Output (0 .. Count - 1));
      else
         Fault := Too_Much;
      end if;
   end Decode_Group;

   ----------------------------------------------------------------------------------------------------------------
   --  The stream

   overriding procedure Configure (Item : in out Voice_Core; Stream : Format; Fault : out Problem) is
      Flags : Unsigned_32;
      From  : Reader;
      Data  : Byte_Array (0 .. 23);
      Seen  : array (0 .. 7) of Natural := [others => 0];
      Code  : Natural;
      Range_Of_Pitch : Integer;

      function Set (Bit : Natural) return Boolean is ((Shift_Right (Flags, Bit) and 1) = 1);
   begin
      Fault := Damaged;
      if Stream.Extra_Count /= 46 or else Stream.Block_Align = 0 or else Stream.Channels /= 1 then
         return;
      end if;
      Flags := Reads.U32_LE (Stream.Extra, 18);
      Item.Align := Stream.Block_Align;
      Item.Before_Bits := 3 + Bits_For (Stream.Block_Align);
      Item.Finish := Set (0);
      Code := Natural (Shift_Right (Flags, 2) and 15);
      if Code > 11 then
         return;
      end if;
      Item.Strength := Code;
      Item.Level := Set (6);
      Item.High_Pass := (Shift_Right (Flags, 7) and 15) > 8;
      Item.Lines := (if Set (12) then 16 else 10);
      Item.Shares_B := Set (13);
      Item.Usual_Set := Boolean'Pos (Set (14));
      Data := Stream.Extra (22 .. 45);
      MSB_Bits.Start (From, Data, 0);
      Item.Kinds := [others => -1];
      for Kind in Kind_Index loop
         Code := Field (From, Data, 3);
         if Seen (Code) > 3 then
            return;
         end if;
         Item.Kinds (3 * Code + Seen (Code)) := Kind;
         Seen (Code) := Seen (Code) + 1;
      end loop;
      --  The pitch of a voice: from 1/400 s to 37/2000 s.
      if Stream.Sample_Rate > 48_000 then
         Fault := Unknown_Feature;
         return;
      end if;
      Item.Low := Integer'Max (1, (Stream.Sample_Rate * 256 / 400 + 50) / 256);
      Item.High := Integer'Max (1, (Stream.Sample_Rate * 256 * 37 / 2_000 + 50) / 256);
      Range_Of_Pitch := Item.High - Item.Low;
      if Range_Of_Pitch < 128 or else Item.High + 8 > Max_History then
         --  Too slow or too fast for the way the pitch is coded.
         Fault := Unknown_Feature;
         return;
      end if;
      Item.Pitch_Bits := Bits_For (Range_Of_Pitch);
      Item.Knee_1 := Range_Of_Pitch * 25 / 64;
      Item.Knee_2 := Range_Of_Pitch * 44 / 64;
      Item.Span := Range_Of_Pitch / 128 * 16;
      Item.Span_Bits := 1 + Bits_For (Item.Span);
      Item.Codes := Item.Knee_2 + Item.High + 2 * (Item.Knee_1 - 2 * Item.Low);
      Item.Codes_Bits := Bits_For (Item.Codes);
      Bit_Stores.Prepare (Item.Kept, 256 + Item.Align);
      Item.Reset;
      Fault := No_Problem;
   end Configure;

   --  Decode the group collected.
   procedure Give_Kept (Item : in out Voice_Core; Into : in out Sound_Sinks.Sink; Fault : out Problem) is
      Whole  : constant Byte_Array := Bit_Stores.Bytes (Item.Kept);
      Source : Reader;
   begin
      MSB_Bits.Start (Source, Whole, Whole'First);
      Decode_Group (Item, Source, Whole, Into, Fault);
      Bit_Stores.Clear (Item.Kept);
   end Give_Kept;

   overriding procedure Decode
     (Item   : in out Voice_Core;
      Packet : Byte_Array;
      Into   : in out Sound_Sinks.Sink;
      Where  : out Place;
      Fault  : out Problem)
   is
      From   : Reader;
      Number : Natural;
      Groups : Natural := 0;
      More   : Natural;
      Before : Natural;
      Gapped : Boolean := False;
      Resync : Boolean;
      Fits   : Boolean;
      First  : constant Natural := Frames (Into);

      function Rest return Integer is
        (Integer (Long_Long_Integer (Item.Align) * 8 - MSB_Bits.Bit_Position (From)));

      procedure Fail (Why : Failure) is
      begin
         Fault := Why;
         Bit_Stores.Clear (Item.Kept);
         Item.Lost := True;
      end Fail;
   begin
      Where := (others => <>);
      Fault := No_Problem;
      if Packet'Length < Item.Align then
         Fail (Short);
         return;
      end if;
      declare
         Data : constant Byte_Array (0 .. Byte_Offset (Item.Align) - 1) :=
           Packet (Packet'First .. Packet'First + Byte_Offset (Item.Align) - 1);
      begin
         MSB_Bits.Start (From, Data, 0);
         Number := Field (From, Data, 4);
         if Item.Lost or else (Item.Number >= 0 and then Number /= (Item.Number + 1) mod 16) then
            Gapped := not Item.Lost;
            Item.Reset;
         end if;
         Resync := Item.Number < 0;
         Item.Number := Number;
         Item.Predicted := One_Bit (From, Data);
         loop
            if Rest < 6 + Item.Before_Bits then
               Fail (Damaged);
               return;
            end if;
            More := Field (From, Data, 6);
            Groups := Groups + More;
            exit when More < 63;
         end loop;
         Before := Field (From, Data, Item.Before_Bits);
         if Before > Rest then
            Fail (Damaged);
            return;
         end if;
         if Resync or else Bit_Stores.Count (Item.Kept) = 0 then
            MSB_Bits.Skip (From, Data, Before);
         else
            Bit_Stores.Append (Item.Kept, From, Data, Before, Fits);
            if not Fits then
               Fail (Damaged);
               return;
            end if;
            --  A group that fills the packet goes on in the next.
            if Groups > 0 or else Rest > 0 then
               Give_Kept (Item, Into, Fault);
               if Fault /= No_Problem then
                  Fail (Fault);
                  return;
               end if;
            end if;
         end if;
         --  The time is that of the first group that begins here.
         Where := (Known => Groups > 0, Early => Frames (Into) - First, Strays => not Resync);
         for K in 1 .. Groups - 1 loop
            Decode_Group (Item, From, Data, Into, Fault);
            if Fault /= No_Problem then
               Fail (Fault);
               return;
            end if;
         end loop;
         if Groups > 0 and then Rest > 0 then
            Bit_Stores.Append (Item.Kept, From, Data, Rest, Fits);
            if not Fits then
               Fail (Damaged);
               return;
            end if;
         end if;
      end;
      if Gapped then
         Fault := Gap;
      end if;
   end Decode;

   overriding procedure Drain (Item : in out Voice_Core; Into : in out Sound_Sinks.Sink) is
      Fault : Problem;
   begin
      if Bit_Stores.Count (Item.Kept) > 0 then
         Give_Kept (Item, Into, Fault);
         Item.Lost := Fault /= No_Problem;
      end if;
   end Drain;

   overriding procedure Reset (Item : in out Voice_Core) is
   begin
      Bit_Stores.Clear (Item.Kept);
      Item.Number := -1;
      Item.Lost := False;
      Forget (Item);
   end Reset;

end Audiolib.Internal.WMA_Voice;
