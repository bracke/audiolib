with Audiolib.Internal.FLAC;

--  Packet-level FLAC: one FLAC frame per packet, configured from the metadata blocks a container carries
--  (Matroska A_FLAC CodecPrivate, ISO BMFF dfLa), which Audiolib.Decoders normalises to the blocks alone.
package Audiolib.Internal.Codecs.FLAC is

   --  The decoder.
   type FLAC_Decoder is new Packet_Decoder with private;

   overriding procedure Configure
     (Item   : in out FLAC_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Decode
     (Item   : in out FLAC_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Reset (Item : in out FLAC_Decoder);

   overriding function Frames_Of (Item : FLAC_Decoder; Packet : Byte_Array) return Natural;

   --  Find STREAMINFO in metadata blocks (a "fLaC" stream without the signature): the first block must be it.
   --  Comment_At and Comment_Length locate a Vorbis comment block (Comment_Length 0 without one).
   procedure Find_Streaminfo
     (Blocks         : Byte_Array;
      Bounds         : Limits.Limits;
      Info           : out Internal.FLAC.Stream_Info;
      Comment_At     : out Byte_Offset;
      Comment_Length : out Natural;
      Diags          : in out Diagnostics.Diagnostic_List;
      Status         : out Status_Code);

private

   type Samples_Access is access Buffers.Integer_Samples;

   type FLAC_Decoder is new Packet_Decoder with record
      Bounds  : Limits.Limits;
      Stream  : Internal.FLAC.Stream_Info;
      Work    : Internal.FLAC.Work_Area;
      Scratch : Samples_Access;
   end record;

   overriding procedure Finalize (Item : in out FLAC_Decoder);

end Audiolib.Internal.Codecs.FLAC;
