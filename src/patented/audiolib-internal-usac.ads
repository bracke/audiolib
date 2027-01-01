with Ada.Finalization;
with Interfaces;
with Audiolib.Descriptions;
with Audiolib.Internal.AAC_Filterbanks;
with Audiolib.Internal.MDCT;
with Audiolib.Internal.USAC_Band_Replication;
with Audiolib.Internal.USAC_Bits;
with Audiolib.Internal.USAC_Spectrum;
with Audiolib.Internal.USAC_Speech;
with Audiolib.Internal.USAC_Stereo;

--  Unified Speech and Audio Coding, the codec of Extended HE-AAC (ISO/IEC 23003-3): its configuration and the decoding
--  of access units. docs/STANDARDS.md says what it was written from.
package Audiolib.Internal.USAC is

   --  The elements of a configuration, and the channels they carry.
   Max_Elements : constant := 32;
   Max_Channels : constant := 32;

   type Element_Kind is (Single, Pair, Low_Frequency, Extension);

   --  What an extension element carries.
   type Extension_Kind is (Filling, Loudness_Control, Pre_Roll, Other_Extension);

   --  How a pair is made: each channel is coded, or two are made of one coded channel, or of one and a residual,
   --  after the bands above are made or before.
   type Stereo_Way is (Both_Coded, From_One, From_Two, Before_Replication);

   --  One element: how it is coded, and its first output channel.
   type Element is record
      Kind           : Element_Kind := Single;
      First          : Positive range 1 .. Max_Channels := 1;
      Filled         : Boolean := False;   --  empty lines are filled with noise
      Extension      : Extension_Kind := Filling;
      Default_Length : Natural range 0 .. 2 ** 17 := 0;
      Fragmented     : Boolean := False;
      Replication    : USAC_Band_Replication.Setting;   --  when the output has more than the coded rate
      Joining        : Stereo_Way := Both_Coded;
      Stereo         : USAC_Stereo.Setting;             --  unless they are Both_Coded
   end record;

   type Element_List is array (Positive range 1 .. Max_Elements) of Element;

   --  What is wrong with a configuration or an access unit. The values from Unsupported_Tool on are valid streams that
   --  use something this decoder leaves out.
   type Problem is
     (No_Problem, Truncated, Reserved_Value, Bad_Bands, Bad_Scale_Factor, Bad_Spectrum, Bad_Stereo, Bad_Replication,
      No_Channels,
      Unsupported_Tool, Unsupported_Layout, Unsupported_Change);

   subtype Unsupported_Problem is Problem range Unsupported_Tool .. Unsupported_Change;

   --  A sentence for a problem.
   function Image (Item : Problem) return String;

   --  A parsed UsacConfig.
   type Configuration is record
      Sample_Rate   : Natural := 0;   --  of the output
      Core_Lines    : USAC_Spectrum.Frame_Lines := 1_024;
      Output_Length : Positive := 1_024;   --  the sample frames an access unit gives
      Elements      : Element_List;
      Element_Count : Natural range 0 .. Max_Elements := 0;
      Channels      : Natural range 0 .. Max_Channels := 0;
      Positions     : Descriptions.Position_Array := [others => Descriptions.Unassigned];
   end record;

   --  Parse a UsacConfig that begins at Bits.
   procedure Parse
     (Bits   : in out USAC_Bits.Reader;
      Data   : Byte_Array;
      Config : out Configuration;
      Result : out Problem);

   --  The decoder.
   type Decoder is limited private;

   --  The memory a decoder of this configuration holds.
   function Memory (Config : Configuration) return Byte_Count;

   --  Allocate and clear the state. May raise Storage_Error.
   procedure Initialize_For (Item : in out Decoder; Config : Configuration);
   function Initialized (Item : Decoder) return Boolean;

   --  Forget the earlier access units.
   procedure Reset (Item : in out Decoder);

   --  Decode one access unit. One to start at can hold the units before it, which are then decoded first; and it can
   --  hold another configuration, which is taken over when the output stays as it is. Units that need earlier ones
   --  give silence until one comes that does not. When a unit is damaged the channels hold what could be decoded, or
   --  silence.
   procedure Decode (Item : in out Decoder; Data : Byte_Array; Result : out Problem)
     with Pre => Initialized (Item) and then Data'Length <= USAC_Bits.Max_Bytes;

   --  Whether decoding can start at the unit whose first byte this is.
   function Independent (First : Byte) return Boolean is (Natural (First) >= 128);

   --  Whether the bands above the coded ones are made, for a higher rate.
   function Widened (Item : Configuration) return Boolean is (Item.Output_Length > Item.Core_Lines);

   --  A sample of the last access unit, 1.0 being full scale.
   function Sample (Item : Decoder; Channel : Positive; Index : Natural) return Float
     with Inline;

