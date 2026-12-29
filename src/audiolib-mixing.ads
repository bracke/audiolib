with Audiolib.Buffers;
with Audiolib.Descriptions;

package Audiolib.Mixing is

   --  @summary
   --  Mixing the channels of surround sound down to stereo or mono.
   --  @description
   --  The gains are those of Recommendation ITU-R BS.775-4, Annex 4, Table 2, for the five channels it covers: left,
   --  right, centre and two surround channels, which may be Side or Back ones. For other channels this package
   --  extends them:
   --
   --    front left or right, also of centre, wide or bottom ones     1 on their side
   --    side, back, direct surround and top ones, left or right      0.7071 on their side
   --    front centre, also top and bottom ones                       0.7071 on both sides
   --    back centre, top centre and top back centre                  0.5 on both sides
   --    low frequencies                                              left out, as BS.775 does
   --    a Mono channel                                               1 on both sides
   --    a channel without a position                                 0.7071 on both sides
   --
   --  A mono mix adds the two sides of the stereo one, each times 0.7071. When no channel has a position, up to eight
   --  channels are taken to be in the order of FLAC (RFC 9639 section 9.1.3).

   --  What to mix down to.
   --  @enum Mono One channel.
   --  @enum Stereo Left and right.
   type Mix_Target is (Mono, Stereo);

   --  How loud the mix is.
   --  @enum Safe All gains are divided by the largest sum of gains of a side when that is above 1: the mix of samples
   --  in the nominal range stays in it, and is quieter than the original.
   --  @enum Published The gains as listed: the mix may leave the nominal range, where integer samples are clamped.
   type Mix_Level is (Safe, Published);

   --  The gain of every channel, by row: a mono mix has the first row only.
   type Gain_Matrix is array (Channel_Index range 1 .. 2, Channel_Index) of Long_Float;

   --  A channel for every place.
   type Channel_Order is array (Channel_Index) of Channel_Index;

   --  The channels of a target.
   --  @param Target The target.
   --  @return 1 or 2.
   function Channels_Of (Target : Mix_Target) return Channel_Count is (if Target = Mono then 1 else 2);

   --  The gains for a layout.
   --  @param Positions The positions of the channels.
   --  @param Channels The number of channels.
   --  @param Target What to mix down to.
   --  @param Level How loud.
   --  @return The gains; 0 for channels that do not exist.
   function Gains
     (Positions : Descriptions.Position_Array;
      Channels  : Channel_Count;
      Target    : Mix_Target;
      Level     : Mix_Level := Safe) return Gain_Matrix;

   --  Mix a buffer down. Integer samples stay integers of the same bits, rounded to nearest; floats stay floats. Sound
   --  that has no more channels than the target is given as it is: no stereo is made from mono.
   --  @param From The sound.
   --  @param Positions The positions of its channels.
   --  @param Target What to mix down to.
   --  @param Level How loud.
   --  @param Into The mix, with 1 or 2 channels; another buffer than From.
   --  @param Status Ok, or Out_Of_Memory.
   procedure Mix_Down
     (From      : Buffers.Buffer;
      Positions : Descriptions.Position_Array;
      Target    : Mix_Target;
      Level     : Mix_Level;
      Into      : in out Buffers.Buffer;
      Status    : out Status_Code);

   --  Which channel to play first, second and so on for the order of the Speaker_Position values, which is that of a
   --  WAVE channel mask. Codecs store their channels in orders of their own; WAVE files want this one.
   --  Channels without a position follow the others, and equal positions keep their order.
   --  @param Positions The positions of the channels.
   --  @param Channels The number of channels.
   --  @return The channel for every place; beyond Channels each place itself.
   function Order (Positions : Descriptions.Position_Array; Channels : Channel_Count) return Channel_Order;

   --  Put channels in another order.
   --  @param From The sound.
   --  @param Places The channel for every place.
   --  @param Into The same samples in the new order; another buffer than From.
   --  @param Status Ok, Invalid_Argument when Places names a channel that does not exist, or Out_Of_Memory.
   procedure Arrange
     (From   : Buffers.Buffer;
      Places : Channel_Order;
      Into   : in out Buffers.Buffer;
      Status : out Status_Code);

   --  The channels a mix has: those of the target, but no more than the sound has.
   --  @param Channels The channels of the sound.
   --  @param Target What it is mixed down to.
   --  @return The channels Mix_Down gives.
   function Mixed_Channels (Channels : Channel_Count; Target : Mix_Target) return Channel_Count is
     (Channel_Count'Min (Channels, Channels_Of (Target)));

end Audiolib.Mixing;
