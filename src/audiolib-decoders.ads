with Ada.Containers.Indefinite_Holders;
with Ada.Streams;
with Audiolib.Buffers;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Limits;
with Audiolib.PCM_Layouts;
with Interfaces;
private with Ada.Finalization;
private with Audiolib.Internal.Codecs;

package Audiolib.Decoders is

   --  @summary
   --  Packet-level decoding of audio carried by other containers (Matroska, WebM, MP4, QuickTime, AVI).
   --  @description
   --  A demultiplexer such as videolib delivers an audio track as packets with a codec identifier and
   --  configuration bytes. From_Container turns those into a Configuration; a Decoder configured with it
   --  turns each packet into a buffer of decoded frames. Reset forgets the decoder's history after a seek.
   --
   --  Identifiers (Identifier is compared exactly):
   --  Matroska: A_PCM/INT/LIT, A_PCM/INT/BIG (8 bits unsigned, otherwise signed), A_PCM/FLOAT/IEEE (Bits 32
   --  or 64), A_MS/ACM (Private_Data is a WAVEFORMATEX).
   --  ISO BMFF and QuickTime sample entries: sowt (signed little-endian, 16 bits unless Bits says 8, 24 or
   --  32), twos (signed big-endian, 8 or 16 bits), raw (with its trailing space: 8-bit unsigned), in24,
   --  in32, fl32, fl64 (big-endian unless Private_Data is an "enda" payload whose 16-bit value is 1), lpcm
   --  (Private_Data is the 32-bit big-endian formatSpecificFlags of the version 2 sound description and Bits
   --  its constBitsPerChannel), ipcm and fpcm (Private_Data is the pcmC box payload).
   --  WAVEFORMATEX: Private_Data is a complete WAVEFORMATEX or WAVEFORMATEXTENSIBLE (an AVI "strf" chunk).
   --  Its MPEG audio, AC-3 and AAC formats make a Byte_Stream: a packet may hold parts of frames, or many. What is
   --  left over is kept for the next packet, and a damaged frame between good ones is silence (see Placement).
   --  FLAC: A_FLAC (Private_Data is the CodecPrivate: "fLaC" and the metadata blocks) and fLaC (Private_Data
   --  is the dfLa box payload: version 0, flags, the metadata blocks); every packet is one FLAC frame, and the
   --  rate, channels and bits come from STREAMINFO.
   --  Vorbis: A_VORBIS (Private_Data is the CodecPrivate: the identification, comment and setup headers in
   --  Xiph lacing); every packet is one Vorbis audio packet, the first after Configure or Reset only primes
   --  the overlap and gives no samples, and samples are Float_Samples.
   --  Opus: A_OPUS (Private_Data is the CodecPrivate: an OpusHead of RFC 7845 section 5.1, mapping families
   --  0, 1 and 255); every packet is one Opus packet of all the header's streams, decoded to Float_Samples at
   --  48 kHz with the header's output gain applied. Every decoded sample is returned: dropping the pre-skip
   --  (Matroska CodecDelay) and the end trimming (DiscardPadding) is the container's task.
   --  AAC: mp4a and A_AAC (Private_Data is an AudioSpecificConfig: the DecoderSpecificInfo of the "esds" box, or
   --  the CodecPrivate), and A_AAC/MPEG2/LC, A_AAC/MPEG4/LC and their like for MAIN and LTP (the same, or empty when
   --  Sample_Rate and Channels say everything); every packet is one raw data block, decoded to 1024 frames
   --  of Float_Samples, or 2048 with band replication (HE-AAC): the rate is then twice the coded one, and a single
   --  channel becomes two unless it is known that it has no parametric stereo. What the AudioSpecificConfig leaves
   --  unsaid comes from the identifier (A_AAC/MPEG4/LC/SBR), a Sample_Rate of twice the coded one, or Examine. The
   --  first block after Configure or Reset lacks its history and is faded in. Dropping the encoder's delay (an edit
   --  list, CodecDelay) is the container's task. Extended HE-AAC (object type 42) states everything itself: a packet
   --  gives 768 to 4096 frames, and decoding starts at certain packets only (Can_Start).
   --  Opus in ISO BMFF: Opus (Private_Data is the dOps box payload, version 0); packets as for A_OPUS.
   --  AC-3: ac-3 (Private_Data is the dac3 box payload), ec-3 (the dec3 payload), A_AC3 and A_EAC3; Private_Data may
   --  also be a first frame, or empty when Sample_Rate and Channels are given. Every packet is one or more access
   --  units, decoded to Float_Samples; the dynamic range words are applied.
   --  MPEG audio: A_MPEG/L1, A_MPEG/L2, A_MPEG/L3 and .mp3 (Private_Data is not used; Sample_Rate and Channels, 1 or 2,
   --  are needed). Every packet is one or more whole frames of any layer, decoded to Float_Samples. A Layer III frame
   --  whose data starts in a packet that was not given is silent.
   --  DTS: A_DTS, A_DTS/LOSSLESS, A_DTS/EXPRESS, dtsc, dtsh, dtsl and dtse; Private_Data should be a first frame, since
   --  only that tells whether the stream is lossless and which channels it has. It may be empty when Sample_Rate and
   --  Channels are given, those of the whole stream: the samples are floating-point numbers then, unless Examine learns
   --  more.
   --  TTA: A_TTA1 (no Private_Data; Sample_Rate, Channels and Bits are needed); a packet is one frame.
   --  Nothing says how long the last one is: it may give up to seven frames too many, which the container's times tell.
   --  WavPack: A_WAVPACK4 (Private_Data is not used; Sample_Rate and Channels are needed). A packet holds the blocks of
   --  one frame, with the short headers of Matroska or with whole ones; Examine tells integers from floating-point
   --  numbers and their bits.
   --  Speex: speex, and A_MS/ACM or WAVEFORMATEX with format tag A109; Private_Data may hold the header packet of Ogg,
   --  or nothing when Sample_Rate and Channels are given: the rate then tells the bands. Dropping the delay of encoder
   --  and decoder is the container's task.
   --  AMR: samr and sawb (Private_Data is not used; there is one channel, whatever the container says), and A_MS/ACM or
   --  WAVEFORMATEX with format tag 0057 (narrowband) or 0058 (wideband) and one to six channels. A packet holds frames
   --  with the byte that states their kind, as in files; it gives Integer_Samples of 16 bits at 8 or 16 kHz.
   --  TrueHD and MLP: A_TRUEHD, A_MLP and mlpa (Private_Data is the first packet, or anything else when Sample_Rate and
   --  Channels are given; Examine corrects these, which containers often state wrongly). A packet holds one or more
   --  access units and gives Integer_Samples of all channels. Decoding starts at a unit with a major sync, which there
   --  is at least every 128 units; up to it packets give silence.
   --  Flash: adpcm_swf (its ADPCM with codes of 2 to 5 bits; Sample_Rate and one or two Channels are needed) and
   --  nellymoser (Nellymoser Asao; Sample_Rate is needed, and there is one channel, whatever the container says). A
   --  packet is what follows the first byte of a sound tag in a Flash video file. The lines that Nellymoser leaves
   --  uncoded are noise of random signs, so that no two decoders give the same samples.
   --  Windows Media Audio: A_MS/ACM or WAVEFORMATEX with format tag 0160 or 0161 (versions 1 and 2), 0162 (Pro), 0163
   --  (Lossless) or 000A (Voice). Every packet has the size the WAVEFORMATEX gives; its last frame ends in the next
   --  packet, so that Last_Placement tells where the samples lie and Drain gives the last ones. Lossless gives
   --  Integer_Samples, the others Float_Samples.
   --  Other identifiers of known codecs (A_REAL/COOK and more) are recognised and reported with Unsupported_Codec until
   --  the codec is supported.

   --  Codec configuration bytes.
   package Byte_Holders is new Ada.Containers.Indefinite_Holders (Byte_Array, Ada.Streams."=");

   --  What a decoder is configured from.
   --  @field Codec The codec.
   --  @field Sample_Rate Frames per second.
   --  @field Channels The channel count.
   --  @field Layout The PCM sample layout (PCM only).
   --  @field Setup The codec configuration bytes (empty for PCM).
   --  @field Byte_Stream Whether packets are pieces of a stream, cut without regard to its frames (AVI, WAVE).
   --  @field Setup_Given Whether Setup came with the format of a Byte_Stream; AAC without ADTS headers is then one
   --  raw block in each packet.
   --  @field Flash Whether ADPCM is that of Flash.
   --  @field Mask_Known Whether Mask is known (from an extensible WAVEFORMATEX, or a WavPack block after
   --  Examine).
   --  @field Mask The channel mask of PCM and WavPack.
   type Configuration is record
      Codec       : Codec_Id := Unknown_Codec;
      Sample_Rate : Natural := 0;
      Channels    : Channel_Count := 0;
      Layout      : PCM_Layouts.Layout;
      Setup       : Byte_Holders.Holder;
      Byte_Stream : Boolean := False;
      Setup_Given : Boolean := False;
      Flash       : Boolean := False;
      Mask_Known  : Boolean := False;
      Mask        : Interfaces.Unsigned_32 := 0;
   end record;

   --  A configuration from a container's codec identifier and configuration bytes.
   --  @param Identifier The codec identifier (see the package description).
   --  @param Private_Data The configuration bytes (CodecPrivate, an extension atom, a WAVEFORMATEX).
   --  @param Sample_Rate The container's sample rate, or 0 when unknown.
   --  @param Channels The container's channel count, or 0 when unknown.
   --  @param Bits The container's bit depth, or 0 when unknown.
   --  @param Result The configuration; Codec names the recognised codec even when it is not supported.
   --  @param Diags Why the configuration failed, and warnings.
   --  @param Status Ok; Unsupported_Codec; Unsupported_Feature; Malformed (bad configuration bytes);
   --  Invalid_Argument (a required rate, channel count or bit depth is missing).
   procedure From_Container
     (Identifier   : String;
      Private_Data : Byte_Array;
      Sample_Rate  : Natural;
      Channels     : Natural;
      Bits         : Natural;
      Result       : out Configuration;
      Diags        : out Audiolib.Diagnostics.Diagnostic_List;
      Status       : out Status_Code);

   --  Learn from one of the first packets what the configuration leaves unsaid: whether AAC comes with spectral band
   --  replication, which mostly doubles the sample rate, and with parametric stereo, which makes two channels of one.
   --  Without this, a decoder plays such a stream at the coded rate, without its upper frequencies. WavPack tells here
   --  the kind and the bits of its samples, and DTS, TrueHD and MLP everything, when the packet starts with a frame.
   --  @param Config The configuration; its Sample_Rate, Channels and Setup may change.
   --  @param Packet The packet. A damaged one changes nothing.
   procedure Examine (Config : in out Configuration; Packet : Byte_Array);

   --  How far the decoded sound lags behind the times of its packets: the first so many sample frames after Configure
   --  belong before the time of the first packet. Containers leave this to the decoder. Spectral band replication
   --  (HE-AAC) has such a lag, 962 frames, or 481 at the coded rate, and Speex, whose filters take 40, 80 or 160.
   --  @param Config The configuration, after Examine.
   --  @return The sample frames.
   function Latency (Config : Configuration) return Natural;

   --  Whether decoding can start at a packet. In Extended HE-AAC most packets need the ones before them: after
   --  Configure or Reset, a decoder gives silence until one comes that does not. A container that seeks goes back to
   --  such a one, and a few further for the sound to settle. Every packet of other codecs gives True, whatever it is.
   --  @param Config The configuration.
   --  @param Packet The packet.
   --  @return Whether it needs no other before it.
   function Can_Start (Config : Configuration; Packet : Byte_Array) return Boolean;

   --  A packet decoder.
   type Decoder is tagged limited private;

   --  Configure the decoder; a configured decoder is reconfigured.
   --  @param Item The decoder.
   --  @param Config The configuration.
   --  @param Status Ok; Unsupported_Codec; Unsupported_Feature; Malformed; Over_Limit; Invalid_Argument.
   --  @param Bounds The limits.
   procedure Configure
     (Item   : in out Decoder;
      Config : Configuration;
      Status : out Status_Code;
      Bounds : Limits.Limits := Limits.Default);

   --  Whether the decoder is configured.
   --  @param Item The decoder.
   --  @return True after a successful Configure.
   function Is_Configured (Item : Decoder) return Boolean;

   --  The description of the configured stream.
   --  @param Item The decoder.
   --  @return The description.
   function Description (Item : Decoder) return Descriptions.Description;

   --  Decode one packet.
   --  @param Item The decoder.
   --  @param Packet The packet.
   --  @param Into The buffer, refilled with the decoded frames (possibly none).
   --  @param Status Ok; a damage status (Into empty); Over_Limit; Integrity_Error (Into holds the frames);
   --  Invalid_State when not configured.
   procedure Decode
     (Item   : in out Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Status : out Status_Code);

   --  After the last packet of a stream: decode what the decoder still holds back, and forget the history like Reset.
   --  Only Windows Media Audio has such a rest, up to two frames of it; its samples follow the previous ones.
   --  @param Item The decoder.
   --  @param Into The buffer, refilled with the frames (mostly none).
   --  @param Status Ok; Resource_Exhausted; Invalid_State when not configured.
   procedure Drain (Item : in out Decoder; Into : in out Buffers.Buffer; Status : out Status_Code);

   --  Forget the decoder's history, keeping its configuration.
   --  @param Item The decoder.
   procedure Reset (Item : in out Decoder);

   --  How many sample frames a packet of FLAC, Opus, Speex or Vorbis stands for, found without decoding it: what a
   --  container without the lengths of its packets, such as Ogg, needs for their times. For Vorbis it is half the
   --  length of the block: a packet gives the mean of its number and that of the packet before. For Speex it is what
   --  the header of the stream says; the last packet may give fewer.
   --  @param Item The decoder.
   --  @param Packet The packet.
   --  @return The number; 0 for another codec, for a packet that cannot be read and when not configured.
   function Packet_Frames (Item : Decoder; Packet : Byte_Array) return Natural;

   --  Where the samples of a packet of a Byte_Stream or of Windows Media Audio lie.
   --  @field First_Byte Where the first decoded frame starts, counted from the start of the packet: negative when it
   --  started in an earlier one.
   --  @field Unsettled How many samples at the front came without the frames before them, after Configure or Reset.
   --  @field Timed Whether Early says something: for Windows Media Audio, whose frames continue in the next packet.
   --  Its samples follow the previous ones when this is False.
   --  @field Early How many frames the first one lies before the time of the packet; negative: after it.
   --  @field Strays Whether the packet is known to continue the one before. Many files give its packets the times of a
   --  steady stream of bytes, while the sound in them comes earlier or later by up to some tenths of a second: the
   --  samples should then follow the previous ones unless the times are far apart.
   type Placement is record
      First_Byte : Long_Long_Integer := 0;
      Unsettled  : Natural := 0;
      Timed      : Boolean := False;
      Early      : Integer := 0;
      Strays     : Boolean := False;
   end record;

   --  Where the samples of the last packet lie.
   --  @param Item The decoder.
   --  @return The placement; all zero for other configurations.
   function Last_Placement (Item : Decoder) return Placement;

   --  The diagnostics of the last operation.
   --  @param Item The decoder.
   --  @return The bounded list.
   function Diagnostics (Item : Decoder) return Audiolib.Diagnostics.Diagnostic_List;

private

   type Decoder is new Ada.Finalization.Limited_Controlled with record
      Impl  : Internal.Codecs.Decoder_Access;
      Info  : Descriptions.Description;
      Diags : Audiolib.Diagnostics.Diagnostic_List;
   end record;

   --  Release the codec state.
   --  @param Item The object being finalised.
   overriding procedure Finalize (Item : in out Decoder);

end Audiolib.Decoders;
