--  The MPEG audio packet decoder (Layers I, II and III). A packet holds one or more whole frames, as the samples of ISO
--  BMFF and the blocks of Matroska do. There is no configuration: the rate and the channels are the container's.

with Audiolib.Internal.MPEG_Audio;

package Audiolib.Internal.Codecs.MPEG_Audio is

   type MPEG_Decoder is new Packet_Decoder with private;

   overriding procedure Configure
     (Item   : in out MPEG_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Decode
     (Item   : in out MPEG_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Reset (Item : in out MPEG_Decoder);

   --  Check a stream against Bounds and describe its output.
   procedure Describe
     (Sample_Rate : Natural;
      Channels    : Natural;
      Bounds      : Limits.Limits;
      Info        : out Descriptions.Description;
      Diags       : in out Diagnostics.Diagnostic_List;
      Status      : out Status_Code);

   --  Report what is wrong with a frame, as Severity.
   procedure Report_Frame
     (Problem  : Internal.MPEG_Audio.Problem;
      Severity : Diagnostics.Severity_Level;
      Diags    : in out Diagnostics.Diagnostic_List;
      Status   : out Status_Code;
      Offset   : Long_Long_Integer := -1);

   --  Sample Index of Channel of a stream with Channels channels, from a decoded frame with the channels of Header: one
   --  channel serves both of two, and two are averaged for one.
   function Sample
     (Core : Internal.MPEG_Audio.Decoder; Header : Internal.MPEG_Audio.Frame_Header; Channels, Channel : Positive;
      Index : Natural) return Long_Float is
     (if Header.Channels = 1 then Core.Sample (1, Index)
      elsif Channels = 1 then (Core.Sample (1, Index) + Core.Sample (2, Index)) / 2.0
      else Core.Sample (Channel, Index));

private

   type MPEG_Decoder is new Packet_Decoder with record
      Core        : Internal.MPEG_Audio.Decoder;
      Ready       : Boolean := False;
      Sample_Rate : Natural := 0;
      Channels    : Positive range 1 .. 2 := 1;
      Max_Packet  : Natural := 0;
      Max_Frames  : Natural := 0;
   end record;

end Audiolib.Internal.Codecs.MPEG_Audio;
