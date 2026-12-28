with Ada.Numerics.Long_Elementary_Functions;
with Ada.Unchecked_Deallocation;
with Audiolib.Internal.DTS_Extension_Tables;
with Audiolib.Internal.DTS_Tables;
with Audiolib.Internal.DTS_Vectors;
with Audiolib.Internal.MSB_Bits;

package body Audiolib.Internal.DTS is

   use DTS_Fixed;
   use DTS_Speakers;
   use DTS_Tables;
   use type Byte;
   use type Interfaces.Unsigned_16;
   use type Interfaces.Unsigned_32;
   use type Number;
   use type Wide;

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

   --  1, 1.125, 1.25 and 1.4375 in units of 2 ** -22.
   type Adjustment_Row is array (0 .. 3) of Number;
   Adjustments : constant Adjustment_Row := [4_194_304, 4_718_592, 5_242_880, 6_029_312];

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

   --  The same for 64 subbands.
   type Wide_Cosines is array (Subband, Subband) of Long_Float;
   type Wide_Weights is array (Subband) of Long_Float;

   Wide_Odd_Cosines  : constant Wide_Cosines :=
     [for K in Subband => [for I in Subband => Cosine ((2 * I + 1) * (2 * K + 1), 128)]];
   Wide_Even_Cosines : constant Wide_Cosines :=
     [for K in Subband => [for I in Subband => Cosine (I * (2 * K + 1), 64)]];
   Wide_Sum_Weights  : constant Wide_Weights := [for K in Subband => 0.25 / (2.0 * Cosine (2 * K + 1, 256))];
   Wide_Dif_Weights  : constant Wide_Weights := [for K in Subband => -0.25 / (2.0 * Sine (2 * K + 1, 256))];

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
         when Bad_Check       => "a checksum is wrong",
         when Other_Version   => "the stream needs a later decoder version",
         when More_Channels   => "channel arrangements of more than five channels are not supported",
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
     (case Stored_As is
         when Words_High             => Count,
         when Words_Low              => (Count + 1) / 2 * 2,
         when Short_High | Short_Low => (Count * 8 + 13) / 14 * 2);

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
      Header.Time_Stamp := Flag;
      Header.Auxiliary := Flag;
      Skip (1);                        --  the HDCD flag
      Header.Extension := Get (3);
      Header.Extended := Flag;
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
      Header.Matrixed := Resolution mod 2 = 1;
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

   function Padding (Data : Byte_Array; From : Byte_Offset) return Natural is
     (if Data'Last - From >= 4 and then Data (From) = 0
        and then ((Data (From + 1) = 16#7F# and then Data (From + 2) = 16#FE#
                   and then Data (From + 3) = 16#80# and then Data (From + 4) = 16#01#)
                  or else (Data (From + 1) = 16#64# and then Data (From + 2) = 16#58#
                           and then Data (From + 3) = 16#20# and then Data (From + 4) = 16#25#))
      then 1 else 0);

   type Mode_Channels is array (Positive range 1 .. 5) of DTS_Speakers.Speaker;
   type Mode_Table is array (0 .. 9) of Mode_Channels;
   type Mode_Counts is array (0 .. 9) of Primary;

   --  The channels of each arrangement in coded order (table 5-4); those beyond its count repeat the first.
   Arrangements : constant Mode_Table :=
     [0      => [others => Centre],
      1 .. 4 => [1 => Left, 2 => Right, others => Left],
      5      => [1 => Centre, 2 => Left, 3 => Right, others => Centre],
      6      => [1 => Left, 2 => Right, 3 => Centre_Surround, others => Left],
      7      => [1 => Centre, 2 => Left, 3 => Right, 4 => Centre_Surround, 5 => Centre],
      8      => [1 => Left, 2 => Right, 3 => Left_Surround, 4 => Right_Surround, 5 => Left],
      9      => [Centre, Left, Right, Left_Surround, Right_Surround]];

   Counts : constant Mode_Counts := [1, 2, 2, 2, 2, 3, 3, 4, 4, 5];

   function Speakers_Of (Header : Frame_Header) return Speaker_Set is
      Set : Speaker_Set := Nobody;
   begin
      for C in 1 .. Counts (Header.Mode) loop
         Set (Arrangements (Header.Mode) (C)) := True;
      end loop;
      Set (Low) := Header.Low_Frequency > 0;
      return Set;
   end Speakers_Of;

   function Layout_Of (Header : Frame_Header) return Channel_Layout is
     (Layout_Of (Speakers_Of (Header), Dual => Header.Mode = 1));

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

   --  Forget what the synthesis filters remember.
   procedure Silence (Self : in out State) is
   begin
      Self.History := [others => [others => 0.0]];
      Self.Carry := [others => [others => 0.0]];
      Self.Memories := [others => DTS_Fixed.Silent];
      Self.Low_Last := 0.0;
      Self.Exact_Low := 0;
   end Silence;

   procedure Reset (Item : in out Decoder) is
   begin
      Item.Frames := 0;
      if Item.Self /= null then
         for Channel of Item.Self.Subbands loop
            for Band of Channel loop
               Band := [others => 0];
            end loop;
         end loop;
         for Channel of Item.Self.Upper loop
            for Band of Channel loop
               Band := [others => 0];
            end loop;
         end loop;
         Item.Self.Random := 1;
         Item.Self.Low := [others => 0];
         Item.Self.Low_Rate := 0;
         Silence (Item.Self.all);
      end if;
   end Reset;

   -----------------
   --  Synthesis  --
   -----------------

   --  Sample Block of subband S at the doubled rate: the core's and that of the extension, if the channel has one.
   function Joint_Sample
     (Self : State; Channel : Primary; S : High_Subband; Block : Natural; Extended : Boolean) return Number is
     ((if S <= Subband'Last then Self.Subbands (Channel) (S) (Block) else 0)
      + (if Extended then Self.Upper (Channel) (S) (Block) else 0));

   --  Turn the 32 subbands of a channel into sound (clause C.3.6).
   procedure Interpolate (Self : in out State; Channel : Primary; Blocks : Positive; Perfect : Boolean) is
      Taps    : constant Filter := (if Perfect then Perfect_Filter else Usual_Filter);
      Past    : Filter_History renames Self.History (Channel);
      Carried : Filter_Carry renames Self.Carry (Channel);
      Bands   : Channel_Subbands renames Self.Subbands (Channel);
      Into    : Output_Samples renames Self.Output (Channel);
      X       : array (Subband) of Long_Float;
      A, B    : Long_Float;
      Now     : Long_Float;
      Later   : Long_Float;
   begin
      for Block in 0 .. Blocks - 1 loop
         Past (32 .. 511) := Past (0 .. 479);
         for S in Subband loop
            X (S) := Long_Float (Bands (S) (Block));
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

   --  Turn the 64 subbands of a channel into sound at the doubled rate, in the same way (clause 6.2.4).
   procedure Interpolate_Twice (Self : in out State; Channel : Primary; Blocks : Positive; Extended : Boolean) is
      Taps    : DTS_Extension_Tables.Real_List renames DTS_Extension_Tables.Wide_Filter;
      Past    : Filter_History renames Self.History (Channel);
      Carried : Filter_Carry renames Self.Carry (Channel);
      Into    : Output_Samples renames Self.Output (Channel);
      X       : array (High_Subband) of Long_Float;
      A, B    : Long_Float;
      Now     : Long_Float;
      Later   : Long_Float;
   begin
      for Block in 0 .. Blocks - 1 loop
         Past (64 .. 1_023) := Past (0 .. 959);
         for S in High_Subband loop
            X (S) := Long_Float (Joint_Sample (Self, Channel, S, Block, Extended));
         end loop;
         for K in Subband loop
            A := 0.0;
            B := X (0) * Wide_Even_Cosines (K, 0);
            for I in Subband loop
               A := A + (X (2 * I) + X (2 * I + 1)) * Wide_Odd_Cosines (K, I);
            end loop;
            for I in 1 .. 31 loop
               B := B + (X (2 * I) + X (2 * I - 1)) * Wide_Even_Cosines (K, I);
            end loop;
            Past (K) := Wide_Sum_Weights (K) * (A + B);
            Past (63 - K) := Wide_Dif_Weights (K) * (A - B);
         end loop;
         for I in High_Subband loop
            Now := Carried (I);
            Later := 0.0;
            for J in 0 .. 7 loop
               Now := Now + Taps (I + 128 * J) * (Past (I + 128 * J) - Past (128 * J + 63 - I));
               Later := Later - Taps (64 + I + 128 * J) * (Past (I + 128 * J) + Past (128 * J + 63 - I));
            end loop;
            --  Twice the filter's gain, as there are twice the subbands.
            Into (64 * Block + I) := Now * (2.0 * Synthesis_Gain / Full_Scale);
            Carried (I) := Later;
         end loop;
      end loop;
   end Interpolate_Twice;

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
                 + Long_Float (Self.Low (N - J))
                   * (if Kind = 1 then LFE_Filter_128 (K + J * Factor) else LFE_Filter_64 (K + J * Factor));
            end loop;
            Self.Output (Low_Place) (N * Factor + K) := Total / Full_Scale;
         end loop;
      end loop;
   end Interpolate_Low;

   --  Double the rate of Count low frequency samples (clause 6.2.4.7).
   procedure Double_Low (Self : in out State; Count : Positive) is
      Samples : Output_Samples renames Self.Output (Low_Place);
      Last    : constant Long_Float := Samples (Count - 1);
      Before  : Long_Float;
   begin
      for N in reverse 0 .. Count - 1 loop
         Before := (if N = 0 then Self.Low_Last else Samples (N - 1));
         declare
            Now : constant Long_Float := Samples (N);
         begin
            Samples (2 * N) := 0.25 * Now + 0.75 * Before;
            Samples (2 * N + 1) := 0.75 * Now + 0.25 * Before;
         end;
      end loop;
      Self.Low_Last := Last;
   end Double_Low;

   --  The same steps in integers.
   procedure Interpolate_Exactly
     (Self : in out State; Channel : Primary; Blocks : Positive; Perfect, Extended : Boolean)
   is
      Kind  : constant DTS_Fixed.Width := (if Self.Twice then DTS_Fixed.Broad else DTS_Fixed.Narrow);
      Last  : constant Positive := (if Self.Twice then 63 else 31);
      Bands : Numbers (0 .. Last);
      Into  : Numbers (0 .. Last);
   begin
      for Block in 0 .. Blocks - 1 loop
         for S in Bands'Range loop
            Bands (S) := Joint_Sample (Self, Channel, S, Block, Extended);
         end loop;
         DTS_Fixed.Synthesize (Self.Memories (Channel), Bands, Kind, Perfect, Into);
         for K in Into'Range loop
            Self.Whole (Channel) (Block * (Last + 1) + K) := Into (K);
         end loop;
      end loop;
   end Interpolate_Exactly;

   procedure Interpolate_Low_Exactly (Self : in out State; Blocks : Positive) is
      Recent : DTS_Fixed.Low_History;
   begin
      for N in 0 .. Blocks / 2 - 1 loop
         for K in Recent'Range loop
            Recent (K) := Self.Low (N - K);
         end loop;
         for K in 0 .. 63 loop
            Self.Whole (Low_Place) (64 * N + K) := DTS_Fixed.Low_Sample (Recent, K);
         end loop;
      end loop;
   end Interpolate_Low_Exactly;

   procedure Double_Low_Exactly (Self : in out State; Count : Positive) is
      Samples : Exact_Samples renames Self.Whole (Low_Place);
      Last    : constant Number := Samples (Count - 1);
      Near    : constant := 6_291_137;         --  0.75 and 0.25 in units of 2 ** -23
      Far     : constant := 2_097_471;
      Before  : Wide;
      Now     : Wide;
   begin
      for N in reverse 0 .. Count - 1 loop
         Before := Wide (if N = 0 then Self.Exact_Low else Samples (N - 1));
         Now := Wide (Samples (N));
         Samples (2 * N) := Clip (Rounded (Far * Now + Near * Before, 23));
         Samples (2 * N + 1) := Clip (Rounded (Near * Now + Far * Before, 23));
      end loop;
      Self.Exact_Low := Last;
   end Double_Low_Exactly;

   ----------------
   --  Decoding  --
   ----------------

   --  How channels were mixed into the core's, so that those of XXCH can be taken out again (clause 6.4 and table
   --  6-30): each core channel is Source's channel times the coefficient, after all were scaled.
   type Mix_Row is array (Speaker) of Number;
   type Mix_Table is array (Positive range 1 .. 2) of Mix_Row;

   --  What the extensions made of a frame.
   --  @field Count The full bandwidth channels, and Places their loudspeakers.
   --  @field High_Count How many of them have an X96 extension.
   --  @field Split Whether XCh or XXCH channels were decoded.
   --  @field Mixed Whether the channels of XXCH are within the core's.
   type Speaker_Row is array (Primary) of Speaker;
   type Outcome is record
      Count      : Primary := 1;
      Places     : Speaker_Row := [others => Left];
      High_Count : Natural := 0;
      Split      : Boolean := False;
      Centre_In  : Boolean := False;
      Mixed      : Boolean := False;
      Unscale    : Number := 2 ** 16;
      Mix        : Mix_Table := [others => [others => 0]];
      Core_Set   : Speaker_Set := Nobody;
      Dropped    : Boolean := False;
   end record;

   --  Raised within Decode_Core only, which turns it into its result.
   Stop : exception;

   --  Decode the frame Core to subband samples, with the extensions in it and those beside it in Data.
   procedure Decode_Core
     (Self   : in out State;
      Core   : Byte_Array;
      Data   : Byte_Array;
      Beside : DTS_Assets.Asset;
      Header : Frame_Header;
      Rate   : Rate_Choice;
      Inner  : Boolean;
      Made   : out Outcome;
      Result : out Problem)
   is
      type Channel_Numbers is array (Primary) of Natural;
      type Band_Numbers is array (Primary, High_Subband) of Natural;
      type Band_Factors is array (Primary, High_Subband) of Number;
      type Selections is array (Primary, 1 .. 10) of Natural;
      type Gains is array (Primary, 1 .. 10) of Number;
      type Part_Counts is array (Positive range 1 .. 16) of Natural range 0 .. 4;
      type Change_Table is array (Positive range 1 .. 16, Primary, Subband) of Natural range 0 .. 3;

      --  What is being decoded.
      type Section is (Main, One_More, Two_More);

      Reader       : MSB_Bits.Reader;
      Outside      : Boolean := False;                    --  whether the bits come from Data instead of Core
      Section_End  : Byte_Offset := Core'Last;            --  the last byte of the part being read
      First, Last  : Primary := 1;                        --  the channels being decoded
      Subframes    : Positive;
      Parts_Of     : Part_Counts := [others => 0];
      Active       : Channel_Numbers := [others => 0];    --  nSUBS
      Vectors_From : Channel_Numbers := [others => 0];    --  nVQSUB
      Joined       : Channel_Numbers := [others => 0];    --  JOINX
      Mode_Books, Factor_Books, Allocation_Books, Joint_Books : Channel_Numbers := [others => 0];
      Selected     : Selections := [others => [others => 0]];
      Gain         : Gains := [others => [others => Adjustments (0)]];
      Predicted    : Band_Numbers;                         --  0, or 1 more than the vector of coefficients
      Allocation   : Band_Numbers;
      Change       : Change_Table := [others => [others => [others => 0]]];     --  TMODE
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

      function Get_Wide (Count : Positive) return Interfaces.Unsigned_32 is
         Value : Interfaces.Unsigned_32;
      begin
         if Outside then
            MSB_Bits.Read (Reader, Data, Count, Value);
         else
            MSB_Bits.Read (Reader, Core, Count, Value);
         end if;
         return Value;
      end Get_Wide;

      function Get (Count : Positive) return Natural is (Natural (Get_Wide (Count)));
      function Flag return Boolean is (Get (1) = 1);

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

      --  Read on from bit Bit of the byte at Place, up to Final.
      procedure Go_To (Place : Byte_Offset; Final : Byte_Offset; Elsewhere : Boolean; Bit : Natural := 0) is
         Ignored : Natural;
      begin
         Outside := Elsewhere;
         Section_End := Final;
         MSB_Bits.Start (Reader, (if Elsewhere then Data else Core), Place);
         if Bit > 0 then
            Ignored := Get (Bit);
         end if;
      end Go_To;

      --  The byte after the bits read so far.
      function Reached return Byte_Offset is
        (MSB_Bits.Byte_Position (Reader) + (if MSB_Bits.Aligned (Reader) then 0 else 1));

      --  Go on at Place, which must not be before the bits read nor after the part's end.
      procedure Go_On_At (Place : Byte_Offset) is
      begin
         if Reached > Place or else Place > Section_End + 1 then
            Fail (Bad_Length);
         end if;
         MSB_Bits.Start (Reader, (if Outside then Data else Core), Place);
      end Go_On_At;

      --  A scale factor of a channel, coded as Choice says; Total sums the differences.
      procedure Get_Factor (Choice : Natural; Total : in out Integer; Value : out Number) is
      begin
         case Choice is
            when 0 .. 4 => Total := Total + Get_Code (Book'Val (Book'Pos (SA129) + Choice));
            when 5      => Total := Get (6);
            when others => Total := Get (7);
         end case;
         if Total < 0 or else Total > (if Choice = 6 then Factors_7'Last else Factors_6'Last) then
            Fail (Bad_Factor);
         end if;
         Value := Number (if Choice = 6 then Factors_7 (Total) else Factors_6 (Total));
      end Get_Factor;

      procedure Get_Joint_Factor (Choice : Natural; Value : out Number) is
         Total : constant Integer :=
           64 + (case Choice is
                    when 0 .. 4 => Get_Code (Book'Val (Book'Pos (SA129) + Choice)),
                    when 5      => Get (6),
                    when others => Get (7));
      begin
         if Total not in DTS_Extension_Tables.Joint_Steps'Range then
            Fail (Bad_Factor);
         end if;
         Value := DTS_Extension_Tables.Joint_Steps (Total);
      end Get_Joint_Factor;

      --  The number of the channel a channel is joined to, or 0.
      procedure Read_Joined (C : Primary; Relative : Boolean) is
         Value : Natural := Get (3);
      begin
         if Value > 0 and then Relative then
            Value := Value + First - 2;
         end if;
         if Value >= C then
            Fail (Bad_Joint);
         end if;
         Joined (C) := Value;
      end Read_Joined;

      --  The fields of the audio coding header that all channel sets share (table 5-21).
      procedure Read_Channels (Relative : Boolean) is
      begin
         for C in First .. Last loop
            Active (C) := Get (5) + 2;
            if Active (C) > 32 then
               Fail (Reserved_Value);
            end if;
         end loop;
         for C in First .. Last loop
            Vectors_From (C) := Get (5) + 1;
         end loop;
         for C in First .. Last loop
            Read_Joined (C, Relative);
         end loop;
         for C in First .. Last loop
            Mode_Books (C) := Get (2);
         end loop;
         for C in First .. Last loop
            Factor_Books (C) := Get (3);
         end loop;
         for C in First .. Last loop
            Allocation_Books (C) := Get (3);
            if Factor_Books (C) = 7 or else Allocation_Books (C) = 7 then
               Fail (Reserved_Value);
            end if;
         end loop;
         for N in Index_Bits'Range loop
            for C in First .. Last loop
               Selected (C, N) := Get (Index_Bits (N));
            end loop;
         end loop;
         for N in Index_Bits'Range loop
            for C in First .. Last loop
               if Selected (C, N) < Index_Counts (N) then
                  Gain (C, N) := Adjustments (Get (2));
               end if;
            end loop;
         end loop;
      end Read_Channels;

      procedure Read_Joint_Factors is
      begin
         for C in First .. Last loop
            if Joined (C) > 0 then
               Joint_Books (C) := Get (3);
               if Joint_Books (C) = 7 then
                  Fail (Reserved_Value);
               end if;
            end if;
         end loop;
         for C in First .. Last loop
            if Joined (C) > 0 then
               for S in Active (C) .. Active (Joined (C)) - 1 loop
                  Get_Joint_Factor (Joint_Books (C), Joint (C, S));
               end loop;
            end if;
         end loop;
      end Read_Joint_Factors;

      --  The side information of a subframe of Parts times 8 samples (table 5-28).
      procedure Read_Side (Subframe, Parts : Positive; Kind : Section) is
         Total   : Integer;
         Ignored : Natural;
      begin
         for C in First .. Last loop
            for S in High_Subband loop
               Predicted (C, S) := 0;
               Allocation (C, S) := 0;
               Early (C, S) := 0;
               Late (C, S) := 0;
               Joint (C, S) := 0;
            end loop;
         end loop;
         for C in First .. Last loop
            for S in 0 .. Active (C) - 1 loop
               Predicted (C, S) := Get (1);
            end loop;
         end loop;
         for C in First .. Last loop
            for S in 0 .. Active (C) - 1 loop
               if Predicted (C, S) = 1 then
                  Predicted (C, S) := Get (12) + 1;
               end if;
            end loop;
         end loop;
         for C in First .. Last loop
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
            for C in First .. Last loop
               for S in 0 .. Vectors_From (C) - 1 loop
                  if Allocation (C, S) > 0 then
                     Change (Subframe, C, S) := Get_Code (Book'Val (Book'Pos (A4) + Mode_Books (C)));
                  end if;
               end loop;
            end loop;
         end if;
         for C in First .. Last loop
            Total := 0;
            for S in 0 .. Natural'Max (Vectors_From (C), Active (C)) - 1 loop
               if S >= Vectors_From (C) or else Allocation (C, S) > 0 then
                  Get_Factor (Factor_Books (C), Total, Early (C, S));
                  if Change (Subframe, C, S) > 0 then
                     Get_Factor (Factor_Books (C), Total, Late (C, S));
                  end if;
               end if;
            end loop;
         end loop;
         Read_Joint_Factors;
         if Header.Dynamic_Range and then Kind = Main then
            Ignored := Get (8);     --  a gain the listener may ask for; it is not applied
         end if;
         Skip_Check;
      end Read_Side;

      --  Four samples of a block code.
      procedure Read_Block (Index : Positive; Into : out Numbers) is
         Code : Natural := Get (Block_Bits (Index));
      begin
         for Value of Into loop
            Value := Number (Code mod Block_Levels (Index) - Block_Levels (Index) / 2);
            Code := Code / Block_Levels (Index);
         end loop;
         if Code /= 0 then
            Fail (Bad_Code);
         end if;
      end Read_Block;

      --  Eight quantised samples. A Huffman code is used if the channel C has selected one, which Coded tells.
      procedure Read_Quantised (C : Primary; Index : Positive; Books : Boolean; Into : out Numbers; Coded : out Boolean)
      is
         First_Value : constant Natural := Into'First;
      begin
         Coded := Books and then Index <= 10 and then Selected (C, Index) < Index_Counts (Index);
         if Coded then
            for Value of Into loop
               Value := Number (Get_Code (Book'Val (Book'Pos (Index_Books (Index)) + Selected (C, Index))));
            end loop;
         elsif Index <= 7 then
            Read_Block (Index, Into (First_Value .. First_Value + 3));
            Read_Block (Index, Into (First_Value + 4 .. First_Value + 7));
         else
            for Value of Into loop
               Value := Number (Get_Signed (Index - 3));
            end loop;
         end if;
      end Read_Quantised;

      --  Eight samples of a subband from the bit stream, scaled.
      procedure Read_Samples (C : Primary; S : Subband; At_Block : Natural; Factor : Number) is
         Index  : constant Positive := Allocation (C, S);
         Coded  : Boolean;
         Values : Numbers (0 .. 7);
         By     : DTS_Fixed.Scale;
      begin
         Read_Quantised (C, Index, True, Values, Coded);
         By := Scaling (Steps (Index),
                        Natural (if Coded then Clip (Wide (Gain (C, Index)) * Wide (Factor) / 2 ** 22) else Factor));
         for M in Values'Range loop
            Self.Subbands (C) (S) (At_Block + M) := Scaled (Values (M), By);
         end loop;
      end Read_Samples;

      --  A high subband of a subframe of Parts times 8 samples, which is one vector.
      procedure Read_Vector (C : Primary; S : Subband; Parts : Positive) is
         Vector : DTS_Vectors.Vector renames DTS_Vectors.Vectors (Get (10));
      begin
         for M in 0 .. 8 * Parts - 1 loop
            Self.Subbands (C) (S) (Done + M) := Clip (Rounded (Wide (Early (C, S)) * Wide (Vector (M)), 4));
         end loop;
      end Read_Vector;

      --  Add the prediction from the four samples before to each of Count samples (clause C.3.3).
      procedure Predict (Values : in out Subband_Samples; Choice : Positive; At_Block, Count : Natural) is
         Coefficients : DTS_Vectors.Predictor renames DTS_Vectors.Predictors (Choice - 1);
         Total        : Wide;
      begin
         for M in At_Block .. At_Block + Count - 1 loop
            Total := 0;
            for N in Coefficients'Range loop
               Total := Total + Wide (Coefficients (N)) * Wide (Values (M - N));
            end loop;
            Values (M) := Clip (Wide (Values (M)) + Wide (Clip (Rounded (Total, 13))));
         end loop;
      end Predict;

      procedure Read_Low (Parts : Positive) is
         Count : constant Positive := 2 * Header.Low_Frequency * Parts;
         Code  : Natural;
         By    : Number;
      begin
         for N in 0 .. Count - 1 loop
            Self.Low (Low_Done + N) := Number (Get_Signed (8));
         end loop;
         Code := Get (8);
         if Code > Factors_7'Last then
            Fail (Bad_Factor);
         end if;
         --  0.035 of the factor, in units of 2 ** -4.
         By := Product (4_697_620, Number (Factors_7 (Code)), 23);
         for N in 0 .. Count - 1 loop
            Self.Low (Low_Done + N) := Clip (Shifted (Wide (Self.Low (Low_Done + N)) * Wide (By), 4));
         end loop;
         Low_Done := Low_Done + Count;
      end Read_Low;

      --  The samples of a joined subband (clause C.3.4).
      procedure Join (Source : Subband_Samples; Into : in out Subband_Samples; Factor : Number; Count : Positive) is
      begin
         for N in Done .. Done + Count - 1 loop
            Into (N) := Clip (Wide (Product (Factor, Source (N), 17)));
         end loop;
      end Join;

      procedure Check_Synchronisation (Part, Parts : Natural) is
      begin
         if (Part = Parts - 1 or else Header.Every_Sync) and then Get (16) /= 16#FFFF# then
            Fail (if MSB_Bits.Overrun (Reader) then Truncated else Lost_Sync);
         end if;
      end Check_Synchronisation;

      --  The subframes of the channels First .. Last. Only those of the core have a length of their own.
      procedure Read_Subframes (Kind : Section) is
         Parts   : Positive;
         Partial : Natural;
      begin
         Done := 0;
         for C in First .. Last loop
            for S in Subband loop
               Self.Subbands (C) (S) (0 .. Header.Blocks - 1) := [others => 0];
               if not Header.Keep_History then
                  Self.Subbands (C) (S) (-4 .. -1) := [others => 0];
               end if;
               for Subframe in Parts_Of'Range loop
                  Change (Subframe, C, S) := 0;
               end loop;
            end loop;
         end loop;
         for Subframe in 1 .. Subframes loop
            if Kind = Main then
               Parts := Get (2) + 1;
               Partial := Get (3);
               if Partial /= 0 then
                  Fail (Bad_Length);
               end if;
               Parts_Of (Subframe) := Parts;
            else
               Parts := Parts_Of (Subframe);
            end if;
            if Done + 8 * Parts > Header.Blocks then
               Fail (Bad_Length);
            end if;
            Read_Side (Subframe, Parts, Kind);
            for C in First .. Last loop
               for S in Vectors_From (C) .. Active (C) - 1 loop
                  Read_Vector (C, S, Parts);
               end loop;
            end loop;
            if Header.Low_Frequency > 0 and then Kind = Main then
               Read_Low (Parts);
            end if;
            for Part in 0 .. Parts - 1 loop
               for C in First .. Last loop
                  for S in 0 .. Vectors_From (C) - 1 loop
                     if Allocation (C, S) > 0 then
                        Read_Samples
                          (C, S, Done + 8 * Part,
                           (if Change (Subframe, C, S) > 0 and then Part >= Change (Subframe, C, S) then Late (C, S)
                            else Early (C, S)));
                     end if;
                  end loop;
               end loop;
               Check_Synchronisation (Part, Parts);
            end loop;
            for C in First .. Last loop
               for S in 0 .. Active (C) - 1 loop
                  if Predicted (C, S) > 0 then
                     Predict (Self.Subbands (C) (S), Predicted (C, S), Done, 8 * Parts);
                  end if;
               end loop;
               --  Subbands above the active ones may be in the stream, but are silent.
               for S in Active (C) .. Vectors_From (C) - 1 loop
                  Self.Subbands (C) (S) (Done .. Done + 8 * Parts - 1) := [others => 0];
               end loop;
            end loop;
            for C in First .. Last loop
               if Joined (C) > 0 then
                  for S in Active (C) .. Active (Joined (C)) - 1 loop
                     Join (Self.Subbands (Joined (C)) (S), Self.Subbands (C) (S), Joint (C, S), 8 * Parts);
                  end loop;
               end if;
            end loop;
            Done := Done + 8 * Parts;
         end loop;
         if MSB_Bits.Overrun (Reader) or else Reached > Section_End + 1 then
            Fail (Truncated);
         elsif Done /= Header.Blocks then
            Fail (Bad_Length);
         end if;
         for C in First .. Last loop
            for S in Subband loop
               Self.Subbands (C) (S) (-4 .. -1) := Self.Subbands (C) (S) (Header.Blocks - 4 .. Header.Blocks - 1);
            end loop;
         end loop;
      end Read_Subframes;

      procedure Read_Core is
         Ignored : Natural;
      begin
         Go_To (Core'First, Core'Last, Elsewhere => False);
         for K in 1 .. 6 loop
            Ignored := Get (16);
         end loop;
         Ignored := Get (if Header.Protected_By then 24 else 8);
         Subframes := Get (4) + 1;
         declare
            Count : constant Natural := Get (3) + 1;
         begin
            if Count /= Counts (Header.Mode) then
               Fail (if Count > 5 then More_Channels else Reserved_Value);
            end if;
            Last := Count;
         end;
         Read_Channels (Relative => False);
         Skip_Check;
         Read_Subframes (Main);
      end Read_Core;

      -------------------------------
      --  The channel extensions   --
      -------------------------------

      --  One channel more, the centre surround (clause 6.4). Place is after the fixed fields of its header.
      procedure Read_One_More (Place : Byte_Offset) is
      begin
         if Header.Mode in 6 | 7 then
            Fail (Reserved_Value);
         end if;
         Go_To (Place, Core'Last, Elsewhere => False, Bit => 1);
         First := Counts (Header.Mode) + 1;
         Last := First;
         Read_Channels (Relative => False);
         Skip_Check;
         Read_Subframes (One_More);
         Made.Count := Last;
         Made.Places (Last) := Centre_Surround;
         Made.Split := True;
         Made.Centre_In := Header.Matrixed and then Header.Mode >= 8;
      end Read_One_More;

      --  A downmix coefficient in units of 2 ** -15.
      function Get_Mix return Number is
         Code  : constant Natural := Get (7);
         Index : constant Integer := (Code mod 64) * 4 - 3;
      begin
         if Index < 0 then
            return 0;
         elsif Index > DTS_Extension_Tables.Downmix'Last then
            Fail (Reserved_Value);
         end if;
         return (if Code >= 64 then 1 else -1) * DTS_Extension_Tables.Downmix (Index);
      end Get_Mix;

      --  One or two channels more (clause 6.5). Place is where its synchronisation word stands.
      procedure Read_Two_More (Place, Final : Byte_Offset; Elsewhere : Boolean) is
         Header_Bytes : Natural;
         Set_Bytes    : Natural;
         Set_Header   : Natural;
         Mask_Bits    : Natural;
         Guarded      : Boolean;
         Start        : Byte_Offset;
         Core_Mask    : Interfaces.Unsigned_32;
         Added        : Interfaces.Unsigned_32;
         Want         : Speaker_Set := Speakers_Of (Header);
         New_Set      : Speaker_Set;
         Index        : Integer;
         type Mask_List is array (1 .. 2) of Speaker_Set;
         Mixed_Into   : Mask_List := [others => Nobody];

         function Checked (From : Byte_Offset; Bytes : Natural) return Boolean is
           (From + Byte_Offset (Bytes) - 1 <= Final
            and then (if Elsewhere then DTS_Assets.Check (Data (From .. From + Byte_Offset (Bytes) - 1))
                      else DTS_Assets.Check (Core (From .. From + Byte_Offset (Bytes) - 1))) = 0);
      begin
         Go_To (Place, Final, Elsewhere);
         if Get_Wide (32) /= 16#4700_4A03# then
            Fail (Lost_Sync);
         end if;
         Header_Bytes := Get (6) + 1;
         if Header_Bytes < 11 or else not Checked (Place + 4, Header_Bytes - 4) then
            Fail (Bad_Check);
         end if;
         Guarded := Flag;
         Mask_Bits := Get (5) + 1;
         if Mask_Bits not in 7 .. 28 then
            Fail (Reserved_Value);
         elsif Get (2) > 0 then
            Fail (More_Channels);
         end if;
         Set_Bytes := Get (14) + 1;
         Core_Mask := Get_Wide (Mask_Bits);
         Made.Core_Set := Set_Of (Core_Mask);
         --  The surround channels of the core may stand at the sides.
         if Made.Core_Set (Left_Side) and then Want (Left_Surround) then
            Want (Left_Surround) := False;
            Want (Left_Side) := True;
         end if;
         if Made.Core_Set (Right_Side) and then Want (Right_Surround) then
            Want (Right_Surround) := False;
            Want (Right_Side) := True;
         end if;
         if Made.Core_Set /= Want then
            Fail (Reserved_Value);
         end if;
         Start := Place + Byte_Offset (Header_Bytes);
         Go_On_At (Start);
         if Start + Byte_Offset (Set_Bytes) - 1 > Final then
            Fail (Truncated);
         end if;

         --  The header of the channel set.
         Set_Header := Get (7) + 1;
         if Guarded and then not Checked (Start, Set_Header) then
            Fail (Bad_Check);
         end if;
         First := Counts (Header.Mode) + 1;
         declare
            Count : constant Positive := Get (3) + 1;
         begin
            if Count > 2 then
               Fail (More_Channels);
            end if;
            Last := First + Count - 1;
            Added := Interfaces.Shift_Left (Get_Wide (Mask_Bits - 6), 6);
            New_Set := Set_Of (Added);
            if DTS_Speakers.Count (New_Set) /= Count or else (Added and Core_Mask) /= 0 then
               Fail (Reserved_Value);
            end if;
         end;
         if Flag then
            Made.Mixed := Flag;
            Index := Get (6) * 4 - DTS_Extension_Tables.First_Inverse - 3;
            if Index not in DTS_Extension_Tables.Inverse_Downmix'Range then
               Fail (Reserved_Value);
            end if;
            Made.Unscale := DTS_Extension_Tables.Inverse_Downmix (Index);
            for C in 1 .. Last - First + 1 loop
               Mixed_Into (C) := Set_Of (Get_Wide (Mask_Bits));
               if (for some S in Speaker => Mixed_Into (C) (S) and then not Made.Core_Set (S)) then
                  Fail (Reserved_Value);
               end if;
            end loop;
            for C in 1 .. Last - First + 1 loop
               for S in Speaker loop
                  if Mixed_Into (C) (S) then
                     Made.Mix (C) (S) := Get_Mix;
                  end if;
               end loop;
            end loop;
         end if;
         Read_Channels (Relative => True);
         Go_On_At (Start + Byte_Offset (Set_Header));
         Read_Subframes (Two_More);
         if Reached > Start + Byte_Offset (Set_Bytes) then
            Fail (Bad_Length);
         end if;
         for C in 1 .. Counts (Header.Mode) loop
            if Made.Places (C) = Left_Surround and then Made.Core_Set (Left_Side) then
               Made.Places (C) := Left_Side;
            elsif Made.Places (C) = Right_Surround and then Made.Core_Set (Right_Side) then
               Made.Places (C) := Right_Side;
            end if;
         end loop;
         declare
            Next : Primary := First;
         begin
            for S in Speaker loop
               if New_Set (S) then
                  Made.Places (Next) := S;
                  exit when Next = Last;
                  Next := Next + 1;
               end if;
            end loop;
         end;
         Made.Count := Last;
         Made.Split := True;
      end Read_Two_More;

      --------------------------------
      --  The bit rate extension    --
      --------------------------------

      --  Finer steps for subbands of the channels decoded (clause 6.3).
      procedure Read_Finer (Place, Final : Byte_Offset) is
         type Set_Numbers is array (1 .. 4) of Natural;
         type Band_Counts is array (1 .. 32) of Natural;
         Header_Bytes : Natural;
         Sets         : Positive;
         Sizes        : Set_Numbers := [others => 0];
         Channels     : Set_Numbers := [others => 0];
         Bands        : Band_Counts := [others => 0];
         Total        : Natural := 0;
         Moving       : Boolean;
         Width        : Positive;
         Start        : Byte_Offset;

         procedure Read_Subframe (Subframe : Positive; Before : Natural) is
            Parts   : constant Positive := Parts_Of (Subframe);
            Widths  : Channel_Numbers := [others => 0];
            Values  : Numbers (0 .. 7);
            Coded   : Boolean;
            By      : DTS_Fixed.Scale;

            function Get_Finer_Factor (C : Primary) return Number is
               Index : constant Natural := Get (Widths (C));
            begin
               if Index > (if Factor_Books (C) > 5 then Factors_7'Last else Factors_6'Last) then
                  Fail (Bad_Factor);
               end if;
               return Number (if Factor_Books (C) > 5 then Factors_7 (Index) else Factors_6 (Index));
            end Get_Finer_Factor;
         begin
            for C in First .. Last loop
               Widths (C) := Get (2) + 2;
            end loop;
            for C in First .. Last loop
               for S in 0 .. Bands (Before + C - First + 1) - 1 loop
                  Allocation (C, S) := Get (Widths (C));
                  if Allocation (C, S) > Steps'Last then
                     Fail (Reserved_Value);
                  end if;
               end loop;
            end loop;
            for C in First .. Last loop
               Widths (C) := Get (3);
               if Widths (C) = 0 then
                  Fail (Reserved_Value);
               end if;
            end loop;
            for C in First .. Last loop
               for S in 0 .. Bands (Before + C - First + 1) - 1 loop
                  if Allocation (C, S) > 0 then
                     Early (C, S) := Get_Finer_Factor (C);
                     if Moving and then Change (Subframe, C, S) > 0 then
                        Late (C, S) := Get_Finer_Factor (C);
                     end if;
                  end if;
               end loop;
            end loop;
            for Part in 0 .. Parts - 1 loop
               for C in First .. Last loop
                  for S in 0 .. Bands (Before + C - First + 1) - 1 loop
                     if Allocation (C, S) > 0 then
                        Read_Quantised (C, Allocation (C, S), False, Values, Coded);
                        By := Scaling
                          (Lossless_Steps (Allocation (C, S)),
                           Natural (if Moving and then Change (Subframe, C, S) > 0
                                      and then Part >= Change (Subframe, C, S)
                                    then Late (C, S) else Early (C, S)));
                        for M in Values'Range loop
                           declare
                              Item : Number renames Self.Subbands (C) (S) (Done + 8 * Part + M);
                           begin
                              Item := Item + Scaled (Values (M), By);
                           end;
                        end loop;
                     end if;
                  end loop;
               end loop;
               Check_Synchronisation (Part, Parts);
            end loop;
            Done := Done + 8 * Parts;
         end Read_Subframe;

         Before : Natural := 0;
      begin
         Go_To (Place, Final, Elsewhere => True);
         if Get_Wide (32) /= 16#655E_315E# then
            Fail (Lost_Sync);
         end if;
         Header_Bytes := Get (6) + 1;
         Start := Place + Byte_Offset (Header_Bytes);
         if Header_Bytes < 8 or else Start > Final or else DTS_Assets.Check (Data (Place + 4 .. Start - 1)) /= 0 then
            Fail (Bad_Check);
         end if;
         Sets := Get (2) + 1;
         for K in 1 .. Sets loop
            Sizes (K) := Get (14) + 1;
         end loop;
         Moving := Flag;
         for K in 1 .. Sets loop
            Channels (K) := Get (3) + 1;
            Width := Get (2) + 5;
            for C in 1 .. Channels (K) loop
               Total := Total + 1;
               Bands (Total) := Get (Width) + 1;
               if Bands (Total) > 32 then
                  Fail (Reserved_Value);
               end if;
            end loop;
         end loop;
         for K in 1 .. Sets loop
            Go_On_At (Start);
            if Before + Channels (K) <= Made.Count then
               First := Before + 1;
               Last := Before + Channels (K);
               Done := 0;
               for Subframe in 1 .. Subframes loop
                  Read_Subframe (Subframe, Before);
               end loop;
            end if;
            Before := Before + Channels (K);
            Start := Start + Byte_Offset (Sizes (K));
            if Reached > Start or else Start > Final + 1 then
               Fail (Bad_Length);
            end if;
         end loop;
      end Read_Finer;

      --------------------------------------
      --  The doubled sampling rate       --
      --------------------------------------

      --  The upper subbands of the channels First .. Last, and what is added to the core's highest (clause 6.2.4).
      --  Beside the core, the header of a channel set has a length.
      procedure Read_Upper_Set (Revision : Positive; Apart, Guarded : Boolean) is
         Start        : constant Byte_Offset := Reached;
         Header_Bytes : Natural := 0;
         Fine         : Boolean;
         Lowest       : Natural range 0 .. 32 := 32;
         Books_Read   : Positive;

         --  Noise from -2 ** 30 to 2 ** 30 - 1.
         function Noise return Number is
         begin
            Self.Random := 1_103_515_245 * Self.Random + 12_345;
            return Number (Self.Random and 16#7FFF_FFFF#) - 2 ** 30;
         end Noise;

         procedure Read_Upper_Side is
            Total : Integer;
         begin
            for C in First .. Last loop
               for S in Lowest .. Active (C) - 1 loop
                  Predicted (C, S) := Get (1);
               end loop;
            end loop;
            for C in First .. Last loop
               for S in Lowest .. Active (C) - 1 loop
                  if Predicted (C, S) = 1 then
                     Predicted (C, S) := Get (12) + 1;
                  end if;
               end loop;
            end loop;
            for C in First .. Last loop
               Total := 0;
               for S in Lowest .. Active (C) - 1 loop
                  if Allocation_Books (C) < 7 then
                     Total := Total
                       + Get_Code (Book'Val (Book'Pos (if Fine then A33 else A17) + Allocation_Books (C)));
                  else
                     Total := Get (if Fine then 4 else 3);
                  end if;
                  if Total not in 0 .. (if Fine then 15 else 7) then
                     Fail (Reserved_Value);
                  end if;
                  Allocation (C, S) := Total;
               end loop;
            end loop;
            for C in First .. Last loop
               Total := 0;
               for S in Lowest .. Active (C) - 1 loop
                  Get_Factor (Factor_Books (C), Total, Early (C, S));
               end loop;
            end loop;
            Read_Joint_Factors;
            Skip_Check;
         end Read_Upper_Side;

         procedure Read_Upper_Samples (Parts : Positive) is
            Values : Numbers (0 .. 7);
            Coded  : Boolean;
            By     : DTS_Fixed.Scale;
         begin
            for C in First .. Last loop
               for S in Lowest .. Active (C) - 1 loop
                  if Allocation (C, S) = 0 then
                     for M in Done .. Done + 8 * Parts - 1 loop
                        Self.Upper (C) (S) (M) :=
                          (if Early (C, S) <= 1 then 0 else Product (Noise, Early (C, S), 31));
                     end loop;
                  elsif Allocation (C, S) = 1 then
                     for K in 0 .. (Parts + 1) / 2 - 1 loop
                        declare
                           Vector : DTS_Vectors.Vector renames DTS_Vectors.Vectors (Get (10));
                        begin
                           for M in 0 .. Natural'Min (8 * Parts - 16 * K, 16) - 1 loop
                              Self.Upper (C) (S) (Done + 16 * K + M) :=
                                Clip (Rounded (Wide (Early (C, S)) * Wide (Vector (M)), 4));
                           end loop;
                        end;
                     end loop;
                  end if;
               end loop;
            end loop;
            for Part in 0 .. Parts - 1 loop
               for C in First .. Last loop
                  for S in Lowest .. Active (C) - 1 loop
                     if Allocation (C, S) > 1 then
                        Read_Quantised (C, Allocation (C, S) - 1, True, Values, Coded);
                        By := Scaling (Steps (Allocation (C, S) - 1), Natural (Early (C, S)));
                        for M in Values'Range loop
                           Self.Upper (C) (S) (Done + 8 * Part + M) := Scaled (Values (M), By);
                        end loop;
                     end if;
                  end loop;
               end loop;
               Check_Synchronisation (Part, Parts);
            end loop;
         end Read_Upper_Samples;
      begin
         if Apart then
            Header_Bytes := Get (7) + 1;
            if Start + Byte_Offset (Header_Bytes) - 1 > Section_End
              or else (Guarded
                       and then DTS_Assets.Check (Data (Start .. Start + Byte_Offset (Header_Bytes) - 1)) /= 0)
            then
               Fail (Bad_Check);
            end if;
         end if;
         Fine := Flag;
         Books_Read := (if Fine then 10 else 6);
         if Revision < 8 then
            declare
               Value : constant Natural := Get (5);
            begin
               if Value > 27 then
                  Fail (Reserved_Value);
               end if;
               Lowest := Value;
            end;
         end if;
         for C in First .. Last loop
            Active (C) := Get (6) + 1;
            if Active (C) < 32 then
               Fail (Reserved_Value);
            end if;
         end loop;
         for C in First .. Last loop
            Read_Joined (C, Relative => First > 1);
         end loop;
         for C in First .. Last loop
            Factor_Books (C) := Get (3);
            if Factor_Books (C) > 5 then
               Fail (Reserved_Value);
            end if;
         end loop;
         for C in First .. Last loop
            Allocation_Books (C) := Get (3);
         end loop;
         for N in 1 .. Books_Read loop
            for C in First .. Last loop
               Selected (C, N) := Get (Index_Bits (N));
            end loop;
         end loop;
         if Apart then
            Go_On_At (Start + Byte_Offset (Header_Bytes));
         else
            Skip_Check;
         end if;
         for C in First .. Last loop
            for S in High_Subband loop
               Self.Upper (C) (S) (0 .. Header.Blocks - 1) := [others => 0];
               if not Header.Keep_History then
                  Self.Upper (C) (S) (-4 .. -1) := [others => 0];
               end if;
               Predicted (C, S) := 0;
               Joint (C, S) := 0;
            end loop;
         end loop;
         Done := 0;
         for Subframe in 1 .. Subframes loop
            declare
               Parts : constant Positive := Parts_Of (Subframe);
            begin
               Read_Upper_Side;
               Read_Upper_Samples (Parts);
               for C in First .. Last loop
                  for S in Lowest .. Active (C) - 1 loop
                     if Predicted (C, S) > 0 then
                        Predict (Self.Upper (C) (S), Predicted (C, S), Done, 8 * Parts);
                     end if;
                  end loop;
               end loop;
               for C in First .. Last loop
                  if Joined (C) > 0 then
                     for S in Active (C) .. Active (Joined (C)) - 1 loop
                        Join (Self.Upper (Joined (C)) (S), Self.Upper (C) (S), Joint (C, S), 8 * Parts);
                     end loop;
                  end if;
               end loop;
               Done := Done + 8 * Parts;
            end;
         end loop;
         if MSB_Bits.Overrun (Reader) or else Reached > Section_End + 1 then
            Fail (Truncated);
         end if;
         for C in First .. Last loop
            for S in High_Subband loop
               Self.Upper (C) (S) (-4 .. -1) := Self.Upper (C) (S) (Header.Blocks - 4 .. Header.Blocks - 1);
            end loop;
         end loop;
      end Read_Upper_Set;

      procedure Check_Revision (Value : Natural) is
      begin
         if Value not in 1 .. 8 then
            Fail (Reserved_Value);
         end if;
      end Check_Revision;

      --  Within the core. Place is where the revision number starts, at its fifth bit.
      procedure Read_Upper_Inside (Place : Byte_Offset) is
         Revision : Natural;
      begin
         Go_To (Place, Core'Last, Elsewhere => False, Bit => 4);
         Revision := Get (4);
         Check_Revision (Revision);
         First := 1;
         Last := Made.Count;
         Read_Upper_Set (Revision, Apart => False, Guarded => False);
         Made.High_Count := Last;
      end Read_Upper_Inside;

      procedure Read_Upper_Beside (Place, Final : Byte_Offset) is
         type Set_Numbers is array (1 .. 4) of Natural;
         Header_Bytes : Natural;
         Revision     : Natural;
         Guarded      : Boolean;
         Sets         : Positive;
         Sizes        : Set_Numbers := [others => 0];
         Channels     : Set_Numbers := [others => 0];
         Before       : Natural := 0;
         Start        : Byte_Offset;
      begin
         Go_To (Place, Final, Elsewhere => True);
         if Get_Wide (32) /= 16#1D95_F262# then
            Fail (Lost_Sync);
         end if;
         Header_Bytes := Get (6) + 1;
         Start := Place + Byte_Offset (Header_Bytes);
         if Header_Bytes < 8 or else Start > Final or else DTS_Assets.Check (Data (Place + 4 .. Start - 1)) /= 0 then
            Fail (Bad_Check);
         end if;
         Revision := Get (4);
         Check_Revision (Revision);
         Guarded := Flag;
         Sets := Get (2) + 1;
         for K in 1 .. Sets loop
            Sizes (K) := Get (12) + 1;
         end loop;
         for K in 1 .. Sets loop
            Channels (K) := Get (3) + 1;
         end loop;
         for K in 1 .. Sets loop
            Go_On_At (Start);
            if Before + Channels (K) <= Made.Count then
               First := Before + 1;
               Last := Before + Channels (K);
               Read_Upper_Set (Revision, Apart => True, Guarded => Guarded);
               Made.High_Count := Last;
            end if;
            Before := Before + Channels (K);
            Start := Start + Byte_Offset (Sizes (K));
            if Reached > Start or else Start > Final + 1 then
               Fail (Bad_Length);
            end if;
         end loop;
      end Read_Upper_Beside;

      ----------------------------------------
      --  Extensions within the core frame  --
      ----------------------------------------

      --  Where the synchronisation word of the extension of the frame stands, found from the end backwards as its
      --  length must reach there; or before the core when there is none.
      function Find_Inside return Byte_Offset is
         function Word (Place : Byte_Offset) return Interfaces.Unsigned_32 is
           (Interfaces.Shift_Left (Interfaces.Unsigned_32 (Core (Place)), 24)
            or Interfaces.Shift_Left (Interfaces.Unsigned_32 (Core (Place + 1)), 16)
            or Interfaces.Shift_Left (Interfaces.Unsigned_32 (Core (Place + 2)), 8)
            or Interfaces.Unsigned_32 (Core (Place + 3)));

         Sync   : constant Interfaces.Unsigned_32 :=
           (case Header.Extension is
               when 0      => 16#5A5A_5A5A#,
               when 2      => 16#1D95_F262#,
               when others => 16#4700_4A03#);
         Lowest : constant Byte_Offset := Core'First + (MSB_Bits.Byte_Position (Reader) - Core'First) / 4 * 4;
         Place  : Byte_Offset := Core'First + (Core'Length / 4 - 2) * 4;
         Next   : Interfaces.Unsigned_32;
         Left   : Natural;
         Size   : Natural;
      begin
         while Place >= Lowest loop
            if Word (Place) = Sync then
               Next := Word (Place + 4);
               Left := Natural (Core'Last - Place + 1);
               case Header.Extension is
                  when 0 =>
                     Size := Natural (Interfaces.Shift_Right (Next, 22)) + 1;
                     if Size >= 96 and then (Size = Left or else Size - 1 = Left)
                       and then (Interfaces.Shift_Right (Next, 15) and 16#7F#) = 8
                     then
                        return Place;
                     end if;
                  when 2 =>
                     Size := Natural (Interfaces.Shift_Right (Next, 20)) + 1;
                     if Size >= 96 and then Size = Left then
                        return Place;
                     end if;
                  when others =>
                     Size := Natural (Interfaces.Shift_Right (Next, 26)) + 1;
                     if Size in 11 .. Left
                       and then DTS_Assets.Check (Core (Place + 4 .. Place + Byte_Offset (Size) - 1)) = 0
                     then
                        return Place;
                     end if;
               end case;
            end if;
            Place := Place - 4;
         end loop;
         return Core'First - 1;
      end Find_Inside;

      Inside : Byte_Offset := Core'First - 1;

      function Has (Item : DTS_Assets.Component) return Boolean is (Beside.Parts (Item).Bytes > 0);
      function Start_Of (Item : DTS_Assets.Component) return Byte_Offset is (Beside.Parts (Item).First);
      function Final_Of (Item : DTS_Assets.Component) return Byte_Offset is
        (Beside.Parts (Item).First + Byte_Offset (Beside.Parts (Item).Bytes) - 1);

      --  Decode one extension. When it is damaged, what was decoded before stays.
      procedure Try (Item : DTS_Assets.Component; Beside_Core : Boolean) is
         Before : constant Outcome := Made;
      begin
         case Item is
            when DTS_Assets.More_Channels =>
               if Beside_Core then
                  Read_Two_More (Start_Of (Item), Final_Of (Item), Elsewhere => True);
               elsif Header.Extension = 0 then
                  Read_One_More (Inside + 6);
               else
                  Read_Two_More (Inside, Core'Last, Elsewhere => False);
               end if;
            when DTS_Assets.Higher_Resolution =>
               Read_Finer (Start_Of (Item), Final_Of (Item));
            when DTS_Assets.Double_Rate =>
               if Beside_Core then
                  Read_Upper_Beside (Start_Of (Item), Final_Of (Item));
               else
                  Read_Upper_Inside (Inside + 5);
               end if;
            when others =>
               null;
         end case;
      exception
         when Stop =>
            Made := Before;
            Made.Dropped := True;
            Result := No_Problem;
      end Try;
   begin
      Made := (others => <>);
      Result := No_Problem;
      Read_Core;
      Made.Count := Counts (Header.Mode);
      for C in 1 .. Made.Count loop
         Made.Places (C) := Arrangements (Header.Mode) (C);
      end loop;
      if Inner and then Header.Extended and then Header.Extension in 0 | 2 | 6 then
         Inside := Find_Inside;
         Made.Dropped := Inside < Core'First;
      end if;
      if Has (DTS_Assets.More_Channels) then
         Try (DTS_Assets.More_Channels, Beside_Core => True);
      elsif Inside >= Core'First and then Header.Extension in 0 | 6 then
         Try (DTS_Assets.More_Channels, Beside_Core => False);
      end if;
      if Has (DTS_Assets.Higher_Resolution) then
         Try (DTS_Assets.Higher_Resolution, Beside_Core => True);
      end if;
      if Rate = As_Coded then
         if Has (DTS_Assets.Double_Rate) then
            Try (DTS_Assets.Double_Rate, Beside_Core => True);
         elsif Inside >= Core'First and then Header.Extension = 2 then
            Try (DTS_Assets.Double_Rate, Beside_Core => False);
         end if;
      end if;
   exception
      when Stop => null;
   end Decode_Core;

   --  Turn a pair of channels from sum and difference into left and right (clause C.3.5), after the synthesis, which
   --  keeps sums.
   procedure Separate_Sums (Self : in out State; First, Second : Primary; Count : Positive) is
      A, B : Long_Float;
      C, D : Wide;
   begin
      if Self.Exact then
         for N in 0 .. Count - 1 loop
            C := Wide (Self.Whole (First) (N));
            D := Wide (Self.Whole (Second) (N));
            Self.Whole (First) (N) := Limit (C + D);
            Self.Whole (Second) (N) := Limit (C - D);
         end loop;
         return;
      end if;
      for N in 0 .. Count - 1 loop
         A := Self.Output (First) (N);
         B := Self.Output (Second) (N);
         Self.Output (First) (N) := A + B;
         Self.Output (Second) (N) := A - B;
      end loop;
   end Separate_Sums;

   --  Take the added channels out of the core's, into which the encoder mixed them for other decoders. Places has the
   --  coded channel of each loudspeaker.
   procedure Unmix (Self : in out State; Made : Outcome; Places : Output_Table; First_Added, Count : Positive) is

      --  Subtract channel Source, mixed in with Factor (in units of 2 ** -15), from a channel that was scaled back.
      procedure Subtract (Source, Target : Positive; Factor : Number) is
         By   : constant Number := Product (Factor, Made.Unscale, 16);
         Fine : constant Long_Float := Long_Float (Factor) / 2.0 ** 15 * (Long_Float (Made.Unscale) / 2.0 ** 16);
      begin
         for N in 0 .. Count - 1 loop
            if Self.Exact then
               Self.Whole (Target) (N) :=
                 Limit (Wide (Self.Whole (Target) (N)) - Wide (Product (Self.Whole (Source) (N), By, 15)));
            else
               Self.Output (Target) (N) := Self.Output (Target) (N) - Self.Output (Source) (N) * Fine;
            end if;
         end loop;
      end Subtract;
   begin
      if Made.Centre_In then
         for S in Left_Surround .. Right_Surround loop
            if Places (S) > 0 then
               for N in 0 .. Count - 1 loop
                  if Self.Exact then
                     Self.Whole (Places (S)) (N) :=
                       Self.Whole (Places (S)) (N) - Product (Self.Whole (First_Added) (N), 5_931_520, 23);
                  else
                     Self.Output (Places (S)) (N) :=
                       Self.Output (Places (S)) (N)
                       - Self.Output (First_Added) (N) * Ada.Numerics.Long_Elementary_Functions.Sqrt (0.5);
                  end if;
               end loop;
            end if;
         end loop;
      elsif Made.Mixed then
         for S in Speaker loop
            if Made.Core_Set (S) and then Places (S) > 0 then
               for N in 0 .. Count - 1 loop
                  if Self.Exact then
                     Self.Whole (Places (S)) (N) := Product (Self.Whole (Places (S)) (N), Made.Unscale, 16);
                  else
                     Self.Output (Places (S)) (N) :=
                       Self.Output (Places (S)) (N) * (Long_Float (Made.Unscale) / 2.0 ** 16);
                  end if;
               end loop;
               for C in First_Added .. Made.Count loop
                  if Made.Mix (C - First_Added + 1) (S) /= 0 then
                     Subtract (C, Places (S), Made.Mix (C - First_Added + 1) (S));
                  end if;
               end loop;
            end if;
         end loop;
      end if;
   end Unmix;

   procedure Decode_Frame
     (Item     : in out Decoder;
      Data     : Byte_Array;
      From     : Byte_Offset;
      Header   : out Frame_Header;
      Result   : out Problem;
      Exact    : Boolean := False;
      Beside   : DTS_Assets.Asset := (others => <>);
      Rate     : Rate_Choice := As_Coded;
      Apart    : Boolean := True;
      Extended : Boolean := True)
   is
      Fronts : Primary;     --  the left channel's number
      Made   : Outcome;
      Twice  : Boolean;
      Count  : Positive;
      Set    : Speaker_Set := Nobody;
   begin
      Item.Frames := 0;
      Item.Dropped := False;
      Item.Doubled := False;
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
            Decode_Core (Self, Data (From .. From + Bytes - 1), Data, Beside, Header, Rate, Extended, Made, Result);
         else
            Unpack (Data, From, Header.Stored_As, Self.Bytes (0 .. Bytes - 1));
            Decode_Core (Self, Self.Bytes (0 .. Bytes - 1), Data, Beside, Header, Rate, Extended, Made, Result);
         end if;
         if Result /= No_Problem then
            Item.Reset;
            return;
         end if;

         --  The other synthesis has not followed the stream.
         Twice := Rate = Doubled_Rate or else Made.High_Count > 0;
         if Self.Exact /= Exact or else Self.Twice /= Twice then
            Self.Exact := Exact;
            Self.Twice := Twice;
            Silence (Self);
         end if;
         Count := Header.Blocks * Block_Length * (if Twice then 2 else 1);
         Item.Places := [others => 0];
         for C in reverse 1 .. Made.Count loop
            Item.Places (Made.Places (C)) := C;
            Set (Made.Places (C)) := True;
            if Exact then
               Interpolate_Exactly (Self, C, Header.Blocks, Header.Perfect, Extended => C <= Made.High_Count);
            elsif Twice then
               Interpolate_Twice (Self, C, Header.Blocks, Extended => C <= Made.High_Count);
            else
               Interpolate (Self, C, Header.Blocks, Header.Perfect);
            end if;
         end loop;
         if Header.Low_Frequency > 0 then
            Set (Low) := True;
            Item.Places (Low) := Low_Place;
            if Self.Low_Rate /= Header.Low_Frequency then
               Self.Low (-8 .. -1) := [others => 0];
               Self.Low_Rate := Header.Low_Frequency;
            end if;
            if Exact then
               Interpolate_Low_Exactly (Self, Header.Blocks);
               if Twice then
                  Double_Low_Exactly (Self, Count / 2);
               end if;
            else
               Interpolate_Low (Self, Header.Blocks, Header.Low_Frequency);
               if Twice then
                  Double_Low (Self, Count / 2);
               end if;
            end if;
            declare
               Fed : constant Positive := Header.Blocks / 4 * Header.Low_Frequency;
            begin
               for K in 1 .. 8 loop
                  Self.Low (K - 9) := Self.Low (Fed + K - 9);
               end loop;
            end;
         end if;
         if Made.Split then
            if Apart then
               Unmix (Self, Made, Item.Places, Counts (Header.Mode) + 1, Count);
            end if;
         else
            Fronts := (if Header.Mode in 5 | 7 | 9 then 2 else 1);
            if Header.Front_Sums and then Made.Count >= 2 then
               Separate_Sums (Self, Fronts, Fronts + 1, Count);
            end if;
            if Header.Side_Sums and then Header.Mode in 8 .. 9 then
               Separate_Sums (Self, Made.Count - 1, Made.Count, Count);
            end if;
         end if;
         Item.Layout := Layout_Of (Set, Dual => Header.Mode = 1 and then not Made.Split);
         Item.Frames := Count;
         Item.Dropped := Made.Dropped;
         Item.Doubled := Twice;
      end;
   end Decode_Frame;

end Audiolib.Internal.DTS;
