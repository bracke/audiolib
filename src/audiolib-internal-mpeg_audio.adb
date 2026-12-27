with Ada.Numerics.Long_Elementary_Functions;
with Interfaces;
with Audiolib.Internal.MPEG_Audio_Tables;

package body Audiolib.Internal.MPEG_Audio is

   use Ada.Numerics.Long_Elementary_Functions;
   use Interfaces;
   use type Byte;

   package T renames Audiolib.Internal.MPEG_Audio_Tables;

   Pi : constant := Ada.Numerics.Pi;

   ------------------------------------------------------------------------------------------------------------
   --  Frame headers

   type Rate_Row is array (0 .. 14) of Natural;

   --  Bit rates in kbit/s by index; 0 is free format.
   MPEG_1_Rates : constant array (Layer_Number) of Rate_Row :=
     [[0, 32, 64, 96, 128, 160, 192, 224, 256, 288, 320, 352, 384, 416, 448],
      [0, 32, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 384],
      [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]];
   MPEG_2_Rates : constant array (Layer_Number) of Rate_Row :=
     [[0, 32, 48, 56, 64, 80, 96, 112, 128, 144, 160, 176, 192, 224, 256],
      [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160],
      [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160]];

   Sample_Rates : constant array (0 .. 2) of Positive := [44_100, 48_000, 32_000];

   procedure Parse_Header (Data : Byte_Array; From : Byte_Offset; Header : out Frame_Header; Valid : out Boolean) is
      Second, Third, Fourth : Natural;
   begin
      Header := (others => <>);
      Valid := False;
      if From > Data'Last - 3 or else Data (From) /= 16#FF# then
         return;
      end if;
      Second := Natural (Data (From + 1));
      Third := Natural (Data (From + 2));
      Fourth := Natural (Data (From + 3));
      if Second < 16#E0# or else (Second / 8) mod 4 = 1 or else (Second / 2) mod 4 = 0
        or else Third / 16 = 15 or else (Third / 4) mod 4 = 3
      then
         return;
      end if;
      Header.Version := (case (Second / 8) mod 4 is when 3 => MPEG_1, when 2 => MPEG_2, when others => MPEG_2_5);
      Header.Layer := 4 - (Second / 2) mod 4;
      if Header.Version = MPEG_2_5 and then Header.Layer /= 3 then
         return;   --  The extension is defined for Layer III alone.
      end if;
      Header.Checked := Second mod 2 = 0;
      Header.Kbps := (if Header.Version = MPEG_1 then MPEG_1_Rates (Header.Layer) (Third / 16)
                      else MPEG_2_Rates (Header.Layer) (Third / 16));
      Header.Rate_Index := (Third / 4) mod 4;
      Header.Sample_Rate := Sample_Rates (Header.Rate_Index)
        / (case Header.Version is when MPEG_1 => 1, when MPEG_2 => 2, when MPEG_2_5 => 4);
      Header.Mode := Channel_Mode'Val (Fourth / 64);
      Header.Extension := (Fourth / 16) mod 4;
      Header.Channels := (if Header.Mode = Mono then 1 else 2);
      Header.Samples := (case Header.Layer is
                            when 1 => 384,
                            when 2 => 1_152,
                            when 3 => (if Header.Version = MPEG_1 then 1_152 else 576));
      Header.Padding := (if (Third / 2) mod 2 = 0 then 0 elsif Header.Layer = 1 then 4 else 1);
      if Header.Kbps > 0 then
         --  A Layer I frame is a whole number of 4-byte slots.
         Header.Frame_Bytes := Header.Samples * Header.Kbps * 125 / Header.Sample_Rate;
         if Header.Layer = 1 then
            Header.Frame_Bytes := Header.Frame_Bytes / 4 * 4;
         end if;
         Header.Frame_Bytes := Header.Frame_Bytes + Header.Padding;
      end if;
      Valid := True;
   end Parse_Header;

   ------------------------------------------------------------------------------------------------------------
   --  The synthesis filterbank

   --  Cos ((2 k + 1) a Pi / 64) for a in 0 .. 31.
   type Matrix is array (0 .. 31) of Sample_Block (0 .. 31);
   Cosines : constant Matrix :=
     [for A in 0 .. 31 => [for K in 0 .. 31 => Cos (Long_Float ((2 * K + 1) * A) * Pi / 64.0)]];

   --  The window: the prototype filter with the signs that the period of the cosines calls for.
   Window : constant Sample_Block (0 .. 511) :=
     [for N in 0 .. 511 =>
        Long_Float ((if (N / 64) mod 2 = 0 then 1 else -1)
                    * (if N <= 256 then T.Prototype (N) else T.Prototype (512 - N))) / 65_536.0];

   --  Turn one sample of each subband (Input) into 32 output samples of Channel from First on. The caller moves
   --  Newest on when all channels are done.
   procedure Synthesize (Item : in out Decoder; Channel : Channel_Index; Input : Sample_Block; First : Natural) is
      Even  : Sample_Block (0 .. 32);
      Sum   : Long_Float;
      Phase : Natural;
   begin
      for A in 0 .. 31 loop
         Sum := 0.0;
         for K in 0 .. 31 loop
            Sum := Sum + Input (Input'First + K) * Cosines (A) (K);
         end loop;
         Even (A) := Sum;
      end loop;
      Even (32) := 0.0;
      declare
         Current : Sample_Block renames Item.History (Channel) (Item.Newest);
      begin
         --  Entry N is the sum with Cos ((2 k + 1) (N + 16) Pi / 64), which mirrors around 32 and 64.
         for N in 0 .. 63 loop
            Current (N) := (if N <= 16 then Even (N + 16) elsif N <= 48 then -Even (48 - N) else -Even (N - 48));
         end loop;
      end;
      for J in 0 .. 31 loop
         Sum := 0.0;
         for M in 0 .. 15 loop
            Phase := (Item.Newest + 16 - M) mod 16;
            Sum := Sum + Item.History (Channel) (Phase) (J + 32 * (M mod 2)) * Window (J + 32 * M);
         end loop;
         Item.Output (Channel) (First + J) := Sum;
      end loop;
   end Synthesize;

   ------------------------------------------------------------------------------------------------------------
   --  Layers I and II

   --  How a subband's samples are coded: Width bits each; or, in groups of three, Levels values each.
   type Quantizer is record
      Width  : Natural range 0 .. 16 := 0;
      Levels : Natural := 0;
      Group  : Boolean := False;
   end record;

   None      : constant Quantizer := (0, 0, False);
   Three     : constant Quantizer := (5, 3, True);
   Five      : constant Quantizer := (7, 5, True);
   Nine      : constant Quantizer := (10, 9, True);

   function Plain (Width : Positive) return Quantizer is ((Width, 2 ** Width - 1, False));

   --  The sets of quantizers that an allocation index chooses from.
   type Allocation_Kind is (Layer_I, Wide, Medium, Narrow, Least, Low, Low_First);

   --  The quantizer that allocation Index of a band stands for.
   function Quantizer_Of (Kind : Allocation_Kind; Index : Natural) return Quantizer is
     (if Index = 0 then None
      else (case Kind is
               when Layer_I => Plain (Index + 1),
               when Wide    => (if Index = 1 then Three else Plain (Index + 1)),
               when Medium | Narrow | Least | Low_First =>
                 (if Index = 1 then Three
                  elsif Index = 2 then Five
                  elsif (Kind = Least and then Index = 3) or else (Kind = Narrow and then Index = 7)
                    or else (Kind = Medium and then Index = 15)
                  then Plain (16)
                  elsif Index = 3 then Plain (3)
                  elsif Index = 4 then Nine
                  else Plain (Index - 1)),
               when Low     =>
                 (case Index is when 1 => Three, when 2 => Five, when 3 => Nine, when others => Plain (Index))));

   procedure Decode_Layers_1_2
     (Item : in out Decoder; Data : Byte_Array; From : Byte_Offset; Header : Frame_Header; Result : out Problem)
   is
      type Factor_Triple is array (0 .. 2) of Long_Float;

      Lowest     : constant Natural := Header.Kbps / Header.Channels;
      Total      : constant Positive :=
        (if Header.Layer = 1 then 32
         elsif Header.Version /= MPEG_1 then 30
         elsif Header.Kbps = 0 then (if Header.Rate_Index = 1 then 27 else 30)
         elsif Lowest < 56 then (if Header.Rate_Index = 2 then 12 else 8)
         elsif Lowest >= 96 and then Header.Rate_Index /= 1 then 30
         else 27);
      --  Above this band both channels share their samples.
      Joint      : constant Natural :=
        (if Header.Mode = Joint_Stereo then Natural'Min (4 * Header.Extension + 4, Total) else Total);
      Allocation : array (0 .. 31, Channel_Index) of Quantizer := [others => [others => None]];
      Selection  : array (0 .. 31, Channel_Index) of Natural := [others => [others => 2]];
      Scale      : array (0 .. 31, Channel_Index) of Factor_Triple := [others => [others => [others => 0.0]]];
      Value      : Unsigned_32;
      Triple     : array (0 .. 2) of Long_Float := [others => 0.0];
      Per_Group  : constant Positive := (if Header.Layer = 1 then 1 else 3);
      Slots      : array (0 .. 2, Channel_Index) of Sample_Block (0 .. 31);

      function Kind_Of (Band : Natural) return Allocation_Kind is
        (if Header.Layer = 1 then Layer_I
         elsif Header.Version /= MPEG_1 then
           (if Band < 4 then Low_First else Low)
         elsif Total <= 12 then Low
         elsif Band < 3 then Wide
         elsif Band < 11 then Medium
         elsif Band < 23 then Narrow
         else Least);

      --  Bits of an allocation index.
      function Index_Width (Band : Natural) return Positive is
        (if Header.Layer = 1 then 4
         elsif Header.Version /= MPEG_1 then (if Band < 4 then 4 elsif Band < 11 then 3 else 2)
         elsif Total <= 12 then (if Band < 2 then 4 else 3)
         elsif Band < 11 then 4
         elsif Band < 23 then 3
         else 2);

      procedure Get (Count : Natural) is
      begin
         MSB_Bits.Read (Item.Bits, Data, Count, Value);
      end Get;

      function Factor (Index : Unsigned_32) return Long_Float is (2.0 ** (1.0 - Long_Float (Index) / 3.0));

      --  A code as a number between -1 and 1.
      function Fraction (Code, Levels : Natural) return Long_Float is
        (2.0 * Long_Float (Code - Levels / 2) / Long_Float (Levels));

      --  Read what one allocation codes into Triple.
      procedure Read_Samples (Q : Quantizer) is
         Code : Natural;
      begin
         if Q.Group then
            Get (Q.Width);
            Code := Natural (Value);
            for K in Triple'Range loop
               Triple (K) := Fraction (Code mod Q.Levels, Q.Levels);
               Code := Code / Q.Levels;
            end loop;
         else
            for K in 0 .. Per_Group - 1 loop
               Get (Q.Width);
               Triple (K) := Fraction (Natural (Value), Q.Levels);
            end loop;
         end if;
      end Read_Samples;
   begin
      MSB_Bits.Start (Item.Bits, Data, From);
      for Band in 0 .. Total - 1 loop
         for C in 1 .. (if Band < Joint then Header.Channels else 1) loop
            Get (Index_Width (Band));
            if Header.Layer = 1 and then Value = 15 then
               Result := Bad_Side_Info;
               return;
            end if;
            Allocation (Band, C) := Quantizer_Of (Kind_Of (Band), Natural (Value));
         end loop;
         if Band >= Joint then
            Allocation (Band, 2) := Allocation (Band, 1);
         end if;
      end loop;
      if Header.Layer = 2 then
         for Band in 0 .. Total - 1 loop
            for C in 1 .. Header.Channels loop
               if Allocation (Band, C) /= None then
                  Get (2);
                  Selection (Band, C) := Natural (Value);
               end if;
            end loop;
         end loop;
      end if;
      for Band in 0 .. Total - 1 loop
         for C in 1 .. Header.Channels loop
            if Allocation (Band, C) /= None then
               Get (6);
               Scale (Band, C) := [others => Factor (Value)];
               if Selection (Band, C) in 0 | 3 then
                  Get (6);
                  Scale (Band, C) (1) := Factor (Value);
                  Scale (Band, C) (2) := Factor (Value);
               end if;
               if Selection (Band, C) in 0 | 1 then
                  Get (6);
                  Scale (Band, C) (2) := Factor (Value);
               end if;
            end if;
         end loop;
      end loop;
      for Group in 0 .. 11 loop
         Slots := [others => [others => [others => 0.0]]];
         for Band in 0 .. Total - 1 loop
            for C in 1 .. (if Band < Joint then Header.Channels else 1) loop
               if Allocation (Band, C) /= None then
                  Read_Samples (Allocation (Band, C));
                  for Target in C .. (if Band < Joint then C else Header.Channels) loop
                     for K in 0 .. Per_Group - 1 loop
                        Slots (K, Target) (Band) := Triple (K) * Scale (Band, Target) (Group / 4);
                     end loop;
                  end loop;
               end if;
            end loop;
         end loop;
         for K in 0 .. Per_Group - 1 loop
            Item.Newest := (Item.Newest + 1) mod 16;
            for C in 1 .. Header.Channels loop
               Synthesize (Item, C, Slots (K, C), 32 * (Per_Group * Group + K));
            end loop;
         end loop;
      end loop;
      Result := (if MSB_Bits.Overrun (Item.Bits) then Cut_Off else No_Problem);
   end Decode_Layers_1_2;

   ------------------------------------------------------------------------------------------------------------
   --  Layer III: tables

   type Width_List is array (Natural range <>) of Positive;
   type Rate_Class is range 0 .. 7;

   --  The rows of the band tables: 8 kHz has one of its own, 11.025 and 12 kHz share the one of 22.05 kHz.
   function Class_Of (Header : Frame_Header) return Rate_Class is
     (case Header.Version is
         when MPEG_2_5 => (if Header.Rate_Index = 2 then 1 else 0),
         when MPEG_2   => Rate_Class (2 + Header.Rate_Index),
         when MPEG_1   => Rate_Class (5 + Header.Rate_Index));

   subtype Long_Row is Width_List (0 .. 21);
   subtype Short_Row is Width_List (0 .. 12);

   --  The widths of the scale factor bands of long blocks, and of each window of short ones.
   Long_Widths : constant array (Rate_Class) of Long_Row :=
     [0 | 2 => [6, 6, 6, 6, 6, 6, 8, 10, 12, 14, 16, 20, 24, 28, 32, 38, 46, 52, 60, 68, 58, 54],
      1 => [12, 12, 12, 12, 12, 12, 16, 20, 24, 28, 32, 40, 48, 56, 64, 76, 90, 2, 2, 2, 2, 2],
      3 => [6, 6, 6, 6, 6, 6, 8, 10, 12, 14, 16, 18, 22, 26, 32, 38, 46, 54, 62, 70, 76, 36],
      4 => [6, 6, 6, 6, 6, 6, 8, 10, 12, 14, 16, 20, 24, 28, 32, 38, 46, 52, 60, 68, 58, 54],
      5 => [4, 4, 4, 4, 4, 4, 6, 6, 8, 8, 10, 12, 16, 20, 24, 28, 34, 42, 50, 54, 76, 158],
      6 => [4, 4, 4, 4, 4, 4, 6, 6, 6, 8, 10, 12, 16, 18, 22, 28, 34, 40, 46, 54, 54, 192],
      7 => [4, 4, 4, 4, 4, 4, 6, 6, 8, 10, 12, 16, 20, 24, 30, 38, 46, 56, 68, 84, 102, 26]];
   Short_Widths : constant array (Rate_Class) of Short_Row :=
     [0 => [4, 4, 4, 6, 8, 10, 12, 14, 18, 24, 30, 40, 18],
      1 => [8, 8, 8, 12, 16, 20, 24, 28, 36, 2, 2, 2, 26],
      2 => [4, 4, 4, 6, 6, 8, 10, 14, 18, 26, 32, 42, 18],
      3 => [4, 4, 4, 6, 8, 10, 12, 14, 18, 24, 32, 44, 12],
      4 => [4, 4, 4, 6, 8, 10, 12, 14, 18, 24, 30, 40, 18],
      5 => [4, 4, 4, 4, 6, 8, 10, 12, 14, 18, 22, 30, 56],
      6 => [4, 4, 4, 4, 6, 6, 10, 12, 14, 16, 20, 26, 66],
      7 => [4, 4, 4, 4, 6, 8, 12, 16, 20, 26, 34, 42, 12]];

   --  A decoding table: the codes with their first bits taken as a number of 19 bits, and for each value of the first
   --  Quick bits, the code that holds it.
   Longest : constant := 19;
   Quick   : constant := 8;
   type Start_List is array (1 .. 257) of Natural;
   type Quick_List is array (0 .. 2 ** Quick - 1) of Positive range 1 .. 256;
   type Code_List is array (1 .. 256) of T.Pair_Code;
   type Code_Table is record
      Codes  : Code_List := [others => (1, 0, 0)];
      Starts : Start_List := [others => 2 ** Longest];
      First  : Quick_List := [others => 1];
   end record;

   function Build (Codes : T.Pair_Codes) return Code_Table is
      Result : Code_Table;
      Next   : Natural := 0;
      Place  : Positive := 1;
   begin
      for K in Codes'Range loop
         Result.Codes (K) := Codes (K);
         Result.Starts (K) := Next;
         Next := Next + 2 ** (Longest - Codes (K).Length);
      end loop;
      pragma Assert (Next = 2 ** Longest);
      for V in Quick_List'Range loop
         while Result.Starts (Place + 1) <= V * 2 ** (Longest - Quick) loop
            Place := Place + 1;
         end loop;
         Result.First (V) := Place;
      end loop;
      return Result;
   end Build;

   type Book is range 0 .. 15;
   Books : constant array (Book) of Code_Table :=
     [1 => Build (T.Codes_1), 2 => Build (T.Codes_2), 3 => Build (T.Codes_3), 5 => Build (T.Codes_5),
      6 => Build (T.Codes_6), 7 => Build (T.Codes_7), 8 => Build (T.Codes_8), 9 => Build (T.Codes_9),
      10 => Build (T.Codes_10), 11 => Build (T.Codes_11), 12 => Build (T.Codes_12), 13 => Build (T.Codes_13),
      14 => Build (T.Codes_16), 15 => Build (T.Codes_15), 0 => Build (T.Codes_24), 4 => <>];

   type Table_Select is range 0 .. 31;

   --  Tables 0, 4 and 14 have no codes: their values are zero. Tables 16 to 23 and 24 to 31 share their codes.
   function Book_Of (Table : Table_Select) return Book is
     (case Table is when 16 .. 23 => 14, when 24 .. 31 => 0, when others => Book (Table mod 16));
   function Is_Empty (Table : Table_Select) return Boolean is (Table in 0 | 4 | 14);
   Extra_Bits : constant array (Table_Select range 16 .. 31) of Positive :=
     [1, 2, 3, 4, 6, 8, 10, 13, 4, 5, 6, 7, 8, 9, 11, 13];

   type Block_Kind is (Normal, Start, Short, Stop);
   type Region_Tables is array (0 .. 2) of Table_Select;
   type Region_Ends is array (0 .. 2) of Natural;
   type Window_Gains is array (0 .. 2) of Natural;
   type Shared_Bands is array (0 .. 3) of Boolean;

   --  The side information of one channel of a granule.
   type Granule_Info is record
      Length      : Natural := 0;
      Pairs       : Natural := 0;
      Gain        : Natural := 0;
      Compress    : Natural := 0;
      Kind        : Block_Kind := Normal;
      Mixed       : Boolean := False;
      Tables      : Region_Tables := [others => 0];
      Ends        : Region_Ends := [others => Lines];    --  lines
      Window_Gain : Window_Gains := [others => 0];
      Boost       : Boolean := False;
      Coarse      : Boolean := False;
      Short_Quads : Boolean := False;                    --  the 4-bit codes for groups of four
      Shared      : Shared_Bands := [others => False];
   end record;
   type Granule_Pair is array (0 .. 1, Channel_Index) of Granule_Info;

   --  The bands of a granule in the order of its scale factors: long ones, then short ones window by window.
   type Band_Map is record
      Count  : Natural := 0;
      Long   : Natural := 0;       --  how many of them are long
      Widths : Width_List (0 .. 38) := [others => 1];
   end record;

   function Bands_Of (Header : Frame_Header; Info : Granule_Info) return Band_Map is
      Class  : constant Rate_Class := Class_Of (Header);
      Result : Band_Map;

      procedure Add (Width : Positive) is
      begin
         Result.Widths (Result.Count) := Width;
         Result.Count := Result.Count + 1;
      end Add;
   begin
      if Info.Kind /= Short then
         Result.Long := 22;
      elsif Info.Mixed then
         Result.Long := (if Header.Version = MPEG_1 then 8 else 6);
      end if;
      for K in 0 .. Result.Long - 1 loop
         Add (Long_Widths (Class) (K));
      end loop;
      if Info.Kind = Short then
         for K in (if Info.Mixed then 3 else 0) .. 12 loop
            for Window in 0 .. 2 loop
               Add (Short_Widths (Class) (K));
            end loop;
         end loop;
      end if;
      return Result;
   end Bands_Of;

   procedure Read_Side_Info
     (Item    : in out Decoder;
      Data    : Byte_Array;
      From    : Byte_Offset;
      Header  : Frame_Header;
      Granule : out Granule_Pair;
      Back    : out Natural;
      Valid   : out Boolean)
   is
      First_Version : constant Boolean := Header.Version = MPEG_1;

      function Get (Count : Natural) return Natural is
         Value : Unsigned_32;
      begin
         MSB_Bits.Read (Item.Bits, Data, Count, Value);
         return Natural (Value);
      end Get;

      Ignored : Natural;
      Regions : array (0 .. 1) of Natural;
      Map     : Band_Map;
      Line    : Natural;
      Band    : Natural;
   begin
      Granule := [others => [others => <>]];
      Valid := False;
      MSB_Bits.Start (Item.Bits, Data, From);
      Back := Get (if First_Version then 9 else 8);
      Ignored := Get (if First_Version then (if Header.Channels = 1 then 5 else 3) else Header.Channels);
      pragma Unreferenced (Ignored);
      if First_Version then
         for C in 1 .. Header.Channels loop
            for K in Shared_Bands'Range loop
               Granule (1, C).Shared (K) := Get (1) = 1;
            end loop;
         end loop;
      end if;
      for G in 0 .. (if First_Version then 1 else 0) loop
         for C in 1 .. Header.Channels loop
            declare
               Info : Granule_Info renames Granule (G, C);
            begin
               Info.Length := Get (12);
               Info.Pairs := Get (9);
               Info.Gain := Get (8);
               Info.Compress := Get (if First_Version then 4 else 9);
               if Info.Pairs > Lines / 2 then
                  return;
               end if;
               if Get (1) = 1 then
                  Info.Kind := Block_Kind'Val (Get (2));
                  if Info.Kind = Normal then
                     return;
                  end if;
                  Info.Mixed := Get (1) = 1;
                  Info.Tables (0) := Table_Select (Get (5));
                  Info.Tables (1) := Table_Select (Get (5));
                  for W in Window_Gains'Range loop
                     Info.Window_Gain (W) := Get (3);
                  end loop;
                  Regions := [(if Info.Kind = Short and then not Info.Mixed then 8 else 7), 39];
               else
                  for K in Region_Tables'Range loop
                     Info.Tables (K) := Table_Select (Get (5));
                  end loop;
                  Regions (0) := Get (4);
                  Regions (1) := Get (3);
               end if;
               Info.Boost := (if First_Version then Get (1) = 1 else Info.Compress >= 500);
               Info.Coarse := Get (1) = 1;
               Info.Short_Quads := Get (1) = 1;
               if Info.Kind = Short then
                  Info.Shared := [others => False];
               end if;
               Map := Bands_Of (Header, Info);
               Line := 0;
               Band := 0;
               for K in Regions'Range loop
                  for Unused in 0 .. Regions (K) loop
                     exit when Band = Map.Count;
                     Line := Line + Map.Widths (Band);
                     Band := Band + 1;
                  end loop;
                  Info.Ends (K) := Line;
               end loop;
            end;
         end loop;
      end loop;
      Valid := True;
   end Read_Side_Info;

   ------------------------------------------------------------------------------------------------------------
   --  Layer III: scale factors

   type Position_List is array (0 .. 38) of Integer;     --  intensity positions; -1 is none

   --  How many bands each of the four groups has, for long, mixed and short blocks.
   type Group_Counts is array (0 .. 3) of Natural;
   type Block_Shape is (All_Long, Partly_Short, All_Short);
   type Group_Row is array (Block_Shape) of Group_Counts;

   MPEG_1_Groups : constant Group_Row := [[6, 5, 5, 5], [8, 9, 6, 12], [9, 9, 6, 12]];
   --  MPEG-2, by the range of the compression value; the last three for the right channel with intensity stereo.
   MPEG_2_Groups : constant array (0 .. 5) of Group_Row :=
     [[[6, 5, 5, 5], [6, 9, 9, 9], [9, 9, 9, 9]],
      [[6, 5, 7, 3], [6, 9, 12, 6], [9, 9, 12, 6]],
      [[11, 10, 0, 0], [15, 18, 0, 0], [18, 18, 0, 0]],
      [[7, 7, 7, 0], [6, 15, 12, 0], [12, 12, 12, 0]],
      [[6, 6, 6, 3], [6, 12, 9, 6], [12, 9, 9, 6]],
      [[8, 8, 5, 0], [6, 18, 9, 0], [15, 12, 9, 0]]];

   Boosts : constant array (11 .. 20) of Positive := [1, 1, 1, 1, 2, 2, 3, 3, 3, 2];

   --  Read the scale factors, which take Used bits.
   procedure Read_Factors
     (Item      : in out Decoder;
      Data      : Byte_Array;
      Header    : Frame_Header;
      Info      : Granule_Info;
      Map       : Band_Map;
      Channel   : Channel_Index;
      Positions : out Position_List;
      Used      : out Natural)
   is
      Shape  : constant Block_Shape :=
        (if Info.Kind /= Short then All_Long elsif Info.Mixed then Partly_Short else All_Short);
      Groups : Group_Counts;
      Widths : Group_Counts;
      Band   : Natural := 0;
      Value  : Unsigned_32;
      List   : Factor_List renames Item.Factors (Channel);
   begin
      Positions := [others => 0];
      Used := 0;
      if Header.Version = MPEG_1 then
         declare
            --  The two widths that each compression value stands for.
            First  : constant array (0 .. 15) of Natural := [0, 0, 0, 0, 3, 1, 1, 1, 2, 2, 2, 3, 3, 3, 4, 4];
            Second : constant array (0 .. 15) of Natural := [0, 1, 2, 3, 0, 1, 2, 3, 1, 2, 3, 1, 2, 3, 2, 3];
         begin
            Groups := MPEG_1_Groups (Shape);
            Widths := [First (Info.Compress), First (Info.Compress), Second (Info.Compress), Second (Info.Compress)];
         end;
      else
         declare
            Intensity : constant Boolean :=
              Header.Mode = Joint_Stereo and then Header.Extension mod 2 = 1 and then Channel = 2;
            Code      : constant Natural := (if Intensity then Info.Compress / 2 else Info.Compress);
            Row       : Natural range 0 .. 5;
         begin
            if Intensity then
               if Code < 180 then
                  Row := 3;
                  Widths := [Code / 36, (Code mod 36) / 6, Code mod 6, 0];
               elsif Code < 244 then
                  Row := 4;
                  Widths := [(Code - 180) / 16, ((Code - 180) / 4) mod 4, (Code - 180) mod 4, 0];
               else
                  Row := 5;
                  Widths := [(Code - 244) / 3, (Code - 244) mod 3, 0, 0];
               end if;
            elsif Code < 400 then
               Row := 0;
               Widths := [Code / 80, (Code / 16) mod 5, (Code / 4) mod 4, Code mod 4];
            elsif Code < 500 then
               Row := 1;
               Widths := [(Code - 400) / 20, ((Code - 400) / 4) mod 5, (Code - 400) mod 4, 0];
            else
               Row := 2;
               Widths := [(Code - 500) / 3, (Code - 500) mod 3, 0, 0];
            end if;
            Groups := MPEG_2_Groups (Row) (Shape);
         end;
      end if;
      for G in Groups'Range loop
         for K in 1 .. Groups (G) loop
            if not Info.Shared (G) then
               MSB_Bits.Read (Item.Bits, Data, Widths (G), Value);
               List (Band) := Natural (Value);
               Used := Used + Widths (G);
            end if;
            --  In MPEG-2 the largest value of a width says that a band has no intensity position.
            Positions (Band) :=
              (if Header.Version /= MPEG_1 and then Widths (G) > 0 and then List (Band) = 2 ** Widths (G) - 1 then -1
               else List (Band));
            Band := Band + 1;
         end loop;
      end loop;
      --  The last bands have no factors.
      for K in Band .. Map.Count - 1 loop
         List (K) := 0;
      end loop;
   end Read_Factors;

   --  The factor of the lines of Band.
   function Step_Of (Header : Frame_Header; Info : Granule_Info; Map : Band_Map; List : Factor_List; Band : Natural)
                     return Long_Float
   is
      Quarter : Integer := Info.Gain - 210;          --  the exponent of 2, times 4
      Factor  : Natural := List (Band);
   begin
      if Band >= Map.Long then
         Quarter := Quarter - 8 * Info.Window_Gain ((Band - Map.Long) mod 3);
      elsif Info.Boost and then Band in Boosts'Range then
         Factor := Factor + Boosts (Band);
      end if;
      Quarter := Quarter - Factor * (if Info.Coarse then 4 else 2);
      --  Mid/side stereo is normalised by 1 / Sqrt (2) here.
      if Header.Mode = Joint_Stereo and then Header.Extension >= 2 then
         Quarter := Quarter - 2;
      end if;
      return 2.0 ** (Long_Float (Quarter) / 4.0);
   end Step_Of;

   ------------------------------------------------------------------------------------------------------------
   --  Layer III: spectrum

   Largest_Value : constant := 15 + 2 ** 13 - 1;
   type Power_Table is array (0 .. Largest_Value) of Long_Float;
   function Build_Powers return Power_Table is
      Result : Power_Table := [others => 0.0];
   begin
      for K in 1 .. Largest_Value loop
         Result (K) := Long_Float (K) ** (4.0 / 3.0);
      end loop;
      return Result;
   end Build_Powers;
   Powers : constant Power_Table := Build_Powers;

   --  Read the lines of a granule into Into, scaled. Not Valid: the pairs take more than the granule's data. Data
   --  starts at index 0.
   procedure Read_Spectrum
     (Data   : Byte_Array;
      From   : Natural;           --  bits
      Last   : Natural;           --  the bit behind the granule's data
      Header : Frame_Header;
      Info   : Granule_Info;
      Map    : Band_Map;
      List   : Factor_List;
      Into   : out Sample_Block;
      Valid  : out Boolean)
   is
      Place : Natural := From;

      --  The Count (at most 24) bits at Place; zeros behind the data.
      function Peek (Count : Positive) return Natural is
         Result : Unsigned_32 := 0;
         First  : constant Byte_Offset := Byte_Offset (Place / 8);
      begin
         for K in Byte_Offset range 0 .. 3 loop
            Result := Shift_Left (Result, 8)
              or (if First + K <= Data'Last then Unsigned_32 (Data (First + K)) else 0);
         end loop;
         return Natural (Shift_Right (Shift_Left (Result, Place mod 8), 32 - Count));
      end Peek;

      Band     : Natural := 0;
      Band_End : Natural := Map.Widths (0);
      Step     : Long_Float := Step_Of (Header, Info, Map, List, 0);
      Line     : Natural := 0;
      Region   : Natural := 0;

      --  Store a value with its sign bit.
      procedure Put (Value : Natural) is
      begin
         if Line = Band_End then
            Band := Band + 1;
            Band_End := Band_End + Map.Widths (Band);
            Step := Step_Of (Header, Info, Map, List, Band);
         end if;
         if Value > 0 then
            Into (Line) := (if Peek (1) = 1 then -Powers (Value) else Powers (Value)) * Step;
            Place := Place + 1;
         end if;
         Line := Line + 1;
      end Put;
   begin
      Into := [others => 0.0];
      Valid := True;
      while Line < 2 * Info.Pairs loop
         while Region < 2 and then Line >= Info.Ends (Region) loop
            Region := Region + 1;
         end loop;
         declare
            Table : constant Table_Select := Info.Tables (Region);
            Code  : T.Pair_Code := (1, 0, 0);

            procedure Put_Escaped (Value : Natural) is
               Extra : Natural := 0;
            begin
               if Value = 15 and then Table >= 16 then
                  Extra := Peek (Extra_Bits (Table));
                  Place := Place + Extra_Bits (Table);
               end if;
               Put (Value + Extra);
            end Put_Escaped;
         begin
            if not Is_Empty (Table) then
               declare
                  Tree  : Code_Table renames Books (Book_Of (Table));
                  Value : constant Natural := Peek (Longest);
                  Index : Positive := Tree.First (Value / 2 ** (Longest - Quick));
               begin
                  while Tree.Starts (Index + 1) <= Value loop
                     Index := Index + 1;
                  end loop;
                  Code := Tree.Codes (Index);
                  Place := Place + Code.Length;
               end;
            end if;
            Put_Escaped (Code.X);
            Put_Escaped (Code.Y);
         end;
         if Place > Last then
            Valid := False;
            return;
         end if;
      end loop;
      --  Groups of four values of at most 1 fill the rest of the data. A group that the data cuts off does not count.
      while Line <= Lines - 4 and then Place < Last loop
         declare
            Bits  : constant Natural := Peek (6);
            Quad  : Natural;       --  the values, the first one in the highest bit
            Size  : Positive;
            Signs : Natural := 0;
         begin
            if Info.Short_Quads then
               Quad := 15 - Bits / 4;
               Size := 4;
            elsif Bits >= 32 then
               Quad := 0;
               Size := 1;
            elsif Bits >= 16 then
               Size := 4;
               Quad := (case Bits / 4 is when 4 => 2, when 5 => 1, when 6 => 4, when others => 8);
            elsif Bits >= 6 then
               Size := 5;
               Quad := (case Bits / 2 is when 3 => 9, when 4 => 6, when 5 => 3, when 6 => 10, when others => 12);
            else
               Size := 6;
               Quad := (case Bits is when 0 => 11, when 1 => 15, when 2 => 13, when 3 => 14, when 4 => 7,
                                     when others => 5);
            end if;
            for K in 0 .. 3 loop
               Signs := Signs + (Quad / 2 ** K) mod 2;
            end loop;
            exit when Place + Size + Signs > Last;
            Place := Place + Size;
            for K in reverse 0 .. 3 loop
               Put ((Quad / 2 ** K) mod 2);
            end loop;
         end;
      end loop;
   end Read_Spectrum;

   ------------------------------------------------------------------------------------------------------------
   --  Layer III: stereo

   Root_2 : constant Long_Float := Sqrt (2.0);

   --  Undo joint stereo. Info is the right channel's.
   procedure Join
     (Spectrum : in out Line_Planes; Header : Frame_Header; Info : Granule_Info; Map : Band_Map;
      Positions : Position_List)
   is
      Middle    : constant Boolean := Header.Extension >= 2;
      Intensity : constant Boolean := Header.Extension mod 2 = 1;
      Windows   : constant Positive := (if Info.Kind = Short then 3 else 1);
      Places    : Position_List := Positions;
      Highest   : array (0 .. 2) of Integer := [others => -1];    --  the last band with sound on the right, per window
      Line      : Natural := 0;
      Left, Right : Long_Float;
      Use_Left, Use_Right : Long_Float;
   begin
      if Intensity then
         for B in 0 .. Map.Count - 1 loop
            if (for some K in Line .. Line + Map.Widths (B) - 1 => Spectrum (2) (K) /= 0.0) then
               Highest (if Windows = 1 then 0 else B mod 3) := B;
            end if;
            Line := Line + Map.Widths (B);
         end loop;
         if Windows = 1 then
            Highest := [others => Highest (0)];
         elsif Map.Long > 0 then
            Highest := [others => Integer'Max (Highest (0), Integer'Max (Highest (1), Highest (2)))];
         end if;
         --  The last band has no position of its own: it takes that of the band before, or the middle when that
         --  has sound on the right.
         for W in 0 .. Windows - 1 loop
            declare
               Final  : constant Natural := Map.Count - Windows + W;
               Before : constant Natural := Final - Windows;
            begin
               Places (Final) := (if Highest (Final mod 3) >= Before then (if Header.Version = MPEG_1 then 3 else 0)
                                  else Places (Before));
            end;
         end loop;
      end if;
      Line := 0;
      for B in 0 .. Map.Count - 1 loop
         if Intensity and then B > Highest (B mod 3)
           and then Places (B) in 0 .. (if Header.Version = MPEG_1 then 6 else 63)
         then
            if Header.Version = MPEG_1 then
               --  The ratio of left to right is the tangent of the position times 15 degrees.
               declare
                  Angle : constant Long_Float := Long_Float (Places (B)) * Pi / 12.0;
                  Total : constant Long_Float := Sin (Angle) + Cos (Angle);
               begin
                  Use_Left := (if Places (B) = 6 then 1.0 else Sin (Angle) / Total);
                  Use_Right := (if Places (B) = 6 then 0.0 else Cos (Angle) / Total);
               end;
            else
               Use_Left := 1.0;
               Use_Right := 2.0 ** (-Long_Float ((Places (B) + 1) / 2 * (1 + Info.Compress mod 2)) / 4.0);
               if Places (B) mod 2 = 1 then
                  Use_Left := Use_Right;
                  Use_Right := 1.0;
               end if;
            end if;
            if Middle then
               --  Step_Of normalised for mid/side.
               Use_Left := Use_Left * Root_2;
               Use_Right := Use_Right * Root_2;
            end if;
            for K in Line .. Line + Map.Widths (B) - 1 loop
               Left := Spectrum (1) (K);
               Spectrum (1) (K) := Left * Use_Left;
               Spectrum (2) (K) := Left * Use_Right;
            end loop;
         elsif Middle then
            for K in Line .. Line + Map.Widths (B) - 1 loop
               Left := Spectrum (1) (K);
               Right := Spectrum (2) (K);
               Spectrum (1) (K) := Left + Right;
               Spectrum (2) (K) := Left - Right;
            end loop;
         end if;
         Line := Line + Map.Widths (B);
      end loop;
   end Join;

   ------------------------------------------------------------------------------------------------------------
   --  Layer III: from spectrum to subbands

   Alias_Factors : constant Sample_Block (0 .. 7) := [0.6, 0.535, 0.33, 0.185, 0.095, 0.041, 0.0142, 0.0037];
   Alias_Keep    : constant Sample_Block (0 .. 7) :=
     [for K in 0 .. 7 => 1.0 / Sqrt (1.0 + Alias_Factors (K) ** 2)];

   type Long_Matrix is array (0 .. 35) of Sample_Block (0 .. 17);
   Long_Cosines : constant Long_Matrix :=
     [for N in 0 .. 35 => [for K in 0 .. 17 => Cos (Pi / 72.0 * Long_Float ((2 * N + 19) * (2 * K + 1)))]];
   type Short_Matrix is array (0 .. 11) of Sample_Block (0 .. 5);
   Short_Cosines : constant Short_Matrix :=
     [for N in 0 .. 11 => [for K in 0 .. 5 => Cos (Pi / 24.0 * Long_Float ((2 * N + 7) * (2 * K + 1)))]];

   Long_Window  : constant Sample_Block (0 .. 35) := [for N in 0 .. 35 => Sin (Pi / 36.0 * (Long_Float (N) + 0.5))];
   Short_Window : constant Sample_Block (0 .. 11) := [for N in 0 .. 11 => Sin (Pi / 12.0 * (Long_Float (N) + 0.5))];

   --  The window of a block between long and short ones: flat, then short, then nothing; Stop is its mirror.
   Start_Window : constant Sample_Block (0 .. 35) :=
     [for N in 0 .. 35 =>
        (if N < 18 then Long_Window (N) elsif N < 24 then 1.0 elsif N < 30 then Short_Window (N - 18) else 0.0)];

   procedure Transform
     (Item : in out Decoder; Channel : Channel_Index; Spectrum : in out Sample_Block; Header : Frame_Header;
      Info : Granule_Info; Map : Band_Map; First : Natural)
   is
      --  Subbands with long blocks: all but those of short ones; two in a mixed block, four at 8 kHz.
      Long_Bands : constant Natural :=
        (if Info.Kind /= Short then Bands elsif not Info.Mixed then 0 elsif Class_Of (Header) = 1 then 4 else 2);
      --  Of a block with the mixed flag, the lowest subbands always have the normal window.
      Plain_Bands : constant Natural := (if not Info.Mixed then 0 elsif Class_Of (Header) = 1 then 4 else 2);
      Ordered    : Sample_Block (0 .. Lines - 1);
      Block      : Sample_Block (0 .. 35);
      Sum        : Long_Float;
      Slot       : Sample_Block (0 .. 31);
      Subband    : array (0 .. 17) of Sample_Block (0 .. 31);
      Overlap    : Sample_Block renames Item.Overlap (Channel);
   begin
      if Info.Kind = Short then
         --  Short bands come window by window; the transform takes the windows interleaved.
         declare
            Line : Natural := 0;
            Band : Natural := Map.Long;
         begin
            for K in 0 .. Map.Long - 1 loop
               Line := Line + Map.Widths (K);
            end loop;
            while Band < Map.Count loop
               for K in 0 .. Map.Widths (Band) - 1 loop
                  for W in 0 .. 2 loop
                     Ordered (Line + 3 * K + W) := Spectrum (Line + W * Map.Widths (Band) + K);
                  end loop;
               end loop;
               Spectrum (Line .. Line + 3 * Map.Widths (Band) - 1) :=
                 Ordered (Line .. Line + 3 * Map.Widths (Band) - 1);
               Line := Line + 3 * Map.Widths (Band);
               Band := Band + 3;
            end loop;
         end;
      end if;
      for B in 1 .. Long_Bands - 1 loop
         for K in 0 .. 7 loop
            declare
               Upper : constant Long_Float := Spectrum (18 * B + K);
               Lower : constant Long_Float := Spectrum (18 * B - 1 - K);
            begin
               Spectrum (18 * B - 1 - K) := (Lower + Upper * Alias_Factors (K)) * Alias_Keep (K);
               Spectrum (18 * B + K) := (Upper - Lower * Alias_Factors (K)) * Alias_Keep (K);
            end;
         end loop;
      end loop;
      for B in 0 .. Bands - 1 loop
         if B < Long_Bands then
            for N in 0 .. 35 loop
               Sum := 0.0;
               for K in 0 .. 17 loop
                  Sum := Sum + Spectrum (18 * B + K) * Long_Cosines (N) (K);
               end loop;
               Block (N) := Sum
                 * (if B < Plain_Bands then Long_Window (N)
                    else (case Info.Kind is
                             when Normal | Short => Long_Window (N),
                             when Start          => Start_Window (N),
                             when Stop           => Start_Window (35 - N)));
            end loop;
         else
            Block := [others => 0.0];
            for W in 0 .. 2 loop
               for N in 0 .. 11 loop
                  Sum := 0.0;
                  for K in 0 .. 5 loop
                     Sum := Sum + Spectrum (18 * B + 3 * K + W) * Short_Cosines (N) (K);
                  end loop;
                  Block (6 + 6 * W + N) := Block (6 + 6 * W + N) + Sum * Short_Window (N);
               end loop;
            end loop;
         end if;
         for N in 0 .. 17 loop
            --  Every other sample of every other subband is negated, because its spectrum is upside down.
            Subband (N) (B) := (Block (N) + Overlap (18 * B + N)) * (if B mod 2 = 1 and then N mod 2 = 1 then -1.0
                                                                       else 1.0);
            Overlap (18 * B + N) := Block (18 + N);
         end loop;
      end loop;
      for N in 0 .. 17 loop
         Slot := Subband (N);
         Item.Newest := (Item.Newest + 1) mod 16;
         Synthesize (Item, Channel, Slot, First + 32 * N);
      end loop;
   end Transform;

   ------------------------------------------------------------------------------------------------------------
   --  Layer III: frames

   procedure Decode_Layer_3
     (Item : in out Decoder; Frame : Byte_Array; From : Byte_Offset; Header : Frame_Header; Result : out Problem)
   is
      Granules  : constant Positive := Header.Samples / Lines;
      Granule   : Granule_Pair;
      Back      : Natural;
      Valid     : Boolean;
      Main      : constant Byte_Offset := From + Byte_Offset (Side_Bytes (Header));   --  the frame's own main data
      --  The kept bytes and the frame's own.
      Data      : Byte_Array (0 .. Byte_Offset (Item.Kept) + Byte_Offset'Max (0, Frame'Last - Main + 1) - 1);
      Total     : Natural := 0;
      Place     : Natural;           --  bits
      Spectrum  : Line_Planes := [others => [others => 0.0]];
      Positions : array (Channel_Index) of Position_List := [others => [others => 0]];
      Maps      : array (Channel_Index) of Band_Map;

      procedure Keep_Data is
         Count : constant Natural := Natural'Min (Reservoir_Bytes, Data'Length);
      begin
         Item.Reservoir (Reservoir_Bytes - Byte_Offset (Count) .. Reservoir_Bytes - 1) :=
           Data (Data'Last - Byte_Offset (Count) + 1 .. Data'Last);
         Item.Kept := Count;
      end Keep_Data;
   begin
      if Main > Frame'Last + 1 then
         Item.Kept := 0;
         Result := Cut_Off;
         return;
      end if;
      Data (0 .. Byte_Offset (Item.Kept) - 1) :=
        Item.Reservoir (Reservoir_Bytes - Byte_Offset (Item.Kept) .. Reservoir_Bytes - 1);
      Data (Byte_Offset (Item.Kept) .. Data'Last) := Frame (Main .. Frame'Last);
      Read_Side_Info (Item, Frame, From, Header, Granule, Back, Valid);
      if not Valid then
         Keep_Data;
         Result := Bad_Side_Info;
         return;
      end if;
      if Back > Item.Kept then
         Keep_Data;
         Result := Missing_Data;
      else
         Place := 8 * (Item.Kept - Back);
         for G in 0 .. Granules - 1 loop
            for C in 1 .. Header.Channels loop
               Total := Total + Granule (G, C).Length;
            end loop;
         end loop;
         Keep_Data;
         Result := (if Place + Total > 8 * Data'Length then Cut_Off else No_Problem);
         if Result /= No_Problem then
            return;
         end if;
      end if;
      for G in 0 .. Granules - 1 loop
         if Result = Missing_Data then
            Spectrum := [others => [others => 0.0]];
            Granule := [others => [others => <>]];
         end if;
         for C in 1 .. Header.Channels loop
            Maps (C) := Bands_Of (Header, Granule (G, C));
            if Result /= Missing_Data then
               MSB_Bits.Start (Item.Bits, Data, Byte_Offset (Place / 8));
               declare
                  Ignored : Unsigned_32;
                  Used    : Natural;
               begin
                  MSB_Bits.Read (Item.Bits, Data, Place mod 8, Ignored);
                  Read_Factors (Item, Data, Header, Granule (G, C), Maps (C), C, Positions (C), Used);
                  Used := Place + Used;
                  if Used > Place + Granule (G, C).Length then
                     Result := Bad_Data;
                     return;
                  end if;
                  Read_Spectrum (Data, Used, Place + Granule (G, C).Length, Header, Granule (G, C), Maps (C),
                                 Item.Factors (C), Spectrum (C), Valid);
                  if not Valid then
                     Result := Bad_Data;
                     return;
                  end if;
                  Place := Place + Granule (G, C).Length;
               end;
            end if;
         end loop;
         if Header.Mode = Joint_Stereo and then Header.Extension /= 0 and then Result = No_Problem then
            Join (Spectrum, Header, Granule (G, 2), Maps (2), Positions (2));
         end if;
         declare
            Before : constant Natural := Item.Newest;
         begin
            for C in 1 .. Header.Channels loop
               Item.Newest := Before;
               Transform (Item, C, Spectrum (C), Header, Granule (G, C), Maps (C), G * Lines);
            end loop;
         end;
      end loop;
   end Decode_Layer_3;

   procedure Reset (Item : in out Decoder) is
   begin
      Item.Overlap := [others => [others => 0.0]];
      Item.History := [others => [others => [others => 0.0]]];
      Item.Newest := 0;
      Item.Kept := 0;
      Item.Factors := [others => [others => 0]];
   end Reset;

   procedure Decode_Frame (Item : in out Decoder; Frame : Byte_Array; Header : Frame_Header; Result : out Problem) is
      From : constant Byte_Offset := Frame'First + Header_Bytes + (if Header.Checked then 2 else 0);
   begin
      if From > Frame'Last then
         Result := Cut_Off;
      elsif Header.Layer = 3 then
         Decode_Layer_3 (Item, Frame, From, Header, Result);
      else
         Decode_Layers_1_2 (Item, Frame, From, Header, Result);
      end if;
      if Header.Channels = 1 then
         --  The second channel starts anew when it comes back.
         Item.Overlap (2) := [others => 0.0];
         Item.History (2) := [others => [others => 0.0]];
      end if;
      if Result in Damage then
         --  Nothing of a damaged frame goes on, whatever part of it was decoded.
         Item.Overlap := [others => [others => 0.0]];
         Item.History := [others => [others => [others => 0.0]]];
      end if;
   end Decode_Frame;

end Audiolib.Internal.MPEG_Audio;
