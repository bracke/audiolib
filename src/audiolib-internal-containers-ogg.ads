with Ada.Containers.Indefinite_Holders;
with Ada.Containers.Vectors;
with GNAT.MD5;
with Interfaces;
with Audiolib.Internal.Codecs;
with Audiolib.Internal.Ogg;

--  Ogg (RFC 3533) carrying Vorbis (Vorbis I, appendix A) or FLAC (RFC 9639 §10.1).
--
--  Each link of a chained stream is read as part of one stream when its codec, channel count and sample rate
--  equal the first link's; reading stops with Unsupported_Feature at a link that differs. Of a multiplexed
--  link the first Vorbis or FLAC stream is decoded and the others are skipped. When the source size is
--  known, the links are found at open by bisection on their serial numbers, their lengths from their last
--  granule positions, and seeking bisects on granule positions; otherwise links are taken as they come and
--  the stream does not seek.
--
--  Vorbis samples are positioned by granule: the first page's granule and the block sizes of the packets
--  ending on it give the granule of the first decoded sample; samples before granule 0 and after the last
--  page's granule are trimmed (appendix A.2). Damaged pages and packets are reported by the read that meets
--  them and skipped; the decoder is primed again after a lost packet.
package Audiolib.Internal.Containers.Ogg is

   --  The reader.
   type Ogg_Reader is new Container_Reader with private;

   --  Open the stream at Start.
   --  @param Item The reader.
   --  @param Source The source.
   --  @param Start The offset of the first page.
   --  @param Bounds The limits.
   --  @param Info The description.
   --  @param Diags Diagnostics.
   --  @param Status The outcome.
   overriding procedure Open
     (Item   : in out Ogg_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   --  Read up to Max_Frames frames of at most one packet.
   --  @param Item The reader.
   --  @param Into The samples.
   --  @param Max_Frames The most frames.
   --  @param Diags Diagnostics.
   --  @param Status The outcome.
   overriding procedure Read
     (Item       : in out Ogg_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code);

   --  Seek to Frame.
   --  @param Item The reader.
   --  @param Frame The frame.
   --  @param Diags Diagnostics.
   --  @param Status The outcome.
   overriding procedure Seek
     (Item   : in out Ogg_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   --  The next frame to read.
   --  @param Item The reader.
   --  @return The position.
   overriding function Position (Item : Ogg_Reader) return Frame_Count;

private

   use Interfaces;

   type Byte_Array_Access is access Byte_Array;

   package Byte_Holders is new Ada.Containers.Indefinite_Holders (Byte_Array, Ada.Streams."=");

   --  The most logical streams of one link.
   Max_Streams : constant := 32;

   type Serial_Array is array (1 .. Max_Streams) of Unsigned_32;

   --  One link of a chained stream.
   --  @field Start The offset of its first page.
   --  @field Audio_Start The offset after the page that ends its last header packet.
   --  @field End_At The offset after its last page (Byte_Count'Last when unknown).
   --  @field Serials The serial numbers of its logical streams.
   --  @field Serial_Count Their number.
   --  @field Serial The decoded stream's serial number.
   --  @field Codec Vorbis, Opus, FLAC or Speex.
   --  @field Setup The decoder configuration (Xiph-laced Vorbis headers, or FLAC metadata blocks).
   --  @field Channels The channel count.
   --  @field Rate The sample rate.
   --  @field Bits The FLAC bit depth (0 for Vorbis).
   --  @field Block_1 The Vorbis long block size.
   --  @field Max_Block The FLAC maximum block size, or the samples of a Speex packet.
   --  @field Pre_Skip The samples to drop at the start: what Opus states, or the delay of the Speex decoder.
   --  @field Encoder_Delay What a Speex encoder puts in front of the sound.
   --  @field Origin The granule of the first decoded sample (Vorbis; negative when samples are discarded) or
   --  the first frame's sample number (FLAC).
   --  @field Start_Granule The granule of the first presented sample: Origin, at least 0.
   --  @field End_Granule The granule after the last presented sample, when Frames_Known.
   --  @field Frames_Known Whether Frames and End_Granule are known.
   --  @field Frames The presented frames of the link.
   --  @field First_Frame The presented frames of the links before it.
   --  @field MD5_Known Whether STREAMINFO carries an MD5 (FLAC).
   --  @field MD5 The STREAMINFO MD5.
   --  @field Changed Whether the codec, channels, rate or bit depth differ from the first link.
   type Link is record
      Start         : Byte_Count := 0;
      Audio_Start   : Byte_Count := 0;
      End_At        : Byte_Count := Byte_Count'Last;
      Serials       : Serial_Array := [others => 0];
      Serial_Count  : Natural := 0;
      Serial        : Unsigned_32 := 0;
      Codec         : Codec_Id := Unknown_Codec;
      Setup         : Byte_Holders.Holder;
      Channels      : Natural := 0;
      Rate          : Natural := 0;
      Bits          : Natural := 0;
      Block_1       : Natural := 0;
      Pre_Skip      : Natural := 0;
      Encoder_Delay : Natural := 0;
      Max_Block     : Natural := 0;
      Origin        : Integer_64 := 0;
      Start_Granule : Integer_64 := 0;
      End_Granule   : Integer_64 := 0;
      Frames_Known  : Boolean := False;
      Frames        : Frame_Count := 0;
      First_Frame   : Frame_Count := 0;
      MD5_Known     : Boolean := False;
      MD5           : Byte_Array (0 .. 15) := [others => 0];
      Changed       : Boolean := False;
   end record;

   package Link_Vectors is new Ada.Containers.Vectors (Natural, Link);

   type Integer_Scratch is access Buffers.Integer_Samples;
   type Float_Scratch is access Buffers.Float_Samples;

   type Ogg_Reader is new Container_Reader with record
      Source         : Sources.Source_Access;
      Bounds         : Limits.Limits;
      Size           : Byte_Count := 0;
      Size_Known     : Boolean := False;
      Links_Known    : Boolean := False;
      Cache          : Byte_Array_Access;
      Cache_Start    : Byte_Count := 0;
      Cache_Length   : Natural := 0;
      Links          : Link_Vectors.Vector;
      Current        : Natural := 0;
      Decoder        : Codecs.Decoder_Access;
      Info           : Descriptions.Description;
      --  Page traversal of the current link.
      Header         : Internal.Ogg.Page_Header;
      Page_Body      : Byte_Array_Access;
      Page_Loaded    : Boolean := False;
      Next_Offset    : Byte_Count := 0;
      Segment        : Natural := 0;
      Body_Pos       : Natural := 0;
      Last_Ending    : Integer := -1;
      Expect_Seq     : Unsigned_32 := 0;
      Seq_Known      : Boolean := False;
      Skip_Fragment  : Boolean := False;
      At_End         : Boolean := False;
      --  Packet assembly.
      Pending        : Byte_Array_Access;
      Pending_Length : Natural := 0;
      Pending_Active : Boolean := False;
      Oversize       : Boolean := False;
      Lost           : Boolean := False;
      --  Output.
      Staging        : Buffers.Buffer;
      Stage_First    : Integer_64 := 0;
      Staged_From    : Natural := 0;
      Staged_To      : Natural := 0;
      Ints           : Integer_Scratch;
      Floats         : Float_Scratch;
      Next_Granule   : Integer_64 := 0;
      Need_Anchor    : Boolean := False;
      Position       : Frame_Count := 0;
      Total          : Frame_Count := 0;
      MD5            : GNAT.MD5.Context := GNAT.MD5.Initial_Context;
      MD5_Active     : Boolean := False;
      MD5_Bytes      : Byte_Array_Access;
      Finished       : Boolean := False;
      Failed         : Status_Code := Ok;
   end record;

   overriding procedure Finalize (Item : in out Ogg_Reader);

end Audiolib.Internal.Containers.Ogg;
