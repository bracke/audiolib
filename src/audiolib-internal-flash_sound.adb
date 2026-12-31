with Ada.Numerics.Long_Elementary_Functions;
with Audiolib.Internal.MSB_Bits;

package body Audiolib.Internal.Flash_Sound is

   use Ada.Numerics.Long_Elementary_Functions;
   use Interfaces;
   use type Byte_Offset;

   --  The step sizes of IMA ADPCM.
   Steps : constant array (Natural range 0 .. 88) of Integer :=
     [7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97, 107,
      118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963,
      1_060, 1_166, 1_282, 1_411, 1_552, 1_707, 1_878, 2_066, 2_272, 2_499, 2_749, 3_024, 3_327, 3_660, 4_026, 4_428,
      4_871, 5_358, 5_894, 6_484, 7_132, 7_845, 8_630, 9_493, 10_442, 11_487, 12_635, 13_899, 15_289, 16_818, 18_500,
      20_350, 22_385, 24_623, 27_086, 29_794, 32_767];

   --  How the size of a code of so many bits moves the step.
   Moves : constant array (2 .. 5, Natural range 0 .. 15) of Integer :=
     [2 => [-1, 2, others => 0],
      3 => [-1, -1, 2, 4, others => 0],
      4 => [-1, -1, -1, -1, 2, 4, 6, 8, others => 0],
      5 => [-1, -1, -1, -1, -1, -1, -1, -1, 1, 2, 4, 6, 8, 10, 13, 16]];

   --  A sample of 16 bits and a step of 6 begin the block of a channel.
   Start_Bits : constant := 22;

   function ADPCM_Frames (Bytes : Natural; Code_Bits : Positive; Channels : Positive) return Natural is
      Bits   : constant Long_Long_Integer := 8 * Long_Long_Integer (Bytes) - 2;
      Whole  : constant Long_Long_Integer :=
        Long_Long_Integer (Channels) * (Start_Bits + (ADPCM_Block - 1) * Long_Long_Integer (Code_Bits));
      Rest   : Long_Long_Integer;
      Result : Long_Long_Integer;
   begin
      if Bits < 0 then
         return 0;
      end if;
      Rest := Bits mod Whole - Long_Long_Integer (Channels) * Start_Bits;
      Result := Bits / Whole * ADPCM_Block
        + (if Rest < 0 then 0 else 1 + Rest / Long_Long_Integer (Channels * Code_Bits));
      return Natural (Result);
   end ADPCM_Frames;

   procedure Decode_ADPCM (Packet : Byte_Array; Channels, Frames : Positive; Into : in out Buffers.Buffer) is
      Portion : constant := 1_024;   --  frames handed over at a time
      Ready  : array (1 .. 2) of Buffers.Integer_Samples (0 .. Portion - 1) := [others => [others => 0]];
      Width  : constant Positive := Code_Bits (Packet);
      Sign  : constant Unsigned_32 := Shift_Left (1, Width - 1);
      Reader : MSB_Bits.Reader;
      Value  : array (1 .. 2) of Integer := [others => 0];
      Index  : array (1 .. 2) of Natural range 0 .. 88 := [others => 0];
      Code   : Unsigned_32;
      Start  : Integer_64;
   begin
      MSB_Bits.Start (Reader, Packet, Packet'First);
      MSB_Bits.Read (Reader, Packet, 2, Code);
      for F in 0 .. Frames - 1 loop
         for C in 1 .. Channels loop
            if F mod ADPCM_Block = 0 then
               MSB_Bits.Read_Signed (Reader, Packet, 16, Start);
               Value (C) := Integer (Start);
               MSB_Bits.Read (Reader, Packet, 6, Code);
               Index (C) := Natural (Code);
            else
               MSB_Bits.Read (Reader, Packet, Width, Code);
               declare
                  Size   : constant Unsigned_32 := Code and (Sign - 1);
                  Step   : Natural := Steps (Index (C));
                  Change : Natural := 0;
               begin
                  --  Each bit of the size is worth half of the one before, and half of the last is always added.
                  for Bit in reverse 0 .. Width - 2 loop
                     if (Size and Shift_Left (1, Bit)) /= 0 then
                        Change := Change + Step;
                     end if;
                     Step := Step / 2;
                  end loop;
                  Change := Change + Step;
                  Value (C) := Integer'Max
                    (-32_768, Integer'Min (32_767, Value (C) + (if (Code and Sign) /= 0 then -Change else Change)));
                  Index (C) := Integer'Max (0, Integer'Min (88, Index (C) + Moves (Width, Natural (Size))));
               end;
            end if;
            Ready (C) (F mod Portion) := Buffers.Sample_32 (Value (C));
            if F mod Portion = Portion - 1 or else F = Frames - 1 then
               Into.Put (C, F - F mod Portion, Ready (C) (0 .. F mod Portion));
            end if;
         end loop;
      end loop;
   end Decode_ADPCM;

   ---------------------------------------------------------------------------------------------------------------
   --  Nellymoser. A block holds the energies of 23 bands, in 2048ths of a power of two, for two transforms of 128 lines
   --  each, and 198 bits for the lines of each transform. How many bits a line has follows from the energies alone.

   Lines       : constant := 128;
   Coded_Lines : constant := 124;
   Header_Bits : constant := 116;
   Line_Bits   : constant := 198;
   Most_Bits   : constant := 6;

   Band_Sizes : constant array (1 .. 23) of Positive :=
     [2, 2, 2, 2, 2, 2, 2, 2, 2, 3, 3, 4, 4, 5, 6, 6, 7, 8, 9, 10, 12, 14, 15];

   --  The energy of the first band, and what is added from band to band.
   First_Energy : constant array (Unsigned_32 range 0 .. 63) of Integer_32 :=
     [3_134, 5_342, 6_870, 7_792, 8_569, 9_185, 9_744, 10_191, 10_631, 11_061, 11_434, 11_770, 12_116, 12_513, 12_925,
      13_300, 13_674, 14_027, 14_352, 14_716, 15_117, 15_477, 15_824, 16_157, 16_513, 16_804, 17_090, 17_401, 17_679,
      17_948, 18_238, 18_520, 18_764, 19_078, 19_381, 19_640, 19_921, 20_205, 20_500, 20_813, 21_162, 21_465, 21_794,
      22_137, 22_453, 22_756, 23_067, 23_350, 23_636, 23_926, 24_227, 24_521, 24_819, 25_107, 25_414, 25_730, 26_120,
      26_497, 26_895, 27_344, 27_877, 28_463, 29_426, 31_355];

   Energy_Change : constant array (Unsigned_32 range 0 .. 31) of Integer_32 :=
     [-11_725, -9_420, -7_910, -6_801, -5_948, -5_233, -4_599, -4_039, -3_507, -3_030, -2_596, -2_170, -1_774, -1_383,
      -1_016, -660, -329, -1, 337, 696, 1_085, 1_512, 1_962, 2_433, 2_968, 3_569, 4_314, 5_279, 6_622, 8_154, 10_076,
      12_975];

   --  The levels of codes of 1 to 6 bits, those of B bits from 2 ** B - 1 on.
   Code_Levels : constant array (Unsigned_32 range 1 .. 126) of Long_Float :=
     [-0.8472560048, 0.7224709988, -1.5247479677, -0.4531480074, 0.3753609955, 1.4717899561, -1.9822579622,
      -1.1929379702, -0.5829370022, -0.0693780035, 0.3909569979, 0.9069200158, 1.4862740040, 2.2215409279,
      -2.3887870312, -1.8067539930, -1.4105420113, -1.0773609877, -0.7995010018, -0.5558109879, -0.3334020078,
      -0.1324490011, 0.0568020009, 0.2548770010, 0.4773550034, 0.7386850119, 1.0443060398, 1.3954459429, 1.8098750114,
      2.3918759823, -2.3893830776, -1.9884680510, -1.7514040470, -1.5643119812, -1.3922129869, -1.2164649963,
      -1.0469499826, -0.8905100226, -0.7645580173, -0.6454579830, -0.5259280205, -0.4059549868, -0.3029719889,
      -0.2096900046, -0.1239869967, -0.0479229987, 0.0257730000, 0.1001340002, 0.1737180054, 0.2585540116,
      0.3522900045, 0.4569880068, 0.5767750144, 0.7003160119, 0.8425520062, 1.0093879700, 1.1821349859, 1.3534560204,
      1.5320819616, 1.7332619429, 1.9722349644, 2.3978140354, -2.5756309032, -2.0573320389, -1.8984919786,
      -1.7727810144, -1.6662600040, -1.5742180347, -1.4993319511, -1.4316639900, -1.3652280569, -1.3000990152,
      -1.2280930281, -1.1588579416, -1.0921250582, -1.0135740042, -0.9202849865, -0.8287050128, -0.7374889851,
      -0.6447759867, -0.5590940118, -0.4857139885, -0.4110319912, -0.3459700048, -0.2851159871, -0.2341620028,
      -0.1870580018, -0.1442500055, -0.1107169986, -0.0739680007, -0.0365610011, -0.0073290002, 0.0203610007,
      0.0479039997, 0.0751969963, 0.0980999991, 0.1220389977, 0.1458999962, 0.1694349945, 0.1970459968, 0.2252430022,
      0.2556869984, 0.2870100141, 0.3197099864, 0.3525829911, 0.3889069855, 0.4334920049, 0.4769459963, 0.5204820037,
      0.5644530058, 0.6122040153, 0.6685929894, 0.7341650128, 0.8032159805, 0.8784040213, 0.9566209912, 1.0397069454,
      1.1293770075, 1.2211159468, 1.3080279827, 1.4024800062, 1.5056819916, 1.6227730513, 1.7724959850, 1.9430880547,
      2.2903931141];

   type Line_Values is array (0 .. Coded_Lines - 1) of Integer_32;

   --  What is left of a number in a register of 16 or 32 bits.
   function In_16 (Value : Integer_64) return Integer_32 is
     (Integer_32 ((Value + 2 ** 15) mod 2 ** 16 - 2 ** 15));
   function In_32 (Value : Integer_64) return Integer_32 is
     (Integer_32 ((Value + 2 ** 31) mod 2 ** 32 - 2 ** 31));

   --  Value * 2 ** Places, rounded down.
   function Scaled (Value : Integer_32; Places : Integer) return Integer_64 is
     (if Places >= 32 then 0
      elsif Places >= 0 then Integer_64 (Value) * 2 ** Places
      elsif Places <= -32 then (if Value < 0 then -1 else 0)
      else (Integer_64 (Value) - Integer_64 (Value) mod 2 ** (-Places)) / 2 ** (-Places));

   --  How far Value can be shifted up in 32 bits.
   function Headroom (Value : Integer_32) return Natural is
      Room : Natural := 0;
   begin
      if Value = 0 then
         return 31;
      end if;
      while Room < 30 and then abs Integer_64 (Value) * 2 ** (Room + 1) < 2 ** 31 loop
         Room := Room + 1;
      end loop;
      return Room;
   end Headroom;

   --  The bits of a line: its level above the common Floor, in units of 2 ** Unit, rounded.
   function Bits_Of (Level, Floor : Integer_32; Unit : Integer) return Natural is
      Above : constant Integer_64 := Scaled (In_32 (Integer_64 (Level) - Integer_64 (Floor)), 1 - Unit);
   begin
      return Natural
        (Integer_64'Max (0, Integer_64'Min (Most_Bits, (Above + 1 - (Above + 1) mod 2) / 2)));
   end Bits_Of;

   function Total_Bits (Levels : Line_Values; Floor : Integer_32; Unit : Integer) return Natural is
      Result : Natural := 0;
      Used   : constant Integer_32 := In_16 (Integer_64 (Floor));
   begin
      for L of Levels loop
         Result := Result + Bits_Of (L, Used, Unit);
      end loop;
      return Result;
   end Total_Bits;

   type Bit_Counts is array (0 .. Coded_Lines - 1) of Natural range 0 .. Most_Bits;

   --  Share out the bits of a transform. The floor under which lines get none is found by steps and then by halving, in
   --  the integer arithmetic of the format, since encoder and decoder have to agree.
   procedure Allocate (Energies : Line_Values; Counts : out Bit_Counts) is
      Slope       : constant := 4_228;
      Slope_Shift : constant := 19;
      Largest     : Integer_32 := 0;
      Levels      : Line_Values;
      Sum         : Integer_32 := 0;
      Shift       : Integer;
      Unit        : Integer;
      Floor       : Integer_32;
      Total       : Natural;
      Tries       : Natural := 1;
   begin
      for E of Energies loop
         Largest := Integer_32'Max (Largest, E);
      end loop;
      Shift := Headroom (Largest) - 16;
      for K in Levels'Range loop
         Levels (K) := In_16 (Scaled (Energies (K), Shift));
         Levels (K) := In_16 (Scaled (3 * Levels (K), -2));
         Sum := Sum + Levels (K);
      end loop;
      Unit := Shift + 11;
      Sum := In_32 (Integer_64 (Sum) - Scaled (Line_Bits, Unit));
      declare
         Room : constant Natural := Headroom (Sum);
      begin
         Sum := In_32 (Scaled (Sum, (if Sum = 0 then 0 else Room)));
         Floor := In_32 (Scaled (In_32 (Slope * Scaled (Sum, -16)), -15));
         Floor := In_32 (Scaled (Floor, Unit - (Slope_Shift + Unit + Room - 31)));
      end;
      Total := Total_Bits (Levels, Floor, Unit);
      if Total /= Line_Bits then
         declare
            Off        : Integer_32 := Integer_32 (Total) - Line_Bits;
            Doublings  : Natural := 0;
            Low, High  : Integer_32;
            Low_Total  : Natural;
            High_Total : Natural;
            Last       : Integer_32 := Floor;
            Last_Total : Natural := Total;
         begin
            while abs Off <= 16_383 loop
               Off := 2 * Off;
               Doublings := Doublings + 1;
            end loop;
            Off := In_32 (Scaled (Off * Slope, -15));
            Off := In_32 (Scaled (Off, Unit - (Slope_Shift + Doublings - 15)));
            while Tries < 20 loop
               Last := Floor;
               Last_Total := Total;
               Floor := In_32 (Integer_64 (Floor) + Integer_64 (Off));
               Total := Total_Bits (Levels, Floor, Unit);
               exit when (Total - Line_Bits) * (Last_Total - Line_Bits) <= 0;
               Tries := Tries + 1;
            end loop;
            --  High gives too many bits, Low not enough.
            if Total > Line_Bits then
               High := Floor;
               High_Total := Total;
               Low := Last;
               Low_Total := Last_Total;
            else
               High := Last;
               High_Total := Last_Total;
               Low := Floor;
               Low_Total := Total;
            end if;
            while Total /= Line_Bits and then Tries <= 19 loop
               declare
                  Middle : constant Integer_32 := In_32 (Scaled (In_32 (Integer_64 (High) + Integer_64 (Low)), -1));
               begin
                  Total := Total_Bits (Levels, Middle, Unit);
                  if Total > Line_Bits then
                     High := Middle;
                     High_Total := Total;
                  else
                     Low := Middle;
                     Low_Total := Total;
                  end if;
               end;
               Tries := Tries + 1;
            end loop;
            if abs (High_Total - Line_Bits) >= abs (Low_Total - Line_Bits) then
               Floor := Low;
               Total := Low_Total;
            else
               Floor := High;
               Total := High_Total;
            end if;
         end;
      end if;
      for K in Counts'Range loop
         Counts (K) := Bits_Of (Levels (K), Floor, Unit);
      end loop;
      --  The last lines go without when these are too many: Total says so, or a damaged floor left its 16 bits.
      declare
         Left : Natural := Line_Bits;
      begin
         for C of Counts loop
            C := Natural'Min (C, Left);
            Left := Left - C;
         end loop;
      end;
   end Allocate;

   --  Count bits from bit First of the block on; the first is the lowest.
   function Field (Data : Nellymoser_Block; First, Count : Natural) return Unsigned_32 is
      Result : Unsigned_32 := 0;
   begin
      for K in 0 .. Count - 1 loop
         if (Shift_Right (Unsigned_32 (Data (1 + Byte_Offset ((First + K) / 8))), (First + K) mod 8) and 1) /= 0 then
            Result := Result or Shift_Left (1, K);
         end if;
      end loop;
      return Result;
   end Field;

   procedure Reset (Item : in out Nellymoser_State) is
   begin
      Item.Tail := [others => 0.0];
      Item.Noise := 1;
   end Reset;

   procedure Decode (Item : in out Nellymoser_State; Data : Nellymoser_Block; Into : out Nellymoser_Samples) is
      Energies : Line_Values;
      Scale    : array (0 .. Coded_Lines - 1) of Long_Float;
      Counts   : Bit_Counts;
      Energy   : Integer_32 := First_Energy (Field (Data, 0, 6));
      Place    : Natural := 6;
      Line     : Natural := 0;
      Spectrum : MDCT.Real_Array (0 .. Lines - 1);
      Time     : MDCT.Real_Array (0 .. 2 * Lines - 1);
   begin
      if MDCT.Size (Item.Plan) = 0 then
         MDCT.Prepare (Item.Plan, 2 * Lines);
      end if;
      for Band in Band_Sizes'Range loop
         if Band > 1 then
            Energy := Energy + Energy_Change (Field (Data, Place, 5));
            Place := Place + 5;
         end if;
         for K in 1 .. Band_Sizes (Band) loop
            Energies (Line) := Energy;
            Scale (Line) := 2.0 ** (Long_Float (Energy) / 2_048.0) / 2.0 ** 18;
            Line := Line + 1;
         end loop;
      end loop;
      Allocate (Energies, Counts);
      for Half in 0 .. 1 loop
         Place := Header_Bits + Half * Line_Bits;
         Spectrum := [others => 0.0];
         for K in Counts'Range loop
            if Counts (K) = 0 then
               --  Noise at its level, of random signs.
               Item.Noise := Item.Noise * 1_664_525 + 1_013_904_223;
               Spectrum (K) :=
                 (if Shift_Right (Item.Noise, 31) = 1 then -1.0 else 1.0) * Sqrt (0.5) * Scale (K);
            else
               Spectrum (K) :=
                 Code_Levels (2 ** Counts (K) - 1 + Field (Data, Place, Counts (K))) * Scale (K);
               Place := Place + Counts (K);
            end if;
         end loop;
         MDCT.Inverse (Item.Plan, Spectrum, Time);
         for K in 0 .. Lines - 1 loop
            declare
               Rise : constant Long_Float := Sin (Ada.Numerics.Pi * (Long_Float (K) + 0.5) / Long_Float (2 * Lines));
               Fall : constant Long_Float := Cos (Ada.Numerics.Pi * (Long_Float (K) + 0.5) / Long_Float (2 * Lines));
            begin
               Into (Half * Lines + K) := Time (K) * Rise + Item.Tail (K) * Fall;
            end;
         end loop;
         Item.Tail := Time (Lines .. 2 * Lines - 1);
      end loop;
   end Decode;

end Audiolib.Internal.Flash_Sound;
