--  Packet-level PCM.
package Audiolib.Internal.Codecs.PCM is

   --  A PCM packet decoder.
   type PCM_Decoder is new Packet_Decoder with private;

   overriding procedure Configure
     (Item   : in out PCM_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Decode
     (Item   : in out PCM_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Reset (Item : in out PCM_Decoder) is null;

private

   type PCM_Decoder is new Packet_Decoder with record
      Layout      : Audiolib.PCM_Layouts.Layout;
      Channels    : Channel_Count := 1;
      Frame_Bytes : Positive := 1;
      Max_Frames  : Positive := 1;
      Max_Bytes   : Positive := 1;
   end record;

end Audiolib.Internal.Codecs.PCM;