private

   use USAC_Spectrum;

   subtype Channel_Lines is Real_Array (0 .. Max_Lines - 1);

   --  One channel: what it codes now and what it keeps of the frame before.
   type Channel_State is record
      Layout     : Window_Layout;
      Scales     : Scale_Table := [others => [others => 100]];
      Levels     : Level_List (0 .. Max_Lines - 1) := [others => 0];
      Lines      : Channel_Lines := [others => 0.0];
      Noise      : Natural range 0 .. 7 := 0;
      Offset     : Natural range 0 .. 31 := 0;
      Filters    : Shaping;
      Context    : Coder_Context;
      Seed       : Interfaces.Unsigned_32 := First_Seed;
      Last_Kind  : Window_Kind := Long;
      Last_Shape : Window_Shape := Sine;
      Overlap    : Channel_Lines := [others => 0.0];   --  the second half of the last window, before its slope
      Output     : Channel_Lines := [others => 0.0];
      Last_Lines : Channel_Lines := [others => 0.0];   --  the lines of the last window, for prediction
      Last_Size  : Natural := 0;                       --  how many
      Speech     : USAC_Speech.State;
      Was_Speech : Boolean := False;                   --  the frame before was in the linear prediction domain
      Repair     : USAC_Speech.Correction;             --  sent for the change from there
      Joining    : AAC_Filterbanks.Joiner;
      Wide       : Real_Array (0 .. 4_095) := [others => 0.0];   --  the output at a higher rate
   end record;
   type Channel_Access is access Channel_State;
   type Channel_List is array (1 .. Max_Channels) of Channel_Access;

   --  What a pair keeps for the next frame.
   type Pair_State is record
      Real_Part : Earlier_Factors := [others => 0];
      Imaginary : Earlier_Factors := [others => 0];
   end record;
   type Pair_List is array (1 .. Max_Elements) of Pair_State;

   type Replication_Access is access USAC_Band_Replication.Element;
   type Replication_List is array (1 .. Max_Elements) of Replication_Access;

   type Stereo_Access is access USAC_Stereo.Element;
   type Stereo_List is array (1 .. Max_Elements) of Stereo_Access;

   type Real_Access is access Real_Array;

   type Decoder is new Ada.Finalization.Limited_Controlled with record
      Config       : Configuration;
      Ready        : Boolean := False;
      Fresh        : Boolean := True;   --  nothing has been decoded since the start or a Reset
      Channels     : Channel_List;
      Pairs        : Pair_List;
      Replications : Replication_List;
      Stereos      : Stereo_List;
      Long_Bands   : Band_Layout;
      Short_Bands  : Band_Layout;
      Long_Plan    : MDCT.Plan;
      Short_Plan   : MDCT.Plan;
      Long_Kaiser  : Real_Access;
      Short_Kaiser : Real_Access;
      Long_Sine    : Real_Access;
      Short_Sine   : Real_Access;
      Speech_Core  : USAC_Speech.Tables;
   end record;

   overriding procedure Finalize (Item : in out Decoder);

   function Initialized (Item : Decoder) return Boolean is (Item.Ready);
   function Sample (Item : Decoder; Channel : Positive; Index : Natural) return Float is
     (Float (Long_Float'Max (-1.0E+30, Long_Float'Min (1.0E+30,
        (if Widened (Item.Config) then Item.Channels (Channel).Wide (Index)
         else Item.Channels (Channel).Output (Index)))) / 32_768.0));

end Audiolib.Internal.USAC;
