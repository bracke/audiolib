with Ada.Numerics.Long_Elementary_Functions;
with Ada.Unchecked_Deallocation;
with Audiolib.Internal.DTS_Tables;
with Audiolib.Internal.DTS_Vectors;
with Audiolib.Internal.MSB_Bits;
with Interfaces;

package body Audiolib.Internal.DTS is

   use DTS_Tables;
   use type Byte;
   use type Interfaces.Unsigned_32;

   procedure Free is new Ada.Unchecked_Deallocation (State, State_Access);

   ---------------------
   --  Huffman codes  --
   ---------------------

   --  A tree of all books: a book of N levels has N - 1 inner nodes. A child is an inner node, or Leaf + level.
   Leaf : constant := 10_000;

   type Children is array (0 .. 1) of Natural;
   type Node_List is array (1 .. Code_Words - Book'Pos (Book'Last) - 1) of Children;
   type Root_List is array (Book) of Positive;

   type Forest is record
      Roots : Root_List;
      Nodes : Node_List;
   end record;

   function Last_Code (B : Book) return Code_Index is
     (if B = Book'Last then Code_Index'Last else Starts (Book'Succ (B)) - 1);

   function Grow return Forest is
      Result : Forest := (Roots => [others => 1], Nodes => [others => [0, 0]]);
      Last   : Natural := 0;
      Place  : Positive;
      Branch : Natural;
   begin
      for B in Book loop
         Last := Last + 1;
         Result.Roots (B) := Last;
         for K in Starts (B) .. Last_Code (B) loop
            Place := Result.Roots (B);
            for Bit in reverse 0 .. Codes (K).Length - 1 loop
               Branch := Codes (K).Code / 2 ** Bit mod 2;
               if Bit = 0 then
                  Result.Nodes (Place) (Branch) := Leaf + Codes (K).Level;
               else
                  if Result.Nodes (Place) (Branch) = 0 then
                     Last := Last + 1;
                     Result.Nodes (Place) (Branch) := Last;
                  end if;
                  Place := Result.Nodes (Place) (Branch);
               end if;
            end loop;
         end loop;
      end loop;
      return Result;
   end Grow;

   Trees : constant Forest := Grow;

   --  The first book of the bit allocation indexes 1 .. 10, how many Huffman books each has, and the bits that
   --  select one.
   type Book_Row is array (1 .. 10) of Book;
   type Count_Row is array (1 .. 10) of Positive;
   Index_Books  : constant Book_Row := [A3, A5, A7, A9, A13, A17, A25, A33, A65, A129];
   Index_Counts : constant Count_Row := [1, 3, 3, 3, 3, 7, 7, 7, 7, 7];
   Index_Bits   : constant Count_Row := [1, 2, 2, 2, 2, 3, 3, 3, 3, 3];

   --  The levels and bits of the block codes, which hold four quantisation indexes.
   type Block_Row is array (1 .. 7) of Positive;
   Block_Levels : constant Block_Row := [3, 5, 7, 9, 13, 17, 25];
   Block_Bits   : constant Block_Row := [7, 10, 12, 13, 15, 17, 19];

   type Adjustment_Row is array (0 .. 3) of Long_Float;
   Adjustments : constant Adjustment_Row := [1.0, 1.125, 1.25, 1.4375];

   --------------------------
   --  Cosine modulation   --
   --------------------------

   subtype Half is Natural range 0 .. 15;
   type Cosines is array (Half, Half) of Long_Float;
   type Weights is array (Half) of Long_Float;

   function Cosine (Numerator, Denominator : Natural) return Long_Float is
     (Ada.Numerics.Long_Elementary_Functions.Cos
        (Long_Float (Numerator) * Ada.Numerics.Pi / Long_Float (Denominator)));

   function Sine (Numerator, Denominator : Natural) return Long_Float is
     (Ada.Numerics.Long_Elementary_Functions.Sin
        (Long_Float (Numerator) * Ada.Numerics.Pi / Long_Float (Denominator)));

   Odd_Cosines  : constant Cosines := [for K in Half => [for I in Half => Cosine ((2 * I + 1) * (2 * K + 1), 64)]];
   Even_Cosines : constant Cosines := [for K in Half => [for I in Half => Cosine (I * (2 * K + 1), 32)]];
   Sum_Weights  : constant Weights := [for K in Half => 0.25 / (2.0 * Cosine (2 * K + 1, 128))];
   Dif_Weights  : constant Weights := [for K in Half => -0.25 / (2.0 * Sine (2 * K + 1, 128))];

   --  Samples are decoded at the scale of 24-bit integers.
   Full_Scale : constant := 2.0 ** 23;

   --  The gain of the subband synthesis, 128 times the square root of 2. The specification calls it rScale and gives
   --  no value; this one makes the filters pass a signal unchanged.
   Synthesis_Gain : constant := 181.019_335_983_756_17;

   function Image (Item : Problem) return String is
     (case Item is
         when No_Problem      => "no problem",
         when Truncated       => "the data end within a frame",
         when No_Core         => "no DTS core frame starts here",
         when Reserved_Value  => "a header field has a reserved value",
         when Bad_Code        => "a block code is out of range",
         when Bad_Factor      => "a scale factor is out of range",
         when Bad_Joint       => "a channel is joined to a channel that is not before it",
         when Bad_Length      => "the subframes do not make up the frame",
         when Lost_Sync       => "a check word within the frame is wrong",
         when Other_Version   => "the stream needs a later decoder version",
         when More_Channels   => "channel arrangements of more than five channels are not supported",
         when No_Core_Part    => "DTS-HD streams without a core are not supported",
         when Layout_Change   => "the channels or the sampling rate change within the stream");

   ---------------------
   --  Frame storage  --
   ---------------------

   --  The first Into'Length bytes of the frame at From, taken out of its storage. Data must hold them.
   procedure Unpack (Data : Byte_Array; From : Byte_Offset; Stored_As : Storage; Into : out Byte_Array) is
      Source : Byte_Offset := From;
      Cache  : Interfaces.Unsigned_32 := 0;
      Bits   : Natural := 0;
      Word   : Interfaces.Unsigned_32;
   begin
      for Item of Into loop
         if Bits < 8 then
            Word :=
              (if Stored_As in Words_High | Short_High
               then Interfaces.Unsigned_32 (Data (Source)) * 256 + Interfaces.Unsigned_32 (Data (Source + 1))
               else Interfaces.Unsigned_32 (Data (Source + 1)) * 256 + Interfaces.Unsigned_32 (Data (Source)));
            Source := Source + 2;
            if Stored_As in Words_High | Words_Low then
               Cache := Interfaces.Shift_Left (Cache, 16) or Word;
               Bits := Bits + 16;
            else
               Cache := Interfaces.Shift_Left (Cache, 14) or (Word and 16#3FFF#);
               Bits := Bits + 14;
            end if;
         end if;
         Bits := Bits - 8;
         Item := Byte (Interfaces.Shift_Right (Cache, Bits) and 16#FF#);
      end loop;
   end Unpack;

   --  The bytes that Count bytes take in storage: whole words.
   function Stored (Count : Natural; Stored_As : Storage) return Natural is
     (if Stored_As in Words_High | Words_Low then (Count + 1) / 2 * 2 else (Count * 8 + 13) / 14 * 2);

   procedure Parse_Header
     (Data : Byte_Array; From : Byte_Offset; Header : out Frame_Header; Result : out Problem)
   is
      Raw    : Byte_Array (0 .. 14);
      Reader : MSB_Bits.Reader;

      function Get (Count : Positive) return Natural is
         Value : Interfaces.Unsigned_32;
      begin
         MSB_Bits.Read (Reader, Raw, Count, Value);
         return Natural (Value);
      end Get;

      function Flag return Boolean is (Get (1) = 1);

      procedure Skip (Count : Positive) is
         Ignored : Interfaces.Unsigned_32;
      begin
         MSB_Bits.Read (Reader, Raw, Count, Ignored);
      end Skip;

      --  Whether the four bytes at From are these.
      function Starts_With (A, B, C, D : Byte) return Boolean is
        (Data (From) = A and then Data (From + 1) = B and then Data (From + 2) = C and then Data (From + 3) = D);

      Rate, Version, Resolution : Natural;
      Normal  : Boolean;
      Deficit : Natural;
   begin
      Header := (others => <>);
      Result := No_Core;
      if From < Data'First or else From > Data'Last or else Data'Last - From < 3 then
         Result := Truncated;
         return;
      elsif Starts_With (16#7F#, 16#FE#, 16#80#, 16#01#) then
         Header.Stored_As := Words_High;
      elsif Starts_With (16#FE#, 16#7F#, 16#01#, 16#80#) then
         Header.Stored_As := Words_Low;
      elsif Starts_With (16#1F#, 16#FF#, 16#E8#, 16#00#) then
         Header.Stored_As := Short_High;
      elsif Starts_With (16#FF#, 16#1F#, 16#00#, 16#E8#) then
         Header.Stored_As := Short_Low;
      else
         if Starts_With (16#64#, 16#58#, 16#20#, 16#25#) then
            Result := No_Core_Part;
         end if;
         return;
      end if;
      if Data'Last - From + 1 < Header_Bytes then
         Result := Truncated;
         return;
      end if;
      Unpack (Data, From, Header.Stored_As, Raw);
      MSB_Bits.Start (Reader, Raw, 0);
      if Get (16) /= 16#7FFE# or else Get (16) /= 16#8001# then
         return;
      end if;
      Normal := Flag;
      Deficit := Get (5);
      Header.Protected_By := Flag;
      Header.Blocks := Get (7) + 1;
      Header.Frame_Bytes := Get (14) + 1;
      Header.Stored_Bytes := Stored (Header.Frame_Bytes, Header.Stored_As);
      Header.Mode := Get (6);
      Rate := Get (4);
      Header.Rate_Code := Get (5);
      if Get (1) = 1 then
         return;                       --  always 0
      end if;
      Header.Dynamic_Range := Flag;
      Skip (7);                        --  the time stamp, auxiliary data and HDCD flags, and the extensions
      Header.Every_Sync := Flag;
      declare
         Low : constant Natural := Get (2);
      begin
         if Low = 3 then
            Result := Reserved_Value;
            return;
         end if;
         Header.Low_Frequency := Low;
      end;
      Header.Keep_History := Flag;
      if Header.Protected_By then
         Skip (16);
      end if;
      Header.Perfect := Flag;
      Version := Get (4);
      Skip (2);                        --  the copy history
      Resolution := Get (3);
      Header.Bits := (case Resolution is when 0 | 1 => 16, when 2 | 3 => 20, when others => 24);
      Header.Front_Sums := Flag or else Header.Mode = 3;
      Header.Side_Sums := Flag;
      Header.Sample_Rate :=
        (case Rate is
            when 1      => 8_000,
            when 2      => 16_000,
            when 3      => 32_000,
            when 6      => 11_025,
            when 7      => 22_050,
            when 8      => 44_100,
            when 11     => 12_000,
            when 12     => 24_000,
            when 13     => 48_000,
            when others => 0);
      if Header.Sample_Rate = 0 or else Header.Blocks < 6 or else Header.Frame_Bytes < 96
        or else (Normal and then Deficit /= 31)
      then
         Result := Reserved_Value;
      elsif Version > 7 then
         Result := Other_Version;
      elsif Header.Mode > 9 then
         Result := More_Channels;
      else
         Result := No_Problem;
      end if;
   end Parse_Header;

   procedure Measure_Extension
     (Data : Byte_Array; From : Byte_Offset; Bytes : out Natural; Known : out Boolean)
   is
      Magic  : constant Byte_Array := [16#64#, 16#58#, 16#20#, 16#25#];
      Reader : MSB_Bits.Reader;
      Value  : Interfaces.Unsigned_32;
      Wide   : Boolean;
   begin
      Bytes := 0;
      Known := True;
      for K in Magic'Range loop
         if From + (K - Magic'First) > Data'Last then
            Known := K = Magic'First;
            return;
         elsif Data (From + (K - Magic'First)) /= Magic (K) then
            return;
         end if;
      end loop;
      if Data'Last - From + 1 < Extension_Header_Bytes then
         Known := False;
         return;
      end if;
      MSB_Bits.Start (Reader, Data, From + 4);
      MSB_Bits.Read (Reader, Data, 11, Value);              --  user bits, the index and the size of the sizes
      Wide := (Value and 1) = 1;
      MSB_Bits.Read (Reader, Data, (if Wide then 12 else 8), Value);
      MSB_Bits.Read (Reader, Data, (if Wide then 20 else 16), Value);
      Bytes := Natural'Max (Natural (Value) + 1, Extension_Header_Bytes);
   end Measure_Extension;

   type Mode_Channels is array (Primary) of AC3.Location;
   type Mode_Table is array (0 .. 9) of Mode_Channels;
   type Mode_Counts is array (0 .. 9) of Primary;

   --  The channels of each arrangement in coded order (table 5-4); those beyond its count repeat the first.
   Arrangements : constant Mode_Table :=
     [0      => [others => AC3.Centre],
      1 .. 4 => [1 => AC3.Left, 2 => AC3.Right, others => AC3.Left],
      5      => [1 => AC3.Centre, 2 => AC3.Left, 3 => AC3.Right, others => AC3.Centre],
      6      => [1 => AC3.Left, 2 => AC3.Right, 3 => AC3.Centre_Surround, others => AC3.Left],
      7      => [1 => AC3.Centre, 2 => AC3.Left, 3 => AC3.Right, 4 => AC3.Centre_Surround, 5 => AC3.Centre],
      8      => [1 => AC3.Left, 2 => AC3.Right, 3 => AC3.Left_Surround, 4 => AC3.Right_Surround, 5 => AC3.Left],
      9      => [AC3.Centre, AC3.Left, AC3.Right, AC3.Left_Surround, AC3.Right_Surround]];

   Counts : constant Mode_Counts := [1, 2, 2, 2, 2, 3, 3, 4, 4, 5];

   function Layout_Of (Header : Frame_Header) return AC3.Channel_Layout is
      Set : AC3.Location_Set := AC3.Nowhere;
   begin
      for C in 1 .. Counts (Header.Mode) loop
         Set (Arrangements (Header.Mode) (C)) := True;
      end loop;
      Set (AC3.LFE) := Header.Low_Frequency > 0;
      return AC3.Layout_Of (Set, Dual => Header.Mode = 1);
   end Layout_Of;

   function Memory return Byte_Count is (State'Size / 8);

   overriding procedure Finalize (Item : in out Decoder) is
   begin
      Free (Item.Self);
   end Finalize;

   procedure Prepare (Item : in out Decoder) is
   begin
      if Item.Self = null then
         Item.Self := new State;
      end if;
      Item.Reset;
   end Prepare;

   procedure Reset (Item : in out Decoder) is
   begin
      Item.Frames := 0;
      if Item.Self /= null then
         for Channel of Item.Self.Subbands loop
            for Band of Channel loop
               Band := [others => 0.0];
            end loop;
         end loop;
         Item.Self.History := [others => [others => 0.0]];
         Item.Self.Carry := [others => [others => 0.0]];
         Item.Self.Low := [others => 0.0];
         Item.Self.Low_Rate := 0;
      end if;
   end Reset;

   -----------------
   --  Synthesis  --
   -----------------

   --  Turn the subband samples of a channel into sound (clause C.3.6).
   procedure Interpolate (Self : in out State; Channel : Primary; Blocks : Positive; Perfect : Boolean) is
      Taps    : constant Filter := (if Perfect then Perfect_Filter else Usual_Filter);
      Past    : Filter_History renames Self.History (Channel);
      Carried : Filter_Carry renames Self.Carry (Channel);
      Bands   : Channel_Subbands renames Self.Subbands (Channel);
      Into    : Output_Samples renames Self.Output (Channel);
      X       : Filter_Carry;
      A, B    : Long_Float;
      Now     : Long_Float;
      Later   : Long_Float;
   begin
      for Block in 0 .. Blocks - 1 loop
         Past (32 .. 511) := Past (0 .. 479);
         for S in Subband loop
            X (S) := Bands (S) (Block);
         end loop;
         for K in Half loop
            A := 0.0;
            B := X (0) * Even_Cosines (K, 0);
            for I in Half loop
               A := A + (X (2 * I) + X (2 * I + 1)) * Odd_Cosines (K, I);
            end loop;
            for I in 1 .. 15 loop
               B := B + (X (2 * I) + X (2 * I - 1)) * Even_Cosines (K, I);
            end loop;
            Past (K) := Sum_Weights (K) * (A + B);
            Past (31 - K) := Dif_Weights (K) * (A - B);
         end loop;
         for I in Subband loop
            Now := Carried (I);
            Later := 0.0;
            for J in 0 .. 7 loop
               Now := Now + Taps (I + 64 * J) * (Past (I + 64 * J) - Past (64 * J + 31 - I));
               Later := Later - Taps (32 + I + 64 * J) * (Past (I + 64 * J) + Past (64 * J + 31 - I));
            end loop;
            Into (32 * Block + I) := Now * (Synthesis_Gain / Full_Scale);
            Carried (I) := Later;
         end loop;
      end loop;
   end Interpolate;

   --  Interpolate the low frequency channel (clause C.3.7). Kind is LFF.
   procedure Interpolate_Low (Self : in out State; Blocks : Positive; Kind : Positive) is
      Factor : constant Positive := (if Kind = 1 then 128 else 64);
      Total  : Long_Float;
   begin
      for N in 0 .. Blocks * 32 / Factor - 1 loop
         for K in 0 .. Factor - 1 loop
            Total := 0.0;
            for J in 0 .. 512 / Factor - 1 loop
               Total := Total
                 + Self.Low (N - J)
                   * (if Kind = 1 then LFE_Filter_128 (K + J * Factor) else LFE_Filter_64 (K + J * Factor));
            end loop;
            Self.Output (6) (N * Factor + K) := Total / Full_Scale;
         end loop;
      end loop;
   end Interpolate_Low;

   ----------------
   --  Decoding  --
   ----------------

   --  Raised within Decode_Core only, which turns it into its result.
   Stop : exception;

   --  Decode the frame in Self.Bytes, or in Data when it is stored high byte first, to subband samples.
   procedure Decode_Core
     (Self : in out State; Data : Byte_Array; Header : Frame_Header; Result : out Problem)
   is
      type Channel_Numbers is array (Primary) of Natural;
      type Band_Numbers is array (Primary, Subband) of Natural;
      type Band_Factors is array (Primary, Subband) of Long_Float;
      type Selections is array (Primary, 1 .. 10) of Natural;
      type Gains is array (Primary, 1 .. 10) of Long_Float;

      Reader       : MSB_Bits.Reader;
      Channels     : Primary;
      Subframes    : Positive;
      Active       : Channel_Numbers := [others => 0];    --  nSUBS
      Vectors_From : Channel_Numbers := [others => 0];    --  nVQSUB
      Joined       : Channel_Numbers := [others => 0];    --  JOINX
      Mode_Books, Factor_Books, Allocation_Books, Joint_Books : Channel_Numbers := [others => 0];
      Selected     : Selections := [others => [others => 0]];
      Gain         : Gains := [others => [others => 1.0]];
      Predicted    : Band_Numbers;                         --  0, or 1 more than the vector of coefficients
      Allocation   : Band_Numbers;
      Change       : Band_Numbers;                         --  TMODE
      Early, Late  : Band_Factors;
      Joint        : Band_Factors;
      Steps        : constant Step_List := (if Header.Rate_Code = 31 then Lossless_Steps else Lossy_Steps);
      Done         : Natural := 0;                         --  blocks decoded
      Low_Done     : Natural := 0;

      procedure Fail (Item : Problem) with No_Return is
      begin
         Result := Item;
         raise Stop;
      end Fail;

      function Get (Count : Positive) return Natural is
         Value : Interfaces.Unsigned_32;
      begin
         MSB_Bits.Read (Reader, Data, Count, Value);
         return Natural (Value);
      end Get;

      function Get_Signed (Count : Positive) return Integer is
         Value : constant Natural := Get (Count);
      begin
         return (if Value >= 2 ** (Count - 1) then Value - 2 ** Count else Value);
      end Get_Signed;

      function Get_Code (B : Book) return Integer is
         Place : Natural := Trees.Roots (B);
      begin
         loop
            Place := Trees.Nodes (Place) (Get (1));
            exit when Place > Node_List'Last;
         end loop;
         return Place - Leaf;
      end Get_Code;

      procedure Skip_Check is
         Ignored : Natural;
      begin
         if Header.Protected_By then
            Ignored := Get (16);
         end if;
      end Skip_Check;

      --  A scale factor of a channel, coded as Choice says; Total sums the differences.
      procedure Get_Factor (Choice : Natural; Total : in out Integer; Value : out Long_Float) is
      begin
         case Choice is
            when 0 .. 4 => Total := Total + Get_Code (Book'Val (Book'Pos (SA129) + Choice));
            when 5      => Total := Get (6);
            when others => Total := Get (7);
         end case;
         if Total < 0 or else Total > (if Choice = 6 then Factors_7'Last else Factors_6'Last) then
            Fail (Bad_Factor);
         end if;
         Value := Long_Float (if Choice = 6 then Factors_7 (Total) else Factors_6 (Total));
      end Get_Factor;

      --  The audio coding header (table 5-21).
      procedure Read_Coding_Header is
      begin
         Subframes := Get (4) + 1;
         Channels := 1;
         declare
            Count : constant Natural := Get (3) + 1;
         begin
            if Count /= Counts (Header.Mode) then
               Fail (if Count > 5 then More_Channels else Reserved_Value);
            end if;
            Channels := Count;
         end;
         for C in 1 .. Channels loop
            Active (C) := Get (5) + 2;
            if Active (C) > 32 then
               Fail (Reserved_Value);
            end if;
         end loop;
         for C in 1 .. Channels loop
            Vectors_From (C) := Get (5) + 1;
         end loop;
         for C in 1 .. Channels loop
            Joined (C) := Get (3);
            if Joined (C) >= C then
               Fail (Bad_Joint);
            end if;
         end loop;
         for C in 1 .. Channels loop
            Mode_Books (C) := Get (2);
         end loop;
         for C in 1 .. Channels loop
            Factor_Books (C) := Get (3);
         end loop;
         for C in 1 .. Channels loop
            Allocation_Books (C) := Get (3);
            if Factor_Books (C) = 7 or else Allocation_Books (C) = 7 then
               Fail (Reserved_Value);
            end if;
         end loop;
         for N in Index_Bits'Range loop
            for C in 1 .. Channels loop
               Selected (C, N) := Get (Index_Bits (N));
            end loop;
         end loop;
         for N in Index_Bits'Range loop
            for C in 1 .. Channels loop
               if Selected (C, N) < Index_Counts (N) then
                  Gain (C, N) := Adjustments (Get (2));
               end if;
            end loop;
         end loop;
         Skip_Check;
      end Read_Coding_Header;

      --  The side information of a subframe of Parts times 8 samples (table 5-28).
      procedure Read_Side (Parts : Positive) is
         Total   : Integer;
         Ignored : Natural;
      begin
         Predicted := [others => [others => 0]];
         Allocation := [others => [others => 0]];
         Change := [others => [others => 0]];
         Early := [others => [others => 0.0]];
         Late := [others => [others => 0.0]];
         Joint := [others => [others => 0.0]];
         for C in 1 .. Channels loop
            for S in 0 .. Active (C) - 1 loop
               Predicted (C, S) := Get (1);
            end loop;
         end loop;
         for C in 1 .. Channels loop
            for S in 0 .. Active (C) - 1 loop
               if Predicted (C, S) = 1 then
                  Predicted (C, S) := Get (12) + 1;
               end if;
            end loop;
         end loop;
         for C in 1 .. Channels loop
            for S in 0 .. Vectors_From (C) - 1 loop
               Allocation (C, S) :=
                 (case Allocation_Books (C) is
                     when 0 .. 4 => Get_Code (Book'Val (Book'Pos (A12) + Allocation_Books (C))),
                     when 5      => Get (4),
                     when others => Get (5));
               if Allocation (C, S) > Steps'Last then
                  Fail (Reserved_Value);
               end if;
            end loop;
         end loop;
         if Parts > 1 then
            for C in 1 .. Channels loop
               for S in 0 .. Vectors_From (C) - 1 loop
                  if Allocation (C, S) > 0 then
                     Change (C, S) := Get_Code (Book'Val (Book'Pos (A4) + Mode_Books (C)));
                  end if;
               end loop;
            end loop;
         end if;
         for C in 1 .. Channels loop
            Total := 0;
            for S in 0 .. Natural'Max (Vectors_From (C), Active (C)) - 1 loop
               if S >= Vectors_From (C) or else Allocation (C, S) > 0 then
                  Get_Factor (Factor_Books (C), Total, Early (C, S));
                  if Change (C, S) > 0 then
                     Get_Factor (Factor_Books (C), Total, Late (C, S));
                  end if;
               end if;
            end loop;
         end loop;
         for C in 1 .. Channels loop
            if Joined (C) > 0 then
               Joint_Books (C) := Get (3);
               if Joint_Books (C) = 7 then
                  Fail (Reserved_Value);
               end if;
            end if;
         end loop;
         for C in 1 .. Channels loop
            if Joined (C) > 0 then
               for S in Active (C) .. Active (Joined (C)) - 1 loop
                  Total :=
                    64 + (case Joint_Books (C) is
                             when 0 .. 4 => Get_Code (Book'Val (Book'Pos (SA129) + Joint_Books (C))),
                             when 5      => Get (6),
                             when others => Get (7));
                  if Total > Joint_Factors'Last then
                     Fail (Bad_Factor);
                  end if;
                  Joint (C, S) := Joint_Factors (Total);
               end loop;
            end if;
         end loop;
         if Header.Dynamic_Range then
            Ignored := Get (8);     --  a gain the listener may ask for; it is not applied
         end if;
         Skip_Check;
      end Read_Side;

      --  Eight samples of a subband from the bit stream, scaled.
      procedure Read_Samples (C : Primary; S : Subband; At_Block : Natural; Factor : Long_Float) is
         Index  : constant Positive := Allocation (C, S);
         Scale  : Long_Float := Factor * Long_Float (Steps (Index)) / 2.0 ** 22;
         Values : Subband_Samples renames Self.Subbands (C) (S);
         Code   : Natural;
      begin
         if Index <= 10 and then Selected (C, Index) < Index_Counts (Index) then
            Scale := Scale * Gain (C, Index);
            for M in 0 .. 7 loop
               Values (At_Block + M) :=
                 Scale * Long_Float (Get_Code (Book'Val (Book'Pos (Index_Books (Index)) + Selected (C, Index))));
            end loop;
         elsif Index <= 7 then
            for Half_Block in 0 .. 1 loop
               Code := Get (Block_Bits (Index));
               for M in 0 .. 3 loop
                  Values (At_Block + 4 * Half_Block + M) :=
                    Scale * Long_Float (Code mod Block_Levels (Index) - Block_Levels (Index) / 2);
                  Code := Code / Block_Levels (Index);
               end loop;
               if Code /= 0 then
                  Fail (Bad_Code);
               end if;
            end loop;
         else
            for M in 0 .. 7 loop
               Values (At_Block + M) := Scale * Long_Float (Get_Signed (Index - 3));
            end loop;
         end if;
      end Read_Samples;

      --  A high subband of a subframe of Parts times 8 samples, which is one vector.
      procedure Read_Vector (C : Primary; S : Subband; Parts : Positive) is
         Vector : DTS_Vectors.Vector renames DTS_Vectors.Vectors (Get (10));
      begin
         for M in 0 .. 8 * Parts - 1 loop
            Self.Subbands (C) (S) (Done + M) := Early (C, S) * Long_Float (Vector (M)) / 2.0 ** 4;
         end loop;
      end Read_Vector;

      --  Add the prediction from the four samples before to each of eight samples (clause C.3.3).
      procedure Predict (C : Primary; S : Subband; At_Block : Natural) is
         Coefficients : DTS_Vectors.Predictor renames DTS_Vectors.Predictors (Predicted (C, S) - 1);
         Values       : Subband_Samples renames Self.Subbands (C) (S);
         Total        : Long_Float;
      begin
         for M in At_Block .. At_Block + 7 loop
            Total := 0.0;
            for N in Coefficients'Range loop
               Total := Total + Long_Float (Coefficients (N)) * Values (M - N);
            end loop;
            Values (M) := Values (M) + Total / 2.0 ** 13;
         end loop;
      end Predict;

      procedure Read_Low (Parts : Positive) is
         Count : constant Positive := 2 * Header.Low_Frequency * Parts;
         Code  : Natural;
      begin
         for N in 0 .. Count - 1 loop
            Self.Low (Low_Done + N) := Long_Float (Get_Signed (8));
         end loop;
         Code := Get (8);
         if Code > Factors_7'Last then
            Fail (Bad_Factor);
         end if;
         for N in 0 .. Count - 1 loop
            Self.Low (Low_Done + N) := Self.Low (Low_Done + N) * Long_Float (Factors_7 (Code)) * 0.035;
         end loop;
         Low_Done := Low_Done + Count;
      end Read_Low;

      --  Copy the joined subbands of a subframe of Parts times 8 samples (clause C.3.4).
      procedure Join (Parts : Positive) is
      begin
         for C in 1 .. Channels loop
            if Joined (C) > 0 then
               for S in Active (C) .. Active (Joined (C)) - 1 loop
                  for N in Done .. Done + 8 * Parts - 1 loop
                     Self.Subbands (C) (S) (N) := Joint (C, S) * Self.Subbands (Joined (C)) (S) (N);
                  end loop;
               end loop;
            end if;
         end loop;
      end Join;

      Parts   : Positive;
      Partial : Natural;
   begin
      Result := No_Problem;
      MSB_Bits.Start (Reader, Data, Data'First);
      declare
         Ignored : Natural;
      begin
         for K in 1 .. 6 loop
            Ignored := Get (16);
         end loop;
         Ignored := Get (if Header.Protected_By then 24 else 8);
      end;
      Read_Coding_Header;
      for C in 1 .. Channels loop
         for S in Subband loop
            Self.Subbands (C) (S) (0 .. Header.Blocks - 1) := [others => 0.0];
            if not Header.Keep_History then
               Self.Subbands (C) (S) (-4 .. -1) := [others => 0.0];
            end if;
         end loop;
      end loop;
      for Subframe in 1 .. Subframes loop
         Parts := Get (2) + 1;
         Partial := Get (3);
         if Partial /= 0 or else Done + 8 * Parts > Header.Blocks then
            Fail (Bad_Length);
         end if;
         Read_Side (Parts);
         for C in 1 .. Channels loop
            for S in Vectors_From (C) .. Active (C) - 1 loop
               Read_Vector (C, S, Parts);
            end loop;
         end loop;
         if Header.Low_Frequency > 0 then
            Read_Low (Parts);
         end if;
         for Part in 0 .. Parts - 1 loop
            for C in 1 .. Channels loop
               for S in 0 .. Vectors_From (C) - 1 loop
                  if Allocation (C, S) > 0 then
                     Read_Samples
                       (C, S, Done + 8 * Part,
                        (if Change (C, S) > 0 and then Part >= Change (C, S) then Late (C, S) else Early (C, S)));
                  end if;
               end loop;
            end loop;
            if (Part = Parts - 1 or else Header.Every_Sync) and then Get (16) /= 16#FFFF# then
               Fail (if MSB_Bits.Overrun (Reader) then Truncated else Lost_Sync);
            end if;
         end loop;
         for C in 1 .. Channels loop
            for S in 0 .. Active (C) - 1 loop
               if Predicted (C, S) > 0 then
                  for Part in 0 .. Parts - 1 loop
                     Predict (C, S, Done + 8 * Part);
                  end loop;
               end if;
            end loop;
            --  Subbands above the active ones may be in the stream, but are silent.
            for S in Active (C) .. Vectors_From (C) - 1 loop
               Self.Subbands (C) (S) (Done .. Done + 8 * Parts - 1) := [others => 0.0];
            end loop;
         end loop;
         Join (Parts);
         Done := Done + 8 * Parts;
      end loop;
      if MSB_Bits.Overrun (Reader) then
         Fail (Truncated);
      elsif Done /= Header.Blocks then
         Fail (Bad_Length);
      end if;
   exception
      when Stop => null;
   end Decode_Core;

   --  Turn a pair of channels from sum and difference into left and right (clause C.3.5).
   procedure Separate_Sums (Self : in out State; First, Second : Primary; Blocks : Positive) is
      A, B : Long_Float;
   begin
      for S in Subband loop
         for N in 0 .. Blocks - 1 loop
            A := Self.Subbands (First) (S) (N);
            B := Self.Subbands (Second) (S) (N);
            Self.Subbands (First) (S) (N) := A + B;
            Self.Subbands (Second) (S) (N) := A - B;
         end loop;
      end loop;
   end Separate_Sums;

   procedure Decode_Frame
     (Item   : in out Decoder;
      Data   : Byte_Array;
      From   : Byte_Offset;
      Header : out Frame_Header;
      Result : out Problem)
   is
      Channels : Primary;
      Fronts   : Primary;     --  the left channel's number
   begin
      Item.Frames := 0;
      Parse_Header (Data, From, Header, Result);
      if Result = No_Problem and then Data'Last - From + 1 < Byte_Offset (Header.Stored_Bytes) then
         Result := Truncated;
      end if;
      if Result /= No_Problem then
         Item.Reset;
         return;
      end if;
      declare
         Self  : State renames Item.Self.all;
         Bytes : constant Byte_Offset := Byte_Offset (Header.Frame_Bytes);
      begin
         if Header.Stored_As = Words_High then
            Decode_Core (Self, Data (From .. From + Bytes - 1), Header, Result);
         else
            Unpack (Data, From, Header.Stored_As, Self.Bytes (0 .. Bytes - 1));
            Decode_Core (Self, Self.Bytes (0 .. Bytes - 1), Header, Result);
         end if;
         if Result /= No_Problem then
            Item.Reset;
            return;
         end if;

         Channels := Counts (Header.Mode);
         for C in 1 .. Channels loop
            for S in Subband loop
               Self.Subbands (C) (S) (-4 .. -1) := Self.Subbands (C) (S) (Header.Blocks - 4 .. Header.Blocks - 1);
            end loop;
         end loop;
         Fronts := (if Header.Mode in 5 | 7 | 9 then 2 else 1);
         if Header.Front_Sums and then Channels >= 2 then
            Separate_Sums (Self, Fronts, Fronts + 1, Header.Blocks);
         end if;
         if Header.Side_Sums and then Header.Mode in 8 .. 9 then
            Separate_Sums (Self, Channels - 1, Channels, Header.Blocks);
         end if;
         for C in 1 .. Channels loop
            Interpolate (Self, C, Header.Blocks, Header.Perfect);
         end loop;
         if Header.Low_Frequency > 0 then
            if Self.Low_Rate /= Header.Low_Frequency then
               Self.Low (-8 .. -1) := [others => 0.0];
               Self.Low_Rate := Header.Low_Frequency;
            end if;
            Interpolate_Low (Self, Header.Blocks, Header.Low_Frequency);
            declare
               Count : constant Positive := Header.Blocks / 4 * Header.Low_Frequency;
            begin
               for K in 1 .. 8 loop
                  Self.Low (K - 9) := Self.Low (Count + K - 9);
               end loop;
            end;
         end if;
         Item.Layout := Layout_Of (Header);
         Item.Places := [AC3.LFE => 6, others => 0];
         for C in reverse 1 .. Channels loop
            Item.Places (Arrangements (Header.Mode) (C)) := C;
         end loop;
         Item.Frames := Header.Blocks * Block_Length;
      end;
   end Decode_Frame;

end Audiolib.Internal.DTS;
