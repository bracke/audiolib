with Audiolib.Internal.USAC_Bits;
with Audiolib.Internal.USAC_Stereo_Tables;

--  What a frame of Unified Speech and Audio Coding says about the parametric stereo of an element (ISO/IEC 23003-3,
--  5.3.4 and 7.11, and ISO/IEC 23003-1): how loud, how alike and how much shifted two channels are in each band.
package Audiolib.Internal.USAC_Stereo_Parameters is

   use USAC_Stereo_Tables;

   type Shaping_Tool is (No_Shaping, Compared_Energies, Sent_Envelopes, Separate_Transients);

   --  What the configuration says of an element.
   --  @field Bands How many bands the parameters are for.
   --  @field Gain The step of the gain of the coded channel.
   --  @field Shaping How the made-up sound follows the coded sound in time.
   --  @field Filter Which filters make it up.
   --  @field Detailed A frame can have more than one set of parameters.
   --  @field Phases Phases can be sent, for the lowest Phase_Bands bands.
   --  @field Residual The second channel is coded too, for the lowest Residual_Bands bands.
   --  @field Rotated The coder has turned the two coded channels.
   --  @field Fine_Envelope Envelopes are sent in smaller steps.
   type Setting is record
      Bands          : Resolution := 1;
      Gain           : Natural range 0 .. 7 := 0;
      Shaping        : Shaping_Tool := No_Shaping;
      Filter         : Natural range 0 .. 2 := 0;
      Detailed       : Boolean := False;
      Phases         : Boolean := False;
      Phase_Bands    : Natural range 0 .. 28 := 0;
      Residual       : Boolean := False;
      Residual_Bands : Natural range 0 .. 28 := 0;
      Rotated        : Boolean := False;
      Fine_Envelope  : Boolean := False;
   end record;

   --  Read the setting of an element, whose second channel is coded when Residual is set.
   procedure Read_Setting
     (Bits     : in out USAC_Bits.Reader;
      Data     : Byte_Array;
      Residual : Boolean;
      Item     : out Setting;
      Valid    : out Boolean);

   Max_Slots : constant := 64;
   subtype Slot_Index is Natural range 0 .. Max_Slots - 1;

   --  A frame has up to eight sets of parameters; one more holds the last of them to the end of the frame.
   Max_Sets : constant := 9;
   subtype Set_Index is Positive range 1 .. Max_Sets;

   --  The numbers of steps, from which the tables give the values.
   type Step_List is array (Parameter_Band) of Integer range -64 .. 64;
   type Step_Lists is array (Quantity) of Step_List;
   type Flag_List is array (Parameter_Band) of Boolean;

   --  One set.
   --  @field Slot The last slot it is for.
   --  @field Steps The levels, coherences and phases, in the finest steps.
   --  @field Coarse_Phases The phases were sent in coarse steps.
   --  @field Slowed The bands whose changes are smoothed, over Time slots.
   type Parameter_Set is record
      Slot          : Slot_Index := 0;
      Steps         : Step_Lists := [others => [others => 0]];
      Coarse_Phases : Boolean := False;
      Slowed        : Flag_List := [others => False];
      Time          : Positive := 256;
   end record;
   type Set_List is array (Set_Index) of Parameter_Set;

   type Channel_Flags is array (1 .. 2) of Boolean;
   type Envelope is array (Slot_Index) of Natural range 0 .. 15;
   type Envelopes is array (1 .. 2) of Envelope;
   type Slot_Flags is array (Slot_Index) of Boolean;
   type Turn_List is array (Slot_Index) of Natural range 0 .. 7;

   --  A frame.
   --  @field Turned Phases were sent.
   --  @field Smooth_Phases They are smoothed.
   --  @field Shaped The channels the shaping is for.
   --  @field Curves The envelopes, for those with Sent_Envelopes.
   --  @field Transients The slots whose sound goes past the filters, turned by an eighth of a circle times Turns.
   type Frame is record
      Count         : Set_Index := 1;
      Sets          : Set_List;
      Turned        : Boolean := False;
      Smooth_Phases : Boolean := False;
      Shaped        : Channel_Flags := [others => False];
      Curves        : Envelopes := [others => [others => 0]];
      Transients    : Slot_Flags := [others => False];
      Turns         : Turn_List := [others => 0];
   end record;

   --  What is kept for the next frame.
   type History is private;

   --  Read the parameters of a frame of Slots slots. When they are not Valid, Item says to go on as before.
   procedure Read
     (Past        : in out History;
      Bits        : in out USAC_Bits.Reader;
      Data        : Byte_Array;
      Using       : Setting;
      Slots       : Positive;
      Independent : Boolean;
      Item        : out Frame;
      Valid       : out Boolean)
     with Pre => Slots in 32 | 64;

private

   type Coarse_Flags is array (Quantity) of Boolean;
   type Coarse_List is array (Set_Index) of Boolean;

   --  @field Steps The last values, in the steps they were sent in.
   --  @field Coarse Whether these were coarse.
   --  @field Sent_Coarse Whether the first, second and so on list of phases that a frame sent was coarse. The decoders
   --  that define the smoothing of phases take these for the sets, also when fewer were sent.
   type History is record
      Steps       : Step_Lists := [others => [others => 0]];
      Coarse      : Coarse_Flags := [others => False];
      Sent_Coarse : Coarse_List := [others => False];
      Slowed      : Flag_List := [others => False];
      Time        : Positive := 256;
   end record;

end Audiolib.Internal.USAC_Stereo_Parameters;
