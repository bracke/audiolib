with Audiolib.Internal.Speex;

--  Packet-level Speex, configured from the header packet of an Ogg stream or, where a container keeps none, from the
--  sampling rate.
package Audiolib.Internal.Codecs.Speex is

   --  What a header states.
   --  @field Mode The bands of the stream.
   --  @field Sample_Rate The sampling rate.
   --  @field Channels The channel count: 1, or 2 for intensity stereo.
   --  @field Frames_Per_Packet How many frames of 20 ms a packet holds, or 0 when it is not known.
   --  @field Extra_Headers The header packets behind the comments.
   type Stream_Info is record
      Mode              : Internal.Speex.Band_Mode := Internal.Speex.Narrow;
      Sample_Rate       : Natural := 0;
      Channels          : Channel_Count := 0;
      Frames_Per_Packet : Natural := 0;
      Extra_Headers     : Natural := 0;
   end record;

   --  The bytes of a header.
   Header_Bytes : constant := 80;

   --  The most frames a packet may hold: five seconds.
   Max_Frames : constant := 256;

   --  Whether Data starts as a header does.
   function Is_Header (Data : Byte_Array) return Boolean;

   --  Read a header and check it against Bounds.
   --  @param Data The header packet.
   --  @param Bounds The limits.
   --  @param Info What it states.
   --  @param Diags Receives why it is refused.
   --  @param Status Ok, Malformed, Unsupported_Feature or Over_Limit.
   procedure Parse_Header
     (Data   : Byte_Array;
      Bounds : Limits.Limits;
      Info   : out Stream_Info;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   --  The bands of a stream that has no header: every encoder picks them by the rate.
   function Mode_Of (Sample_Rate : Natural) return Internal.Speex.Band_Mode is
     (if Sample_Rate <= 12_500 then Internal.Speex.Narrow
      elsif Sample_Rate <= 25_000 then Internal.Speex.Wide
      else Internal.Speex.Ultra_Wide);

   --  The decoder.
   type Speex_Decoder is new Packet_Decoder with private;

   overriding procedure Configure
     (Item   : in out Speex_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Decode
     (Item   : in out Speex_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Reset (Item : in out Speex_Decoder);

   overriding function Frames_Of (Item : Speex_Decoder; Packet : Byte_Array) return Natural;

private

   type Samples_Access is access Buffers.Float_Samples;

   type Speex_Decoder is new Packet_Decoder with record
      Stream  : Stream_Info;
      State   : Internal.Speex.State;
      Samples : Samples_Access;  --  one channel after the other, each of Room frames
      Room    : Natural := 0;
   end record;

   overriding procedure Finalize (Item : in out Speex_Decoder);

end Audiolib.Internal.Codecs.Speex;
