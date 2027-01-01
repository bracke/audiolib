with Audiolib.Internal.Sound_Sinks;
with Audiolib.Internal.WMA_Frames;
with Audiolib.Internal.WMA_Sound;
with Interfaces;

--  Windows Media Audio Lossless. A tile is a stretch of a frame that holds the errors of a prediction: up to eight
--  adaptive filters in a row for every channel, one across the channels, the difference of a pair of channels, and a
--  short fixed filter. All of them learn from the samples decoded, so decoding starts at a tile that sets them up anew.
--  The format has no published specification (docs/STANDARDS.md).
package Audiolib.Internal.WMA_Lossless is

   type Lossless_Core is new WMA_Frames.Frame_Core with private;

   overriding procedure Configure
     (Item   : in out Lossless_Core;
      Stream : WMA_Sound.Format;
      Fault  : out WMA_Sound.Problem);

   overriding procedure Decode_Frame
     (Item  : in out Lossless_Core;
      From  : in out WMA_Frames.Reader;
      Data  : Byte_Array;
      Start : Long_Long_Integer;
      Into  : in out Sound_Sinks.Sink;
      More  : out Boolean;
      Fault : in out WMA_Sound.Problem);

   overriding procedure Decode
     (Item   : in out Lossless_Core;
      Packet : Byte_Array;
      Into   : in out Sound_Sinks.Sink;
      Where  : out WMA_Sound.Place;
      Fault  : out WMA_Sound.Problem);

   overriding procedure Drain (Item : in out Lossless_Core; Into : in out Sound_Sinks.Sink);

   overriding procedure Reset (Item : in out Lossless_Core);

private

   use Audiolib.Internal.WMA_Frames;
   use Interfaces;

   Max_Frame : constant := 2 ** 14;
   Max_Order : constant := 256;

   type Sample_List is array (Natural range <>) of Integer_32;
   type Weight_List is array (Natural range <>) of Integer_16;
   type Tile_Samples is array (Channel) of Sample_List (0 .. Max_Frame - 1);

   --  A filter that learns: every sample moves the weights by the steps, up or down as the error says. The past and the
   --  steps are kept twice as long as the filter and filled from the end; Recent is where the last sample is.
   type Filter is record
      Order   : Positive range 1 .. Max_Order := 8;
      Scale   : Natural range 0 .. 15 := 0;
      Recent  : Natural range 0 .. Max_Order := 8;
      Weights : Weight_List (0 .. Max_Order - 1) := [others => 0];
      Past    : Sample_List (0 .. 2 * Max_Order - 1) := [others => 0];
      Steps   : Weight_List (0 .. 2 * Max_Order - 1) := [others => 0];
   end record;

   type Filter_List is array (1 .. 8) of Filter;

   type Channel_State is record
      Filters : Filter_List;
      Count   : Natural range 0 .. 8 := 0;
      Fast    : Boolean := False;               --  the steps are doubled
      Mean    : Unsigned_32 := 0;               --  of the sizes of the errors, scaled
      Short   : Sample_List (0 .. 15) := [others => 0];  --  the last samples, the newest first
   end record;

   type Channel_States is array (Channel) of Channel_State;

   Max_Joint : constant := 32 * WMA_Frames.Max_Channels;

   type Joint_Weights is array (Channel) of Weight_List (0 .. Max_Joint - 1);
   type Pair_Weights is array (Channel, Channel) of Integer_16;

   type Lossless_Core is new WMA_Frames.Frame_Core with record
      Newer       : Boolean := False;           --  a flag of the stream that decides how steps are doubled
      Ready       : Boolean := False;           --  a tile has set the filters up
      Broken      : Boolean := False;           --  a frame of the packet could not be passed over
      Astray      : Boolean := False;           --  since then no packet had a time
      --  How the tiles are coded, said by the last one that set the filters up.
      Short_On    : Boolean := False;
      Pair_On     : Boolean := False;
      Joint_On    : Boolean := False;
      Mean_Shift  : Natural range 0 .. 7 := 0;
      Quantum     : Positive := 1;
      Short_Order : Positive range 1 .. 16 := 1;
      Short_Scale : Natural range 0 .. 15 := 0;
      Short_By    : Sample_List (0 .. 15) := [others => 0];
      Joint_Order : Positive range 1 .. 32 := 2;
      Joint_Scale : Natural range 0 .. 15 := 0;
      Joint_By    : Joint_Weights := [others => [others => 0]];
      Joint_Now   : Pair_Weights := [others => [others => 0]];
      Joint_Past  : Sample_List (0 .. 2 * Max_Joint - 1) := [others => 0];
      Joint_Steps : Weight_List (0 .. 2 * Max_Joint - 1) := [others => 0];
      Joint_Place : Natural range 0 .. Max_Joint := 0;
      States      : Channel_States;
      Tile        : Tile_Samples;               --  while a tile is decoded
      Whole       : Tile_Samples;               --  the frame
   end record;

end Audiolib.Internal.WMA_Lossless;
