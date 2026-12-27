with Ada.Finalization;
with Audiolib.Internal.AC3;

--  The DTS core (ETSI TS 102 114 V1.6.1, clause 5): the frame header, the four ways a frame is stored, and the
--  decoding of up to five channels and a low frequency channel. Extensions beside the core are passed over, so a
--  stream with them is decoded as every core decoder plays it.
package Audiolib.Internal.DTS is

   use type Byte_Offset;

   --  What is wrong with a header or frame. The values from Other_Version on are valid streams that use something
   --  this decoder leaves out.
   type Problem is
     (No_Problem, Truncated, No_Core, Reserved_Value, Bad_Code, Bad_Factor, Bad_Joint, Bad_Length, Lost_Sync,
      Other_Version, More_Channels, No_Core_Part, Layout_Change);

   subtype Unsupported_Problem is Problem range Other_Version .. Layout_Change;

   --  A sentence for a problem.
   function Image (Item : Problem) return String;

   --  How a frame is stored: as 16-bit words or with 14 bits in each 16-bit word, the high or low byte first.
   type Storage is (Words_High, Words_Low, Short_High, Short_Low);

   --  Blocks of 32 sample frames.
   Block_Length : constant := 32;
   Max_Blocks   : constant := 128;
   Max_Frames   : constant := Max_Blocks * Block_Length;

   --  The longest frame, and that frame stored with 14 bits in a word.
   Max_Frame  : constant := 16_384;
   Max_Stored : constant := 18_726;

   --  The bytes Parse_Header reads at most.
   Header_Bytes : constant := 20;

   --  A frame's header.
   --  @field Stored_Bytes The bytes the frame takes in the stream.
   --  @field Frame_Bytes The bytes of the frame itself.
   --  @field Mode The channel arrangement (AMODE).
   type Frame_Header is record
      Stored_As     : Storage := Words_High;
      Stored_Bytes  : Natural := 0;
      Frame_Bytes   : Natural := 0;
      Blocks        : Natural range 0 .. Max_Blocks := 0;
      Mode          : Natural range 0 .. 63 := 0;
      Sample_Rate   : Natural := 0;
      Rate_Code     : Natural range 0 .. 31 := 0;
      Low_Frequency : Natural range 0 .. 2 := 0;
      Protected_By  : Boolean := False;       --  CPF: check words follow, which are not verified
      Dynamic_Range : Boolean := False;       --  DYNF
      Every_Sync    : Boolean := False;       --  ASPF
      Keep_History  : Boolean := False;       --  HFLAG
      Perfect       : Boolean := False;       --  FILTS
      Front_Sums    : Boolean := False;       --  SUMF or AMODE 3
      Side_Sums     : Boolean := False;       --  SUMS
      Bits          : Positive := 16;         --  of the source samples (PCMR)
   end record;

   --  Parse the header at From. Result is No_Core when no core frame starts there.
   procedure Parse_Header
     (Data : Byte_Array; From : Byte_Offset; Header : out Frame_Header; Result : out Problem);

   --  The bytes at From that belong to an extension substream (clause 7.4), or 0 when none starts there. Known is
   --  False when the data end before its length.
   procedure Measure_Extension
     (Data : Byte_Array; From : Byte_Offset; Bytes : out Natural; Known : out Boolean)
     with Pre => From >= Data'First;

   --  The bytes Measure_Extension reads at most.
   Extension_Header_Bytes : constant := 10;

   --  The channels a header describes, as those of AC-3. Its mode must not name more than five channels.
   function Layout_Of (Header : Frame_Header) return AC3.Channel_Layout
     with Pre => Header.Mode <= 9;

   type Decoder is new Ada.Finalization.Limited_Controlled with private;

   --  The memory a decoder holds.
   function Memory return Byte_Count;

   --  Allocate and clear the state. May raise Storage_Error.
   procedure Prepare (Item : in out Decoder);

   function Initialized (Item : Decoder) return Boolean;

   --  Decode the frame at From. On a problem there is no output and the history is cleared.
   procedure Decode_Frame
     (Item   : in out Decoder;
      Data   : Byte_Array;
      From   : Byte_Offset;
      Header : out Frame_Header;
      Result : out Problem)
     with Pre => Initialized (Item) and then From >= Data'First;

   --  The channels and sample frames of the last frame.
   function Layout (Item : Decoder) return AC3.Channel_Layout;
   function Frames (Item : Decoder) return Natural;

   --  Sample Frame of output Channel of the last frame; full scale is 1.0.
   function Sample (Item : Decoder; Channel : Positive; Frame : Natural) return Long_Float
     with Pre => Initialized (Item) and then Channel <= 6 and then Frame < Max_Frames, Inline;

   --  Forget the history.
   procedure Reset (Item : in out Decoder);

private

   subtype Subband is Natural range 0 .. 31;
   subtype Primary is Positive range 1 .. 5;

   --  The samples of a subband: a frame's, and before them the last four of the frame before.
   type Subband_Samples is array (Integer range -4 .. Max_Blocks - 1) of Long_Float;
   type Channel_Subbands is array (Subband) of Subband_Samples;
   type Subband_Table is array (Primary) of Channel_Subbands;

   --  The history of the interpolation filter: the last 16 vectors of 32 values, newest first, and the sums
   --  carried to the next block.
   type Filter_History is array (0 .. 511) of Long_Float;
   type Filter_Carry is array (Subband) of Long_Float;
   type History_Table is array (Primary) of Filter_History;
   type Carry_Table is array (Primary) of Filter_Carry;

   --  The low frequency channel before interpolation: at most 4 values in a block of 8 samples, and 8 before.
   type Low_Samples is array (Integer range -8 .. Max_Blocks / 2 - 1) of Long_Float;

   type Output_Samples is array (0 .. Max_Frames - 1) of Long_Float;
   type Output_Table is array (AC3.Location) of Natural range 0 .. 6;
   type Outputs is array (Positive range 1 .. 6) of Output_Samples;

   type State is record
      Bytes     : Byte_Array (0 .. Max_Frame - 1);
      Subbands  : Subband_Table;
      History   : History_Table;
      Carry     : Carry_Table;
      Low       : Low_Samples;
      Low_Rate  : Natural range 0 .. 2;       --  the kind of the values in Low before the frame
      Output    : Outputs;                    --  by coded channel; 6 is the low frequency channel
   end record;

   type State_Access is access State;

   type Decoder is new Ada.Finalization.Limited_Controlled with record
      Self   : State_Access;
      Layout : AC3.Channel_Layout;
      Places : Output_Table := [others => 0];
      Frames : Natural := 0;
   end record;

   overriding procedure Finalize (Item : in out Decoder);

   function Initialized (Item : Decoder) return Boolean is (Item.Self /= null);
   function Layout (Item : Decoder) return AC3.Channel_Layout is (Item.Layout);
   function Frames (Item : Decoder) return Natural is (Item.Frames);

   function Sample (Item : Decoder; Channel : Positive; Frame : Natural) return Long_Float is
     (Item.Self.Output (Item.Places (Item.Layout.Locations (Channel))) (Frame));

end Audiolib.Internal.DTS;
