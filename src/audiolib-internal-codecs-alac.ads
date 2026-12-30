--  Packet-level ALAC (Apple Lossless), configured from the magic cookie a container carries. The format is defined
--  by Apple's published implementation (docs/STANDARDS.md); this is an independent implementation of it.
package Audiolib.Internal.Codecs.ALAC is

   --  What a magic cookie states.
   --  @field Frame_Length The samples per channel of a packet that does not state its own number.
   --  @field Bits The bits per sample.
   --  @field Mean_Factor The adaptation speed of the entropy code ("pb").
   --  @field First_Mean Its state at the start of a channel ("mb").
   --  @field Max_Parameter Its largest parameter ("kb").
   --  @field Channels The channel count.
   --  @field Sample_Rate The sampling rate.
   type Stream_Info is record
      Frame_Length  : Natural := 0;
      Bits          : Natural := 0;
      Mean_Factor   : Natural := 0;
      First_Mean    : Natural := 0;
      Max_Parameter : Natural := 0;
      Channels      : Channel_Count := 0;
      Sample_Rate   : Natural := 0;
   end record;

   --  Read a magic cookie. The wrappers of older files are skipped: a "frma" box, the header of an "alac" box, and
   --  the version and flags that start its payload.
   --  @param Data The configuration bytes.
   --  @param Info What they state.
   --  @param Diags Receives why they are refused.
   --  @param Status Ok, Malformed or Unsupported_Feature.
   procedure Parse_Setup
     (Data   : Byte_Array;
      Info   : out Stream_Info;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   --  The decoder.
   type ALAC_Decoder is new Packet_Decoder with private;

   overriding procedure Configure
     (Item   : in out ALAC_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Decode
     (Item   : in out ALAC_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Reset (Item : in out ALAC_Decoder);

   --  The channels in the order of the elements, by their number: the layouts of Apple's encoder.
   function Positions_Of (Channels : Channel_Count) return Descriptions.Position_Array;

private

   type Samples_Access is access Buffers.Integer_Samples;

   --  The channels of one element: a single channel, or a pair.
   type Element_Samples is array (1 .. 2) of Samples_Access;

   type ALAC_Decoder is new Packet_Decoder with record
      Bounds : Limits.Limits;
      Stream : Stream_Info;
      Upper  : Element_Samples;  --  the predicted samples
      Lower  : Element_Samples;  --  the low bits stored without coding
   end record;

   overriding procedure Finalize (Item : in out ALAC_Decoder);

end Audiolib.Internal.Codecs.ALAC;
