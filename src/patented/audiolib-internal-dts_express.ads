with Ada.Finalization;
with Audiolib.Internal.DTS_Assets;
with Audiolib.Internal.DTS_Speakers;
with Audiolib.Internal.MDCT;
with Interfaces;

--  DTS Express, the low bit rate sound of DTS-HD (ETSI TS 102 114 V1.6.1, clause 9). Its frames are complete in
--  themselves and need no core. Sound is the sum of tones and of a residue in subbands, which one filter bank turns
--  into samples.
--
--  A stream with an embedded stereo downmix gives that downmix, as its first pair of channels is a complete programme.
package Audiolib.Internal.DTS_Express is

   use type Byte_Offset;

   type Problem is
     (No_Problem, No_Sync, Truncated, Bad_Check, Not_Described, Bad_Code, Bad_Sizes, Other_Version, Unusual_Rate,
      Unusual_Layout, Unusual_Band, Unusual_Downmix);

   subtype Unsupported_Problem is Problem range Other_Version .. Unusual_Downmix;

   --  A sentence for a problem.
   function Image (Item : Problem) return String;

   --  The most channels and sample frames of a frame.
   Max_Channels : constant := 6;
   Max_Frames   : constant := 4_096;

   --  What a frame says about the stream.
   --  @field Total The channels that are coded, without the low frequency channel.
   --  @field Own The same without an embedded downmix.
   --  @field Full The channels of these that are decoded.
   --  @field Reach The frequency range: 0, 1 or 2 for rates from 8, 16 and 32 kHz.
   --  @field Coded_Reach The range that is coded; the frequencies beyond it are silent.
   --  @field Original_Rate The bit rate that the encoder worked with, and Scaled_Rate that of this stream.
   type Description is record
      Sample_Rate   : Natural := 0;
      Speakers      : DTS_Speakers.Speaker_Set := DTS_Speakers.Nobody;
      Low           : Boolean := False;
      Total         : Natural range 0 .. 7 := 0;
      Own           : Natural range 0 .. 5 := 0;
      Full          : Natural range 0 .. 5 := 0;
      Reach         : Natural range 0 .. 2 := 0;
      Coded_Reach   : Natural range 0 .. 2 := 0;
      Original_Rate : Natural := 0;
      Scaled_Rate   : Natural := 0;
   end record;

   type Decoder is new Ada.Finalization.Limited_Controlled with private;

   --  The memory a decoder holds.
   function Memory return Byte_Count;

   --  Allocate and clear the state. May raise Storage_Error.
   procedure Prepare (Item : in out Decoder);

   function Initialized (Item : Decoder) return Boolean;

   --  Forget the history.
   procedure Reset (Item : in out Decoder)
     with Pre => Initialized (Item);

   --  Decode the frame at Place of Data. On a problem there is no output and the history is cleared.
   procedure Decode_Frame
     (Item : in out Decoder; Data : Byte_Array; Place : DTS_Assets.Extent; Result : out Problem)
     with Pre => Initialized (Item) and then Place.Bytes > 0 and then Place.First >= Data'First
                 and then Place.First + Byte_Offset (Place.Bytes) - 1 <= Data'Last;

   --  The last frame.
   function Layout (Item : Decoder) return DTS_Speakers.Channel_Layout
     with Pre => Initialized (Item);
   function Sample_Rate (Item : Decoder) return Natural
     with Pre => Initialized (Item);
   function Frames (Item : Decoder) return Natural
     with Pre => Initialized (Item);

   --  Sample Frame of output Channel; full scale is 1.0.
   function Sample (Item : Decoder; Channel : Positive; Frame : Natural) return Long_Float
     with Pre => Initialized (Item) and then Channel <= Max_Channels and then Frame < Max_Frames, Inline;

