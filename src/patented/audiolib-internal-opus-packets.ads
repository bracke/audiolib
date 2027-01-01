--  The Opus packet (RFC 6716 §3; reference: opus_packet_parse_impl and the opus_packet_get_* functions of
--  src/opus_decoder.c, with the padding correction of RFC 8251 §4): the TOC byte and the frames of codes 0
--  to 3, plain or self-delimited (Appendix B, multistream).
package Audiolib.Internal.Opus.Packets
  with Preelaborate
is
   --  The coding mode of a configuration (§3.1).
   type Mode_Kind is (SILK_Only, Hybrid, CELT_Only);

   --  The audio bandwidth (§3.1, Table 1).
   type Bandwidth_Kind is (Narrowband, Mediumband, Wideband, Superwideband, Fullband);

   --  The fields of a TOC byte.
   type TOC_Info is record
      Config    : Natural range 0 .. 31 := 0;
      Mode      : Mode_Kind := SILK_Only;
      Bandwidth : Bandwidth_Kind := Narrowband;
      Samples   : Positive := 480;     --  per frame, at 48 kHz
      Stereo    : Boolean := False;
      Code      : Natural range 0 .. 3 := 0;
   end record;

   --  The fields of TOC.
   function Info (TOC : Byte) return TOC_Info;

   type Frame_Bounds is record
      First  : Natural := 0;      --  offset of the frame in the packet
      Length : Natural := 0;
   end record;

   type Frame_Array is array (1 .. Max_Frames) of Frame_Bounds;

   --  A parsed packet.
   --  @field TOC The TOC fields.
   --  @field Count The number of frames.
   --  @field Frames The frames, offsets from the start of the packet.
   --  @field Packet_End The offset just past the last frame (the length of a self-delimited packet).
   type Packet_Info is record
      TOC        : TOC_Info;
      Count      : Natural := 0;
      Frames     : Frame_Array;
      Packet_End : Natural := 0;
   end record;

   --  The reason a packet is invalid: the requirement of §3.4 it breaks.
   type Violation is (None, R1_Empty, R2_Frame_Too_Long, R3_Odd_Code_1, R4_Code_2_Length, R5_Over_120_ms,
                      R6_CBR_Length, R7_VBR_Lengths, Padding_Overflow);

   --  Parse Data, plain or self-delimited; Problem is None for a valid packet.
   procedure Parse (Data : Byte_Array; Self_Delimited : Boolean; Result : out Packet_Info; Problem : out Violation);

   --  The duration of a packet in samples at 48 kHz, or 0 when it is invalid (opus_packet_get_nb_samples).
   function Samples (Data : Byte_Array) return Natural;

end Audiolib.Internal.Opus.Packets;
