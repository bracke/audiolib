with Audiolib.Internal.Opus.Multistream;

--  The Opus packet decoder where it is left out (MEDIA_PATENTED_FORMATS=disabled): Configure and Check_Head refuse
--  every stream.
package Audiolib.Internal.Codecs.Opus is

   type Opus_Decoder is new Packet_Decoder with null record;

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

   overriding procedure Reset (Item : in out Opus_Decoder) is null;

   function Head (Item : Opus_Decoder) return Internal.Opus.Multistream.Head_Info is (others => <>);
   function Duration (Item : Opus_Decoder; Packet : Byte_Array) return Natural is (0);
   function Head_Of_Box (Data : Byte_Array) return Byte_Array is (Data);

   procedure Check_Head
     (Data   : Byte_Array;
      Bounds : Limits.Limits;
      Head   : out Internal.Opus.Multistream.Head_Info;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

end Audiolib.Internal.Codecs.Opus;
