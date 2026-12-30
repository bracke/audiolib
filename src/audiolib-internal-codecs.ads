with Ada.Finalization;
with Audiolib.Buffers;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Limits;
with Audiolib.PCM_Layouts;

--  The interface every packet decoder implements.
package Audiolib.Internal.Codecs is

   --  What a packet decoder is configured from (the private view of Audiolib.Decoders.Configuration).
   type Setup (Setup_Length : Byte_Offset) is record
      Codec       : Codec_Id;
      Sample_Rate : Natural;
      Channels    : Channel_Count;
      Layout      : Audiolib.PCM_Layouts.Layout;
      Setup_Given : Boolean := False;
      Data        : Byte_Array (1 .. Setup_Length);
   end record;

   --  Where the samples of the last packet lie in a byte stream (see Audiolib.Decoders.Placement).
   type Output_Place is record
      First_Byte : Long_Long_Integer := 0;
      Unsettled  : Natural := 0;
      Timed      : Boolean := False;
      Early      : Integer := 0;
      Strays     : Boolean := False;
   end record;

   --  A decoder of one codec.
   type Packet_Decoder is abstract new Ada.Finalization.Limited_Controlled with null record;

   --  A decoder allocated for a stream.
   type Decoder_Access is access Packet_Decoder'Class;

   --  Check the setup and prepare the decoder; describe the stream.
   procedure Configure
     (Item   : in out Packet_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is abstract;

   --  Decode one packet into Into (which the decoder prepares). A packet may produce no frames.
   procedure Decode
     (Item   : in out Packet_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is abstract;

   --  Forget the history (after a seek or a gap).
   procedure Reset (Item : in out Packet_Decoder) is abstract;

   --  After Reset: how many sample frames of the stream lie before the next packet. Only a decoder that draws random
   --  numbers at a steady pace has use for it.
   procedure Pass (Item : in out Packet_Decoder; Frames : Frame_Count) is null;

   --  How many sample frames a packet stands for (see Audiolib.Decoders.Packet_Frames); 0 when that is not known.
   function Frames_Of (Item : Packet_Decoder; Packet : Byte_Array) return Natural is (0);

   --  After the last packet: put what is still held back into Into, which is empty. Status is Ok before.
   procedure Drain (Item : in out Packet_Decoder; Into : in out Buffers.Buffer; Status : in out Status_Code) is null;

   --  Where the samples of the last packet lie. Only a stream of frames cut anywhere, and frames that continue in the
   --  next packet, have more to say than nothing.
   function Place (Item : Packet_Decoder) return Output_Place is (others => <>);

end Audiolib.Internal.Codecs;
