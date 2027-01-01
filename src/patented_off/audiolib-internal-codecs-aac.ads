with Audiolib.Internal.AAC;

--  The AAC packet decoder where it is left out (MEDIA_PATENTED_FORMATS=disabled): Configure refuses every stream.
package Audiolib.Internal.Codecs.AAC is

   type AAC_Decoder is new Packet_Decoder with null record;

   overriding procedure Configure
     (Item   : in out AAC_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Decode
     (Item   : in out AAC_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Reset (Item : in out AAC_Decoder) is null;

   function Block_Length (Item : AAC_Decoder) return Positive is (Internal.AAC.Frame_Length);
   function ADTS_Block_Length (Item : AAC_Decoder; Header : Internal.AAC.ADTS_Header) return Positive is
     (Internal.AAC.Frame_Length * Header.Blocks / Header.Blocks);

   procedure Decode_ADTS
     (Item   : in out AAC_Decoder;
      Frame  : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) renames Decode;

   --  All of these refuse.
   procedure Check
     (Config : Internal.AAC.Configuration;
      Bounds : Limits.Limits;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);
   procedure Prepare
     (Core   : in out Internal.AAC.Decoder;
      Config : Internal.AAC.Configuration;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);
   procedure Report_Configuration
     (Problem : Internal.AAC.Problem;
      Diags   : in out Diagnostics.Diagnostic_List;
      Status  : out Status_Code);
   procedure Report_Block
     (Problem  : Internal.AAC.Problem;
      Severity : Diagnostics.Severity_Level;
      Diags    : in out Diagnostics.Diagnostic_List;
      Status   : out Status_Code;
      Offset   : Long_Long_Integer := -1);

   procedure Report_Band_Replication (Diags : in out Diagnostics.Diagnostic_List) is null;

   --  No bytes.
   function Plain_Setup (Profile : Internal.AAC.Profile_Kind; Sample_Rate : Positive; Channel_Configuration : Positive)
                         return Byte_Array;

end Audiolib.Internal.Codecs.AAC;
