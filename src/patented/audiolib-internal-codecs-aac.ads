--  The AAC packet decoder: configured from an AudioSpecificConfig, it decodes raw data blocks (the packets of
--  ISO BMFF, QuickTime and Matroska) to 1024 float samples each, or 2048 with band replication. The encoder's delay is
--  the container's: the decoder returns every decoded sample.

with Audiolib.Internal.AAC;

package Audiolib.Internal.Codecs.AAC is

   type AAC_Decoder is new Packet_Decoder with private;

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

   overriding procedure Reset (Item : in out AAC_Decoder);

   --  The sample frames each block gives.
   function Block_Length (Item : AAC_Decoder) return Positive;

   --  The same for the blocks of an ADTS frame, the first of which may tell that there is band replication.
   function ADTS_Block_Length (Item : AAC_Decoder; Header : Internal.AAC.ADTS_Header) return Positive;

   --  Decode one whole ADTS frame, header and all. The header must agree with the configuration, whose rate may be
   --  that of band replication.
   procedure Decode_ADTS
     (Item   : in out AAC_Decoder;
      Frame  : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   --  Whether a parsed configuration is within Bounds: Ok or Over_Limit. Nothing is allocated for it.
   procedure Check
     (Config : Internal.AAC.Configuration;
      Bounds : Limits.Limits;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   --  Configure Core for a parsed configuration, checked against Bounds, and describe its output.
   procedure Prepare
     (Core   : in out Internal.AAC.Decoder;
      Config : Internal.AAC.Configuration;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   --  Report a configuration problem.
   procedure Report_Configuration
     (Problem : Internal.AAC.Problem;
      Diags   : in out Diagnostics.Diagnostic_List;
      Status  : out Status_Code);

   --  Report why a block has no output, as Severity.
   procedure Report_Block
     (Problem  : Internal.AAC.Problem;
      Severity : Diagnostics.Severity_Level;
      Diags    : in out Diagnostics.Diagnostic_List;
      Status   : out Status_Code;
      Offset   : Long_Long_Integer := -1);

   --  Tell that band replication began in a stream that is played without it.
   procedure Report_Band_Replication (Diags : in out Diagnostics.Diagnostic_List);

   --  An AudioSpecificConfig of a profile, a sample rate and a channel configuration (1 .. 7), for containers that give
   --  only those.
   function Plain_Setup (Profile : Internal.AAC.Profile_Kind; Sample_Rate : Positive; Channel_Configuration : Positive)
                         return Byte_Array
     with Pre => Sample_Rate < 2 ** 24 and then Channel_Configuration <= 7;

private

   type AAC_Decoder is new Packet_Decoder with record
      Core        : Internal.AAC.Decoder;
      Config      : Internal.AAC.Configuration;
      Bounds      : Limits.Limits;
      Told        : Boolean := False;   --  Aac_Band_Replication was reported
   end record;

end Audiolib.Internal.Codecs.AAC;
