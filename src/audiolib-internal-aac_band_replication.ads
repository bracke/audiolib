with Audiolib.Internal.AAC_Extension_Bits;
with Audiolib.Internal.AAC_Filterbanks;
with Audiolib.Internal.AAC_Parametric_Stereo;

--  Spectral band replication (ISO/IEC 14496-3 subpart 4, 4.6.18): the upper half of the spectrum made from copies of
--  the lower one, shaped by envelopes that come with each block. The output has twice the rate of the coded signal.
--  Without envelopes, the signal only gets the higher rate.
package Audiolib.Internal.AAC_Band_Replication is

   --  One channel element: a channel or a pair.
   type Element is limited private;

   --  Prepare for output of Rate samples a second, in frames of 30 (Compact) or 32 slots. With Halved, only every other
   --  sample will be used, so nothing is made above half of what the rate allows.
   procedure Start (Item : in out Element; Rate : Positive; Pair, Compact, Halved : Boolean);

   --  Forget the signal, but not how the bands are laid out: streams repeat that only now and then.
   procedure Reset (Item : in out Element);

   --  Read the payload for the next frame, without the four bits that say what it is. Damaged ones are left out.
   procedure Read (Item : in out Element; From : AAC_Extension_Bits.Cursor; Data : Byte_Array; Checked : Boolean);

   --  Whether a header has come that lays out the bands.
   function Laid_Out (Item : Element) return Boolean;

   --  Whether the payloads described two channels for one.
   function Has_Stereo (Item : Element) return Boolean;

   --  The samples of a frame, 1.0 being full scale: up to 1024 coded ones, and twice as many out.
   subtype Coded_Samples is AAC_Filterbanks.Real_Array (0 .. 1_023);
   subtype Full_Samples is AAC_Filterbanks.Real_Array (0 .. 2_047);

   --  Make a frame of a single channel.
   procedure Process (Item : in out Element; Coded : Coded_Samples; Samples : out Full_Samples);

   --  Make a frame of two channels from one, which are the same unless there is a description.
   procedure Process_Stereo (Item : in out Element; Coded : Coded_Samples; Left, Right : out Full_Samples);

   --  Make a frame of a pair.
   procedure Process_Pair
     (Item : in out Element; Coded_Left, Coded_Right : Coded_Samples; Left, Right : out Full_Samples);

