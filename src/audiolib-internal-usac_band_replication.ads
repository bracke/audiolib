with Audiolib.Internal.AAC_Band_Layouts;
with Audiolib.Internal.AAC_Filterbanks;
with Audiolib.Internal.USAC_Bits;
with Audiolib.Internal.USAC_Transposer;

--  The band replication of Unified Speech and Audio Coding (ISO/IEC 23003-3, 7.5): the bands above the coded ones are
--  copied or stretched from them and given their levels, for output at two, two and two thirds, or four times the coded
--  rate. Beyond what AAC has, the levels can follow the coded signal within an envelope or be predicted from it.
package Audiolib.Internal.USAC_Band_Replication is

   use AAC_Band_Layouts;

   --  What the configuration says of an element.
   --  @field Harmonic Bands can be stretched instead of copied.
   --  @field Temporal Levels can follow the coded signal within an envelope.
   --  @field Predicted Envelopes can be predicted.
   --  @field Default The header that a frame can refer to.
   type Setting is record
      Harmonic  : Boolean := False;
      Temporal  : Boolean := False;
      Predicted : Boolean := False;
      Default   : Header;
   end record;

   --  Read the setting of an element.
   procedure Read_Setting (Bits : in out USAC_Bits.Reader; Data : Byte_Array; Item : out Setting);

   subtype Band_Rows is USAC_Transposer.Full_Rows;
   Max_Slots : constant := USAC_Transposer.Max_Slots;

   --  An element of one or two channels.
   type Element is limited private;

   --  Prepare for output of Rate samples a second. Width is the number of coded bands: 32, 24 or 16, from which the
   --  ratio follows. With Joint, one channel is made into two afterwards, whose filter delays the lowest bands.
   procedure Start
     (Item  : in out Element;
      Rate  : Positive;
      Width : AAC_Filterbanks.Split_Width;
      Pair  : Boolean;
      Joint : Boolean;
      Using : Setting);

   --  Forget the frames before.
   procedure Reset (Item : in out Element);

   --  The slots in a frame.
   function Slots (Item : Element) return Positive;

   --  Read the payload of a frame. When it is not Valid the frame goes on with the last levels, if there are any.
   procedure Read
     (Item        : in out Element;
      Bits        : in out USAC_Bits.Reader;
      Data        : Byte_Array;
      Independent : Boolean;
      Valid       : out Boolean);

   --  Make the spectrum of a frame for a channel out of its coded samples.
   procedure Make
     (Item    : in out Element;
      Channel : Positive;
      Coded   : AAC_Filterbanks.Real_Array;
      Output  : out Band_Rows)
     with Pre => Channel <= 2 and then Output'First = 0 and then Output'Length = Slots (Item);

   --  The same out of the bands themselves, which come after the time that the lag here takes.
   procedure Make (Item : in out Element; Channel : Positive; Coded : Band_Rows; Output : out Band_Rows)
     with Pre => Channel <= 2 and then Output'First = 0 and then Output'Length = Slots (Item)
                 and then Coded'First = 0 and then Coded'Length = Slots (Item);

   --  Only delay the bands of a second channel as those of the first are.
   procedure Pass (Item : in out Element; Coded : AAC_Filterbanks.Real_Array; Output : out Band_Rows)
     with Pre => Output'First = 0 and then Output'Length = Slots (Item);

   --  End the frame, after all its channels are made.
   procedure Finish (Item : in out Element);

