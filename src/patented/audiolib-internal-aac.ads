with Ada.Finalization;
with Interfaces;
with Audiolib.Descriptions;
with Audiolib.Internal.AAC_Tables;
private with Audiolib.Internal.AAC_Band_Replication;
with Audiolib.Internal.MDCT;
with Audiolib.Internal.USAC;

--  MPEG-4 AAC, the Low Complexity, Main and Long Term Prediction profiles, with 1024-line frames
--  or, when the configuration says so, 960-line ones (ISO/IEC 14496-3 subpart 4): the configuration, the ADTS
--  frame header and the decoding of raw data blocks. On top of them, High Efficiency AAC: spectral band replication
--  and parametric stereo. Extended High Efficiency AAC is another codec, Unified Speech and Audio Coding, behind the
--  same configuration.
--  docs/STANDARDS.md says what it was written from.
package Audiolib.Internal.AAC is

   use type Byte_Offset;

   --  The most sample frames coded in one raw data block, and those of nearly every stream. Band replication doubles
   --  them, and in Unified Speech and Audio Coding it can give four times as many.
   Frame_Length      : constant := 1_024;
   Max_Output_Length : constant := 4 * Frame_Length;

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
      Bad_Shaping, Bad_Stereo, Bad_Replication, Unexpected_Element, Missing_Element, No_Channels,
      Other_Profile, Unsupported_Layout, Unsupported_Tool, Prediction,
      Layout_Change);

   subtype Unsupported_Problem is Problem range Other_Profile .. Layout_Change;

   --  A sentence for a problem.
   function Image (Item : Problem) return String;

   --  The object types that are decoded. They differ in how they predict spectral lines, and Scalable_Rate (SSR) has
   --  gain control and a filterbank of its own.
   type Profile_Kind is (Main, Low_Complexity, Scalable_Rate, Long_Term);

   --  The coupling channels a layout can have, and their tags.
   Max_Couplings : constant := 15;
   type Tag_List is array (1 .. Max_Couplings) of Natural range 0 .. 15;

   --  Whether a stream has something its configuration may leave unsaid.
   type Presence is (Unknown, Absent, Present);

   --  A stream configuration.
   --  @field Layout_Known Whether Elements and Channels are set; an ADTS stream may leave them to its first block.
   --  @field By_Tag Whether elements are matched by tag.
   --  @field Couplings The coupling channels, which are mixed into the others; Coupling_Tags are their tags.
   --  @field Compact Whether blocks have 960 sample frames and not 1024.
   --  @field Sample_Rate The rate of the coded signal; Output_Rate is that of the samples.
   --  @field Channels The channels coded; Output_Channels are those of the samples.
   --  @field Band_Replication Whether the upper half of the spectrum is made by spectral band replication.
   --  @field Halved Whether its output has the rate of the coded signal and not twice that.
   --  @field Parametric_Stereo Whether the single channel comes with a description of two.
   --  @field Unified Whether it is Unified Speech and Audio Coding, configured by Speech_And_Audio; of the other
   --  fields, only the rate, the channels and their positions count then.
   type Configuration is record
      Profile          : Profile_Kind := Low_Complexity;
      Sample_Rate      : Natural := 0;
      Class            : AAC_Tables.Rate_Class := 0;
      Channels         : Natural range 0 .. Max_Element_Channels := 0;
      Layout_Known     : Boolean := False;
      By_Tag           : Boolean := False;
      Count            : Natural range 0 .. Max_Elements := 0;
      Elements         : Element_List;
      Positions        : Descriptions.Position_Array := [others => Descriptions.Unassigned];
      Couplings        : Natural range 0 .. Max_Couplings := 0;
      Coupling_Tags    : Tag_List := [others => 0];
      Compact          : Boolean := False;
      Band_Replication  : Presence := Unknown;
      Halved            : Boolean := False;
      Parametric_Stereo : Presence := Unknown;
      Unified           : Boolean := False;
      Speech_And_Audio  : USAC.Configuration;
   end record;

   --  Whether the output has twice the rate of the coded signal.
   function Doubled (Config : Configuration) return Boolean is
     (Config.Band_Replication = Present and then not Config.Halved);

   --  Whether two channels are made from the one coded. They are, unless it is known that no description comes: one
   --  may start at any block.
   function Widened (Config : Configuration) return Boolean is
     (Config.Band_Replication = Present and then Config.Channels = 1 and then Config.Count = 1
      and then Config.Elements (1).Kind = Single and then Config.Parametric_Stereo /= Absent);

   function Output_Rate (Config : Configuration) return Natural is
     (if Doubled (Config) then 2 * Config.Sample_Rate else Config.Sample_Rate);
   function Output_Channels (Config : Configuration) return Natural is
     (if Widened (Config) then 2 else Config.Channels);
   function Output_Positions (Config : Configuration) return Descriptions.Position_Array is
     (if Widened (Config)
      then [1 => Descriptions.Front_Left, 2 => Descriptions.Front_Right, others => Descriptions.Unassigned]
      else Config.Positions);

   --  The sample frames coded in one raw data block of a stream.
   function Block_Length (Compact : Boolean) return Positive is (if Compact then 960 else Frame_Length);

   --  The sample frames each block gives.
   function Output_Length (Config : Configuration) return Positive is
     (if Config.Unified then Config.Speech_And_Audio.Output_Length
      elsif Doubled (Config) then 2 * Block_Length (Config.Compact) else Block_Length (Config.Compact));

   --  How many sample frames the output of a block lags behind the block's time: the filters of band replication delay
   --  the sound by 481 frames of the coded rate (ISO/IEC 14496-3 table 1.34), which containers leave to the decoder.
   function Latency (Config : Configuration) return Natural is
     (if Config.Band_Replication /= Present then 0 elsif Config.Halved then 481 else 962);

   --  Take from the rate a container states what the configuration leaves unsaid: twice the coded rate means band
   --  replication.
   procedure Adopt_Rate (Config : in out Configuration; Stated : Natural);

   --  Parse an AudioSpecificConfig.
   procedure Parse_Configuration (Data : Byte_Array; Config : out Configuration; Result : out Problem);

   --  The AudioSpecificConfig Data, which leaves band replication unsaid, with what Config knows of it added. Data is
   --  returned as it is when it says so itself or cannot be parsed.
   function Announced (Data : Byte_Array; Config : Configuration) return Byte_Array;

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

   --  How many blocks before the one wanted a decoder starts at after a seek. Blocks of the Low Complexity profile
   --  overlap the next one; the merge filter of Scalable_Rate reaches back into one more. The predictors of the others
   --  remember more: long term prediction settled within 64 blocks on the conformance streams; those of the Main
   --  profile settle when the stream resets them, all within 300 blocks.
   --  Band replication lays out its bands when a header comes, at least twice a second, and its smoothing
   --  and the delays of parametric stereo take a few blocks more.
   function History (Config : Configuration) return Positive is
     (if Config.Unified then (if USAC.Widened (Config.Speech_And_Audio) then 32 else 8)
      else Positive'Max
        ((case Config.Profile is
             when Low_Complexity => 1, when Scalable_Rate => 2, when Long_Term => 128, when Main => 360),
         (if Config.Band_Replication = Present then 32 else 1)));

   --  Decoding that starts at a multiple of so many blocks gives the added noise of band replication the samples it has
   --  in a linear decode, where its place in the table of noise moves on with every block. (Blocks of 960 frames would
   --  need 256; their noise differs after a seek.)
   function Alignment (Config : Configuration) return Positive is
     (if Config.Band_Replication = Present and then not Config.Compact then 16 else 1);

   --  Whether decoding can start at the block whose first byte this is.
   function Independent (Config : Configuration; First : Byte) return Boolean is
     (not Config.Unified or else USAC.Independent (First));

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

   --  The memory a decoder of this configuration holds.
   function Memory (Config : Configuration) return Byte_Count;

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

   --  Learn from the raw data block at From, one of the first, what Config leaves unsaid about band replication and
   --  parametric stereo. A damaged block changes nothing. May raise Storage_Error.
   procedure Examine (Config : in out Configuration; Data : Byte_Array; From : Byte_Offset)
     with Pre => Config.Layout_Known and then Config.Channels > 0 and then From >= Data'First;

   --  Sample Frame of Channel of the last block; full scale is 1.0.
   function Sample (Item : Decoder; Channel : Positive; Frame : Natural) return Long_Float
     with Pre => Initialized (Item) and then Frame < Block_Length (Item), Inline;

   --  The sample frames each block gives.
   function Block_Length (Item : Decoder) return Positive
     with Pre => Initialized (Item);

   --  Whether a block so far carried band replication data that the configuration did not announce. It is not used.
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

   --  Long term prediction reaches the first 40 bands.
   Max_Long_Term_Bands : constant := 40;
   type Band_Flags is array (Band_Index) of Boolean;

   --  Long term prediction of a channel: the distance back in samples, the gain and the bands it applies to.
   type Long_Term_Info is record
      Present : Boolean := False;
      Lag     : Natural range 0 .. 2_047 := 0;
      Gain    : Natural range 0 .. 7 := 0;
      Used    : Band_Flags := [others => False];
   end record;

   --  The window information of an individual channel stream. Predicted and Reset_Group belong to the Main profile;
   --  group 0 is none.
   type Window_Info is record
      Compact     : Boolean := False;             --  960 lines and not 1024
      Sequence    : Window_Sequence := Only_Long;
      Shape       : Window_Shape := Sine;
      Bands       : Natural range 0 .. 51 := 0;   --  coded bands (max_sfb)
      Total       : Natural range 0 .. 51 := 0;   --  bands of the sampling rate
      Groups      : Natural range 0 .. 8 := 1;
      Lengths     : Group_Lengths := [1, others => 0];
      Predicted   : Band_Flags := [others => False];
      Reset_Group : Natural range 0 .. 30 := 0;
      Prediction  : Boolean := False;
      Behind      : Long_Term_Info;
   end record;

   subtype Book_Number is Natural range 0 .. 15;
   type Band_Books is array (Window_Index, Band_Index) of Book_Number;
   type Band_Scales is array (Window_Index, Band_Index) of Integer;

   --  The longest filter: of long windows in the Main profile, and in the others.
   Max_Shaping_Order   : constant := 20;
   Other_Shaping_Order : constant := 12;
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

   --  Gain control of the Scalable Sampling Rate profile, which halves the spectrum twice: Rate_Bands bands of
   --  Band_Length lines. The upper three have, for each window (or part of a long window that meets a short one), up to
   --  seven changes of gain: Levels, the exponent of 2 of the gain up to there, and Places, the sample it is at.
   Rate_Bands  : constant := 4;
   Band_Length : constant := Frame_Length / Rate_Bands;
   subtype Change_Index is Positive range 1 .. 7;
   type Change_Levels is array (Change_Index) of Integer range -4 .. 11;
   type Change_Places is array (Change_Index) of Natural range 0 .. 248;
   type Gain_Changes is record
      Count  : Natural range 0 .. 7 := 0;
      Levels : Change_Levels := [others => 0];
      Places : Change_Places := [others => 0];
   end record;
   type Gain_Change_Table is array (1 .. Rate_Bands - 1, Window_Index) of Gain_Changes;

   --  The four bands put together with a filter of 96 taps: the samples of each band it still needs.
   Merge_Taps : constant := 96;
   type Band_Delay is array (0 .. Rate_Bands - 1, 1 .. Merge_Taps / Rate_Bands - 1) of Long_Float;

   --  One individual channel stream while its element is decoded.
   type Channel_Stream is record
      Window    : Window_Info;
      Books     : Band_Books := [others => [others => 0]];
      Scales    : Band_Scales := [others => [others => 0]];
      Shapings  : Filter_Counts := [others => 0];
      Filters   : Filter_Table;
      Changes   : Gain_Change_Table;
      Quantised : Quantised_Lines := [others => 0];
      Lines     : Line_Values := [others => 0.0];
   end record;

   type Stream_Pair is array (1 .. 2) of Channel_Stream;

   --  The adaptive predictor of one spectral line (Main profile), in the single precision the format defines.
   type Predictor is record
      Correlation_0, Correlation_1 : Interfaces.IEEE_Float_32 := 0.0;
      Variance_0, Variance_1       : Interfaces.IEEE_Float_32 := 1.0;
      Delayed_0, Delayed_1         : Interfaces.IEEE_Float_32 := 0.0;
   end record;

   --  The most lines with a predictor.
   Max_Predictors : constant := 672;
   type Predictor_List is array (0 .. Max_Predictors - 1) of Predictor;

   --  One channel: its stream until the block is complete, and its history. Before is the output of the block before
   --  the last (long term prediction), Mixed the output with the independent coupling channels. Curve and Delayed are
   --  those of Scalable_Rate: the gain curve of each band that the next block starts with, and the merge filter's
   --  history.
   type Channel_State is record
      Stream     : Channel_Stream;
      Previous   : Window_Shape := Sine;
      Overlap    : Line_Values := [others => 0.0];
      Output     : Line_Values := [others => 0.0];
      Before     : Line_Values := [others => 0.0];
      Mixed      : Line_Values := [others => 0.0];
      Predictors : Predictor_List;
      Curve      : Line_Values := [others => 1.0];
      Delayed    : Band_Delay := [others => [others => 0.0]];
   end record;

   type Channel_States is array (Positive range <>) of Channel_State;
   type States_Access is access Channel_States;
   type Pair_Access is access Stream_Pair;

   --  A coupling channel is mixed into up to eight elements, that is 16 channels; each has one of the gain lists,
   --  which have a gain for each band, or one gain (group 0, band 0) when Independent.
   Max_Targets : constant := 16;
   type Coupling_Target is record
      Channel : Natural range 0 .. Max_Element_Channels := 0;
      List    : Natural range 0 .. Max_Targets - 1 := 0;
   end record;
   type Target_List is array (1 .. Max_Targets) of Coupling_Target;
   type Gain_Table is array (0 .. Max_Targets - 1, Window_Index, Band_Index) of Long_Float;

   --  One coupling channel. Present is whether the block had it; Independent, whether it is mixed as samples and not as
   --  lines; Shaped, whether lines are added after the noise shaping of the target.
   type Coupling_State is record
      Channel     : Channel_State;
      Present     : Boolean := False;
      Independent : Boolean := False;
      Shaped      : Boolean := False;
      Count       : Natural range 0 .. Max_Targets := 0;
      Targets     : Target_List;
      Gains       : Gain_Table := [others => [others => [others => 0.0]]];
   end record;

   type Coupling_States is array (Positive range <>) of Coupling_State;
   type Couplings_Access is access Coupling_States;

   --  Band replication: one state for each element, then one for each coupling channel; and the output of the
   --  channels, then of the coupling channels.
   package Replication renames AAC_Band_Replication;
   type Extensions is array (Positive range <>) of Replication.Element;
   type Extensions_Access is access Extensions;
   type Wide_Outputs is array (Positive range <>) of Replication.Full_Samples;
   type Wide_Access is access Wide_Outputs;

   type Decoder is new Ada.Finalization.Limited_Controlled with record
      Config     : Configuration;
      Wide       : Wide_Access;                  --  null without band replication
      Extensions : Extensions_Access;
      States     : States_Access;
      Work       : Pair_Access;
      Couplings  : Couplings_Access;
      Long_Plan  : MDCT.Plan;
      Short_Plan : MDCT.Plan;
      Seed       : Interfaces.Unsigned_32 := 1;
      Extended   : Boolean := False;
      Unified    : USAC.Decoder;                 --  in place of all of these
   end record;

   overriding procedure Finalize (Item : in out Decoder);

   function Initialized (Item : Decoder) return Boolean is
     (USAC.Initialized (Item.Unified)
      or else (Item.States /= null and then Item.Work /= null and then Item.Couplings /= null));

   function Block_Length (Item : Decoder) return Positive is (Output_Length (Item.Config));

   function Sample (Item : Decoder; Channel : Positive; Frame : Natural) return Long_Float is
     (if Item.Config.Unified then Long_Float (USAC.Sample (Item.Unified, Channel, Frame))
      elsif Item.Wide = null then Item.States (Channel).Mixed (Frame)
      --  The samples of half the rate are every other one, as nothing above that half is made.
      else Item.Wide (Channel) (if Item.Config.Halved then 2 * Frame else Frame));

   function Band_Replication_Seen (Item : Decoder) return Boolean is (Item.Extended);

end Audiolib.Internal.AAC;
