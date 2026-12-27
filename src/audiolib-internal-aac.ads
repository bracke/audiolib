with Ada.Finalization;
with Interfaces;
with Audiolib.Descriptions;
with Audiolib.Internal.AAC_Tables;
with Audiolib.Internal.MDCT;

--  MPEG-4 AAC, Low Complexity profile, with 1024-line frames (ISO/IEC 14496-3 subpart 4): the configuration, the
--  ADTS frame header and the decoding of raw data blocks. docs/STANDARDS.md says what it was written from.
package Audiolib.Internal.AAC is

   use type Byte_Offset;

   --  The sample frames of one raw data block.
   Frame_Length : constant := 1_024;

   --  The channel elements a configuration can hold: 15 front, 15 side, 15 back and 3 low-frequency ones.
   Max_Elements : constant := 48;

   --  The channels those elements can carry.
   Max_Element_Channels : constant := 93;

   --  A single channel, a channel pair and a low-frequency channel element.
   type Element_Kind is (Single, Pair, Low_Frequency);

   --  One expected element: its kind, its tag (compared only when the layout came from a program configuration
   --  element) and its first output channel.
   type Element is record
      Kind  : Element_Kind := Single;
      Tag   : Natural range 0 .. 15 := 0;
      First : Positive range 1 .. Max_Element_Channels := 1;
   end record;

   type Element_List is array (Positive range 1 .. Max_Elements) of Element;

   --  What is wrong with a configuration, header or block. The values from Other_Profile on are valid streams that
   --  use something this decoder leaves out.
   type Problem is
     (No_Problem, Truncated, Reserved_Value, Bad_Bands, Bad_Section, Bad_Scale_Factor, Bad_Spectrum, Bad_Pulse,
      Bad_Shaping, Unexpected_Element, Missing_Element, No_Channels,
      Other_Profile, High_Efficiency, Short_Frames, Unsupported_Rate, Unsupported_Layout, Prediction, Gain_Control,
      Coupling, Layout_Change);

   subtype Unsupported_Problem is Problem range Other_Profile .. Layout_Change;

   --  A sentence for a problem.
   function Image (Item : Problem) return String;

   --  A stream configuration.
   --  @field Layout_Known Whether Elements and Channels are set; an ADTS stream may leave them to its first block.
   --  @field By_Tag Whether elements are matched by tag.
   --  @field Band_Replication Whether the configuration announces spectral band replication on top of AAC-LC.
   type Configuration is record
      Sample_Rate      : Natural := 0;
      Class            : AAC_Tables.Rate_Class := 0;
      Channels         : Natural range 0 .. Max_Element_Channels := 0;
      Layout_Known     : Boolean := False;
      By_Tag           : Boolean := False;
      Count            : Natural range 0 .. Max_Elements := 0;
      Elements         : Element_List;
      Positions        : Descriptions.Position_Array := [others => Descriptions.Unassigned];
      Band_Replication : Boolean := False;
   end record;

   --  Parse an AudioSpecificConfig.
   procedure Parse_Configuration (Data : Byte_Array; Config : out Configuration; Result : out Problem);

   --  The configuration of a rate and a channel configuration (1 .. 7), or 0 for a layout given in the stream.
   procedure Make_Configuration
     (Sample_Rate : Natural; Channel_Configuration : Natural; Config : out Configuration; Result : out Problem);

   --  Take the layout from the program configuration element that must start the raw data block at From.
   procedure Adopt_Layout
     (Data : Byte_Array; From : Byte_Offset; Config : in out Configuration; Result : out Problem);

   --  An ADTS frame header.
   --  @field Header_Bytes Its length: 7, or 9 with a checksum.
   --  @field Frame_Bytes The length of the frame, header included.
   --  @field Blocks The raw data blocks of the frame.
   type ADTS_Header is record
      Profile               : Natural range 0 .. 3 := 0;
      Rate_Index            : Natural range 0 .. 15 := 0;
      Channel_Configuration : Natural range 0 .. 7 := 0;
      Protected_Frame       : Boolean := False;
      Header_Bytes          : Natural := 0;
      Frame_Bytes           : Natural := 0;
      Blocks                : Positive range 1 .. 4 := 1;
   end record;

   --  The bytes of the part of an ADTS header that Parse_ADTS reads, and the longest frame.
   ADTS_Header_Bytes : constant := 7;
   Max_ADTS_Frame    : constant := 8_191;

   --  Parse the header at From. Valid is False when the bytes are not an ADTS header.
   procedure Parse_ADTS
     (Data : Byte_Array; From : Byte_Offset; Header : out ADTS_Header; Valid : out Boolean);

   function Same_Stream (Left, Right : ADTS_Header) return Boolean is
     (Left.Profile = Right.Profile and then Left.Rate_Index = Right.Rate_Index
      and then Left.Channel_Configuration = Right.Channel_Configuration);

   --  The configuration an ADTS header states.
   procedure Configuration_Of (Header : ADTS_Header; Config : out Configuration; Result : out Problem);

   --  The state of one stream.
   type Decoder is new Ada.Finalization.Limited_Controlled with private;

   --  The memory a decoder of this many channels holds.
   function Memory (Channels : Positive) return Byte_Count;

   --  Allocate and clear the state. May raise Storage_Error.
   procedure Initialize_For (Item : in out Decoder; Config : Configuration)
     with Pre => Config.Layout_Known and then Config.Channels > 0;

   function Initialized (Item : Decoder) return Boolean;

   --  Decode the raw data block at From. Next is the byte after it. On a problem, the block gives no output and the
   --  history is cleared, so the next block starts as after a seek.
   procedure Decode_Block
     (Item   : in out Decoder;
      Data   : Byte_Array;
      From   : Byte_Offset;
      Next   : out Byte_Offset;
      Result : out Problem)
     with Pre => Initialized (Item) and then From >= Data'First;

   --  Sample Frame of Channel of the last block; full scale is 1.0.
   function Sample (Item : Decoder; Channel : Positive; Frame : Natural) return Long_Float
     with Pre => Initialized (Item) and then Frame < Frame_Length, Inline;

   --  Whether a block so far carried spectral band replication data, which is not decoded.
   function Band_Replication_Seen (Item : Decoder) return Boolean;

   --  Forget the history.
   procedure Reset (Item : in out Decoder);

