with Ada.Containers.Indefinite_Vectors;
with Ada.Strings.Unbounded;
with Interfaces;

package Audiolib.Descriptions is

   --  @summary
   --  What a stream holds: codec, rate, channels and their positions, sample form, length and tags.
   --  @description
   --  A Description is filled when a reader opens a stream or a decoder is configured. Channels are
   --  delivered in the order the stream stores them; Positions says which loudspeaker each one feeds, as the
   --  format defines it (the WAVE channel mask, the FLAC channel assignment, the Vorbis channel order).
   --  Tags are bounded copies of the stream's text metadata (Max_Tags, Max_Tag_Bytes), validated as UTF-8.

   --  The form of decoded samples.
   --  @enum Integer_Samples Signed integers with Bits_Per_Sample significant bits (PCM, FLAC).
   --  @enum Float_Samples Floating point in the nominal range -1.0 .. 1.0 (float PCM, Vorbis, Opus).
   type Sample_Kind is (Integer_Samples, Float_Samples);

   --  A loudspeaker position. The first eighteen follow the WAVE channel mask bits in order.
   --  @enum Front_Left Front left.
   --  @enum Front_Right Front right.
   --  @enum Front_Center Front centre.
   --  @enum Low_Frequency Low-frequency effects.
   --  @enum Back_Left Back (rear) left.
   --  @enum Back_Right Back (rear) right.
   --  @enum Front_Left_Of_Center Front left of centre.
   --  @enum Front_Right_Of_Center Front right of centre.
   --  @enum Back_Center Back centre.
   --  @enum Side_Left Side left.
   --  @enum Side_Right Side right.
   --  @enum Top_Center Top centre.
   --  @enum Top_Front_Left Top front left.
   --  @enum Top_Front_Center Top front centre.
   --  @enum Top_Front_Right Top front right.
   --  @enum Top_Back_Left Top back left.
   --  @enum Top_Back_Center Top back centre.
   --  @enum Top_Back_Right Top back right.
   --  @enum Low_Frequency_2 The second low-frequency channel, where there are two.
   --  @enum Front_Wide_Left Front left, further out than Front_Left.
   --  @enum Front_Wide_Right Front right, further out than Front_Right.
   --  @enum Surround_Direct_Left Left, a surround loudspeaker that is heard directly.
   --  @enum Surround_Direct_Right Right, a surround loudspeaker that is heard directly.
   --  @enum Top_Side_Left Top side left.
   --  @enum Top_Side_Right Top side right.
   --  @enum Bottom_Front_Left Bottom front left.
   --  @enum Bottom_Front_Center Bottom front centre.
   --  @enum Bottom_Front_Right Bottom front right.
   --  @enum Mono A single channel meant for every loudspeaker.
   --  @enum Unassigned A channel without a defined position.
   type Speaker_Position is
     (Front_Left, Front_Right, Front_Center, Low_Frequency, Back_Left, Back_Right, Front_Left_Of_Center,
      Front_Right_Of_Center, Back_Center, Side_Left, Side_Right, Top_Center, Top_Front_Left, Top_Front_Center,
      Top_Front_Right, Top_Back_Left, Top_Back_Center, Top_Back_Right, Low_Frequency_2, Front_Wide_Left,
      Front_Wide_Right, Surround_Direct_Left, Surround_Direct_Right, Top_Side_Left, Top_Side_Right,
      Bottom_Front_Left, Bottom_Front_Center, Bottom_Front_Right, Mono, Unassigned);

   --  The positions of the channels, Positions (1 .. Channels).
   type Position_Array is array (Channel_Index) of Speaker_Position;

   --  One tag: a field name and its value, both UTF-8.
   --  @field Name_Length The length of the name within Text.
   --  @field Text_Length The length of the name and value together.
   --  @field Text The name followed by the value.
   type Tag (Name_Length : Natural; Text_Length : Natural) is record
      Text : String (1 .. Text_Length);
   end record;

   --  The name of a tag (as stored: Vorbis comment names compare case-insensitively).
   --  @param Item The tag.
   --  @return The field name.
   function Name (Item : Tag) return String is (Item.Text (1 .. Item.Name_Length));

   --  The value of a tag.
   --  @param Item The tag.
   --  @return The value.
   function Value (Item : Tag) return String is (Item.Text (Item.Name_Length + 1 .. Item.Text_Length));

   --  A tag built from a name and a value.
   --  @param Name The field name.
   --  @param Value The value.
   --  @return The tag.
   function Make_Tag (Name : String; Value : String) return Tag;

   --  The tags of a stream.
   package Tag_Vectors is new Ada.Containers.Indefinite_Vectors (Positive, Tag);

   --  The description of one stream.
   --  @field Container The container it was read from (Unknown_Container for a packet decoder).
   --  @field Codec The codec.
   --  @field Sample_Rate Frames per second.
   --  @field Channels The channel count.
   --  @field Positions The position of each channel.
   --  @field Channel_Mask_Known Whether the stream stated a WAVE channel mask.
   --  @field Channel_Mask The WAVE channel mask when Channel_Mask_Known.
   --  @field Kind The form of decoded samples.
   --  @field Bits_Per_Sample The significant bits of integer samples, or the stored float width (32 or 64);
   --  0 for Vorbis and Opus.
   --  @field Total_Known Whether Total_Frames is known.
   --  @field Total_Frames The length of the stream in frames when Total_Known.
   --  @field Seekable Whether Seek is available.
   --  @field Signature_Known Whether the stream carries a signature of its decoded samples (FLAC MD5).
   --  @field Vendor The encoder's vendor string (Vorbis comment header, FLAC Vorbis comment block), or empty.
   --  @field Tags The bounded tags.
   type Description is record
      Container          : Container_Kind := Unknown_Container;
      Codec              : Codec_Id := Unknown_Codec;
      Sample_Rate        : Natural := 0;
      Channels           : Channel_Count := 0;
      Positions          : Position_Array := [others => Unassigned];
      Channel_Mask_Known : Boolean := False;
      Channel_Mask       : Interfaces.Unsigned_32 := 0;
      Kind               : Sample_Kind := Integer_Samples;
      Bits_Per_Sample    : Natural := 0;
      Total_Known        : Boolean := False;
      Total_Frames       : Frame_Count := 0;
      Seekable           : Boolean := False;
      Signature_Known    : Boolean := False;
      Vendor             : Ada.Strings.Unbounded.Unbounded_String;
      Tags               : Tag_Vectors.Vector;
   end record;

   --  The positions a WAVE channel mask assigns: the set bits in increasing order, then Unassigned for
   --  channels beyond them. A mask of zero leaves every channel Unassigned.
   --  @param Mask The channel mask.
   --  @param Channels The channel count.
   --  @return The positions.
   function Positions_Of_Mask (Mask : Interfaces.Unsigned_32; Channels : Channel_Count) return Position_Array;

   --  The positions WAVE assumes without a channel mask: Mono for one channel, Front_Left and Front_Right
   --  for two, Unassigned otherwise.
   --  @param Channels The channel count.
   --  @return The positions.
   function Default_Positions (Channels : Channel_Count) return Position_Array;

end Audiolib.Descriptions;
