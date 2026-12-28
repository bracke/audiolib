--  Packet-level TTA (True Audio), configured from the header of a file or, in Matroska, from what the track states. The
--  format has no published specification; it is documented by the implementations of it (docs/STANDARDS.md).
package Audiolib.Internal.Codecs.TTA is

   --  What a header states.
   --  @field Channels The channel count.
   --  @field Bits The bits per sample.
   --  @field Sample_Rate The sampling rate.
   --  @field Total The sample frames of the stream, or 0 when unknown.
   --  @field Frame_Length The sample frames of every frame but the last.
   type Stream_Info is record
      Channels     : Channel_Count := 0;
      Bits         : Natural := 0;
      Sample_Rate  : Natural := 0;
      Total        : Frame_Count := 0;
      Frame_Length : Natural := 0;
   end record;

   --  The bytes of a header.
   Header_Bytes : constant := 22;

   --  Read a header and check it against Bounds.
   --  @param Data The header, from its signature.
   --  @param Bounds The limits.
   --  @param Info What it states.
   --  @param Diags Receives why it is refused.
   --  @param Status Ok, Malformed, Integrity_Error, Unsupported_Feature or Over_Limit.
   procedure Parse_Header
     (Data   : Byte_Array;
      Bounds : Limits.Limits;
      Info   : out Stream_Info;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   --  A header for a stream of unknown length, for containers that keep none.
   --  @param Channels The channel count.
   --  @param Bits The bits per sample.
   --  @param Sample_Rate The sampling rate.
   --  @return The header.
   function Make_Header (Channels, Bits, Sample_Rate : Natural) return Byte_Array
     with Pre => Channels < 2 ** 16 and then Bits < 2 ** 16;

   --  The decoder.
   type TTA_Decoder is new Packet_Decoder with private;

   overriding procedure Configure
     (Item   : in out TTA_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Decode
     (Item   : in out TTA_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Reset (Item : in out TTA_Decoder);

private

   type Samples_Access is access Buffers.Integer_Samples;

   type TTA_Decoder is new Packet_Decoder with record
      Stream  : Stream_Info;
      Samples : Samples_Access;  --  one channel after the other
   end record;

   overriding procedure Finalize (Item : in out TTA_Decoder);

end Audiolib.Internal.Codecs.TTA;
