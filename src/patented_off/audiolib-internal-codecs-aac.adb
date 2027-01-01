with Audiolib.Internal.Optional_Formats;

package body Audiolib.Internal.Codecs.AAC is

   package Optional renames Audiolib.Internal.Optional_Formats;

   overriding procedure Configure
     (Item   : in out AAC_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      pragma Unreferenced (Item, Bounds);
   begin
      Info := (Codec => Config.Codec, others => <>);
      Optional.Refuse (Audiolib.AAC, Diags, Status);
   end Configure;

   overriding procedure Decode
     (Item   : in out AAC_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      pragma Unreferenced (Item, Packet);
   begin
      Into.Clear;
      Optional.Refuse (Audiolib.AAC, Diags, Status);
   end Decode;

   procedure Check
     (Config : Internal.AAC.Configuration;
      Bounds : Limits.Limits;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      pragma Unreferenced (Config, Bounds);
   begin
      Optional.Refuse (Audiolib.AAC, Diags, Status);
   end Check;

   procedure Prepare
     (Core   : in out Internal.AAC.Decoder;
      Config : Internal.AAC.Configuration;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      pragma Unreferenced (Core, Config, Bounds);
   begin
      Info := (Codec => Audiolib.AAC, others => <>);
      Optional.Refuse (Audiolib.AAC, Diags, Status);
   end Prepare;

   procedure Report_Configuration
     (Problem : Internal.AAC.Problem;
      Diags   : in out Diagnostics.Diagnostic_List;
      Status  : out Status_Code)
   is
      pragma Unreferenced (Problem);
   begin
      Optional.Refuse (Audiolib.AAC, Diags, Status);
   end Report_Configuration;

   procedure Report_Block
     (Problem  : Internal.AAC.Problem;
      Severity : Diagnostics.Severity_Level;
      Diags    : in out Diagnostics.Diagnostic_List;
      Status   : out Status_Code;
      Offset   : Long_Long_Integer := -1)
   is
      pragma Unreferenced (Problem, Severity, Offset);
   begin
      Optional.Refuse (Audiolib.AAC, Diags, Status);
   end Report_Block;

   function Plain_Setup (Profile : Internal.AAC.Profile_Kind; Sample_Rate : Positive; Channel_Configuration : Positive)
                         return Byte_Array
   is
      pragma Unreferenced (Profile, Sample_Rate, Channel_Configuration);
   begin
      return [1 .. 0 => 0];
   end Plain_Setup;

end Audiolib.Internal.Codecs.AAC;
