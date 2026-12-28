with Audiolib.Internal.WavPack;

--  Packet-level WavPack: the blocks of one frame, with their headers as in a file or with the short ones of Matroska.
package Audiolib.Internal.Codecs.WavPack is

   --  Read what the first block of a packet says about the stream.
   --  @param Packet The packet.
   --  @param Samples Its sample frames.
   --  @param Info What it states; meaningful when Result is No_Problem.
   --  @param Result Why the packet is refused.
   procedure Examine
     (Packet  : Byte_Array;
      Samples : out Natural;
      Info    : out Internal.WavPack.Stream_Info;
      Result  : out Internal.WavPack.Problem);

   --  Add the diagnostic of a problem and give its status; the severity is Error when Fatal.
   procedure Report
     (Problem : Internal.WavPack.Problem;
      Fatal   : Boolean;
      Diags   : in out Diagnostics.Diagnostic_List;
      Status  : out Status_Code);

   --  The decoder. The layout of its setup says whether the samples are floating-point numbers, and their bits.
   type WavPack_Decoder is new Packet_Decoder with private;

   overriding procedure Configure
     (Item   : in out WavPack_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Decode
     (Item   : in out WavPack_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Reset (Item : in out WavPack_Decoder);

private

   type WavPack_Decoder is new Packet_Decoder with record
      Bounds   : Limits.Limits;
      Channels : Channel_Count := 0;
   end record;

end Audiolib.Internal.Codecs.WavPack;
