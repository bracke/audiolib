with Ada.Numerics.Long_Elementary_Functions;
with Ada.Unchecked_Deallocation;

package body Audiolib.Internal.AC3 is

   use Ada.Numerics.Long_Elementary_Functions;
   use Interfaces;
   use type Byte;
   use type Descriptions.Speaker_Position;

   procedure Free is new Ada.Unchecked_Deallocation (Substream, Substream_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Unit_Channels, Unit_Access);

   --  2 ** -E for an exponent.
   type Exponent_Scales is array (0 .. 24) of Long_Float;
   Scale : constant Exponent_Scales := [for E in 0 .. 24 => 2.0 ** (-E)];

   --  The band of each bin (table 6.13, which repeats table 6.12).
   type Bin_Bands is array (Bin range 0 .. 252) of Band;

   function Make_Bin_Bands return Bin_Bands is
      Result : Bin_Bands := [others => 0];
   begin
      for B in Band loop
         Result (Band_Start (B) .. Band_Start (B + 1) - 1) := [others => B];
      end loop;
      return Result;
   end Make_Bin_Bands;

   Band_Of : constant Bin_Bands := Make_Bin_Bands;

   --  The default band structures (tables E.1.10 and E.1.12), by absolute sub-band.
   Default_Extension : constant Band_Structure := [8 | 10 | 12 | 14 | 16 => True, others => False];
   Default_Coupling  : constant Band_Structure := [8 | 10 | 11 | 13 .. 17 => True, others => False];
   Default_Finer     : constant Band_Structure := [9 | 11 | 13 | 15 .. 17 | 19 .. 21 => True, others => False];

   --  The bits of a mantissa by pointer, ungrouped (table 6.18), and under the hybrid transform (table E.2.2).
   type Bit_Counts is array (Natural range <>) of Natural;
   Mantissa_Bits : constant Bit_Counts (5 .. 15) := [4, 5, 6, 7, 8, 9, 10, 11, 12, 14, 16];
   Vector_Bits   : constant Bit_Counts (1 .. 7) := [2, 3, 4, 5, 7, 8, 9];
   Hybrid_Bits   : constant Bit_Counts (8 .. 19) := [3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 14, 16];

   --  The first bin of a sub-band of spectral extension (table E.2.11) and of coupling (table 6.24).
   function Extension_Bin (Sub : Natural) return Natural is (25 + 12 * Sub);
   function Coupling_Bin (Sub : Natural) return Natural is (37 + 12 * Sub);

   --  The first bin of a sub-band of enhanced coupling (table E.2.9), and its amplitudes (table E.2.10).
   function Finer_Bin (Sub : Natural) return Natural is (if Sub < 4 then 13 + 6 * Sub else 37 + 12 * (Sub - 4));

   function Amplitude (Code : Natural) return Long_Float is
     (case Code is
         when 0      => 1.0,
         when 31     => 0.0,
         when others =>
           (case Code mod 4 is when 1 => 27.0, when 2 => 23.0, when 3 => 19.0, when others => 16.0)
           / 32.0 * 2.0 ** (-((Code - 1) / 4)));

   --  The first bin of coupling sub-band Sub, counted from the first in use, and whether the sub-band continues the
   --  band before it.
   function Couple_Bin (S : Substream; Sub : Natural) return Natural is
     (if S.Finer then Finer_Bin (S.Couple_Begin + Sub) else Coupling_Bin (S.Couple_Begin + Sub));

   function Continues (S : Substream; Sub : Natural) return Boolean is
     (Sub > 0 and then (if S.Finer then S.Finer_Structure (S.Couple_Begin + Sub)
                        else S.Couple_Structure (S.Couple_Begin + Sub)));

   function Image (Item : Problem) return String is
     (case Item is
         when No_Problem          => "no problem",
         when Truncated           => "it ends inside a frame",
         when Reserved_Value      => "a reserved value",
         when Bad_Checksum        => "the checksum is wrong",
         when Bad_Reuse           => "it reuses a value that was never sent",
         when Bad_Exponents       => "an exponent is out of range",
         when Bad_Mantissas       => "an invalid group of mantissas",
         when Bad_Bands           => "an invalid frequency range",
         when Bad_Channel_Map     => "the channel map does not fit the channels",
         when Missing_Independent => "it does not start with independent substream 0",
         when Other_Version       => "an unknown version of the bit stream",
         when Reduced_Rate        => "a reduced sampling rate",
         when Many_Substreams     => "more than two dependent substreams",
         when Layout_Change       => "a change of the channels or the sampling rate");

   --------------
   --  Layout  --
   --------------

   type Position_Map is array (Location) of Descriptions.Speaker_Position;
   Position_Of : constant Position_Map :=
     [Left            => Descriptions.Front_Left,
      Centre          => Descriptions.Front_Center,
      Right           => Descriptions.Front_Right,
      Left_Surround   => Descriptions.Side_Left,
      Right_Surround  => Descriptions.Side_Right,
      Left_Centre     => Descriptions.Front_Left_Of_Center,
      Right_Centre    => Descriptions.Front_Right_Of_Center,
      Left_Rear       => Descriptions.Back_Left,
      Right_Rear      => Descriptions.Back_Right,
      Centre_Surround => Descriptions.Back_Center,
      Top_Surround    => Descriptions.Top_Center,
      Left_Height     => Descriptions.Top_Front_Left,
      Right_Height    => Descriptions.Top_Front_Right,
      Centre_Height   => Descriptions.Top_Front_Center,
      LFE             => Descriptions.Low_Frequency,
      Left_Direct     => Descriptions.Surround_Direct_Left,
      Right_Direct    => Descriptions.Surround_Direct_Right,
      Left_Wide       => Descriptions.Front_Wide_Left,
      Right_Wide      => Descriptions.Front_Wide_Right,
      Left_Top        => Descriptions.Top_Side_Left,
      Right_Top       => Descriptions.Top_Side_Right,
      Second_LFE      => Descriptions.Low_Frequency_2];

   function Layout_Of (Set : Location_Set; Dual : Boolean := False) return Channel_Layout is
      Result : Channel_Layout;

      procedure Append (L : Location; Position : Descriptions.Speaker_Position) is
      begin
         Result.Count := Result.Count + 1;
         Result.Locations (Result.Count) := L;
         Result.Positions (Result.Count) := Position;
      end Append;
   begin
      if Dual then
         Append (Left, Descriptions.Unassigned);
         Append (Right, Descriptions.Unassigned);
         if Set (LFE) then
            Append (LFE, Descriptions.Low_Frequency);
         end if;
         Result.Dual := True;
         return Result;
      end if;
      for P in Descriptions.Front_Left .. Descriptions.Bottom_Front_Right loop
         for L in Location loop
            if Set (L) and then Position_Of (L) = P then
               Append (L, P);
            end if;
         end loop;
      end loop;
      if Result.Count = 1 and then Set (Centre) then
         Result.Positions (1) := Descriptions.Mono;
      end if;
      return Result;
   end Layout_Of;

   type Coded_Locations is array (1 .. 5) of Location;
   type Mode_Locations is array (0 .. 7) of Coded_Locations;

   --  The full bandwidth channels of each audio coding mode in coded order (table 4.3), padded with LFE.
   Coded : constant Mode_Locations :=
     [0 => [Left, Right, others => LFE],
      1 => [Centre, others => LFE],
      2 => [Left, Right, others => LFE],
      3 => [Left, Centre, Right, others => LFE],
      4 => [Left, Right, Centre_Surround, others => LFE],
      5 => [Left, Centre, Right, Centre_Surround, LFE],
      6 => [Left, Right, Left_Surround, Right_Surround, LFE],
      7 => [Left, Centre, Right, Left_Surround, Right_Surround]];

   Full_Channels : constant Bit_Counts (0 .. 7) := [2, 1, 2, 3, 3, 4, 4, 5];

   function Locations_Of (Mode : Natural; Low_Frequency : Boolean) return Location_Set is
      Result : Location_Set := Nowhere;
   begin
      for C in 1 .. Full_Channels (Mode) loop
         Result (Coded (Mode) (C)) := True;
      end loop;
      Result (LFE) := Low_Frequency;
      return Result;
   end Locations_Of;

   --------------
   --  Header  --
   --------------

   --  Read Count bits.
   function Get (Reader : in out MSB_Bits.Reader; Data : Byte_Array; Count : Natural) return Natural is
      Value : Unsigned_32;
   begin
      MSB_Bits.Read (Reader, Data, Count, Value);
      return Natural (Value);
   end Get;

   function Get_Flag (Reader : in out MSB_Bits.Reader; Data : Byte_Array) return Boolean is
     (Get (Reader, Data, 1) = 1);

   procedure Skip (Reader : in out MSB_Bits.Reader; Data : Byte_Array; Count : Natural) is
      Left    : Natural := Count;
      Ignored : Unsigned_32;
   begin
      while Left > 0 and then not MSB_Bits.Overrun (Reader) loop
         MSB_Bits.Read (Reader, Data, Natural'Min (Left, 32), Ignored);
         Left := Left - Natural'Min (Left, 32);
      end loop;
   end Skip;

   --  Skip Count bits if the next bit is set.
   procedure Skip_Optional (Reader : in out MSB_Bits.Reader; Data : Byte_Array; Count : Natural) is
   begin
      if Get_Flag (Reader, Data) then
         Skip (Reader, Data, Count);
      end if;
   end Skip_Optional;

   procedure Parse_Header
     (Data : Byte_Array; From : Byte_Offset; Header : out Frame_Header; Result : out Problem)
   is
      Reader   : MSB_Bits.Reader;
      Version  : Natural;
      Rate     : Natural;
      Size     : Natural;
      Channels : Natural := 0;
   begin
      Header := (others => <>);
      if Data'Length < Header_Bytes or else From > Data'Last - (Header_Bytes - 1) then
         Result := Truncated;
         return;
      elsif Data (From) /= 16#0B# or else Data (From + 1) /= 16#77# then
         Result := Reserved_Value;
         return;
      end if;
      Version := Natural (Data (From + 5)) / 8;
      MSB_Bits.Start (Reader, Data, From + 2);
      if Version <= 8 then
         Skip (Reader, Data, 16);
         Rate := Get (Reader, Data, 2);
         Size := Get (Reader, Data, 6);
         Skip (Reader, Data, 8);
         Header.Mode := Get (Reader, Data, 3);
         if Rate = 3 or else Size > 37 then
            Result := Reserved_Value;
            return;
         end if;
         Header.Rate_Code := Rate;
         Header.Frame_Bytes :=
           2 * (case Header.Rate_Code is
                   when 0 => 2 * Kilobits (Size / 2),
                   when 1 => Words_44 (Size / 2) + Size mod 2,
                   when 2 => 3 * Kilobits (Size / 2));
         if Header.Mode mod 2 = 1 and then Header.Mode /= 1 then
            Skip (Reader, Data, 2);
         end if;
         if Header.Mode >= 4 then
            Skip (Reader, Data, 2);
         end if;
         if Header.Mode = 2 then
            Skip (Reader, Data, 2);
         end if;
         Header.Low_Frequency := Get_Flag (Reader, Data);
         Header.Map := Locations_Of (Header.Mode, Header.Low_Frequency);
         Result := No_Problem;
         return;
      elsif Version not in 11 .. 16 then
         Result := Other_Version;
         return;
      end if;
      Header.Enhanced := True;
      case Get (Reader, Data, 2) is
         when 0      => Header.Kind := Independent;
         when 1      => Header.Kind := Dependent;
         when 2      => Header.Kind := Converted;
         when others =>
            Result := Reserved_Value;
            return;
      end case;
      Header.Substream := Get (Reader, Data, 3);
      Size := Get (Reader, Data, 11);
      Header.Frame_Bytes := 2 * (Size + 1);
      Rate := Get (Reader, Data, 2);
      if Rate = 3 then
         Result := Reduced_Rate;
         return;
      elsif Header.Frame_Bytes < Header_Bytes then
         Result := Reserved_Value;
         return;
      end if;
      Header.Rate_Code := Rate;
      Header.Blocks := (case Get (Reader, Data, 2) is when 0 => 1, when 1 => 2, when 2 => 3, when others => 6);
      Header.Mode := Get (Reader, Data, 3);
      Header.Low_Frequency := Get_Flag (Reader, Data);
      Header.Map := Locations_Of (Header.Mode, Header.Low_Frequency);
      Skip (Reader, Data, 5 + 5);
      Skip_Optional (Reader, Data, 8);
      if Header.Mode = 0 then
         Skip (Reader, Data, 5);
         Skip_Optional (Reader, Data, 8);
      end if;
      Result := No_Problem;
      if Header.Kind = Dependent and then Get_Flag (Reader, Data) then
         Header.Map := Nowhere;
         for K in 0 .. 15 loop
            if Get_Flag (Reader, Data) then
               case K is
                  when 0      => Header.Map (Left) := True;
                  when 1      => Header.Map (Centre) := True;
                  when 2      => Header.Map (Right) := True;
                  when 3      => Header.Map (Left_Surround) := True;
                  when 4      => Header.Map (Right_Surround) := True;
                  when 5      => Header.Map (Left_Centre .. Right_Centre) := [others => True];
                  when 6      => Header.Map (Left_Rear .. Right_Rear) := [others => True];
                  when 7      => Header.Map (Centre_Surround) := True;
                  when 8      => Header.Map (Top_Surround) := True;
                  when 9      => Header.Map (Left_Direct .. Right_Direct) := [others => True];
                  when 10     => Header.Map (Left_Wide .. Right_Wide) := [others => True];
                  when 11     => Header.Map (Left_Height .. Right_Height) := [others => True];
                  when 12     => Header.Map (Centre_Height) := True;
                  when 13     => Header.Map (Left_Top .. Right_Top) := [others => True];
                  when 14     => Header.Map (Second_LFE) := True;
                  when others => Header.Map (LFE) := True;
               end case;
            end if;
         end loop;
         for L in Location loop
            Channels := Channels + Boolean'Pos (Header.Map (L));
         end loop;
         if Channels /= Full_Channels (Header.Mode) + Boolean'Pos (Header.Low_Frequency) then
            Result := Bad_Channel_Map;
         end if;
      end if;
   end Parse_Header;

   --  Whether two bytes of a synchronisation word are at From.
   function Is_Sync (Data : Byte_Array; From : Byte_Offset) return Boolean is
     (From < Data'Last and then Data (From) = 16#0B# and then Data (From + 1) = 16#77#);

   procedure Describe_Unit
     (Data   : Byte_Array;
      From   : Byte_Offset;
      Header : out Frame_Header;
      Layout : out Channel_Layout;
      Last   : out Byte_Offset;
      Result : out Problem)
   is
      Next  : Frame_Header;
      Set   : Location_Set;
      Count : Natural := 0;
      Total : Natural := 0;
   begin
      Layout := (others => <>);
      Last := From - 1;
      Parse_Header (Data, From, Header, Result);
      if Result /= No_Problem then
         return;
      elsif not Starts_Unit (Header) then
         Result := Missing_Independent;
         return;
      end if;
      Set := Header.Map;
      Last := From + Byte_Offset (Header.Frame_Bytes) - 1;
      while Is_Sync (Data, Last + 1) loop
         Parse_Header (Data, Last + 1, Next, Result);
         exit when Result = No_Problem and then Next.Kind /= Dependent;
         Count := Count + 1;
         if Count > Max_Dependents then
            Result := Many_Substreams;
         end if;
         if Result /= No_Problem then
            return;
         end if;
         Set := Set or Next.Map;
         Last := Last + Byte_Offset (Next.Frame_Bytes);
      end loop;
      Result := No_Problem;
      for L in Location loop
         Total := Total + Boolean'Pos (Set (L));
      end loop;
      if Total > Max_Channels then
         Result := Bad_Channel_Map;
         return;
      end if;
      Layout := Layout_Of (Set, Dual => Header.Mode = 0 and then Count = 0);
   end Describe_Unit;

   type Checksum_Table is array (Unsigned_16 range 0 .. 255) of Unsigned_16;

   --  The generator x^16 + x^15 + x^2 + 1, most significant bit first.
   function Make_Checksums return Checksum_Table is
      Result : Checksum_Table;
      Value  : Unsigned_16;
   begin
      for K in Result'Range loop
         Value := Shift_Left (K, 8);
         for Bit in 1 .. 8 loop
            Value := (if (Value and 16#8000#) /= 0 then Shift_Left (Value, 1) xor 16#8005# else Shift_Left (Value, 1));
         end loop;
         Result (K) := Value;
      end loop;
      return Result;
   end Make_Checksums;

   Checksums : constant Checksum_Table := Make_Checksums;

   function Checksum_Right (Data : Byte_Array; From : Byte_Offset; Header : Frame_Header) return Boolean is
      Value : Unsigned_16 := 0;
   begin
      for K in From + 2 .. From + Byte_Offset (Header.Frame_Bytes) - 1 loop
         Value := Shift_Left (Value, 8) xor Checksums (Shift_Right (Value, 8) xor Unsigned_16 (Data (K)));
      end loop;
      return Value = 0;
   end Checksum_Right;

   -------------
   --  Noise  --
   -------------

   --  The next pseudo-random number, uniform in -1.0 .. 1.0.
   procedure Next_Noise (Seed : in out Unsigned_32; Value : out Long_Float) with Inline is
   begin
      Seed := Seed * 1_664_525 + 1_013_904_223;
      Value := Long_Float (Seed) / 2.0 ** 31 - 1.0;
   end Next_Noise;

   ----------------------
   --  Bit allocation  --
   ----------------------

   --  Compute the pointers of channel C (clause 6.2.2).
   procedure Allocate (S : in out Substream; C : Channel) is
      type Band_Values is array (Band) of Integer;
      type Bin_Values is array (Bin) of Integer;

      First     : constant Natural := S.Starts (C);
      Last      : constant Integer := S.Ends (C) - 1;
      Fast_Step : constant Integer := Fast_Decay (S.Fast_Code);
      Slow_Step : constant Integer := Slow_Decay (S.Slow_Code);
      Fast_Down : constant Integer := Fast_Gain (S.Gain_Codes (C));
      Slow_Down : constant Integer := Slow_Gain (S.Slow_Gain_Code);
      Bend      : constant Integer := Knee (S.Knee_Code);
      Base      : constant Integer := Floor (S.Floor_Code);
      Offset    : constant Integer := ((S.Coarse - 15) * 16 + S.Fine (C)) * 4;

      Density : Bin_Values;
      Power   : Band_Values;
      Excite  : Band_Values;
      Low     : Integer := 0;
      Quick   : Integer := 0;
      Slow    : Integer := 0;
      B0, B1, Start : Natural;

      procedure Update_Low (B : Band) is
         Rise : constant Natural := (if B < 7 then 384 else 320);
      begin
         if B >= 20 then
            Low := Integer'Max (0, Low - 128);
         elsif Power (B) + 256 = Power (B + 1) then
            Low := Rise;
         elsif Power (B) > Power (B + 1) then
            Low := Integer'Max (0, Low - 64);
         end if;
      end Update_Low;

      procedure Update_Leaks (B : Band) is
      begin
         Quick := Integer'Max (Quick - Fast_Step, Power (B) - Fast_Down);
         Slow := Integer'Max (Slow - Slow_Step, Power (B) - Slow_Down);
      end Update_Leaks;
   begin
      S.Stale (C) := False;
      if Last < First then
         return;
      elsif S.Coarse = 0
        and then (for all K in Channel =>
                    S.Fine (K) = 0 or else (K = 0 and then S.Starts (0) >= S.Ends (0))
                    or else (K = LFE_Channel and then not S.Header.Low_Frequency)
                    or else (K in Full_Channel and then K > S.Full))
      then
         S.Pointers (C) := [others => 0];
         return;
      end if;
      B0 := Band_Of (First);
      B1 := Band_Of (Last);
      for K in First .. Last loop
         Density (K) := 3_072 - 128 * S.Exponents (C) (K);
      end loop;
      for B in B0 .. B1 loop
         Power (B) := Density (Natural'Max (First, Band_Start (B)));
         for K in Natural'Max (First, Band_Start (B)) + 1 .. Natural'Min (Last, Band_Start (B + 1) - 1) loop
            Power (B) := Integer'Max (Power (B), Density (K))
              + Log_Add (Natural'Min (abs (Power (B) - Density (K)) / 2, 255));
         end loop;
      end loop;

      if B0 = 0 then
         --  A full bandwidth or LFE channel; the last band of the LFE channel has no successor.
         Update_Low (0);
         Excite (0) := Power (0) - Fast_Down - Low;
         Update_Low (1);
         Excite (1) := Power (1) - Fast_Down - Low;
         Start := 7;
         for B in 2 .. 6 loop
            if B < B1 then
               Update_Low (B);
            end if;
            Quick := Power (B) - Fast_Down;
            Slow := Power (B) - Slow_Down;
            Excite (B) := Quick - Low;
            if B < B1 and then Power (B) <= Power (B + 1) then
               Start := B + 1;
               exit;
            end if;
         end loop;
         for B in Start .. Natural'Min (B1, 21) loop
            if B < B1 then
               Update_Low (B);
            end if;
            Update_Leaks (B);
            Excite (B) := Integer'Max (Quick - Low, Slow);
         end loop;
         Start := 22;
      else
         Quick := S.Fast_Leak * 256 + 768;
         Slow := S.Slow_Leak * 256 + 768;
         Start := B0;
      end if;
      for B in Start .. B1 loop
         Update_Leaks (B);
         Excite (B) := Integer'Max (Quick, Slow);
      end loop;

      for B in B0 .. B1 loop
         if Power (B) < Bend then
            Excite (B) := Excite (B) + (Bend - Power (B)) / 4;
         end if;
         Excite (B) := Integer'Max (Excite (B), Hearing (S.Header.Rate_Code, B));
      end loop;
      declare
         Position : Natural := 0;
         D        : Delta_Segments renames S.Deltas (C);
      begin
         for K in 0 .. D.Count - 1 loop
            Position := Position + D.Offsets (K);
            for J in 1 .. D.Lengths (K) loop
               if Position in B0 .. B1 then
                  Excite (Position) := Excite (Position)
                    + 128 * (if D.Values (K) >= 4 then D.Values (K) - 3 else D.Values (K) - 4);
               end if;
               Position := Position + 1;
            end loop;
         end loop;
      end;

      for B in B0 .. B1 loop
         declare
            Mask : constant Integer :=
              Integer'Max (0, Excite (B) - Offset - Base) / 32 mod 256 * 32 + Base;
            Address : Integer;
         begin
            for K in Natural'Max (First, Band_Start (B)) .. Natural'Min (Last, Band_Start (B + 1) - 1) loop
               Address := Integer'Max (0, Integer'Min (63, (Density (K) - Mask) / 32));
               S.Pointers (C) (K) := (if S.Hybrid (C) then High_Pointer (Address) else Pointer (Address));
            end loop;
         end;
      end loop;
   end Allocate;

   -------------------------------
   --  Exponents and mantissas  --
   -------------------------------

   --  Decode Groups groups of exponents after the absolute value First, for bins from From on. The coupling channel
   --  only starts from the absolute value; the others give it to their first bin.
   procedure Read_Exponents
     (S : in out Substream; Data : Byte_Array; C : Channel; How : Strategy; Groups : Natural; Result : out Problem)
   is
      Repeats : constant Positive := (case How is when D45 => 4, when D25 => 2, when others => 1);
      Value   : Integer;
      Code    : Natural;
      Place   : Natural := S.Starts (C);
      Steps   : array (1 .. 3) of Integer;
   begin
      Value := Get (S.Reader, Data, 4);
      Result := No_Problem;
      if C = 0 then
         Value := 2 * Value;
      else
         S.Exponents (C) (Place) := Value;
         Place := Place + 1;
      end if;
      for G in 1 .. Groups loop
         Code := Get (S.Reader, Data, 7);
         if Code > 124 then
            Result := Bad_Exponents;
            return;
         end if;
         Steps := [Code / 25 - 2, Code / 5 mod 5 - 2, Code mod 5 - 2];
         for T of Steps loop
            Value := Value + T;
            if Value not in 0 .. 24 then
               Result := Bad_Exponents;
               return;
            end if;
            for R in 1 .. Repeats loop
               if Place <= Bin'Last then
                  S.Exponents (C) (Place) := Value;
                  Place := Place + 1;
               end if;
            end loop;
         end loop;
      end loop;
      S.Exponents_Known (C) := True;
      S.Stale (C) := True;
      if C /= 0 and then C /= LFE_Channel then
         Skip (S.Reader, Data, 2);   --  the gain range
      end if;
   end Read_Exponents;

   --  Read a mantissa of a symmetric quantiser whose values come in groups.
   procedure Read_Grouped
     (S : in out Substream; Data : Byte_Array; P : Positive; Value : out Long_Float; Good : in out Boolean)
   is
      Levels : constant Positive := (case P is when 1 => 3, when 2 => 5, when others => 11);
      G      : Mantissa_Group renames S.Groups (P);
      Code   : Natural;
   begin
      if G.Left > 0 then
         Code := (if G.Left = 2 then G.Second else G.Third);
         G.Left := G.Left - 1;
      else
         Code := Get (S.Reader, Data, (if P = 1 then 5 else 7));
         G.Third := Code mod Levels;
         if P = 4 then
            Code := Code / Levels;
            G.Left := 1;
         else
            G.Second := Code / Levels mod Levels;
            Code := Code / (Levels * Levels);
            G.Left := 2;
         end if;
         if Code >= Levels then
            Good := False;
         end if;
      end if;
      Value := Long_Float (2 * Code - (Levels - 1)) / Long_Float (Levels);
   end Read_Grouped;

   --  A two's complement number of Count bits.
   function Get_Signed (Reader : in out MSB_Bits.Reader; Data : Byte_Array; Count : Positive) return Integer is
      Value : constant Natural := Get (Reader, Data, Count);
   begin
      return (if Value >= 2 ** (Count - 1) then Value - 2 ** Count else Value);
   end Get_Signed;

   --  Read the mantissas of channel C into Lines. Bins without bits become zero here; noise is added later.
   procedure Read_Mantissas (S : in out Substream; Data : Byte_Array; C : Channel; Good : in out Boolean) is
      Value : Long_Float;
      P     : Natural;
   begin
      S.Lines (C) := [others => 0.0];
      for K in S.Starts (C) .. S.Ends (C) - 1 loop
         P := S.Pointers (C) (K);
         case P is
            when 0         => Value := 0.0;
            when 1 | 2 | 4 => Read_Grouped (S, Data, P, Value, Good);
            when 3 | 5 =>
               declare
                  Levels : constant Positive := (if P = 3 then 7 else 15);
                  Code   : constant Natural := Get (S.Reader, Data, (if P = 3 then 3 else 4));
               begin
                  Good := Good and then Code < Levels;
                  Value := Long_Float (2 * Code - (Levels - 1)) / Long_Float (Levels);
               end;
            when others =>
               Value := Long_Float (Get_Signed (S.Reader, Data, Mantissa_Bits (P)))
                 * 2.0 ** (1 - Mantissa_Bits (P));
         end case;
         S.Lines (C) (K) := Value * Scale (S.Exponents (C) (K));
      end loop;
   end Read_Mantissas;

   type Cosines is array (Block_Number, Block_Number) of Long_Float;
   Hybrid_Cosine : constant Cosines :=
     [for M in Block_Number =>
        [for J in Block_Number =>
           (if J = 0 then 1.0
            else Sqrt (2.0) * Cos (Long_Float (J * (2 * M + 1)) * Ada.Numerics.Pi / 12.0))]];

   --  Read the mantissas of a channel under the hybrid transform, for all six blocks, and invert that transform
   --  (clause E.2.4).
   procedure Read_Hybrid (S : in out Substream; Data : Byte_Array; C : Channel; Good : in out Boolean) is
      Mode   : constant Natural := Get (S.Reader, Data, 2);
      Last   : constant Natural := (if Mode < 2 then 11 else 16);   --  the last pointer with a gain
      type Gain_List is array (Bin) of Positive;
      Gains  : Gain_List := [others => 1];
      Triple : Natural := 0;
      Used   : Natural := 0;
      Values : array (Block_Number) of Long_Float;
      Sum    : Long_Float;
   begin
      if Mode > 0 then
         for K in S.Starts (C) .. S.Ends (C) - 1 loop
            if S.Pointers (C) (K) in 8 .. Last then
               if Mode < 3 then
                  if Get_Flag (S.Reader, Data) then
                     Gains (K) := 2 * Mode;
                  end if;
               else
                  if Used = 0 then
                     Triple := Get (S.Reader, Data, 5);
                     Good := Good and then Triple < 27;
                  end if;
                  Gains (K) :=
                    (case Used is
                        when 0      => 2 ** Natural'Min (Triple / 9, 2),
                        when 1      => 2 ** (Triple mod 9 / 3),
                        when others => 2 ** (Triple mod 3));
                  Used := (Used + 1) mod 3;
               end if;
            end if;
         end loop;
      end if;
      for K in S.Starts (C) .. S.Ends (C) - 1 loop
         declare
            P : constant Natural := S.Pointers (C) (K);
            M : Natural;
            V : Integer;
         begin
            case P is
               when 0 =>
                  Values := [others => 0.0];
               when 1 .. 7 =>
                  M := Vector_Start (P) + Get (S.Reader, Data, Vector_Bits (P));
                  for J in Block_Number loop
                     Values (J) := Long_Float (Vectors (M, J)) / 32_768.0;
                  end loop;
               when others =>
                  M := Hybrid_Bits (P);
                  for J in Block_Number loop
                     if Gains (K) = 1 then
                        V := Get_Signed (S.Reader, Data, M);
                        Values (J) := Long_Float (2 * V) / Long_Float (2 ** M - 1);
                     else
                        declare
                           Small : constant Positive := (if Gains (K) = 2 then M - 1 else M - 2);
                           Large : constant Positive := (if Gains (K) = 2 then M - 1 else M);
                           Step  : constant Long_Float :=
                             (if Gains (K) = 2 then 1.0 / Long_Float (2 ** (M - 1) - 1)
                              else 3.0 / Long_Float (2 ** (M + 1) - 2));
                           Dead  : constant Long_Float := 1.0 / Long_Float (Gains (K));
                        begin
                           V := Get_Signed (S.Reader, Data, Small);
                           if V /= -2 ** (Small - 1) then
                              Values (J) := Long_Float (V) / Long_Float (2 ** (M - 1));
                           else
                              V := Get_Signed (S.Reader, Data, Large);
                              Values (J) :=
                                (if V >= 0 then Dead + Long_Float (V) * Step
                                 else Long_Float (V + 1) * Step - Dead);
                           end if;
                        end;
                     end if;
                  end loop;
            end case;
         end;
         for B in Block_Number loop
            Sum := 0.0;
            for J in Block_Number loop
               Sum := Sum + Values (J) * Hybrid_Cosine (B, J);
            end loop;
            S.Hybrids (C) (B) (K) := Sum;
         end loop;
      end loop;
   end Read_Hybrid;

   --  The lines of channel C in block B, whichever transform it uses.
   procedure Read_Lines
     (S : in out Substream; Data : Byte_Array; B : Block_Number; C : Channel; Good : in out Boolean) is
   begin
      if not S.Hybrid (C) then
         Read_Mantissas (S, Data, C, Good);
         return;
      end if;
      if B = 0 then
         Read_Hybrid (S, Data, C, Good);
      end if;
      S.Lines (C) := [others => 0.0];
      for K in S.Starts (C) .. S.Ends (C) - 1 loop
         S.Lines (C) (K) := S.Hybrids (C) (B) (K) * Scale (S.Exponents (C) (K));
      end loop;
   end Read_Lines;

   ------------------------------------
   --  The parts of an audio block   --
   ------------------------------------

   --  Expand the gains of bands to the sub-bands First .. Last by a structure, reading each gain of Bits mantissa
   --  bits from the stream.
   procedure Read_Factors
     (S : in out Substream; Data : Byte_Array; Bits : Positive; Factors : out Band_Reals; Count : Positive)
   is
      Master : constant Natural := Get (S.Reader, Data, 2);
      E, M   : Natural;
      Unit   : constant Natural := 2 ** Bits;
   begin
      Factors := [others => 0.0];
      for K in 0 .. Count - 1 loop
         E := Get (S.Reader, Data, 4);
         M := Get (S.Reader, Data, Bits);
         Factors (K) :=
           (if E = 15 then Long_Float (M) / Long_Float (Unit) else Long_Float (M + Unit) / Long_Float (2 * Unit))
           * 2.0 ** (-(E + 3 * Master));
      end loop;
   end Read_Factors;

   procedure Read_Extension
     (S : in out Substream; Data : Byte_Array; B : Block_Number; Result : out Problem)
   is
      Code  : Natural;
      Bands : Natural := 1;
      Blend, Ratio, Place, Size : Long_Float;
   begin
      Result := No_Problem;
      if B = 0 or else Get_Flag (S.Reader, Data) then
         S.Extension := Get_Flag (S.Reader, Data);
         if S.Extension then
            S.Extended := [others => False];
            for C in 1 .. S.Full loop
               S.Extended (C) := S.Header.Mode = 1 or else Get_Flag (S.Reader, Data);
            end loop;
            S.Copy_From := Get (S.Reader, Data, 2);
            Code := Get (S.Reader, Data, 3);
            S.Extend_Begin := (if Code < 6 then Code + 2 else 2 * Code - 3);
            Code := Get (S.Reader, Data, 3);
            S.Extend_End := (if Code < 3 then Code + 5 else 2 * Code + 3);
            if S.Extend_Begin >= S.Extend_End or else S.Copy_From >= S.Extend_Begin then
               Result := Bad_Bands;
               return;
            end if;
            if Get_Flag (S.Reader, Data) then
               for K in S.Extend_Begin + 1 .. S.Extend_End - 1 loop
                  S.Extend_Structure (K) := Get_Flag (S.Reader, Data);
               end loop;
            end if;
         else
            S.Extended := [others => False];
            S.Extend_Known := [others => False];
         end if;
      end if;
      if not S.Extension then
         return;
      end if;
      for K in S.Extend_Begin + 1 .. S.Extend_End - 1 loop
         Bands := Bands + Boolean'Pos (not S.Extend_Structure (K));
      end loop;
      for C in 1 .. S.Full loop
         if not S.Extended (C) then
            S.Extend_Known (C) := False;
         elsif not S.Extend_Known (C) or else Get_Flag (S.Reader, Data) then
            S.Extend_Known (C) := True;
            Blend := Long_Float (Get (S.Reader, Data, 5)) / 32.0;
            Read_Factors (S, Data, 2, S.Extend_Factors (C), Bands);
            --  The share of noise in each band (clause E.2.6.4.2.1).
            Place := Long_Float (Extension_Bin (S.Extend_Begin));
            Size := 12.0;
            Bands := 1;
            for K in S.Extend_Begin + 1 .. S.Extend_End loop
               if K < S.Extend_End and then S.Extend_Structure (K) then
                  Size := Size + 12.0;
               else
                  Ratio := (Place + 0.5 * Size) / Long_Float (Extension_Bin (S.Extend_End)) - Blend;
                  S.Noise_Shares (C) (Bands - 1) := Long_Float'Max (0.0, Long_Float'Min (1.0, Ratio));
                  Place := Place + Size;
                  Size := 12.0;
                  if K < S.Extend_End then
                     Bands := Bands + 1;
                  end if;
               end if;
            end loop;
         end if;
      end loop;
   end Read_Extension;

   --  The amplitudes of enhanced coupling for Bands bands (clause E.1.2.4). The reserved fields are skipped.
   procedure Read_Amplitudes
     (S : in out Substream; Data : Byte_Array; Bands : Positive; Result : out Problem)
   is
      Later   : Boolean := False;   --  a coupled channel came before
      Known   : Boolean;
      Sent    : Boolean;
      Unused  : Boolean;
      Factors : Band_Reals := [others => 0.0];
      Place   : Natural;
   begin
      Result := No_Problem;
      Skip (S.Reader, Data, 1);
      for C in 1 .. S.Full loop
         if not S.Coupled (C) then
            S.Factors_Known (C) := False;
         else
            Known := S.Factors_Known (C);
            Sent := not Known or else Get_Flag (S.Reader, Data);
            Unused := Later and then (not Known or else Get_Flag (S.Reader, Data));
            if Sent then
               for K in 0 .. Bands - 1 loop
                  Factors (K) := Amplitude (Get (S.Reader, Data, 5));
               end loop;
               Place := 0;
               for K in 0 .. S.Couple_Bands - 1 loop
                  if K > 0 and then not Continues (S, K) then
                     Place := Place + 1;
                  end if;
                  S.Couple_Factors (C) (K) := Factors (Place);
               end loop;
               S.Factors_Known (C) := True;
               S.Factors_Finer (C) := True;
            elsif not S.Factors_Finer (C) then
               Result := Bad_Reuse;
               return;
            end if;
            if Unused then
               Skip (S.Reader, Data, 9 * (Bands - 1));
            end if;
            if Later then
               Skip (S.Reader, Data, 1);
            end if;
            Later := True;
         end if;
      end loop;
   end Read_Amplitudes;

   --  The strategy and coordinates of coupling.
   procedure Read_Coupling
     (S : in out Substream; Data : Byte_Array; B : Block_Number; Result : out Problem)
   is
      Enhanced : constant Boolean := S.Header.Enhanced;
      New_Plan : Boolean;
      Used     : Boolean;
      Last     : Integer;
      Bands    : Natural := 1;
      Any_New  : Boolean := False;
      Factors  : Band_Reals;
      Place    : Natural;
   begin
      Result := No_Problem;
      New_Plan := (if Enhanced then S.Coupling_New (B) else Get_Flag (S.Reader, Data));
      if not New_Plan and then B = 0 then
         --  A frame of one or two channels in Enhanced AC-3 has no coupling fields.
         if not Enhanced then
            Result := Bad_Reuse;
         end if;
         return;
      end if;
      if New_Plan then
         if not Enhanced then
            S.Coupling_Used (B) := Get_Flag (S.Reader, Data);
         end if;
         Used := S.Coupling_Used (B);
         S.Coupled := [others => False];
         if Used then
            S.Finer := Enhanced and then Get_Flag (S.Reader, Data);
            if S.Full < 2 then
               Result := Reserved_Value;
               return;
            end if;
            for C in 1 .. S.Full loop
               S.Coupled (C) := (Enhanced and then S.Header.Mode = 2) or else Get_Flag (S.Reader, Data);
            end loop;
            S.Phase_Flags := not S.Finer and then S.Header.Mode = 2 and then Get_Flag (S.Reader, Data);
            S.Couple_Begin := Get (S.Reader, Data, 4);
            --  One beyond the last sub-band; spectral extension takes over where it begins.
            if S.Finer then
               S.Couple_Begin :=
                 (if S.Couple_Begin < 3 then 2 * S.Couple_Begin
                  elsif S.Couple_Begin < 13 then S.Couple_Begin + 2
                  else 2 * S.Couple_Begin - 10);
               Last := (if S.Extension then S.Extend_Begin + 3 else Get (S.Reader, Data, 4) + 7);
            else
               Last := (if S.Extension then S.Extend_Begin - 1 else Get (S.Reader, Data, 4) + 3);
            end if;
            if Last <= S.Couple_Begin then
               Result := Bad_Bands;
               return;
            end if;
            S.Couple_Bands := Last - S.Couple_Begin;
            if S.Finer then
               --  The sub-bands up to 8 are always bands of their own.
               if Get_Flag (S.Reader, Data) then
                  for K in Natural'Max (9, S.Couple_Begin + 1) .. Last - 1 loop
                     S.Finer_Structure (K) := Get_Flag (S.Reader, Data);
                  end loop;
               end if;
            elsif not Enhanced or else Get_Flag (S.Reader, Data) then
               for K in S.Couple_Begin + 1 .. Last - 1 loop
                  S.Couple_Structure (K) := Get_Flag (S.Reader, Data);
               end loop;
            end if;
         else
            S.Factors_Known := [others => False];
            S.Leak_Known := False;
            S.Phase_Flags := False;
         end if;
      else
         S.Coupling_Used (B) := S.Coupling_Used (B - 1);
      end if;
      if not S.Coupling_Used (B) then
         return;
      end if;
      for K in 1 .. S.Couple_Bands - 1 loop
         Bands := Bands + Boolean'Pos (not Continues (S, K));
      end loop;
      if S.Finer then
         Read_Amplitudes (S, Data, Bands, Result);
         return;
      end if;
      for C in 1 .. S.Full loop
         if not S.Coupled (C) then
            S.Factors_Known (C) := False;
         elsif (Enhanced and then not S.Factors_Known (C)) or else Get_Flag (S.Reader, Data) then
            Any_New := Any_New or else C <= 2;
            S.Factors_Known (C) := True;
            S.Factors_Finer (C) := False;
            Read_Factors (S, Data, 4, Factors, Bands);
            Place := 0;
            for K in 0 .. S.Couple_Bands - 1 loop
               if K > 0 and then not Continues (S, K) then
                  Place := Place + 1;
               end if;
               S.Couple_Factors (C) (K) := 8.0 * Factors (Place);
            end loop;
         elsif not S.Factors_Known (C) or else S.Factors_Finer (C) then
            Result := Bad_Reuse;
            return;
         end if;
      end loop;
      if S.Phase_Flags and then Any_New then
         Place := 0;
         Used := Get_Flag (S.Reader, Data);
         for K in 0 .. S.Couple_Bands - 1 loop
            if K > 0 and then not Continues (S, K) then
               Used := Get_Flag (S.Reader, Data);
            end if;
            S.Phases (K) := Used;
         end loop;
      end if;
   end Read_Coupling;

   --  The parametric information of the bit allocation.
   procedure Read_Allocation
     (S : in out Substream; Data : Byte_Array; B : Block_Number; Result : out Problem)
   is
      Enhanced : constant Boolean := S.Header.Enhanced;
      Coupling : constant Boolean := S.Coupling_Used (B);

      function Present (C : Channel) return Boolean is
        (if C = 0 then Coupling elsif C = LFE_Channel then S.Header.Low_Frequency else C <= S.Full);

      Modes : Channel_Values := [others => 2];
      Fine  : Natural;
   begin
      Result := Bad_Reuse;
      if not S.Has_Model then
         S.Slow_Code := 2;
         S.Fast_Code := 1;
         S.Slow_Gain_Code := 1;
         S.Knee_Code := 2;
         S.Floor_Code := 7;
      elsif Get_Flag (S.Reader, Data) then
         S.Slow_Code := Get (S.Reader, Data, 2);
         S.Fast_Code := Get (S.Reader, Data, 2);
         S.Slow_Gain_Code := Get (S.Reader, Data, 2);
         S.Knee_Code := Get (S.Reader, Data, 2);
         S.Floor_Code := Get (S.Reader, Data, 3);
         S.Stale := [others => True];
      elsif not S.Model_Known then
         return;
      end if;
      S.Model_Known := True;

      if not Enhanced then
         if Get_Flag (S.Reader, Data) then
            S.Coarse := Get (S.Reader, Data, 6);
            for C in Channel loop
               if Present (C) then
                  S.Fine (C) := Get (S.Reader, Data, 4);
                  S.Gain_Codes (C) := Get (S.Reader, Data, 3);
               end if;
            end loop;
            S.Offsets_Known := True;
            S.Stale := [others => True];
         elsif not S.Offsets_Known then
            return;
         end if;
      else
         if S.Offset_Mode > 0 and then (B = 0 or else Get_Flag (S.Reader, Data)) then
            S.Coarse := Get (S.Reader, Data, 6);
            if S.Offset_Mode = 1 then
               Fine := Get (S.Reader, Data, 4);
               S.Fine := [others => Fine];
            else
               for C in Channel loop
                  if Present (C) then
                     S.Fine (C) := Get (S.Reader, Data, 4);
                  end if;
               end loop;
            end if;
            S.Stale := [others => True];
         end if;
         declare
            Codes : Channel_Values := [others => 4];
         begin
            if S.Has_Fast_Gain and then Get_Flag (S.Reader, Data) then
               for C in Channel loop
                  if Present (C) then
                     Codes (C) := Get (S.Reader, Data, 3);
                  end if;
               end loop;
            end if;
            if Codes /= S.Gain_Codes then
               S.Gain_Codes := Codes;
               S.Stale := [others => True];
            end if;
         end;
         if S.Header.Kind = Independent then
            Skip_Optional (S.Reader, Data, 10);   --  for a converter to AC-3
         end if;
      end if;

      if Coupling then
         if (Enhanced and then not S.Leak_Known) or else Get_Flag (S.Reader, Data) then
            S.Fast_Leak := Get (S.Reader, Data, 3);
            S.Slow_Leak := Get (S.Reader, Data, 3);
            S.Leak_Known := True;
            S.Stale (0) := True;
         elsif not S.Leak_Known then
            return;
         end if;
      end if;

      if S.Has_Delta and then Get_Flag (S.Reader, Data) then
         for C in 0 .. S.Full loop
            if Present (C) then
               Modes (C) := Get (S.Reader, Data, 2);
               if Modes (C) = 3 then
                  Result := Reserved_Value;
                  return;
               end if;
            else
               Modes (C) := 0;
            end if;
         end loop;
         for C in 0 .. S.Full loop
            if Modes (C) /= 0 then
               S.Deltas (C).Count := 0;
               S.Stale (C) := True;
            end if;
            if Modes (C) = 1 then
               S.Deltas (C).Count := Get (S.Reader, Data, 3) + 1;
               for K in 0 .. S.Deltas (C).Count - 1 loop
                  S.Deltas (C).Offsets (K) := Get (S.Reader, Data, 5);
                  S.Deltas (C).Lengths (K) := Get (S.Reader, Data, 4);
                  S.Deltas (C).Values (K) := Get (S.Reader, Data, 3);
               end loop;
            end if;
         end loop;
      end if;
      if S.Has_Skip and then Get_Flag (S.Reader, Data) then
         Skip (S.Reader, Data, 8 * Get (S.Reader, Data, 9));
      end if;
      Result := No_Problem;
   end Read_Allocation;

   --  Noise in the bins of channel C that have no mantissa bits (clause 6.3.4). From is the channel whose exponents
   --  and pointers count: C itself, or the coupling channel with the factor of a sub-band.
   procedure Add_Noise
     (S : in out Substream; C : Full_Channel; From : Channel; First, Last : Natural; Factor : Long_Float)
   is
      Value : Long_Float;
      Level : constant Long_Float := (if S.Hybrid (From) then 0.5 * Sqrt (6.0) else Sqrt (0.5)) * Factor;
   begin
      for K in First .. Last loop
         if S.Pointers (From) (K) = 0 then
            Next_Noise (S.Seed, Value);
            S.Lines (C) (K) := Value * Level * Scale (S.Exponents (From) (K));
         end if;
      end loop;
   end Add_Noise;

   --  Synthesise the upper lines of channel C from the lower ones (clause E.2.6.4).
   procedure Extend (S : in out Substream; C : Full_Channel) is
      L     : Line_Values renames S.Lines (C);
      From  : constant Natural := Extension_Bin (S.Copy_From);
      Upper : constant Natural := Extension_Bin (S.Extend_Begin);
      Read  : Natural := From;
      Write : Natural := Upper;
      Sub   : Natural := S.Extend_Begin;
      Index : Natural := 0;
      type Band_Info is record
         First, Size : Natural := 0;
         Wrapped     : Boolean := False;
         Energy      : Long_Float := 0.0;
      end record;
      Bands : array (Sub_Band) of Band_Info;
      Noise : Long_Float;
   begin
      while Sub < S.Extend_End loop
         Bands (Index).First := Write;
         Bands (Index).Size := 12;
         Sub := Sub + 1;
         while Sub < S.Extend_End and then S.Extend_Structure (Sub) loop
            Bands (Index).Size := Bands (Index).Size + 12;
            Sub := Sub + 1;
         end loop;
         if Read + Bands (Index).Size > Upper then
            Read := From;
            Bands (Index).Wrapped := True;
         end if;
         for K in 1 .. Bands (Index).Size loop
            if Read = Upper then
               Read := From;
            end if;
            L (Write) := L (Read);
            Bands (Index).Energy := Bands (Index).Energy + L (Write) ** 2;
            Write := Write + 1;
            Read := Read + 1;
         end loop;
         Bands (Index).Energy := Sqrt (Bands (Index).Energy / Long_Float (Bands (Index).Size));
         Index := Index + 1;
      end loop;
      if S.Notch (C) >= 0 then
         for B in 0 .. Index - 1 loop
            if B = 0 or else Bands (B).Wrapped then
               for K in -2 .. 2 loop
                  L (Bands (B).First + K) := L (Bands (B).First + K) * Attenuation (S.Notch (C), 2 - abs K);
               end loop;
            end if;
         end loop;
      end if;
      for B in 0 .. Index - 1 loop
         declare
            Share  : constant Long_Float := S.Noise_Shares (C) (B);
            Factor : constant Long_Float := 32.0 * S.Extend_Factors (C) (B);
            Signal : constant Long_Float := Sqrt (1.0 - Share) * Factor;
            --  Uniform noise of variance one reaches the square root of 3.
            Hiss   : constant Long_Float := Sqrt (3.0 * Share) * Bands (B).Energy * Factor;
         begin
            for K in Bands (B).First .. Bands (B).First + Bands (B).Size - 1 loop
               Next_Noise (S.Seed, Noise);
               L (K) := L (K) * Signal + Noise * Hiss;
            end loop;
         end;
      end loop;
   end Extend;

   --  The gain of a dynamic range word (clause 6.7.2.2).
   function Gain_Of (Word : Natural) return Long_Float is
     (Long_Float (32 + Word mod 32) / 64.0
      * 2.0 ** ((if Word >= 128 then Word / 32 - 8 else Word / 32) + 1));

   --  Decode audio block B into Spectra.
   procedure Read_Block (S : in out Substream; Data : Byte_Array; B : Block_Number; Result : out Problem) is
      Enhanced : constant Boolean := S.Header.Enhanced;
      Good     : Boolean := True;
      Got      : Boolean := False;
      Bands    : Natural;
      Used     : Boolean;
      Size     : Positive;
      Groups   : Natural;
   begin
      for C in Output_Channel loop
         S.Switched (B, C) := False;
      end loop;
      if S.Has_Switches then
         for C in 1 .. S.Full loop
            S.Switched (B, C) := Get_Flag (S.Reader, Data);
         end loop;
      end if;
      for C in 1 .. S.Full loop
         S.Dithered (C) := not S.Has_Dither or else Get_Flag (S.Reader, Data);
      end loop;
      for K in 1 .. 2 loop
         S.Gains (B, K) := (if B = 0 then 1.0 else S.Gains (B - 1, K));
      end loop;
      if Get_Flag (S.Reader, Data) then
         S.Gains (B, 1) := Gain_Of (Get (S.Reader, Data, 8));
      end if;
      if S.Header.Mode /= 0 then
         S.Gains (B, 2) := S.Gains (B, 1);
      elsif Get_Flag (S.Reader, Data) then
         S.Gains (B, 2) := Gain_Of (Get (S.Reader, Data, 8));
      end if;
      if Enhanced then
         Read_Extension (S, Data, B, Result);
         if Result /= No_Problem then
            return;
         end if;
      end if;
      Read_Coupling (S, Data, B, Result);
      if Result /= No_Problem then
         return;
      end if;
      Used := S.Coupling_Used (B);

      if S.Header.Mode = 2 then
         if (Enhanced and then B = 0) or else Get_Flag (S.Reader, Data) then
            Bands := (if Used and then S.Finer
                      then (case S.Couple_Begin is when 0 => 0, when 1 .. 2 => 1, when 3 .. 4 => 2, when 5 .. 6 => 3,
                               when others => 4)
                      elsif Used then (if S.Couple_Begin = 0 then 2 elsif S.Couple_Begin < 3 then 3 else 4)
                      elsif S.Extension and then S.Extend_Begin < 4 then 3
                      else 4);
            S.Rematrix := [others => False];
            for K in 0 .. Bands - 1 loop
               S.Rematrix (K) := Get_Flag (S.Reader, Data);
            end loop;
         elsif B = 0 then
            Result := Bad_Reuse;
            return;
         end if;
      end if;

      --  Exponent strategies, bandwidths and exponents.
      if not Enhanced then
         for C in Channel loop
            S.Strategies (B, C) := Reuse;
            if C in Full_Channel and then C <= S.Full then
               S.Strategies (B, C) := Strategy'Val (Get (S.Reader, Data, 2));
            elsif C = 0 and then Used then
               S.Strategies (B, C) := Strategy'Val (Get (S.Reader, Data, 2));
            elsif C = LFE_Channel and then S.Header.Low_Frequency then
               S.Strategies (B, C) := Strategy'Val (Get (S.Reader, Data, 1));
            end if;
         end loop;
      end if;
      if Used then
         if S.Strategies (B, 0) = Reuse
           and then (not S.Exponents_Known (0) or else S.Starts (0) /= Couple_Bin (S, 0)
                     or else S.Ends (0) /= Couple_Bin (S, S.Couple_Bands))
         then
            Result := Bad_Reuse;
            return;
         end if;
         S.Starts (0) := Couple_Bin (S, 0);
         S.Ends (0) := Couple_Bin (S, S.Couple_Bands);
      else
         S.Starts (0) := 0;
         S.Ends (0) := 0;
         S.Exponents_Known (0) := False;
      end if;
      for C in 1 .. S.Full loop
         if S.Strategies (B, C) /= Reuse then
            if S.Coupled (C) then
               S.Ends (C) := S.Starts (0);
            elsif S.Extended (C) then
               S.Ends (C) := Extension_Bin (S.Extend_Begin);
            else
               Groups := Get (S.Reader, Data, 6);
               if Groups > 60 then
                  Result := Bad_Bands;
                  return;
               end if;
               S.Ends (C) := 73 + 3 * Groups;
            end if;
         elsif not S.Exponents_Known (C) then
            Result := Bad_Reuse;
            return;
         end if;
      end loop;
      for C in Channel loop
         if S.Strategies (B, C) /= Reuse and then (C /= 0 or else Used) then
            Size := (case S.Strategies (B, C) is when D45 => 12, when D25 => 6, when others => 3);
            Groups := (if C = 0 then (S.Ends (0) - S.Starts (0)) / Size
                       elsif C = LFE_Channel then 2
                       else (S.Ends (C) - 1 + Size - 3) / Size);
            Read_Exponents (S, Data, C, S.Strategies (B, C), Groups, Result);
            if Result /= No_Problem then
               return;
            end if;
         end if;
      end loop;
      if S.Header.Low_Frequency and then not S.Exponents_Known (LFE_Channel) then
         Result := Bad_Reuse;
         return;
      end if;

      Read_Allocation (S, Data, B, Result);
      if Result /= No_Problem then
         return;
      elsif MSB_Bits.Overrun (S.Reader) then
         Result := Truncated;
         return;
      end if;
      for C in Channel loop
         if S.Stale (C)
           and then (C = 0 or else (C = LFE_Channel and then S.Header.Low_Frequency)
                     or else (C in Full_Channel and then C <= S.Full))
         then
            Allocate (S, C);
         end if;
      end loop;

      --  Mantissas: the coupling channel follows the first coupled channel.
      S.Groups := [others => <>];
      for C in 1 .. S.Full loop
         Read_Lines (S, Data, B, C, Good);
         if S.Coupled (C) and then not Got then
            Read_Lines (S, Data, B, 0, Good);
            Got := True;
         end if;
      end loop;
      if S.Header.Low_Frequency then
         Read_Lines (S, Data, B, LFE_Channel, Good);
      end if;
      if MSB_Bits.Overrun (S.Reader) then
         Result := Truncated;
         return;
      elsif not Good then
         Result := Bad_Mantissas;
         return;
      end if;

      for C in 1 .. S.Full loop
         if S.Dithered (C) then
            Add_Noise (S, C, C, S.Starts (C), S.Ends (C) - 1, 1.0);
         end if;
         if S.Coupled (C) then
            for K in 0 .. S.Couple_Bands - 1 loop
               declare
                  First  : constant Natural := Couple_Bin (S, K);
                  Final  : constant Natural := Couple_Bin (S, K + 1) - 1;
                  Factor : constant Long_Float :=
                    (if C = 2 and then S.Phase_Flags and then S.Phases (K) then -1.0 else 1.0)
                    * S.Couple_Factors (C) (K);
               begin
                  for J in First .. Final loop
                     S.Lines (C) (J) := S.Lines (0) (J) * Factor;
                  end loop;
                  if S.Dithered (C) then
                     Add_Noise (S, C, 0, First, Final, Factor);
                  end if;
               end;
            end loop;
         end if;
      end loop;
      if S.Header.Mode = 2 then
         declare
            type Borders is array (0 .. 4) of Natural;
            Border : constant Borders := [13, 25, 37, 61, 253];
            Sum    : Long_Float;
         begin
            for K in 0 .. 3 loop
               if S.Rematrix (K) then
                  for J in Border (K) .. Integer'Min (Border (K + 1), Integer'Min (S.Ends (1), S.Ends (2))) - 1 loop
                     Sum := S.Lines (1) (J) + S.Lines (2) (J);
                     S.Lines (2) (J) := S.Lines (1) (J) - S.Lines (2) (J);
                     S.Lines (1) (J) := Sum;
                  end loop;
               end if;
            end loop;
         end;
      end if;
      for C in 1 .. S.Full loop
         if S.Extended (C) then
            Extend (S, C);
         end if;
         S.Spectra (B, C) := S.Lines (C);
      end loop;
      if S.Header.Low_Frequency then
         S.Spectra (B, LFE_Channel) := S.Lines (LFE_Channel);
      end if;
   end Read_Block;

   -------------
   --  Frame  --
   -------------

   --  The rest of the AC-3 bit stream information after the fields of the header.
   procedure Skip_Information (S : in out Substream; Data : Byte_Array) is
      Mode : Natural;
   begin
      --  Synchronisation, version and mode, as in Parse_Header.
      Skip (S.Reader, Data, 32 + 8 + 8);
      Mode := Get (S.Reader, Data, 3);
      if Mode mod 2 = 1 and then Mode /= 1 then
         Skip (S.Reader, Data, 2);
      end if;
      if Mode >= 4 then
         Skip (S.Reader, Data, 2);
      end if;
      if Mode = 2 then
         Skip (S.Reader, Data, 2);
      end if;
      Skip (S.Reader, Data, 1);
      for K in 1 .. (if Mode = 0 then 2 else 1) loop
         Skip (S.Reader, Data, 5);
         Skip_Optional (S.Reader, Data, 8);
         Skip_Optional (S.Reader, Data, 8);
         Skip_Optional (S.Reader, Data, 7);
      end loop;
      Skip (S.Reader, Data, 2);
      Skip_Optional (S.Reader, Data, 14);
      Skip_Optional (S.Reader, Data, 14);
      if Get_Flag (S.Reader, Data) then
         Skip (S.Reader, Data, 8 * (Get (S.Reader, Data, 6) + 1));
      end if;
   end Skip_Information;

   --  The Enhanced AC-3 bit stream information (clause E.1.2.2), of which nothing after the header is needed.
   procedure Skip_Enhanced_Information (S : in out Substream; Data : Byte_Array) is
      Mode : constant Natural := S.Header.Mode;
      Low  : constant Boolean := S.Header.Low_Frequency;
      Twin : constant Positive := (if Mode = 0 then 2 else 1);
      Six  : constant Boolean := S.Header.Blocks = 6;
   begin
      Skip (S.Reader, Data, 45);
      for K in 1 .. Twin loop
         Skip (S.Reader, Data, 5);
         Skip_Optional (S.Reader, Data, 8);
      end loop;
      if S.Header.Kind = Dependent then
         Skip_Optional (S.Reader, Data, 16);
      end if;
      if Get_Flag (S.Reader, Data) then
         --  Mixing metadata.
         if Mode > 2 then
            Skip (S.Reader, Data, 2 + (if Mode mod 2 = 1 then 6 else 0) + (if Mode >= 4 then 6 else 0));
         end if;
         if Low then
            Skip_Optional (S.Reader, Data, 5);
         end if;
         if S.Header.Kind = Independent then
            for K in 1 .. Twin loop
               Skip_Optional (S.Reader, Data, 6);
            end loop;
            Skip_Optional (S.Reader, Data, 6);
            case Get (S.Reader, Data, 2) is
               when 0      => null;
               when 1      => Skip (S.Reader, Data, 5);
               when 2      => Skip (S.Reader, Data, 12);
               when others => Skip (S.Reader, Data, 8 * (Get (S.Reader, Data, 5) + 2));
            end case;
            if Mode < 2 then
               for K in 1 .. Twin loop
                  Skip_Optional (S.Reader, Data, 14);
               end loop;
            end if;
            if Get_Flag (S.Reader, Data) then
               if S.Header.Blocks = 1 then
                  Skip (S.Reader, Data, 5);
               else
                  for K in 1 .. S.Header.Blocks loop
                     Skip_Optional (S.Reader, Data, 5);
                  end loop;
               end if;
            end if;
         end if;
      end if;
      if Get_Flag (S.Reader, Data) then
         --  Informational metadata.
         Skip (S.Reader, Data, 5 + (if Mode = 2 then 4 elsif Mode >= 6 then 2 else 0));
         for K in 1 .. Twin loop
            Skip_Optional (S.Reader, Data, 8);
         end loop;
         Skip (S.Reader, Data, 1);
      end if;
      if S.Header.Kind = Independent and then not Six then
         Skip (S.Reader, Data, 1);
      end if;
      if S.Header.Kind = Converted and then (Six or else Get_Flag (S.Reader, Data)) then
         Skip (S.Reader, Data, 6);
      end if;
      if Get_Flag (S.Reader, Data) then
         Skip (S.Reader, Data, 8 * (Get (S.Reader, Data, 6) + 1));
      end if;
   end Skip_Enhanced_Information;

   --  The audio frame fields of Enhanced AC-3 (clause E.1.2.3).
   procedure Read_Audio_Frame (S : in out Substream; Data : Byte_Array; Result : out Problem) is
      Last      : constant Block_Number := S.Header.Blocks - 1;
      Six       : constant Boolean := S.Header.Blocks = 6;
      By_Block  : Boolean := True;
      Hybrids   : Boolean := False;
      Transient : Boolean;
      Notches   : Boolean;
      Coupled   : Natural := 0;
      Fine      : Natural;

      --  Whether channel C sends its exponents once in the frame, and may therefore use the hybrid transform.
      function Once (C : Channel) return Boolean is
         Count : Natural := 0;
      begin
         for B in Block_Number loop
            Count := Count + Boolean'Pos (S.Strategies (B, C) /= Reuse or else (C = 0 and then S.Coupling_New (B)));
         end loop;
         return Count = 1;
      end Once;

      procedure Read_Row (C : Channel) is
         Row : constant Natural := Get (S.Reader, Data, 5);
      begin
         for B in Block_Number loop
            S.Strategies (B, C) := (if C = 0 and then not S.Coupling_Used (B) then Reuse
                                    else Frame_Strategies (Row, B));
         end loop;
      end Read_Row;
   begin
      Result := No_Problem;
      if Six then
         By_Block := Get_Flag (S.Reader, Data);
         Hybrids := Get_Flag (S.Reader, Data);
      end if;
      S.Offset_Mode := Get (S.Reader, Data, 2);
      if S.Offset_Mode = 3 then
         Result := Reserved_Value;
         return;
      end if;
      Transient := Get_Flag (S.Reader, Data);
      S.Has_Switches := Get_Flag (S.Reader, Data);
      S.Has_Dither := Get_Flag (S.Reader, Data);
      S.Has_Model := Get_Flag (S.Reader, Data);
      S.Has_Fast_Gain := Get_Flag (S.Reader, Data);
      S.Has_Delta := Get_Flag (S.Reader, Data);
      S.Has_Skip := Get_Flag (S.Reader, Data);
      Notches := Get_Flag (S.Reader, Data);
      if S.Header.Mode > 1 then
         for B in 0 .. Last loop
            S.Coupling_New (B) := B = 0 or else Get_Flag (S.Reader, Data);
            S.Coupling_Used (B) :=
              (if S.Coupling_New (B) then Get_Flag (S.Reader, Data) else S.Coupling_Used (B - 1));
            Coupled := Coupled + Boolean'Pos (S.Coupling_Used (B));
         end loop;
      end if;
      if By_Block then
         for B in 0 .. Last loop
            for C in 0 .. S.Full loop
               if C > 0 or else S.Coupling_Used (B) then
                  S.Strategies (B, C) := Strategy'Val (Get (S.Reader, Data, 2));
               end if;
            end loop;
         end loop;
      else
         for C in 0 .. S.Full loop
            if C > 0 or else Coupled > 0 then
               Read_Row (C);
            end if;
         end loop;
      end if;
      if S.Header.Low_Frequency then
         for B in 0 .. Last loop
            S.Strategies (B, LFE_Channel) := Strategy'Val (Get (S.Reader, Data, 1));
         end loop;
      end if;
      if S.Header.Kind = Independent and then (Six or else Get_Flag (S.Reader, Data)) then
         Skip (S.Reader, Data, 5 * S.Full);
      end if;
      if Hybrids then
         S.Hybrid (0) := Coupled = 6 and then Once (0) and then Get_Flag (S.Reader, Data);
         for C in 1 .. S.Full loop
            S.Hybrid (C) := Once (C) and then Get_Flag (S.Reader, Data);
         end loop;
         S.Hybrid (LFE_Channel) :=
           S.Header.Low_Frequency and then Once (LFE_Channel) and then Get_Flag (S.Reader, Data);
      end if;
      if S.Offset_Mode = 0 then
         S.Coarse := Get (S.Reader, Data, 6);
         Fine := Get (S.Reader, Data, 4);
         S.Fine := [others => Fine];
      end if;
      if Transient then
         --  Transient pre-noise processing is an improvement of the output, which is not applied.
         for C in 1 .. S.Full loop
            Skip_Optional (S.Reader, Data, 18);
         end loop;
      end if;
      if Notches then
         for C in 1 .. S.Full loop
            if Get_Flag (S.Reader, Data) then
               S.Notch (C) := Get (S.Reader, Data, 5);
            end if;
         end loop;
      end if;
      if S.Header.Blocks > 1 and then Get_Flag (S.Reader, Data) then
         declare
            Bits  : Natural := 0;
            Words : constant Positive := S.Header.Frame_Bytes / 2;
         begin
            while 2 ** Bits < Words loop
               Bits := Bits + 1;
            end loop;
            Skip (S.Reader, Data, Last * (4 + Bits));
         end;
      end if;
   end Read_Audio_Frame;

   --  Decode the frame Data, which starts with Header, into Spectra.
   procedure Decode_Frame (S : in out Substream; Data : Byte_Array; Header : Frame_Header; Result : out Problem) is
   begin
      if Header.Mode /= S.Header.Mode then
         S.Overlap := [others => [others => 0.0]];
      end if;
      S.Header := Header;
      S.Full := Full_Channels (Header.Mode);
      S.Strategies := [others => [others => Reuse]];
      S.Coupling_New := [others => False];
      S.Coupling_Used := [others => False];
      S.Hybrid := [others => False];
      S.Notch := [others => -1];
      S.Has_Switches := True;
      S.Has_Dither := True;
      S.Has_Model := True;
      S.Has_Delta := True;
      S.Has_Skip := True;
      S.Coupled := [others => False];
      S.Phase_Flags := False;
      S.Phases := [others => False];
      S.Couple_Begin := 0;
      S.Couple_Bands := 0;
      S.Couple_Structure := Default_Coupling;
      S.Finer := False;
      S.Finer_Structure := Default_Finer;
      S.Factors_Known := [others => False];
      S.Factors_Finer := [others => False];
      S.Leak_Known := False;
      S.Extension := False;
      S.Extended := [others => False];
      S.Extend_Structure := Default_Extension;
      S.Extend_Known := [others => False];
      S.Rematrix := [others => False];
      S.Starts := [others => 0];
      S.Ends := [LFE_Channel => 7, others => 0];
      S.Exponents_Known := [others => False];
      S.Model_Known := False;
      S.Offsets_Known := False;
      S.Coarse := 0;
      S.Fine := [others => 0];
      S.Gain_Codes := [others => 4];
      S.Deltas := [others => <>];
      S.Stale := [others => True];
      --  The noise depends on the frame alone, so that a seek gives the samples of the linear decode.
      S.Seed := 0;
      for K in Data'Last - 3 .. Data'Last loop
         S.Seed := Shift_Left (S.Seed, 8) xor Unsigned_32 (Data (K));
      end loop;
      MSB_Bits.Start (S.Reader, Data, Data'First);
      if Header.Enhanced then
         Skip_Enhanced_Information (S, Data);
         Read_Audio_Frame (S, Data, Result);
         if Result /= No_Problem then
            return;
         end if;
      else
         Skip_Information (S, Data);
      end if;
      for B in 0 .. Header.Blocks - 1 loop
         Read_Block (S, Data, B, Result);
         if Result /= No_Problem then
            return;
         end if;
      end loop;
   end Decode_Frame;

   -----------------
   --  Synthesis  --
   -----------------

   --  The time signal of coded channel C, block by block, into Output (clause 6.9.4).
   procedure Synthesise
     (Item : in out Decoder; S : in out Substream; Gains : Block_Gains; C : Output_Channel; Output : out Unit_Values)
   is
      Wave   : Real_Array (0 .. 511);
      Half   : Real_Array (0 .. 127);
      Part   : Real_Array (0 .. 255);
      Volume : Long_Float;
      Side   : constant Positive := (if C = 2 then 2 else 1);
      Old    : Line_Values renames S.Overlap (C);
   begin
      Output := [others => 0.0];
      for B in 0 .. S.Header.Blocks - 1 loop
         if S.Switched (B, C) then
            for H in 0 .. 1 loop
               for K in Half'Range loop
                  Half (K) := S.Spectra (B, C) (2 * K + H);
               end loop;
               MDCT.Inverse (Item.Short_Plan, Half, Part);
               if H = 0 then
                  for N in 0 .. 63 loop
                     Wave (N) := -Part (N + 192);
                  end loop;
                  Wave (64 .. 255) := Part (0 .. 191);
               else
                  Wave (256 .. 447) := Part (64 .. 255);
                  for N in 0 .. 63 loop
                     Wave (448 + N) := -Part (N);
                  end loop;
               end if;
            end loop;
         else
            MDCT.Inverse (Item.Long_Plan, S.Spectra (B, C), Wave);
         end if;
         Volume := -2.0 * Gains (B, Side);
         for N in 0 .. 255 loop
            Output (B * Block_Length + N) := Volume * Wave (N) * Window (N) + Old (N);
            Old (N) := Volume * Wave (256 + N) * Window (255 - N);
         end loop;
      end loop;
   end Synthesise;

   ---------------
   --  Decoder  --
   ---------------

   function Memory return Byte_Count is
     (Byte_Count ((Substream'Max_Size_In_Storage_Elements * (Max_Dependents + 1)
                   + Unit_Channels'Max_Size_In_Storage_Elements)));

   overriding procedure Finalize (Item : in out Decoder) is
   begin
      for S of Item.Streams loop
         Free (S);
      end loop;
      Free (Item.Output);
   end Finalize;

   procedure Prepare (Item : in out Decoder) is
   begin
      Finalize (Item);
      for S of Item.Streams loop
         S := new Substream;
      end loop;
      MDCT.Prepare (Item.Long_Plan, 512);
      MDCT.Prepare (Item.Short_Plan, 256);
      Item.Output := new Unit_Channels;
      Item.Output.all := [others => [others => 0.0]];
      Reset (Item);
   end Prepare;

   procedure Reset (Item : in out Decoder) is
   begin
      for S of Item.Streams loop
         if S /= null then
            S.Overlap := [others => [others => 0.0]];
         end if;
      end loop;
   end Reset;

   procedure Decode_Unit
     (Item   : in out Decoder;
      Data   : Byte_Array;
      From   : Byte_Offset;
      Next   : out Byte_Offset;
      Result : out Problem)
   is
      Header   : Frame_Header;
      First    : Frame_Header;
      Count    : Natural := 0;         --  the substreams decoded
      Ours     : Boolean := False;     --  whether dependent substreams belong to the programme decoded
      Set      : Location_Set := Nowhere;
      Stop     : Byte_Offset;
      Total    : Natural := 0;

      procedure Fail (What : Problem) is
      begin
         Result := What;
         Item.Frames := 0;
         Reset (Item);
      end Fail;
   begin
      Next := From;
      loop
         Parse_Header (Data, Next, Header, Result);
         if Count = 0 then
            if Result /= No_Problem then
               Fail (Result);
               return;
            elsif not Starts_Unit (Header) then
               Fail (Missing_Independent);
               return;
            end if;
            First := Header;
         else
            --  What is no frame ends the unit; its caller sees it at Next.
            exit when not Is_Sync (Data, Next);
            if Result /= No_Problem then
               Fail (Result);
               return;
            end if;
            exit when Starts_Unit (Header);
         end if;
         Stop := Next + Byte_Offset (Header.Frame_Bytes) - 1;
         if Stop > Data'Last then
            Fail (Truncated);
            return;
         end if;
         Ours := Count = 0 or else (Ours and then Header.Kind = Dependent);
         if Ours then
            if Count > Max_Dependents then
               Fail (Many_Substreams);
               return;
            elsif not Checksum_Right (Data, Next, Header) then
               Fail (Bad_Checksum);
               return;
            elsif Header.Blocks /= First.Blocks or else Header.Rate_Code /= First.Rate_Code then
               Fail (Reserved_Value);
               return;
            end if;
            Decode_Frame (Item.Streams (Count).all, Data (Next .. Stop), Header, Result);
            if Result /= No_Problem then
               Fail (Result);
               return;
            end if;
            Set := Set or Header.Map;
            Count := Count + 1;
         end if;
         Next := Stop + 1;
      end loop;

      for L in Location loop
         Total := Total + Boolean'Pos (Set (L));
      end loop;
      if Total > Max_Channels then
         Fail (Bad_Channel_Map);
         return;
      end if;
      --  The dynamic range words of the last dependent substream apply to the complete mix (clause E.2.8.5), and
      --  its channels replace those of the substreams before it.
      for K in 0 .. Count - 1 loop
         declare
            S    : Substream renames Item.Streams (K).all;
            Used : Natural := 0;
            Low  : Location := LFE;
         begin
            if S.Header.Kind = Dependent then
               for L in Location loop
                  if S.Header.Map (L) and then Used < S.Full then
                     Used := Used + 1;
                     Synthesise (Item, S, Item.Streams (Count - 1).Gains, Used, Item.Output (L));
                  elsif S.Header.Map (L) then
                     Low := L;
                  end if;
               end loop;
            else
               for C in 1 .. S.Full loop
                  Synthesise (Item, S, Item.Streams (Count - 1).Gains, C, Item.Output (Coded (S.Header.Mode) (C)));
               end loop;
            end if;
            if S.Header.Low_Frequency then
               Synthesise (Item, S, Item.Streams (Count - 1).Gains, LFE_Channel, Item.Output (Low));
            end if;
         end;
      end loop;
      Item.Layout := Layout_Of (Set, Dual => First.Mode = 0 and then Count = 1);
      Item.Rate := Sample_Rate (First);
      Item.Frames := First.Blocks * Block_Length;
      Result := No_Problem;
   end Decode_Unit;

end Audiolib.Internal.AC3;
