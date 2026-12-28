with Ada.Finalization;
with Interfaces;
with Audiolib.Internal.DTS_Assets;
with Audiolib.Internal.DTS_Fixed;
with Audiolib.Internal.DTS_Speakers;

--  The DTS core (ETSI TS 102 114 V1.6.1, clause 5): the frame header, the four ways a frame is stored, and the
--  decoding of up to five channels and a low frequency channel; and its extensions (clause 6): one channel more (XCh)
--  or two (XXCH), a higher bit rate (XBR) and the doubled sampling rate (X96), within the frame or beside it.
package Audiolib.Internal.DTS is

   use type Byte_Offset;

   --  What is wrong with a header or frame. The values from Other_Version on are valid streams that use something
   --  this decoder leaves out.
   type Problem is
     (No_Problem, Truncated, No_Core, Reserved_Value, Bad_Code, Bad_Factor, Bad_Joint, Bad_Length, Lost_Sync, Bad_Check,
      Other_Version, More_Channels, Layout_Change);

   subtype Unsupported_Problem is Problem range Other_Version .. Layout_Change;

   --  A sentence for a problem.
   function Image (Item : Problem) return String;

   --  How a frame is stored: as 16-bit words or with 14 bits in each 16-bit word, the high or low byte first.
   type Storage is (Words_High, Words_Low, Short_High, Short_Low);

   --  The most channels: five, two more, and the low frequency channel.
   Max_Channels : constant := 8;

   --  Blocks of 32 sample frames, or 64 at the doubled rate.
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
   --  @field Extended Whether an extension is within the frame, and Extension which (EXT_AUDIO_ID).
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
      Matrixed      : Boolean := False;       --  the surround channels hold a centre surround channel (PCMR)
      Time_Stamp    : Boolean := False;       --  TIMEF
      Auxiliary     : Boolean := False;       --  AUXF
      Extended      : Boolean := False;       --  EXT_AUDIO
      Extension     : Natural range 0 .. 7 := 0;
   end record;

   --  Parse the header at From. Result is No_Core when no core frame starts there.
   procedure Parse_Header
     (Data : Byte_Array; From : Byte_Offset; Header : out Frame_Header; Result : out Problem);

   --  The bytes at From that belong to an extension substream (clause 7.4), or 0 when none starts there. Known is
   --  False when the data end before its length.
   procedure Measure_Extension
     (Data : Byte_Array; From : Byte_Offset; Bytes : out Natural; Known : out Boolean)
     with Pre => From >= Data'First;

   --  The bytes at From that only fill up a frame of odd length: 1 before a core or an extension substream, else 0.
   function Padding (Data : Byte_Array; From : Byte_Offset) return Natural
     with Pre => From >= Data'First;

   --  The bytes Measure_Extension reads at most.
   Extension_Header_Bytes : constant := 10;

   --  The channels a header describes, without extensions. Its mode must not name more than five channels.
   function Layout_Of (Header : Frame_Header) return DTS_Speakers.Channel_Layout
     with Pre => Header.Mode <= 9;

   type Decoder is new Ada.Finalization.Limited_Controlled with private;

   --  The memory a decoder holds.
   function Memory return Byte_Count;

   --  Allocate and clear the state. May raise Storage_Error.
   procedure Prepare (Item : in out Decoder);

   function Initialized (Item : Decoder) return Boolean;

   --  Which sampling rate a frame is decoded to: twice that of the core with the X96 extension if there is one; that of
   --  the core; or twice that of the core without the extension.
   type Rate_Choice is (As_Coded, Core_Rate, Doubled_Rate);

   --  Decode the frame at From. On a problem there is no output and the history is cleared. Exact asks for the integer
   --  synthesis, from which lossless sound is the difference; the other one is finer. Beside says where the extensions
   --  beside the core lie in Data. One that is damaged is left out, and Dropped tells so. Apart asks that the channels
   --  that an encoder added to others be taken out of those again; lossless sound differs from the core before that.
   --  Without Extended, extensions within the core are passed over as well.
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
     with Pre => Initialized (Item) and then From >= Data'First;

   --  Whether an extension of the last frame was damaged or not found, and what was decoded.
   function Dropped (Item : Decoder) return Boolean;
   function Doubled (Item : Decoder) return Boolean;

   --  The channels and sample frames of the last frame.
   function Layout (Item : Decoder) return DTS_Speakers.Channel_Layout;
   function Frames (Item : Decoder) return Natural;

   --  Sample Frame of output Channel of the last frame; full scale is 1.0.
   function Sample (Item : Decoder; Channel : Positive; Frame : Natural) return Long_Float
     with Pre => Initialized (Item) and then Channel <= Max_Channels and then Frame < 2 * Max_Frames, Inline;

   --  The same sample of a frame decoded with Exact, as an integer of 24 bits.
   function Exact_Sample (Item : Decoder; Channel : Positive; Frame : Natural) return DTS_Fixed.Number
     with Pre => Initialized (Item) and then Channel <= Max_Channels and then Frame < 2 * Max_Frames, Inline;

   --  Forget the history.
   procedure Reset (Item : in out Decoder);

