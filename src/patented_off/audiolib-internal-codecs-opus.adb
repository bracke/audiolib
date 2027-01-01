with Audiolib.Internal.Optional_Formats;

package body Audiolib.Internal.Codecs.Opus is

   overriding procedure Configure
     (Item   : in out Opus_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      pragma Unreferenced (Item, Bounds);
   begin
      Info := (Codec => Config.Codec, others => <>);
      Optional_Formats.Refuse (Audiolib.Opus, Diags, Status);
   end Configure;

   overriding procedure Decode
     (Item   : in out Opus_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      pragma Unreferenced (Item, Packet);
   begin
      Into.Clear;
      Optional_Formats.Refuse (Audiolib.Opus, Diags, Status);
   end Decode;

   procedure Check_Head
     (Data   : Byte_Array;
      Bounds : Limits.Limits;
      Head   : out Internal.Opus.Multistream.Head_Info;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      pragma Unreferenced (Data, Bounds);
   begin
      Head := (others => <>);
      Optional_Formats.Refuse (Audiolib.Opus, Diags, Status);
   end Check_Head;

end Audiolib.Internal.Codecs.Opus;
