with Audiolib.Internal.Vorbis;

--  Packet-level Vorbis, configured from the three header packets in Xiph lacing (the Matroska A_VORBIS
--  CodecPrivate: the packet count minus one, the lengths of all but the last packet as runs of 255 ended by a
--  smaller byte, then the packets). The Ogg reader configures it the same way.
package Audiolib.Internal.Codecs.Vorbis is

   --  The decoder.
   type Vorbis_Decoder is new Packet_Decoder with private;

   --  Configure from Config.Data, the Xiph-laced identification, comment and setup headers.
   --  @param Item The decoder.
   --  @param Config The setup.
   --  @param Bounds The limits.
   --  @param Info The description: rate, channels, Vorbis channel positions, vendor and tags.
   --  @param Diags Diagnostics.
   --  @param Status The outcome.
   overriding procedure Configure
     (Item   : in out Vorbis_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   --  Decode one audio packet into Into (float samples; no frames for the first packet after Configure or
   --  Reset, which primes the overlap).
   --  @param Item The decoder.
   --  @param Packet The packet.
   --  @param Into The decoded samples.
   --  @param Diags Diagnostics.
   --  @param Status Ok, Malformed for an ignored packet, Invalid_State when not configured.
   overriding procedure Decode
     (Item   : in out Vorbis_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   --  Forget the overlap.
   --  @param Item The decoder.
   overriding procedure Reset (Item : in out Vorbis_Decoder);

   --  The block size of an audio packet (0 when it is not a decodable audio packet or Item is not configured).
   --  @param Item The decoder.
   --  @param Packet The packet.
   --  @return The block size.
   function Block_Size (Item : Vorbis_Decoder; Packet : Byte_Array) return Natural;

   overriding function Frames_Of (Item : Vorbis_Decoder; Packet : Byte_Array) return Natural is
     (Block_Size (Item, Packet) / 2);

   --  The identification of the configured stream.
   --  @param Item The decoder.
   --  @return The identification header values.
   function Ident (Item : Vorbis_Decoder) return Internal.Vorbis.Identification;

   --  Split Xiph-laced bytes into three packets: their bounds within Data.
   --  @param Data The laced bytes.
   --  @param Firsts The first index of each packet.
   --  @param Lasts The last index of each packet.
   --  @param Status Ok or Malformed.
   type Bound_Array is array (1 .. 3) of Byte_Offset;
   procedure Unlace (Data : Byte_Array; Firsts, Lasts : out Bound_Array; Status : out Status_Code);

   --  The channel positions of Vorbis I §4.3.9 for 1 to 8 channels (Unassigned beyond).
   --  @param Channels The channel count.
   --  @return The positions.
   function Positions (Channels : Channel_Count) return Descriptions.Position_Array;

private

   type Vorbis_Decoder is new Packet_Decoder with record
      Core : Internal.Vorbis.Decoder;
   end record;

end Audiolib.Internal.Codecs.Vorbis;