private

   use AAC_Filterbanks;

   --  The bands of the output, 0 .. 63; 64 is the end of the last.
   subtype Band_Border is Natural range 0 .. Bands;
   subtype Band is Band_Border range 0 .. Bands - 1;
   Max_Steps : constant := 48;
   type Border_List is array (0 .. Max_Steps) of Band_Border;

   Max_Patches : constant := 6;
   type Patch_List is array (1 .. Max_Patches) of Band_Border;

   --  How the bands are laid out.
   --  @field First The first band made, and Width how many there are.
   --  @field Lowest The first band that may be made; those below are copied from.
   --  @field Fine, Coarse, Floors, Limits The borders of the groups of bands that share a level (finely or coarsely
   --  resolved), a noise floor, or a limit of the gain.
   --  @field Patches The pieces copied: how many bands from which one on.
   type Layout is record
      First        : Band_Border := 32;
      Width        : Band_Border := 0;
      Lowest       : Band_Border := 32;
      Fine         : Border_List := [others => 0];
      Fine_Count   : Natural range 0 .. Max_Steps := 0;
      Coarse       : Border_List := [others => 0];
      Coarse_Count : Natural range 0 .. Max_Steps := 0;
      Floors       : Border_List := [others => 0];
      Floor_Count  : Natural range 0 .. 5 := 0;
      Limits       : Border_List := [others => 0];
      Limit_Count  : Natural range 0 .. Max_Steps := 0;
      Patches      : Natural range 0 .. Max_Patches := 0;
      Patch_Size   : Patch_List := [others => 0];
      Patch_From   : Patch_List := [others => 0];
   end record;

   --  What the header of a payload says.
   type Header is record
      Coarse_Levels : Boolean := False;
      Start_Code    : Natural range 0 .. 15 := 0;
      Stop_Code     : Natural range 0 .. 15 := 0;
      Skipped       : Natural range 0 .. 7 := 0;
      Scale         : Natural range 0 .. 3 := 2;
      Altered       : Boolean := True;
      Floor_Density : Natural range 0 .. 3 := 2;
      Limit_Density : Natural range 0 .. 3 := 2;
      Limit_Gain    : Natural range 0 .. 3 := 2;
      Each_Band     : Boolean := True;
      Sudden        : Boolean := True;
   end record;

   Max_Envelopes : constant := 5;
   Max_Floors    : constant := 5;
   subtype Envelope_Index is Natural range 0 .. Max_Envelopes;
   type Flag_List is array (Envelope_Index) of Boolean;
   type Time_List is array (Envelope_Index) of Natural range 0 .. 19;
   type Level_Table is array (Envelope_Index, 0 .. Max_Steps - 1) of Natural range 0 .. 127;
   type Floor_Table is array (0 .. 2, 0 .. Max_Floors - 1) of Natural range 0 .. 31;
   type Filter_List is array (0 .. Max_Floors - 1) of Natural range 0 .. 3;
   type Chirp_List is array (0 .. Max_Floors - 1) of Long_Float;
   type Band_Flags is array (Band) of Boolean;
   type Band_Values is array (Band) of Long_Float;

   --  The levels of the four slots before, which soften steps.
   type Past_Values is array (1 .. 4) of Band_Values;

   --  Slots and bands. Two slots of the frame before come first, or eight of the signal copied from.
   Lead : constant := 2;
   type Low_Spectrum is array (0 .. Max_Slots + 7, 0 .. Low_Bands - 1) of Complex;
   type Tail_Spectrum is array (0 .. Look_Ahead - 1, Band) of Complex;

   --  One channel. Index 0 of the envelope and floor lists is the last of the frame before.
   --  @field Onset The envelope that starts with a sudden rise, or -1.
   --  @field Rise_At_Start Whether the frame before ended with one.
   type Channel_State is record
      Envelopes     : Natural range 0 .. Max_Envelopes := 0;
      Floor_Sets    : Natural range 0 .. 2 := 0;
      Times         : Time_List := [others => 0];
      Floor_Time    : Natural range 0 .. 19 := 0;    --  where the second set of floors starts
      Fine          : Flag_List := [others => False];
      Coarse_Levels : Boolean := False;
      Onset         : Integer range -1 .. Max_Envelopes + 1 := -1;
      Rise_At_Start : Boolean := False;
      Level_In_Time : Flag_List := [others => False];
      Floor_In_Time : Flag_List := [others => False];
      Filters       : Filter_List := [others => 0];
      Old_Filters   : Filter_List := [others => 0];
      Chirps        : Chirp_List := [others => 0.0];
      Levels        : Level_Table := [others => [others => 0]];
      Floors        : Floor_Table := [others => [others => 0]];
      Tones         : Band_Flags := [others => False];
      Old_Tones     : Band_Flags := [others => False];
      Noise_Place   : Natural range 0 .. 511 := 0;
      Tone_Phase    : Natural range 0 .. 3 := 0;
      Past_Gains    : Past_Values := [others => [others => 0.0]];
      Past_Noise    : Past_Values := [others => [others => 0.0]];
      Low           : Low_Spectrum;
      Tail          : Tail_Spectrum;
      Tail_Slots    : Natural range 0 .. Look_Ahead := 0;
      Splitting     : Splitter;
      Joining       : Joiner;
   end record;

   type Channel_States is array (1 .. 2) of Channel_State;

   --  @field Active Whether there are envelopes to work with.
   --  @field Fresh Whether a payload for the next frame has been read.
   --  @field Renewed Whether the layout changed since the last frame.
   type Element is limited record
      Rate      : Positive := 48_000;
      Slots     : Positive range 30 .. 32 := 32;
      Halved    : Boolean := False;
      Count     : Positive range 1 .. 2 := 1;
      Active    : Boolean := False;
      Fresh     : Boolean := False;
      Renewed   : Boolean := False;
      Coupled   : Boolean := False;
      Head      : Header;
      Known     : Boolean := False;          --  Head has been read
      Bands_Now : Layout;
      Old_First : Band_Border := 32;
      Old_Width : Band_Border := 0;
      Channels  : Channel_States;
      Stereo    : AAC_Parametric_Stereo.State;
      Described : Boolean := False;
   end record;

   function Laid_Out (Item : Element) return Boolean is (Item.Known);
   function Has_Stereo (Item : Element) return Boolean is (Item.Described);

end Audiolib.Internal.AAC_Band_Replication;
