--  The Opus packet decoder: configured from an OpusHead (RFC 7845 section 5.1), it decodes Ogg Opus and
--  Matroska A_OPUS audio packets to 48 kHz float samples with the output gain applied. Pre-skip and end
--  trimming are the container's: the decoder returns every decoded sample.

with Audiolib.Internal.Opus.Multistream;

package Audiolib.Internal.Codecs.Opus is

   type Opus_Decoder is new Packet_Decoder with private;

   overriding procedure Configure
     (Item   : in out Opus_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Decode
     (Item   : in out Opus_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Reset (Item : in out Opus_Decoder);

   --  The header the decoder was configured from.
   function Head (Item : Opus_Decoder) return Internal.Opus.Multistream.Head_Info;

   --  The samples of Packet at 48 kHz, or 0 when its first Opus packet does not parse.
   function Duration (Item : Opus_Decoder; Packet : Byte_Array) return Natural;

   overriding function Frames_Of (Item : Opus_Decoder; Packet : Byte_Array) return Natural is
     (Duration (Item, Packet));

   --  The OpusHead packet with the values of a dOps payload (Encapsulation of Opus in ISO BMFF, section 4.3.2), or no
   --  bytes when Data is too short or of another version.
   function Head_Of_Box (Data : Byte_Array) return Byte_Array;

   --  Check an OpusHead and report why it is refused.
   --  @param Data The OpusHead packet.
   --  @param Bounds The limits (Max_Channels, Max_Decoder_Memory).
   --  @param Head The fields.
   --  @param Diags Why the header is refused.
   --  @param Status Ok; Malformed; Unsupported_Feature (a major version above 0); Over_Limit.
   procedure Check_Head
     (Data   : Byte_Array;
      Bounds : Limits.Limits;
      Head   : out Internal.Opus.Multistream.Head_Info;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

private

   type Float_Access is access Internal.Opus.Multistream.Float_Array;

   type Opus_Decoder is new Packet_Decoder with record
      Head   : Internal.Opus.Multistream.Head_Info;
      Core   : Internal.Opus.Multistream.Decoder;
      Scale  : Long_Float := 1.0;
      PCM    : Float_Access;
   end record;

   overriding procedure Finalize (Item : in out Opus_Decoder);

end Audiolib.Internal.Codecs.Opus;
