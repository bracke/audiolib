with Ada.Finalization;
with Interfaces;
with Audiolib.Descriptions;
with Audiolib.Internal.AC3_Tables;
with Audiolib.Internal.MDCT;
with Audiolib.Internal.MSB_Bits;

--  AC-3 and Enhanced AC-3 (ETSI TS 102 366 V1.4.1): the frame header and the decoding of a programme, that is one
--  independent substream with the dependent substreams that extend it beyond 5.1 channels.
package Audiolib.Internal.AC3 is

   use type Byte_Offset;

   --  The sample frames of one audio block, and the most blocks of a frame.
   Block_Length : constant := 256;
   Max_Blocks   : constant := 6;

   --  What is wrong with a header or frame. The values from Other_Version on are valid streams that use something
   --  this decoder leaves out.
   type Problem is
     (No_Problem, Truncated, Reserved_Value, Bad_Checksum, Bad_Reuse, Bad_Exponents, Bad_Mantissas, Bad_Bands,
      Bad_Channel_Map, Missing_Independent,
      Other_Version, Reduced_Rate, Many_Substreams, Layout_Change);

   subtype Unsupported_Problem is Problem range Other_Version .. Layout_Change;

   --  A sentence for a problem.
   function Image (Item : Problem) return String;

   --  The channel locations, in the order of the custom channel map (table E.1.4).
   type Location is
     (Left, Centre, Right, Left_Surround, Right_Surround, Left_Centre, Right_Centre, Left_Rear, Right_Rear,
      Centre_Surround, Top_Surround, Left_Direct, Right_Direct, Left_Wide, Right_Wide, Left_Height, Right_Height,
      Centre_Height, Left_Top, Right_Top, Second_LFE, LFE);

   type Location_Set is array (Location) of Boolean with Pack;

   Nowhere : constant Location_Set := [others => False];

   --  The most channels a programme can be rendered to.
   Max_Channels : constant := 16;

   subtype Channel_Total is Natural range 0 .. Max_Channels;
   type Location_List is array (1 .. Max_Channels) of Location;

   --  The channels of a stream in output order: the positions in the order of WAVE channel masks, then those no
   --  mask names.
   --  @field Dual Two independent mono programmes instead of a stereo pair.
   type Channel_Layout is record
      Count     : Channel_Total := 0;
      Locations : Location_List := [others => Left];
      Positions : Descriptions.Position_Array := [others => Descriptions.Unassigned];
      Dual      : Boolean := False;
   end record;

   --  The layout of a set of locations. Set must not name more than Max_Channels.
   function Layout_Of (Set : Location_Set; Dual : Boolean := False) return Channel_Layout;

   --  What an audio coding mode (acmod) and the LFE flag say.
   function Locations_Of (Mode : Natural; Low_Frequency : Boolean) return Location_Set with Pre => Mode <= 7;

   --  The kinds of substream (table E.1.1).
   type Substream_Kind is (Independent, Dependent, Converted);

   --  A synchronisation frame's header.
   --  @field Enhanced Whether the frame is Enhanced AC-3.
   --  @field Rate_Code 0 for 48 kHz, 1 for 44.1 kHz, 2 for 32 kHz.
   --  @field Mode The audio coding mode (table 4.3).
   --  @field Map The locations of a dependent substream's channels.
   type Frame_Header is record
      Enhanced      : Boolean := False;
      Kind          : Substream_Kind := Independent;
      Substream     : Natural range 0 .. 7 := 0;
      Frame_Bytes   : Natural := 0;
      Rate_Code     : Natural range 0 .. 2 := 0;
      Blocks        : Positive range 1 .. Max_Blocks := Max_Blocks;
      Mode          : Natural range 0 .. 7 := 0;
      Low_Frequency : Boolean := False;
      Map           : Location_Set := Nowhere;
   end record;

   function Sample_Rate (Header : Frame_Header) return Positive is
     (case Header.Rate_Code is when 0 => 48_000, when 1 => 44_100, when 2 => 32_000);

   --  The bytes Parse_Header reads at most, the shortest frame it accepts and the longest frame.
   Header_Bytes : constant := 16;
   Max_Frame    : constant := 4_096;

   --  The dependent substreams of a programme that are decoded: enough for 16 channels.
   Max_Dependents : constant := 2;

   --  Parse the header at From. Result is Bad_Channel_Map, Reserved_Value or Truncated when there is none.
   procedure Parse_Header
     (Data : Byte_Array; From : Byte_Offset; Header : out Frame_Header; Result : out Problem);

   --  Whether a frame starts a new access unit of the programme: independent substream 0.
   function Starts_Unit (Header : Frame_Header) return Boolean is
     (Header.Kind /= Dependent and then Header.Substream = 0);

   --  Describe the programme of the access unit at From without decoding it: Header is that of its first frame,
   --  Layout the channels of independent substream 0 with its dependent substreams, and Last the last byte of
   --  those. The frames of other programmes may follow. Data needs to hold only the first Header_Bytes bytes of
   --  each frame; a frame that starts beyond Data'Last ends the unit.
   procedure Describe_Unit
     (Data   : Byte_Array;
      From   : Byte_Offset;
      Header : out Frame_Header;
      Layout : out Channel_Layout;
      Last   : out Byte_Offset;
      Result : out Problem)
     with Pre => From >= Data'First;

   --  Whether the checksum over the whole frame at From is right.
   function Checksum_Right (Data : Byte_Array; From : Byte_Offset; Header : Frame_Header) return Boolean
     with Pre => From >= Data'First and then From + Byte_Offset (Header.Frame_Bytes) - 1 <= Data'Last
                 and then Header.Frame_Bytes >= Header_Bytes;

   --  The state of one programme.
   type Decoder is new Ada.Finalization.Limited_Controlled with private;

   --  The memory a decoder holds at most.
   function Memory return Byte_Count;

   --  Allocate and clear the state. May raise Storage_Error.
   procedure Prepare (Item : in out Decoder);

   function Initialized (Item : Decoder) return Boolean;

   --  Decode the access unit at From: frames up to the next independent substream 0. Next is the byte after them.
   --  Independent substreams other than 0 are passed over. On a problem the unit gives no output and the history is
   --  cleared.
   procedure Decode_Unit
     (Item   : in out Decoder;
      Data   : Byte_Array;
      From   : Byte_Offset;
      Next   : out Byte_Offset;
      Result : out Problem)
     with Pre => Initialized (Item) and then From >= Data'First;

   --  The channels, sampling rate and sample frames of the last unit.
   function Layout (Item : Decoder) return Channel_Layout;
   function Sample_Rate (Item : Decoder) return Natural;
   function Frames (Item : Decoder) return Natural;

   --  Sample Frame of output Channel of the last unit; full scale is 1.0.
   function Sample (Item : Decoder; Channel : Positive; Frame : Natural) return Long_Float
     with Pre => Initialized (Item) and then Channel <= Max_Channels and then Frame < Max_Blocks * Block_Length,
          Inline;

   --  Forget the history.
   procedure Reset (Item : in out Decoder);

