with Audiolib.Internal.AAC_Extension_Bits;
with Audiolib.Internal.AAC_Filterbanks;

--  Parametric stereo (ISO/IEC 14496-3 subpart 8, 8.6.4): two channels made from one and a description of how they
--  differ in level, likeness and phase.
package Audiolib.Internal.AAC_Parametric_Stereo is

   --  The state of one stream.
   type State is limited private;

   procedure Reset (Item : in out State);

   --  Read the parameters of a frame of Slots slots. When they are damaged, the frame keeps the last ones.
   procedure Read
     (Item : in out State; From : in out AAC_Extension_Bits.Cursor; Data : Byte_Array; Slots : Positive)
     with Pre => Slots in 30 | 32;

   --  Whether parameters have been read since the start.
   function Active (Item : State) return Boolean;

   --  Make two channels from Left. Its bands from Top on are empty.
   procedure Apply
     (Item  : in out State;
      Slots : Positive;
      Top   : Natural;
      Left  : in out AAC_Filterbanks.Spectrum;
      Right : out AAC_Filterbanks.Spectrum)
     with Pre => Slots in 30 | 32 and then Top <= 64;

private

   use AAC_Filterbanks;

   --  Up to four sets of parameters a frame, and one more that holds the last to the end.
   Max_Sets : constant := 5;
   subtype Parameter_Band is Natural range 0 .. 33;
   type Parameters is array (Parameter_Band) of Integer range -15 .. 15;
   type Parameter_Sets is array (1 .. Max_Sets) of Parameters;
   type Set_Ends is array (0 .. Max_Sets) of Integer range 0 .. 32;

   --  How the two inputs, the signal and its decorrelated copy, go into the two outputs.
   type Mix is record
      Left_Signal, Right_Signal, Left_Copy, Right_Copy : Complex;
   end record;
   type Mix_List is array (Parameter_Band) of Mix;

   --  Phases of the two frames before, in eighths of a turn.
   subtype Eighth is Integer range 0 .. 7;
   type Phase_Memory is record
      Last, Older : Eighth := 0;
   end record;
   type Phase_Memories is array (Parameter_Band) of Phase_Memory;

   Max_Subbands : constant := 91;
   Max_Passed   : constant := 50;
   Max_Delay    : constant := 14;
   subtype Subband is Natural range 0 .. Max_Subbands - 1;
   type Delay_Line is array (Subband, 0 .. Max_Delay - 1) of Complex;
   Links      : constant := 3;
   Link_Delay : constant := 5;
   type Link_Memory is array (0 .. Max_Passed - 1, 1 .. Links, 0 .. Link_Delay - 1) of Complex;
   type Power_List is array (Parameter_Band) of Long_Float;
   type Split_Memory is array (0 .. 4, 0 .. Look_Ahead - 1) of Complex;

   type State is limited record
      Started      : Boolean := False;
      Has_Level    : Boolean := False;
      Has_Likeness : Boolean := False;
      Has_More     : Boolean := False;
      Has_Phase    : Boolean := False;
      Fine_Level   : Boolean := False;
      Second_Rule  : Boolean := False;            --  mixing procedure B
      Level_Count  : Natural range 0 .. 34 := 0;
      Like_Count   : Natural range 0 .. 34 := 0;
      Phase_Count  : Natural range 0 .. 17 := 0;
      Fresh        : Boolean := False;            --  sets were read for the next frame
      Sets         : Natural range 0 .. Max_Sets := 0;
      Ends         : Set_Ends := [others => 0];
      Levels       : Parameter_Sets := [others => [others => 0]];
      Likeness     : Parameter_Sets := [others => [others => 0]];
      Phases       : Parameter_Sets := [others => [others => 0]];
      Overalls     : Parameter_Sets := [others => [others => 0]];
      Many_Bands   : Boolean := False;            --  34 parameter bands and not 20
      Were_Many    : Boolean := False;
      Mixes        : Mix_List;
      Phase_Past   : Phase_Memories;
      Overall_Past : Phase_Memories;
      Split_Past   : Split_Memory;
      Delayed      : Delay_Line;
      Passed       : Link_Memory;
      Peak         : Power_List := [others => 0.0];
      Smooth       : Power_List := [others => 0.0];
      Fall         : Power_List := [others => 0.0];
   end record;

   function Active (Item : State) return Boolean is (Item.Started);

end Audiolib.Internal.AAC_Parametric_Stereo;
