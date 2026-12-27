--  The DTS packet decoder. A packet holds one or more frames, each a core with or without extension substreams, as
--  the blocks of Matroska and the samples of ISO BMFF do. Its channels come from the first frame when that is given as
--  the setup, or else from the container's channel count; a ddts box is not needed and not read.

with Audiolib.Internal.AC3;
with Audiolib.Internal.DTS;

package Audiolib.Internal.Codecs.DTS is

   --  What the setup tells about a stream.
   type Stream_Info is record
      Sample_Rate : Natural := 0;
      Layout      : Internal.AC3.Channel_Layout;
      Known       : Boolean := False;   --  whether Layout is the stream's or was guessed from the channel count
   end record;

   --  Read the setup Data of a stream. Sample_Rate and Channels are the container's, or 0.
   procedure Parse_Setup
     (Data        : Byte_Array;
      Sample_Rate : Natural;
      Channels    : Natural;
      Info        : out Stream_Info;
      Diags       : in out Diagnostics.Diagnostic_List;
      Status      : out Status_Code);

   type DTS_Decoder is new Packet_Decoder with private;

   overriding procedure Configure
     (Item   : in out DTS_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Decode
     (Item   : in out DTS_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Reset (Item : in out DTS_Decoder);

   --  Prepare Core for a stream, checked against Bounds, and describe its output.
   procedure Prepare
     (Core   : in out Internal.DTS.Decoder;
      Stream : Stream_Info;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   --  Report a problem of the setup or of the first frame.
   procedure Report_Configuration
     (Problem : Internal.DTS.Problem;
      Diags   : in out Diagnostics.Diagnostic_List;
      Status  : out Status_Code);

   --  Report why a frame has no output, as Severity.
   procedure Report_Frame
     (Problem  : Internal.DTS.Problem;
      Severity : Diagnostics.Severity_Level;
      Diags    : in out Diagnostics.Diagnostic_List;
      Status   : out Status_Code;
      Offset   : Long_Long_Integer := -1);

private

   type DTS_Decoder is new Packet_Decoder with record
      Core       : Internal.DTS.Decoder;
      Stream     : Stream_Info;
      Max_Packet : Natural := 0;
      Max_Frames : Natural := 0;
   end record;

end Audiolib.Internal.Codecs.DTS;