private

   use AC3_Tables;

   subtype Real_Array is MDCT.Real_Array;

   subtype Bin is Natural range 0 .. 255;

   --  0 is the coupling channel, 1 .. 5 the full bandwidth channels in coded order, 6 the LFE channel.
   subtype Channel is Natural range 0 .. 6;
   subtype Full_Channel is Channel range 1 .. 5;
   subtype Output_Channel is Channel range 1 .. 6;
   LFE_Channel : constant Channel := 6;

   subtype Block_Number is Natural range 0 .. Max_Blocks - 1;

   type Channel_Flags is array (Channel) of Boolean;
   type Channel_Values is array (Channel) of Integer;
   type Block_Strategies is array (Block_Number, Channel) of Strategy;
   type Block_Flags is array (Block_Number) of Boolean;

   subtype Line_Values is Real_Array (Bin);
   type Channel_Lines is array (Channel) of Line_Values;
   type Block_Lines is array (Block_Number, Output_Channel) of Line_Values;
   type Block_Switches is array (Block_Number, Output_Channel) of Boolean;
   type Block_Gains is array (Block_Number, 1 .. 2) of Long_Float;

   type Exponent_List is array (Bin) of Natural range 0 .. 24;
   type Pointer_List is array (Bin) of Natural range 0 .. 19;
   type Exponent_Lists is array (Channel) of Exponent_List;
   type Pointer_Lists is array (Channel) of Pointer_List;

   --  The coefficients of a channel under the adaptive hybrid transform, before the exponents are applied.
   type Hybrid_Lines is array (Block_Number) of Line_Values;
   type Hybrid_Channels is array (Channel) of Hybrid_Lines;

   subtype Segment is Natural range 0 .. 7;
   type Segment_Values is array (Segment) of Natural;
   type Delta_Segments is record
      Count   : Natural range 0 .. 8 := 0;
      Offsets : Segment_Values := [others => 0];
      Lengths : Segment_Values := [others => 0];
      Values  : Segment_Values := [others => 0];
   end record;
   type Delta_Table is array (Channel) of Delta_Segments;

   --  A band structure: whether each sub-band continues the band before it.
   subtype Sub_Band is Natural range 0 .. 21;
   type Band_Structure is array (Sub_Band) of Boolean;
   type Band_Reals is array (Sub_Band) of Long_Float;
   type Band_Table is array (Full_Channel) of Band_Reals;

   --  The groups of mantissas read but not yet used, by bit allocation pointer (1, 2 and 4).
   type Mantissa_Group is record
      Left   : Natural range 0 .. 2 := 0;
      Second : Natural := 0;
      Third  : Natural := 0;
   end record;
   type Group_Table is array (1 .. 4) of Mantissa_Group;

   --  One substream: what a frame sets, its decoded blocks, and the history of its channels.
   type Substream is limited record
      Reader        : MSB_Bits.Reader;
      Header        : Frame_Header;
      Full          : Natural range 0 .. 5 := 0;       --  full bandwidth channels (nfchans)
      --  Strategy of the frame.
      Strategies    : Block_Strategies;
      Coupling_New  : Block_Flags;                      --  cplstre
      Coupling_Used : Block_Flags;                      --  cplinu
      Hybrid        : Channel_Flags;                    --  the channel uses the adaptive hybrid transform
      Offset_Mode   : Natural range 0 .. 3 := 0;        --  snroffststr
      Has_Switches, Has_Dither, Has_Model, Has_Fast_Gain, Has_Delta, Has_Skip : Boolean := False;
      Notch         : Channel_Values;                   --  spxattencod, or -1
      --  Coupling.
      Coupled       : Channel_Flags;
      Phase_Flags   : Boolean := False;
      Finer         : Boolean := False;                 --  enhanced coupling (ecplinu)
      Couple_Begin  : Natural range 0 .. 21 := 0;       --  the first sub-band
      Couple_Bands  : Natural range 0 .. 22 := 0;       --  the sub-bands in use
      Couple_Structure : Band_Structure;
      Finer_Structure  : Band_Structure;                --  of enhanced coupling
      Couple_Factors : Band_Table;                      --  by sub-band from Couple_Begin
      Factors_Known : Channel_Flags;
      Factors_Finer : Channel_Flags;                    --  the factors are those of enhanced coupling
      Phases        : Band_Structure;                   --  by coupling band
      Leak_Known    : Boolean := False;
      Fast_Leak, Slow_Leak : Natural := 0;
      --  Spectral extension.
      Extension     : Boolean := False;
      Extended      : Channel_Flags;
      Copy_From     : Natural range 0 .. 3 := 0;
      Extend_Begin  : Natural range 0 .. 17 := 0;
      Extend_End    : Natural range 0 .. 17 := 0;
      Extend_Structure : Band_Structure;
      Extend_Factors : Band_Table;                      --  by band
      Noise_Shares  : Band_Table;                       --  nratio by band
      Extend_Known  : Channel_Flags;
      --  Rematrixing, exponents and bit allocation.
      Rematrix      : Band_Structure;
      Starts, Ends  : Channel_Values;                   --  the bins with exponents
      Exponents     : Exponent_Lists;
      Exponents_Known : Channel_Flags;
      Slow_Code, Fast_Code, Slow_Gain_Code, Knee_Code, Floor_Code : Natural := 0;
      Model_Known   : Boolean := False;
      Coarse        : Natural := 0;
      Fine          : Channel_Values;
      Gain_Codes    : Channel_Values;
      Offsets_Known : Boolean := False;
      Deltas        : Delta_Table;
      Stale         : Channel_Flags;                    --  the allocation must be computed again
      Pointers      : Pointer_Lists;
      Groups        : Group_Table;
      --  The block being decoded.
      Dithered      : Channel_Flags;
      Lines         : Channel_Lines;
      Hybrids       : Hybrid_Channels;

      --  The decoded frame.
      Spectra       : Block_Lines;
      Switched      : Block_Switches;
      Gains         : Block_Gains;
      Seed          : Interfaces.Unsigned_32 := 1;
      Overlap       : Channel_Lines;
   end record;

   type Substream_Access is access Substream;
   type Substream_List is array (0 .. Max_Dependents) of Substream_Access;

   subtype Unit_Values is Real_Array (0 .. Max_Blocks * Block_Length - 1);
   type Unit_Channels is array (Location) of Unit_Values;
   type Unit_Access is access Unit_Channels;

   type Decoder is new Ada.Finalization.Limited_Controlled with record
      Streams    : Substream_List;
      Output     : Unit_Access;
      Layout     : Channel_Layout;
      Rate       : Natural := 0;
      Frames     : Natural := 0;
      Long_Plan  : MDCT.Plan;
      Short_Plan : MDCT.Plan;
   end record;

   overriding procedure Finalize (Item : in out Decoder);

   function Initialized (Item : Decoder) return Boolean is (Item.Output /= null);

   function Layout (Item : Decoder) return Channel_Layout is (Item.Layout);
   function Sample_Rate (Item : Decoder) return Natural is (Item.Rate);
   function Frames (Item : Decoder) return Natural is (Item.Frames);

   function Sample (Item : Decoder; Channel : Positive; Frame : Natural) return Long_Float is
     (Item.Output (Item.Layout.Locations (Channel)) (Frame));

end Audiolib.Internal.AC3;
