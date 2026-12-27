--  The AC-3 and Enhanced AC-3 packet decoder. A packet holds one or more whole access units, as the samples of ISO
--  BMFF and the blocks of Matroska do. Its channels come from the dac3 or dec3 box, from the first frame when that
--  is given as the setup, or else from the container's channel count.

with Audiolib.Internal.AC3;

package Audiolib.Internal.Codecs.AC3 is

   --  What the setup tells about a stream.
   type Stream_Info is record
      Sample_Rate : Natural := 0;
      Layout      : Internal.AC3.Channel_Layout;
      Known       : Boolean := False;   --  whether Layout is the stream's or was guessed from the channel count
   end record;

   --  Read the setup Data of a stream of Codec (AC3 or EAC3). Sample_Rate and Channels are the container's, or 0.
   procedure Parse_Setup
     (Codec       : Codec_Id;
      Data        : Byte_Array;
      Sample_Rate : Natural;
      Channels    : Natural;
      Info        : out Stream_Info;
      Diags       : in out Diagnostics.Diagnostic_List;
      Status      : out Status_Code);

   type AC3_Decoder is new Packet_Decoder with private;

   overriding procedure Configure
     (Item   : in out AC3_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Decode
     (Item   : in out AC3_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Reset (Item : in out AC3_Decoder);

   --  Prepare Core for a stream, checked against Bounds, and describe its output.
   procedure Prepare
     (Core   : in out Internal.AC3.Decoder;
      Codec  : Codec_Id;
      Stream : Stream_Info;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   --  Report a problem of the setup or of the first frame.
   procedure Report_Configuration
     (Problem : Internal.AC3.Problem;
      Diags   : in out Diagnostics.Diagnostic_List;
      Status  : out Status_Code);

   --  Report why a frame has no output, as Severity.
   procedure Report_Frame
     (Problem  : Internal.AC3.Problem;
      Severity : Diagnostics.Severity_Level;
      Diags    : in out Diagnostics.Diagnostic_List;
      Status   : out Status_Code;
      Offset   : Long_Long_Integer := -1);

   --  For each channel of a stream, the channel of a unit at the same location, or 0 when the unit has none.
   type Routing is array (1 .. Internal.AC3.Max_Channels) of Natural;

   --  Find the channels of the stream Stream in a unit with the channels Unit. Fits is False when the unit has a
   --  channel that the stream does not.
   procedure Route
     (Stream, Unit : Internal.AC3.Channel_Layout; Routes : out Routing; Fits : out Boolean);

private

   type AC3_Decoder is new Packet_Decoder with record
      Core       : Internal.AC3.Decoder;
      Stream     : Stream_Info;
      Max_Packet : Natural := 0;
      Max_Frames : Natural := 0;
   end record;

end Audiolib.Internal.Codecs.AC3;
