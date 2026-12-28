--  The DTS packet decoder. A packet holds one or more frames, each a core with or without extension substreams or
--  substreams alone, as the blocks of Matroska and the samples of ISO BMFF do. What the stream gives comes from the
--  first frame when that is given as the setup, or else from the container's rate and channel count; a ddts box is not
--  needed and not read.

with Audiolib.Internal.DTS_Frames;

package Audiolib.Internal.Codecs.DTS is

   subtype Stream_Info is Internal.DTS_Frames.Stream_Info;

   --  Read the setup Data of a stream. Sample_Rate and Channels are the container's, or 0; Compare asks for a warning
   --  when they differ from the stream's.
   procedure Parse_Setup
     (Data        : Byte_Array;
      Sample_Rate : Natural;
      Channels    : Natural;
      Bounds      : Limits.Limits;
      Compare     : Boolean;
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

   --  What the stream gives, as far as it is known.
   function Stream (Item : DTS_Decoder) return Stream_Info;

   --  Find out how long the frames of a stream without a core are, from the one at From, if that is still unknown.
   procedure Learn_Length (Item : in out DTS_Decoder; Data : Byte_Array; From : Byte_Offset);

   --  Allocate Frames within Bounds.
   procedure Allocate
     (Frames : in out Internal.DTS_Frames.Decoder;
      Bounds : Limits.Limits;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   --  Check a stream against Bounds and describe its output.
   procedure Describe
     (Stream : Stream_Info;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   --  Report a problem of the setup or of the first frame.
   procedure Report_Configuration
     (Problem : Internal.DTS_Frames.Failure;
      Text    : String;
      Diags   : in out Diagnostics.Diagnostic_List;
      Status  : out Status_Code)
     with Pre => Internal.DTS_Frames."/=" (Problem, Internal.DTS_Frames.Nothing);

   --  Report why a frame has no output, as Severity.
   procedure Report_Frame
     (Problem  : Internal.DTS_Frames.Failure;
      Text     : String;
      Severity : Diagnostics.Severity_Level;
      Diags    : in out Diagnostics.Diagnostic_List;
      Status   : out Status_Code;
      Offset   : Long_Long_Integer := -1)
     with Pre => Internal.DTS_Frames."/=" (Problem, Internal.DTS_Frames.Nothing);

   --  Report what was left out of a frame, if anything.
   procedure Report_Loss
     (Text : String; Diags : in out Diagnostics.Diagnostic_List; Offset : Long_Long_Integer := -1);

private

   type DTS_Decoder is new Packet_Decoder with record
      Frames     : Internal.DTS_Frames.Decoder;
      Stream     : Stream_Info;
      Max_Packet : Natural := 0;
      Max_Frames : Natural := 0;
   end record;

   function Stream (Item : DTS_Decoder) return Stream_Info is (Item.Stream);

end Audiolib.Internal.Codecs.DTS;
