with Audiolib.Internal.AAC_Filterbanks;
with Audiolib.Internal.USAC_Band_Replication;
with Audiolib.Internal.USAC_Bits;
with Audiolib.Internal.USAC_Stereo_Parameters;
with Audiolib.Internal.USAC_Stereo_Tables;

--  The parametric stereo of Unified Speech and Audio Coding (ISO/IEC 23003-3, 7.11, and ISO/IEC 23003-1): two channels
--  are made of one, or of one and what it lacks in the lowest bands, with the levels, coherences and phases that are
--  sent for each band. What the channels do not have in common is made up by filtering the coded one.
package Audiolib.Internal.USAC_Stereo is

   subtype Setting is USAC_Stereo_Parameters.Setting;
   subtype Band_Rows is USAC_Band_Replication.Band_Rows;

   --  One pair of channels.
   type Element is limited private;

   --  Prepare for frames of Slots slots. Width is the number of coded bands.
   procedure Start
     (Item  : in out Element;
      Using : Setting;
      Slots : Positive;
      Width : AAC_Filterbanks.Split_Width)
     with Pre => Slots in 32 | 64;

   --  Forget the frames before.
   procedure Reset (Item : in out Element);

   --  Read the payload of a frame. When it is not Valid the frame goes on with the last parameters.
   procedure Read
     (Item        : in out Element;
      Bits        : in out USAC_Bits.Reader;
      Data        : Byte_Array;
      Independent : Boolean;
      Valid       : out Boolean);

   --  Make two channels of the bands of the coded one, and of those of the second coded one when there is a residual.
   --  The lowest three bands of these are six slots ahead.
   procedure Make (Item : in out Element; Coded, Second : Band_Rows; Left, Right : out Band_Rows);

   --  The same from samples, for bands that are replicated afterwards. The result is six slots late.
   procedure Make (Item : in out Element; Coded, Second : AAC_Filterbanks.Real_Array; Left, Right : out Band_Rows);

private

   use AAC_Filterbanks;
   use USAC_Stereo_Parameters;
   use USAC_Stereo_Tables;

   type Split_Row is array (Split_Band) of Complex;
   type Split_Rows is array (1 .. 2) of Split_Row;

   --  The last slots of the lowest three bands, latest last.
   Taps : constant := 13;
   type Low_Past is array (0 .. 2, 0 .. Taps - 1) of Complex;
   type Low_Pasts is array (1 .. 2) of Low_Past;

   --  How a parameter band is mixed.
   --  @field Input The part of the coded channel that is used, which rises when the decoder starts.
   --  @field Direct The weights of the coded channel in the two others.
   --  @field Made_Up The weights of the filtered one.
   --  @field Residual The weights of the second coded channel.
   type Weights is array (1 .. 2) of Complex;
   type Real_Weights is array (1 .. 2) of Long_Float;
   type Mixture is record
      Input    : Long_Float := 0.0;
      Direct   : Weights := [others => (0.0, 0.0)];
      Made_Up  : Real_Weights := [others => 0.0];
      Residual : Real_Weights := [others => 0.0];
   end record;
   type Mixture_List is array (Parameter_Band) of Mixture;
   type Angle_Pair is array (1 .. 2) of Float;
   type Angle_List is array (Parameter_Band) of Angle_Pair;

   --  The filters: a delay and an all-pass of up to ten steps.
   Max_Delay : constant := 11;
   Max_Order : constant := 10;
   type Delay_Line is array (0 .. Max_Delay - 1) of Complex;
   type Memory is array (0 .. Max_Order) of Complex;
   type Delay_Lines is array (Split_Band) of Delay_Line;
   type Memories is array (Split_Band) of Memory;
   type Band_Energies is array (Parameter_Band) of Long_Float;

   --  What the shaping by energies keeps: the energies, those of a while ago that they are compared with, and the last
   --  scales. Index 0 is for both channels together.
   type Energies is array (0 .. 2) of Long_Float;

   --  What the shaping by envelopes keeps of the coded channel (0) and the two others.
   Envelope_Bands : constant := 9;
   type Part_Energies is array (0 .. Envelope_Bands - 1) of Long_Float;
   type Envelope_State is record
      Parts : Part_Energies := [others => 0.0];
      Whole : Long_Float := 0.0;
      Mean  : Long_Float := 32_768.0 ** 2;
   end record;
   type Envelope_States is array (0 .. 2) of Envelope_State;

   --  The coded bands for Make from samples: those above the lowest three wait for six slots.
   Ahead : constant := 6;
   type Low_Slots is array (0 .. Ahead - 1) of Band_Row;
   type Waiting is array (1 .. 2) of Low_Slots;
   type Splitters is array (1 .. 2) of Splitter;

   type Element is limited record
      Using      : Setting;
      Slots      : Positive range 32 .. 64 := 32;
      Width      : Split_Width := 32;
      Past       : History;
      Now        : Frame;
      Last       : Mixture_List;
      Last_Turn  : Angle_List := [others => [others => 0.0]];
      Smooth     : Angle_List := [others => [others => 0.0]];
      Low        : Low_Pasts;
      Delays     : Delay_Lines;
      Filters    : Memories;
      Place      : Natural := 0;
      Direct     : Band_Energies := [others => 0.0];
      Reverb     : Band_Energies := [others => 0.0];
      Running    : Energies := [others => 0.0];
      Compared   : Energies := [others => 32_768.0 ** 2];
      Scales     : Energies := [others => 1.0];
      Since      : Natural := 0;
      Curves     : Envelope_States;
      Splitting  : Splitters;
      Held       : Waiting;
   end record;

end Audiolib.Internal.USAC_Stereo;