private

   subtype Subband is Natural range 0 .. 31;
   subtype High_Subband is Natural range 0 .. 63;
   subtype Primary is Positive range 1 .. 7;
   Low_Place : constant := 8;

   subtype Number is DTS_Fixed.Number;

   --  The samples of a subband: a frame's, and before them the last four of the frame before.
   type Subband_Samples is array (Integer range -4 .. Max_Blocks - 1) of Number;
   type Channel_Subbands is array (Subband) of Subband_Samples;
   type Subband_Table is array (Primary) of Channel_Subbands;

   --  Those of the X96 extension; it adds to the lower half of them.
   type High_Channel_Subbands is array (High_Subband) of Subband_Samples;
   type High_Subband_Table is array (Primary) of High_Channel_Subbands;

   --  The history of the interpolation filter: the last 16 vectors of 32 or 64 values, newest first, and the sums
   --  carried to the next block.
   type Filter_History is array (0 .. 1_023) of Long_Float;
   type Filter_Carry is array (High_Subband) of Long_Float;
   type History_Table is array (Primary) of Filter_History;
   type Carry_Table is array (Primary) of Filter_Carry;

   --  The low frequency channel before interpolation: at most 4 values in a block of 8 samples, and 8 before.
   type Low_Samples is array (Integer range -8 .. Max_Blocks / 2 - 1) of Number;

   type Output_Samples is array (0 .. 2 * Max_Frames - 1) of Long_Float;
   type Output_Table is array (DTS_Speakers.Speaker) of Natural range 0 .. Max_Channels;
   type Outputs is array (Positive range 1 .. Max_Channels) of Output_Samples;

   type Exact_Samples is array (0 .. 2 * Max_Frames - 1) of Number;
   type Exact_Outputs is array (Positive range 1 .. Max_Channels) of Exact_Samples;
   type Memory_Table is array (Primary) of DTS_Fixed.Memory;

   type State is record
      Bytes     : Byte_Array (0 .. Max_Frame - 1);
      Subbands  : Subband_Table;
      Upper     : High_Subband_Table;
      Random    : Interfaces.Unsigned_32 := 1;    --  the state of the noise in X96
      History   : History_Table;
      Carry     : Carry_Table;
      Low       : Low_Samples;
      Low_Rate  : Natural range 0 .. 2;       --  the kind of the values in Low before the frame
      Output    : Outputs;                    --  by coded channel; Low_Place is the low frequency one
      Exact     : Boolean := False;           --  which synthesis has the history, and at which rate
      Twice     : Boolean := False;
      Low_Last  : Long_Float := 0.0;          --  the last low frequency sample before the doubling of its rate
      Exact_Low : Number := 0;
      Memories  : Memory_Table;
      Whole     : Exact_Outputs;              --  as Output, of the integer synthesis
   end record;

   type State_Access is access State;

   type Decoder is new Ada.Finalization.Limited_Controlled with record
      Self    : State_Access;
      Layout  : DTS_Speakers.Channel_Layout;
      Places  : Output_Table := [others => 0];
      Frames  : Natural := 0;
      Dropped : Boolean := False;
      Doubled : Boolean := False;
   end record;

   overriding procedure Finalize (Item : in out Decoder);

   function Initialized (Item : Decoder) return Boolean is (Item.Self /= null);
   function Layout (Item : Decoder) return DTS_Speakers.Channel_Layout is (Item.Layout);
   function Dropped (Item : Decoder) return Boolean is (Item.Dropped);
   function Doubled (Item : Decoder) return Boolean is (Item.Doubled);
   function Frames (Item : Decoder) return Natural is (Item.Frames);

   function Sample (Item : Decoder; Channel : Positive; Frame : Natural) return Long_Float is
     (Item.Self.Output (Item.Places (Item.Layout.Speakers (Channel))) (Frame));

   function Exact_Sample (Item : Decoder; Channel : Positive; Frame : Natural) return DTS_Fixed.Number is
     (Item.Self.Whole (Item.Places (Item.Layout.Speakers (Channel))) (Frame));

end Audiolib.Internal.DTS;