private

   Tones      : constant := 512;
   Time_Slots : constant := 128;                    --  the samples of a subband in a frame
   Past       : constant := 8;                      --  and those kept from the frame before

   subtype Channel_Index is Natural range 0 .. Max_Channels - 1;
   subtype Pair_Index is Natural range 0 .. Max_Channels / 2 - 1;
   subtype Subband is Natural range 0 .. 31;
   subtype Group_Index is Natural range 0 .. 4;
   subtype Low_Group is Natural range 0 .. 11;      --  a subband of the first grid
   subtype Eighth is Natural range 0 .. 7;

   type Phase is mod 256;
   type Channel_Levels is array (Channel_Index) of Natural range 0 .. 56;
   type Channel_Phases is array (Channel_Index) of Phase;

   --  A tone.
   --  @field Line The spectral line below its frequency, and Between how far it is from it in 32nds.
   --  @field Turn The change of its phase in a step.
   type Tone is record
      Line    : Natural range 0 .. 127 := 0;
      Between : Natural range 0 .. 31 := 0;
      Turn    : Phase := 0;
      Levels  : Channel_Levels := [others => 0];
      Phases  : Channel_Phases := [others => 0];
   end record;
   type Tone_Ring is array (Natural range 0 .. Tones - 1) of Tone;

   --  The tones that start in each 32nd of a frame, as first one and the one behind the last.
   type Tone_Range is record
      First  : Natural range 0 .. Tones - 1 := 0;
      Behind : Natural range 0 .. Tones - 1 := 0;
   end record;
   type Tone_Ranges is array (Group_Index, Subband) of Tone_Range;

   type Scale_Row is array (Eighth) of Integer;
   type First_Grid is array (Channel_Index, Low_Group) of Scale_Row;
   type Second_Row is array (Natural range 0 .. 63) of Natural;
   type Second_Grid is array (Channel_Index, Natural range 0 .. 2) of Second_Row;
   type Third_Averages is array (Channel_Index, Subband) of Integer;
   type Third_Grid is array (Channel_Index, Subband) of Scale_Row;
   type Band_Flags is array (Channel_Index, Subband) of Boolean;
   type Pair_Levels is array (Pair_Index, Subband) of Natural range 0 .. 5;
   type Band_Order is array (Subband) of Subband;
   type Pair_Bits is array (Pair_Index, Subband) of Interfaces.Unsigned_32;
   type Pair_Flags is array (Pair_Index) of Boolean;
   type Place_Row is array (Natural range 0 .. 4) of Natural range 0 .. 33;
   type Place_Table is array (Channel_Index, Eighth) of Place_Row;
   type Six_Scales is array (Natural range 0 .. 5) of Natural;

   type Predictor is array (Eighth) of Long_Float;
   type Predictor_Table is array (Boolean, Channel_Index, Natural range 0 .. 2, Natural range 0 .. 1) of Predictor;

   type Slots is array (Integer range -Past .. Time_Slots - 1) of Long_Float;
   type Slot_Table is array (Channel_Index, Subband) of Slots;

   type Overlap_Table is array (Channel_Index) of MDCT.Real_Array (0 .. 127);
   type Output_Samples is array (Channel_Index) of MDCT.Real_Array (0 .. Max_Frames - 1);
   type Low_Samples is array (Natural range 0 .. 63) of Long_Float;
   type Low_Section is array (Natural range 0 .. 1) of Long_Float;
   type Low_Memory is array (Natural range 0 .. 4) of Low_Section;
   type Noise_Levels is array (Subband) of Long_Float;

   --  @field Bands The subbands that are coded.
   --  @field Third_From The first subband with only an average in the third grid.
   --  @field Mono_From The first subband in which a pair may share its samples; from Mono_Last on they are stored in
   --  the second part.
   --  @field Turn Counts frames up to 31; its lowest bit says which predictors are the new ones.
   type State is record
      Known       : Boolean := False;
      About       : Description;
      Bands       : Positive range 1 .. 32 := 8;
      Third_From  : Natural range 0 .. 32 := 0;
      Mono_From   : Natural range 0 .. 32 := 0;
      Mono_Last   : Natural range 0 .. 32 := 0;
      Noise       : Noise_Levels := [others => 0.0];
      Random      : Interfaces.Unsigned_32 := 1;
      Turn        : Natural range 0 .. 31 := 0;
      --  Tones.
      Ring        : Tone_Ring;
      Next_Tone   : Natural range 0 .. Tones - 1 := 0;
      Ranges      : Tone_Ranges;
      Tone_Scales : Six_Scales := [others => 0];
      --  The residue.
      Levels      : Pair_Levels := [others => [others => 0]];
      Order       : Band_Order := [others => 0];
      Sums        : Pair_Bits := [others => [others => 0]];
      Swaps       : Pair_Bits := [others => [others => 0]];
      Present     : Band_Flags := [others => [others => False]];
      Grid_1      : First_Grid := [others => [others => [others => 0]]];
      Grid_2      : Second_Grid := [others => [others => [others => 0]]];
      Averages    : Third_Averages := [others => [others => 0]];
      Grid_3      : Third_Grid := [others => [others => [others => 0]]];
      Grid_3_Seen : Band_Flags := [others => [others => False]];
      Placed      : Pair_Flags := [others => False];
      Places      : Place_Table := [others => [others => [others => 16]]];
      Predictors  : Predictor_Table := [others => [others => [others => [others => [others => 0.0]]]]];
      Samples     : Slot_Table := [others => [others => [others => 0.0]]];
      --  The low frequency channel.
      Low         : Low_Samples := [others => 0.0];
      Low_Past    : Low_Memory := [others => [others => 0.0]];
      --  The filter bank.
      Overlap     : Overlap_Table := [others => [others => 0.0]];
      Output      : Output_Samples := [others => [others => 0.0]];
      Layout      : DTS_Speakers.Channel_Layout;
      Frames      : Natural range 0 .. Max_Frames := 0;
   end record;
   type State_Access is access State;

   type Decoder is new Ada.Finalization.Limited_Controlled with record
      Data   : State_Access;
      Plan   : MDCT.Plan;
   end record;

   overriding procedure Finalize (Item : in out Decoder);

   function Memory return Byte_Count is (Byte_Count (State'Size / 8) + 8_192);
   function Initialized (Item : Decoder) return Boolean is (Item.Data /= null);
   function Layout (Item : Decoder) return DTS_Speakers.Channel_Layout is (Item.Data.Layout);
   function Sample_Rate (Item : Decoder) return Natural is (Item.Data.About.Sample_Rate);
   function Frames (Item : Decoder) return Natural is (Item.Data.Frames);
   function Sample (Item : Decoder; Channel : Positive; Frame : Natural) return Long_Float is
     (Item.Data.Output (Channel - 1) (Frame));

end Audiolib.Internal.DTS_Express;
