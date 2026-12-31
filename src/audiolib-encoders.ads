with Audiolib.Buffers;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Limits;
with Audiolib.PCM_Layouts;
private with Ada.Finalization;
private with Audiolib.Internal.Encoders;

package Audiolib.Encoders is

   --  @summary
   --  Encodes sound: buffers of samples in, packets out.
   --  @description
   --  An Encoder turns the samples a decoder or a program delivers into packets of PCM, FLAC, Apple Lossless, AAC-LC,
   --  Vorbis or Opus. Configure it, give it buffers of any length with Encode, then Finish: packets come as soon as
   --  they are complete, the last ones from Finish. Each packet stands for Packet_Frames sample frames, the last for
   --  fewer. Setup gives the configuration that a container stores for the stream; for FLAC, Setup followed by all
   --  packets is a FLAC file. PCM, FLAC and Apple Lossless come out of every decoder exactly as they went in; the
   --  others leave out what is heard least (Lossy tells which), and begin with Lead_In frames to be left out.
   --
   --  The channels are brought into the order that the codec prescribes when Settings.Positions names them.

   --  How much time to spend on small packets. The sound is the same.
   --  @enum Fast The least time.
   --  @enum Normal A good choice for most uses.
   --  @enum Best The smallest packets, for several times the time of Normal.
   type Effort_Level is (Fast, Normal, Best);

   --  The positions of channels nobody has described.
   Unknown_Positions : constant Descriptions.Position_Array := [others => Descriptions.Unassigned];

   --  What to encode.
   --  @field Codec PCM, FLAC, ALAC, AAC, Vorbis or Opus.
   --  @field Sample_Rate The sample rate; up to 1048575 for FLAC, one of the twelve rates from 8000 to 96000 for AAC,
   --  8000 to 192000 for Vorbis and Opus. Opus is always decoded at 48000: sound at another rate is converted to it
   --  first.
   --  @field Channels The channels; up to 8 for all but PCM.
   --  @field Positions The loudspeaker of each channel of the buffers, as descriptions have them. Without them the
   --  channels are taken to be in the codec's order.
   --  @field Bits The bits of a sample: 4 to 32 for FLAC, 16, 20, 24 or 32 for ALAC. For PCM the layout says it, and
   --  AAC, Vorbis and Opus take any samples, those beyond 16 times full scale as if they were there. What is not a
   --  number counts as 0.
   --  @field Layout How PCM samples are stored.
   --  @field Block_Frames The sample frames of a packet, 0 for the usual number: 4096, for AAC
   --  1024 and for Opus 960, which have no other. Vorbis chooses its own.
   --  @field Effort How much time to spend.
   --  @field Bit_Rate For AAC, Vorbis and Opus the bits a second that the packets have on average, 0 for a usual rate:
   --  64000 for each channel of AAC and Vorbis at 44100 Hz and more, 48000 of Opus (64000 with one channel). A rate
   --  that a codec cannot have becomes the nearest that it can. The other codecs take what the sound needs.
   type Settings is record
      Codec        : Codec_Id := Audiolib.FLAC;
      Sample_Rate  : Natural := 48_000;
      Channels     : Channel_Count := 2;
      Positions    : Descriptions.Position_Array := Unknown_Positions;
      Bits         : Natural := 16;
      Layout       : PCM_Layouts.Layout;
      Block_Frames : Natural := 0;
      Effort       : Effort_Level := Normal;
      Bit_Rate     : Natural := 0;
   end record;

   --  Whether a codec changes the sound.
   --  @param Codec The codec.
   --  @return True for AAC, Vorbis and Opus.
   function Lossy (Codec : Codec_Id) return Boolean is (Codec in Audiolib.AAC | Audiolib.Vorbis | Audiolib.Opus);

   --  Whether sound can be encoded with a codec.
   --  @param Codec The codec.
   --  @return True for PCM, FLAC, ALAC, AAC, Vorbis and Opus.
   function Can_Encode (Codec : Codec_Id) return Boolean is
     (Codec in Audiolib.PCM | Audiolib.FLAC | Audiolib.ALAC or else Lossy (Codec));

   --  An encoder of one stream.
   type Encoder is tagged limited private;

   --  Prepare for a stream; what was under way is dropped.
   --  @param Item The encoder.
   --  @param Want What to encode.
   --  @param Status Ok; Unsupported_Codec; Unsupported_Feature for a rate, a number of bits or a layout of
   --  loudspeakers that the codec has no form for; Invalid_Argument for a number without meaning; Over_Limit;
   --  Out_Of_Memory.
   --  @param Bounds The limits; those for channels, the rate, the frames of a block and memory apply.
   procedure Configure
     (Item   : in out Encoder;
      Want   : Settings;
      Status : out Status_Code;
      Bounds : Limits.Limits := Limits.Default);

   --  Encode samples.
   --  @param Item The encoder.
   --  @param Sound The samples: integers of the configured number of bits, or for floating point PCM either kind.
   --  @param Receive Gets each packet that is complete and the sample frames it stands for.
   --  @param Status Ok, Invalid_State without a configuration or after Finish, or Invalid_Argument for a buffer with
   --  other channels, or for the codecs that lose nothing another kind of samples or another number of bits.
   procedure Encode
     (Item    : in out Encoder;
      Sound   : Buffers.Buffer;
      Receive : not null access procedure (Packet : Byte_Array; Frames : Natural);
      Status  : out Status_Code);

   --  Encode the samples that are left. After it Setup is complete, and only Configure can follow.
   --  @param Item The encoder.
   --  @param Receive Gets the last packets, if there are any.
   --  @param Status Ok or Invalid_State.
   procedure Finish
     (Item    : in out Encoder;
      Receive : not null access procedure (Packet : Byte_Array; Frames : Natural);
      Status  : out Status_Code);

   --  The configuration for a container: "fLaC" with STREAMINFO for FLAC, 24 bytes for ALAC, an
   --  AudioSpecificConfig for AAC, the three headers of Vorbis as Matroska stores them, OpusHead for Opus, nothing
   --  for PCM.
   --  @param Item The encoder.
   --  @return The configuration, empty before Configure. After Finish it also has what only the whole stream tells:
   --  the length, the checksum and the sizes of packets. Its length does not change.
   function Setup (Item : Encoder) return Byte_Array;

   --  The sample frames each packet but the last stands for; those of Opus are counted at 48000 Hz.
   --  @param Item The encoder.
   --  @return The number, 0 before Configure. Packets of Vorbis differ: for them it is what the latest one gives when
   --  it is decoded.
   function Packet_Frames (Item : Encoder) return Natural;

   --  The sample frames that a decoder gives before the first one of the sound; containers can tell to leave them out.
   --  They are counted in the frames of the packets.
   --  @param Item The encoder.
   --  @return The number; 0 for codecs that lose nothing.
   function Lead_In (Item : Encoder) return Natural;

   --  The sample frames given so far.
   --  @param Item The encoder.
   --  @return The number.
   function Total_Frames (Item : Encoder) return Frame_Count;

   --  What the last failure was about.
   --  @param Item The encoder.
   --  @return The diagnostics.
   function Diagnostics (Item : Encoder) return Audiolib.Diagnostics.Diagnostic_List;

private

   --  For each channel of the codec the channel of the buffers.
   type Channel_Order is array (Channel_Index) of Channel_Index;

   type Rooms_Access is access Internal.Encoders.Channel_Rooms;

   type Encoder is new Ada.Finalization.Limited_Controlled with record
      Coder  : Internal.Encoders.Encoder_Access := null;
      Want   : Internal.Encoders.Plan;
      Order  : Channel_Order := [others => 1];
      Rooms  : Rooms_Access := null;
      Filled : Natural := 0;
      Total  : Frame_Count := 0;
      Told   : Frame_Count := 0;
      Float  : Boolean := False;
      Lossy  : Boolean := False;
      Ended : Boolean := False;
      Diags  : Audiolib.Diagnostics.Diagnostic_List;
   end record;

   --  Releases the storage of the encoder.
   --  @param Item The encoder being finalized.
   overriding procedure Finalize (Item : in out Encoder);

end Audiolib.Encoders;
