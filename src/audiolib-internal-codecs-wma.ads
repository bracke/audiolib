with Audiolib.Internal.Sound_Sinks;
with Audiolib.Internal.WMA_Sound;

--  Packets of Windows Media Audio in all its versions. The setup is the WAVEFORMATEX of the stream.
package Audiolib.Internal.Codecs.WMA is

   type WMA_Decoder is new Packet_Decoder with private;

   overriding procedure Configure
     (Item   : in out WMA_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Decode
     (Item   : in out WMA_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Reset (Item : in out WMA_Decoder);

   overriding procedure Drain
     (Item : in out WMA_Decoder; Into : in out Buffers.Buffer; Status : in out Status_Code);

   overriding function Place (Item : WMA_Decoder) return Output_Place;

   --  What a WAVEFORMATEX says; Known is False when it does not describe Windows Media Audio, or is cut off.
   procedure Parse (Data : Byte_Array; Result : out WMA_Sound.Format; Known : out Boolean);

private

   type WMA_Decoder is new Packet_Decoder with record
      Core       : WMA_Sound.Core_Access;
      Sound      : Sound_Sinks.Sink;
      Where      : WMA_Sound.Place;
      Channels   : Channel_Index := 1;
      Align      : Natural := 0;            --  the size of a packet, several of which can come at once; 0: any
      Bits       : Natural := 0;            --  of integer samples; 0: floating-point numbers
      Max_Frames : Positive := 1;
      Max_Bytes  : Positive := 1;
   end record;

   overriding procedure Finalize (Item : in out WMA_Decoder);

end Audiolib.Internal.Codecs.WMA;
