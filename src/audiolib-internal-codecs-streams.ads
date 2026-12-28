--  Frames in a byte stream. AVI and WAVE files cut the data of a compressed stream anywhere: a piece may hold parts of
--  frames, or many of them. This decoder finds the frames (MPEG audio, AC-3, DTS, AAC with ADTS headers), keeps what is
--  left over for the next piece and gives each whole frame to the packet decoder of its codec.
--
--  A damaged frame between good ones is silence of its length, so that what follows stays in its place.

private with Ada.Containers.Vectors;

package Audiolib.Internal.Codecs.Streams is

   type Stream_Decoder is new Packet_Decoder with private;

   overriding procedure Configure
     (Item   : in out Stream_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Decode
     (Item   : in out Stream_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Reset (Item : in out Stream_Decoder);

   overriding function Place (Item : Stream_Decoder) return Output_Place;

private

   --  How the frames of the stream are found. AAC may also come as one raw block per piece; its first piece tells.
   type Framing is (MPEG_Frames, AC3_Units, DTS_Frames, AAC_Unknown, ADTS_Frames, Raw_Blocks);

   --  A frame of Size bytes at From in the data at hand.
   type Unit is record
      From    : Byte_Offset := 0;
      Size    : Byte_Offset := 0;
      Samples : Natural := 0;
   end record;

   package Unit_Vectors is new Ada.Containers.Vectors (Positive, Unit);

   type Byte_Access is access Byte_Array;

   type Stream_Decoder is new Packet_Decoder with record
      Inner       : Decoder_Access;
      Form        : Framing := MPEG_Frames;
      Sample_Rate : Natural := 0;
      Channels    : Natural := 0;
      Kind        : Descriptions.Sample_Kind := Descriptions.Float_Samples;
      Bits        : Natural := 0;
      Cored       : Boolean := False;         --  DTS frames start with a core: substreams alone are none
      Settle_For  : Natural := 1;             --  frames without their full history after a start
      Settling    : Natural := 0;             --  how many of them are still to come
      Synced      : Boolean := False;         --  the next frame is expected right where the last one ended
      Passed      : Byte_Offset := 0;         --  bytes passed over since the last frame
      Work        : Byte_Access;              --  the data at hand; the first Kept bytes are left over
      Kept        : Byte_Offset := 0;
      Max_Packet  : Natural := 0;
      Max_Frames  : Natural := 0;
      Where       : Output_Place;
   end record;

   overriding procedure Finalize (Item : in out Stream_Decoder);

end Audiolib.Internal.Codecs.Streams;
