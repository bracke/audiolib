--  The Opus identification header and the multistream decoder of RFC 7845 section 5.1 (Ogg Opus, and the
--  OpusHead CodecPrivate of Matroska A_OPUS), over the elementary decoder of RFC 6716 at 48 kHz.

with Ada.Finalization;
with Audiolib.Internal.Opus.Elementary;
with Audiolib.Internal.Opus.Packets;

package Audiolib.Internal.Opus.Multistream is

   --  The most output channels and streams of a mapping table.
   Max_Channels : constant := 255;

   --  The decoded channel that outputs silence.
   Silent : constant := 255;

   type Mapping_Table is array (1 .. Max_Channels) of Natural range 0 .. 255;

   --  The fields of an OpusHead packet.
   --  @field Version The encapsulation version (major version 0 only).
   --  @field Channels The output channel count C.
   --  @field Pre_Skip The samples to discard at the start, at 48 kHz.
   --  @field Input_Rate The sample rate of the encoder's input (metadata only), or 0.
   --  @field Gain The output gain in dB, Q7.8.
   --  @field Family The channel mapping family (0, 1, or 255 and the reserved families, which act as 255).
   --  @field Streams The stream count N.
   --  @field Coupled The coupled (stereo) stream count M.
   --  @field Mapping The decoded channel of each output channel, or Silent.
   --  @field Length The bytes of the header that were read.
   type Head_Info is record
      Version    : Natural range 0 .. 255 := 1;
      Channels   : Natural range 0 .. Max_Channels := 0;
      Pre_Skip   : Natural range 0 .. 65_535 := 0;
      Input_Rate : Long_Long_Integer range 0 .. 2 ** 32 - 1 := 0;
      Gain       : Integer range -32_768 .. 32_767 := 0;
      Family     : Natural range 0 .. 255 := 0;
      Streams    : Natural range 0 .. 255 := 0;
      Coupled    : Natural range 0 .. 255 := 0;
      Mapping    : Mapping_Table := [others => 0];
      Length     : Natural := 0;
   end record;

   --  Why a header is refused.
   type Head_Problem is
     (No_Problem, Bad_Signature, Too_Short, Unsupported_Version, No_Channels, Bad_Family_Channels,
      No_Streams, Bad_Coupled, Too_Many_Decoded, Bad_Mapping);

   --  Parse an OpusHead packet. Later minor versions may append fields; they are ignored.
   --  @param Data The packet.
   --  @param Head The fields (valid when Problem is No_Problem).
   --  @param Problem Why the header is refused, or No_Problem.
   procedure Parse_Head (Data : Byte_Array; Head : out Head_Info; Problem : out Head_Problem);

   --  Whether Data starts with the OpusHead or the OpusTags signature.
   function Is_Head (Data : Byte_Array) return Boolean;
   function Is_Tags (Data : Byte_Array) return Boolean;

   --  The samples of an Ogg Opus audio packet at 48 kHz (the duration of its first stream), or 0 when its first
   --  Opus packet does not parse.
   --  @param Head The stream's header.
   --  @param Data The packet.
   --  @return The duration.
   function Duration (Head : Head_Info; Data : Byte_Array) return Natural;

   --  The most samples one packet decodes to.
   Max_Packet_Samples : constant := Elementary.Max_Packet_Samples;

   subtype Float_Array is Elementary.Float_Array;

   --  Why a packet gives no samples.
   type Decode_Status is (OK, Invalid_Packet, Duration_Mismatch, Too_Long);

   --  The decoder of all the streams of a header; it allocates one elementary decoder per stream.
   type Decoder is new Ada.Finalization.Limited_Controlled with private;

   --  Whether Initialize was called.
   function Initialized (D : Decoder) return Boolean;

   --  The output channel count.
   function Output_Channels (D : Decoder) return Natural;

   --  The memory a decoder of Head holds, in bytes.
   --  @param Head The header.
   --  @return The bytes.
   function Memory (Head : Head_Info) return Byte_Count;

   --  Prepare the decoder for Head.
   --  @param D The decoder.
   --  @param Head A header that parsed.
   procedure Initialize (D : in out Decoder; Head : Head_Info)
     with Pre => Head.Streams >= 1 and then Head.Channels >= 1;

   --  Forget the decoding history of every stream.
   --  @param D The decoder.
   procedure Reset (D : in out Decoder);

   --  Decode one packet into PCM, Head.Channels interleaved channels from PCM'First, without the output gain.
   --  @param D The decoder.
   --  @param Packet The packet: N - 1 self-delimited Opus packets and one undelimited.
   --  @param PCM The samples.
   --  @param Samples The samples per channel (0 unless Status is OK).
   --  @param Status Why the packet was refused.
   --  @param Problem The RFC 6716 section 3.4 rule a refused Opus packet breaks, or None.
   procedure Decode
     (D       : in out Decoder;
      Packet  : Byte_Array;
      PCM     : out Float_Array;
      Samples : out Natural;
      Status  : out Decode_Status;
      Problem : out Packets.Violation)
     with Pre => Initialized (D) and then PCM'Length >= Max_Packet_Samples * Output_Channels (D);

private

   type Elementary_Array is array (Positive range <>) of Elementary.Decoder;
   type Elementary_Access is access Elementary_Array;

   type Decoder is new Ada.Finalization.Limited_Controlled with record
      Head    : Head_Info;
      Streams : Elementary_Access;
      Buffer  : Float_Array (0 .. 2 * Max_Packet_Samples - 1) := [others => 0.0];
   end record;

   overriding procedure Finalize (D : in out Decoder);

   function Initialized (D : Decoder) return Boolean is (D.Streams /= null);
   function Output_Channels (D : Decoder) return Natural is (D.Head.Channels);

end Audiolib.Internal.Opus.Multistream;