private

   use AAC_Tables;

   subtype Real_Array is MDCT.Real_Array;

   subtype Line is Natural range 0 .. Frame_Length - 1;
   subtype Line_Values is Real_Array (Line);
   type Quantised_Lines is array (Line) of Integer;

   type Window_Sequence is (Only_Long, Long_Start, Eight_Short, Long_Stop);
   type Window_Shape is (Sine, Kaiser_Bessel);

   subtype Window_Index is Natural range 0 .. 7;
   subtype Band_Index is Natural range 0 .. 50;
   type Group_Lengths is array (Window_Index) of Natural range 0 .. 8;

   --  The window information of an individual channel stream.
   type Window_Info is record
      Sequence  : Window_Sequence := Only_Long;
      Shape     : Window_Shape := Sine;
      Bands     : Natural range 0 .. 51 := 0;   --  coded bands (max_sfb)
      Total     : Natural range 0 .. 51 := 0;   --  bands of the sampling rate
      Groups    : Natural range 0 .. 8 := 1;
      Lengths   : Group_Lengths := [1, others => 0];
   end record;

   subtype Book_Number is Natural range 0 .. 15;
   type Band_Books is array (Window_Index, Band_Index) of Book_Number;
   type Band_Scales is array (Window_Index, Band_Index) of Integer;

   Max_Shaping_Order : constant := 12;
   subtype Shaping_Order is Natural range 0 .. Max_Shaping_Order;
   type Reflection is array (1 .. Max_Shaping_Order) of Long_Float;

   type Shaping_Filter is record
      First    : Natural range 0 .. 51 := 0;
      Last     : Natural range 0 .. 51 := 0;    --  the band after the filtered ones
      Order    : Shaping_Order := 0;
      Downward : Boolean := False;
      Factors  : Reflection := [others => 0.0];
   end record;

   type Filter_Table is array (Window_Index, 1 .. 3) of Shaping_Filter;
   type Filter_Counts is array (Window_Index) of Natural range 0 .. 3;

   --  One individual channel stream while its element is decoded.
   type Channel_Stream is record
      Window    : Window_Info;
      Books     : Band_Books := [others => [others => 0]];
      Scales    : Band_Scales := [others => [others => 0]];
      Shapings  : Filter_Counts := [others => 0];
      Filters   : Filter_Table;
      Quantised : Quantised_Lines := [others => 0];
      Lines     : Line_Values := [others => 0.0];
   end record;

   type Stream_Pair is array (1 .. 2) of Channel_Stream;

   --  One output channel: its spectrum and window until the block is complete, and its history.
   type Channel_State is record
      Lines     : Line_Values := [others => 0.0];
      Sequence  : Window_Sequence := Only_Long;
      Shape     : Window_Shape := Sine;
      Previous  : Window_Shape := Sine;
      Overlap   : Line_Values := [others => 0.0];
      Output    : Line_Values := [others => 0.0];
   end record;

   type Channel_States is array (Positive range <>) of Channel_State;
   type States_Access is access Channel_States;
   type Pair_Access is access Stream_Pair;

   type Decoder is new Ada.Finalization.Limited_Controlled with record
      Config     : Configuration;
      States     : States_Access;
      Work       : Pair_Access;
      Long_Plan  : MDCT.Plan;
      Short_Plan : MDCT.Plan;
      Seed       : Interfaces.Unsigned_32 := 1;
      Extended   : Boolean := False;
   end record;

   overriding procedure Finalize (Item : in out Decoder);

   function Initialized (Item : Decoder) return Boolean is (Item.States /= null and then Item.Work /= null);

   function Sample (Item : Decoder; Channel : Positive; Frame : Natural) return Long_Float is
     (Item.States (Channel).Output (Frame));

   function Band_Replication_Seen (Item : Decoder) return Boolean is (Item.Extended);

end Audiolib.Internal.AAC;