private

   use AAC_Filterbanks;

   Steps         : constant := 16;                 --  a frame has 16 steps of two or four slots
   Max_Envelopes : constant := 8;
   subtype Envelope_Index is Natural range 0 .. Max_Envelopes;
   subtype Step_Index is Natural range 0 .. Steps + 4;
   type Flag_List is array (Envelope_Index) of Boolean;
   type Time_List is array (Envelope_Index) of Step_Index;
   type Gamma_List is array (Envelope_Index) of Natural range 0 .. 3;
   --  Coded levels and floors. Differences can take them beyond what one can be coded as.
   subtype Level is Integer range -128 .. 255;
   type Level_Table is array (Envelope_Index, 0 .. Max_Steps - 1) of Level;
   type Floor_Table is array (0 .. 2, 0 .. Max_Floors - 1) of Level;
   type Filter_List is array (0 .. Max_Floors - 1) of Natural range 0 .. 3;
   type Chirp_List is array (0 .. Max_Floors - 1) of Long_Float;
   type Band_Flags is array (Band) of Boolean;
   type Band_Values is array (Band) of Long_Float;
   type Past_Values is array (1 .. 4) of Band_Values;
   type Shape_List is array (0 .. Steps - 1) of Natural range 0 .. 127;

   --  Two slots of the frame before come first in the buffers.
   Lead       : constant := 2;
   Max_Lag    : constant := 12;
   Max_Buffer : constant := Lead + Max_Lag + 2 * Max_Slots;
   subtype Low_Buffer is USAC_Transposer.Low_Rows (0 .. Max_Buffer - 1, 0 .. Low_Bands - 1);
   subtype High_Buffer is Band_Rows (0 .. Lead + Max_Lag + Max_Slots - 1);
   Max_Tail   : constant := 16;
   subtype Tail_Buffer is Band_Rows (0 .. Max_Tail - 1);
   subtype Work_Buffer is Band_Rows (0 .. Max_Slots + Max_Tail - 1);

   --  The energies of the three groups of bands that envelopes are predicted from, in dB, for the 15 steps before too.
   type Energy_List is array (0 .. 2) of Long_Float;
   type Energy_History is array (0 .. 2 * Steps - 2) of Energy_List;

   --  One channel. Index 0 of the envelope and floor lists is the last of the frame before.
   --  @field Onset The envelope that starts with a sudden rise, or -1.
   --  @field Rise_At_Start Whether the frame before ended with one.
   --  @field Predicted Whether the envelope is predicted, and Was_Predicted whether that of the frame before was.
   --  @field Started Whether there was a frame before.
   --  @field Tone_Step The step at which new tones start in a predicted envelope.
   --  @field Held_Steps How many steps at the start still have the tones of the frame before, and Held_From when new
   --  ones of these start; Next_Steps and Next_From are the same for the next frame.
   --  @field Tail What was made beyond the end of the frame before.
   type Channel_State is record
      Envelopes     : Envelope_Index := 0;
      Floor_Sets    : Natural range 0 .. 2 := 0;
      Times         : Time_List := [others => 0];
      Floor_Time    : Step_Index := 0;
      Fine          : Flag_List := [others => False];
      Coarse_Levels : Boolean := False;
      Onset         : Integer range -1 .. Max_Envelopes + 1 := -1;
      Rise_At_Start : Boolean := False;
      Level_In_Time : Flag_List := [others => False];
      Floor_In_Time : Flag_List := [others => False];
      Gammas        : Gamma_List := [others => 0];
      Filters       : Filter_List := [others => 0];
      Old_Filters   : Filter_List := [others => 0];
      Chirps        : Chirp_List := [others => 0.0];
      Levels        : Level_Table := [others => [others => 0]];
      Floors        : Floor_Table := [others => [others => 0]];
      Tones         : Band_Flags := [others => False];
      Old_Tones     : Band_Flags := [others => False];
      Older_Tones   : Band_Flags := [others => False];
      Noise_Place   : Natural range 0 .. 511 := 0;
      Tone_Phase    : Natural range 0 .. 3 := 0;
      Past_Gains    : Past_Values := [others => [others => 0.0]];
      Past_Noise    : Past_Values := [others => [others => 0.0]];
      Predicted     : Boolean := False;
      Was_Predicted : Boolean := False;
      Started       : Boolean := False;
      Slow_Mean     : Boolean := True;
      Shapes        : Shape_List := [others => 0];
      Last_Shape    : Natural range 0 .. 127 := 0;
      Energies      : Energy_History := [others => [others => 0.0]];
      Tone_Step     : Natural range 0 .. 31 := 0;
      Held_Steps    : Step_Index := 0;
      Held_From     : Natural range 0 .. 31 := 0;
      Next_Steps    : Step_Index := 0;
      Next_From     : Natural range 0 .. 31 := 0;
      Stretched     : Boolean := False;                 --  made by the transposer, not copied
      Pitch         : Natural range 0 .. 127 := 0;
      Low           : Low_Buffer;
      High          : High_Buffer := [others => [others => (0.0, 0.0)]];
      Tail          : Tail_Buffer := [others => [others => (0.0, 0.0)]];
      Transposer    : USAC_Transposer.State;
      Splitting     : Splitter;
   end record;
   type Channel_States is array (1 .. 2) of Channel_State;

   --  @field Per_Step The slots in a step.
   --  @field Lag The slots an envelope can reach beyond the frame, and Delayed those the transposer needs more.
   --  @field Extra The steps the last predicted envelope reaches beyond its frame.
   --  @field Known Whether Head has been read.
   --  @field Active Whether there are levels to work with.
   --  @field Fresh Whether a payload for the next frame has been read.
   --  @field Renewed Whether the layout changed since the last frame.
   type Element is limited record
      Rate            : Positive := 48_000;
      Width           : Split_Width := 32;
      Count           : Positive range 1 .. 2 := 1;
      Joint           : Boolean := False;
      Using           : Setting;
      Per_Step        : Positive range 2 .. 4 := 2;
      Lag             : Natural range 0 .. Max_Lag := 6;
      Delayed         : Natural range 0 .. Max_Slots := 0;
      Head            : Header;
      Flattened       : Boolean := False;
      Mode            : Natural range 0 .. 3 := 0;      --  how envelopes are predicted, or 0
      Extra           : Natural range 0 .. 4 := 0;
      Known           : Boolean := False;
      Active          : Boolean := False;
      Fresh           : Boolean := False;
      Renewed         : Boolean := False;
      Coupled         : Boolean := False;
      Bands_Now       : Layout;
      Stretched_Bands : Layout;                         --  the same, with the limits for stretched bands
      Old_First       : Band_Border := 32;
      Channels        : Channel_States;
   end record;

   function Slots (Item : Element) return Positive is (Steps * Item.Per_Step);

end Audiolib.Internal.USAC_Band_Replication;
