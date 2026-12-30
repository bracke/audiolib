with Audiolib.Internal.AAC;
with Audiolib.Internal.AAC_Tables;
private with Audiolib.Internal.Encoders.Hearing;
with Audiolib.Internal.MDCT;

--  MPEG-4 AAC, Low Complexity profile, in raw data blocks: the reverse of Audiolib.Internal.AAC.
--
--  A model of hearing gives every scale factor band the noise that the sound itself hides. One price of audible noise
--  against bits then decides everything in a block: the scale factor of each band, which bands are left out, and
--  which are replaced by noise. The price moves slowly so that the stream keeps its bit rate, within the reservoir
--  of bits that the standard allows. A block is only encoded when the one after it is known, because a long window
--  that meets short ones has another shape; and the first packet only prepares the second.
package Audiolib.Internal.Encoders.AAC is

   type AAC_Encoder is new Sound_Encoder with private;

   overriding procedure Configure (Item : in out AAC_Encoder; Want : Plan);

   overriding procedure Encode
     (Item   : in out AAC_Encoder;
      Input  : Channel_Rooms;
      Frames : Positive;
      Output : in out Bit_Writers.Writer);

   overriding procedure Continue
     (Item : in out AAC_Encoder; Final : Boolean; Output : in out Bit_Writers.Writer; Done : out Boolean);

   --  The AudioSpecificConfig.
   overriding function Setup (Item : AAC_Encoder) return Byte_Array;

   overriding function Lead_In (Item : AAC_Encoder) return Natural is (Internal.AAC.Frame_Length);

   --  Whether a rate has scale factor bands of its own.
   function Known_Rate (Rate : Natural) return Boolean is
     (Rate in 96_000 | 88_200 | 64_000 | 48_000 | 44_100 | 32_000 | 24_000 | 22_050 | 16_000 | 12_000 | 11_025 | 8_000);

   --  The channel configuration for a number of channels, 0 if none.
   function Layout_Number (Channels : Natural) return Natural is
     (case Channels is when 1 .. 6 => Channels, when 8 => 7, when others => 0);

   --  Whether the stream can state the loudspeakers of Mask (2 ** Speaker_Position'Pos each) itself, where no channel
   --  configuration has them.
   function Can_State (Mask : Natural) return Boolean;

   --  The configuration with the loudspeakers of Mask, which can be stated, or with a channel configuration where Mask
   --  is 0.
   function Configured (Rate, Channels, Mask : Natural) return Byte_Array;

   overriding function Packet_Frames (Item : AAC_Encoder) return Natural;

private

   subtype Real_Array is MDCT.Real_Array;
   Length : constant := Internal.AAC.Frame_Length;

   subtype Line_Values is Real_Array (0 .. Length - 1);

   --  A unit is a scale factor band of a group of windows; its lines are stored one after the other.
   Max_Units : constant := 120;
   subtype Unit_Index is Natural range 0 .. Max_Units - 1;
   type Unit_Values is array (Unit_Index) of Long_Float;
   type Unit_Flags is array (Unit_Index) of Boolean;
   type Unit_Starts is array (Natural range 0 .. Max_Units) of Natural range 0 .. Length;
   type Unit_Numbers is array (Unit_Index) of Integer;

   type Group_Lengths is array (Natural range 0 .. 7) of Natural range 0 .. 8;

   type Layout is record
      Short   : Boolean := False;
      Bands   : Natural range 0 .. 51 := 0;
      Groups  : Natural range 1 .. 8 := 1;
      Lengths : Group_Lengths := [1, others => 0];
      Units   : Natural range 0 .. Max_Units := 0;
      Starts  : Unit_Starts := [others => 0];
   end record;

   type Window_Sequence is (Only_Long, Long_Start, Eight_Short, Long_Stop);

   --  Attacks in the parts of a block of 1024 samples.
   type Part_Flags is array (Natural range 0 .. 7) of Boolean;

   type Block_History is array (Natural range 0 .. 2) of Line_Values;
   type Attack_History is array (Natural range 0 .. 2) of Part_Flags;

   Max_Order : constant := 12;
   type Order_Values is array (Natural range 1 .. Max_Order) of Integer;

   --  What was tried for a unit: scale factors from Top downwards, with their noise and their bits.
   Max_Trials : constant := 72;
   subtype Manner is Natural range 0 .. 2;        --  ways to round
   type Unit_Manners is array (Unit_Index) of Manner;
   type Trial_Noise is array (Unit_Index, Natural range 0 .. Max_Trials - 1, Manner) of Long_Float;
   type Trial_Bits is array (Unit_Index, Natural range 0 .. Max_Trials - 1, Manner) of Natural;

   --  One channel of the sound.
   type Channel_State is record
      Blocks     : Block_History := [others => [others => 0.0]];
      Attacks    : Attack_History := [others => [others => False]];
      Ear        : Hearing.Listener;
      Before     : Unit_Values := [others => 0.0];   --  the thresholds of the last long block
      Before_Set : Boolean := False;
      --  The block being encoded.
      Lines      : Line_Values := [others => 0.0];
      Energy     : Unit_Values := [others => 0.0];
      Allowed    : Unit_Values := [others => 0.0];
      Price      : Unit_Values := [others => 0.0];   --  what a unit of noise costs, before the common factor
      Noisy      : Unit_Flags := [others => False];
      Order      : Natural range 0 .. Max_Order := 0;
      Filter     : Order_Values := [others => 0];
      Filter_End : Natural := 0;
      Tried      : Unit_Numbers := [others => 0];
      Finished   : Unit_Flags := [others => False];
      Top        : Unit_Numbers := [others => 0];
      Noise      : Trial_Noise;
      Bits       : Trial_Bits;
      --  What was decided.
      Coded      : Unit_Flags := [others => False];
      Filled     : Unit_Flags := [others => False];
      Scales     : Unit_Numbers := [others => 0];
      Manners    : Unit_Manners := [others => 0];
      Books      : Unit_Numbers := [others => 0];
      Levels     : Real_Array (0 .. Length - 1) := [others => 0.0];
   end record;

   --  One element: a channel, or two that share their windows.
   type Element_State is record
      Form      : Layout;
      Sequence  : Window_Sequence := Only_Long;
      Mid_Side  : Unit_Flags := [others => False];
      Any_Mixed : Boolean := False;
      All_Mixed : Boolean := False;
   end record;

   type Channel_States is array (Positive range <>) of Channel_State;
   type Element_States is array (Positive range <>) of Element_State;
   type Channels_Access is access Channel_States;
   type Elements_Access is access Element_States;

   type AAC_Encoder is new Sound_Encoder with record
      Want       : Plan;
      Config     : Internal.AAC.Configuration;
      Class      : AAC_Tables.Rate_Class := 0;
      Channels   : Channels_Access := null;
      Elements   : Elements_Access := null;
      Long_Plan  : MDCT.Plan;
      Short_Plan : MDCT.Plan;
      Given      : Natural := 0;                 --  blocks of sound received
      Coded      : Natural := 0;                 --  packets written
      Average    : Long_Float := 0.0;            --  bits of a packet
      Saved      : Long_Float := 0.0;            --  bits in the reservoir
      Room       : Long_Float := 0.0;            --  the most it holds
      Factor     : Long_Float := 0.0;            --  the logarithm of the price of noise
      Settled    : Natural := 0;                 --  packets with sound so far
   end record;

   overriding procedure Finalize (Item : in out AAC_Encoder);

   overriding function Packet_Frames (Item : AAC_Encoder) return Natural is (Item.Want.Block_Frames);

end Audiolib.Internal.Encoders.AAC;
