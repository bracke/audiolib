with Audiolib.Internal.MSB_Bits;

--  MPEG audio, Layers I, II and III, of MPEG-1 (32 to 48 kHz), MPEG-2 (16 to 24 kHz) and the common extension MPEG-2.5
--  (8 to 12 kHz): frame headers and the frame decoder (ISO/IEC 11172-3 and 13818-3; docs/STANDARDS.md names the source
--  read for them).
--
--  A Layer III frame may take its data from the frames before it, at most Reservoir_Bytes of them. The decoder keeps
--  these bytes, the overlap of the inverse transform and the history of the synthesis filter from frame to frame.
package Audiolib.Internal.MPEG_Audio is

   use type Byte_Offset;

   Header_Bytes    : constant := 4;
   Reservoir_Bytes : constant := 511;
   Max_Samples     : constant := 1_152;

   --  The longest frame: Layer II at 384 kbit/s and 32 kHz has 1728 bytes, Layer I at 448 kbit/s 672. Free-format
   --  frames may be longer; more than this is not looked for.
   Max_Frame : constant := 2_304;

   type Version_Kind is (MPEG_1, MPEG_2, MPEG_2_5);
   subtype Layer_Number is Positive range 1 .. 3;
   type Channel_Mode is (Stereo, Joint_Stereo, Dual_Channel, Mono);

   type Frame_Header is record
      Version     : Version_Kind := MPEG_1;
      Layer       : Layer_Number := 3;
      Checked     : Boolean := False;         --  16 bits of checksum follow the header; they are not checked
      Kbps        : Natural := 0;             --  0: free format
      Rate_Index  : Natural range 0 .. 2 := 0;
      Sample_Rate : Positive := 44_100;
      Mode        : Channel_Mode := Stereo;
      Extension   : Natural range 0 .. 3 := 0;
      Channels    : Positive range 1 .. 2 := 2;
      Samples     : Positive range 384 .. Max_Samples := Max_Samples;
      Padding     : Natural range 0 .. 4 := 0;     --  bytes
      Frame_Bytes : Natural := 0;             --  with header and padding; 0 in free format
   end record;

   --  Read the header at Data (From). Valid says whether there is one.
   procedure Parse_Header (Data : Byte_Array; From : Byte_Offset; Header : out Frame_Header; Valid : out Boolean)
     with Pre => From >= Data'First;

   --  Whether two frames can follow each other in a stream: the same version, layer and sampling rate, both or
   --  neither in free format. The channels may change.
   function Same_Stream (Left, Right : Frame_Header) return Boolean is
     (Left.Version = Right.Version and then Left.Layer = Right.Layer and then Left.Rate_Index = Right.Rate_Index
      and then (Left.Kbps = 0) = (Right.Kbps = 0));

   --  The size of the side information of a Layer III frame.
   function Side_Bytes (Header : Frame_Header) return Positive is
     (if Header.Version = MPEG_1 then (if Header.Channels = 1 then 17 else 32)
      else (if Header.Channels = 1 then 9 else 17));

   --  What is wrong with a frame.
   type Problem is
     (No_Problem,
      Missing_Data,       --  data of frames before the first one given; the frame is silent
      Cut_Off,            --  the frame ends inside its data
      Bad_Side_Info,      --  reserved values
      Bad_Data);          --  codes beyond the frame's data

   subtype Damage is Problem range Cut_Off .. Bad_Data;

   type Decoder is tagged limited private;

   --  Forget everything of the frames before.
   procedure Reset (Item : in out Decoder);

   --  Decode the frame that Frame holds, header and all. With Missing_Data it is silence of its length; with a Damage,
   --  the samples are not to be used, and the next frame continues.
   procedure Decode_Frame (Item : in out Decoder; Frame : Byte_Array; Header : Frame_Header; Result : out Problem)
     with Pre => Frame'Length in Header_Bytes .. Max_Frame + 4;

   --  Sample Index (from 0) of Channel (1 or 2) of the decoded frame; full scale is 1.0.
   function Sample (Item : Decoder; Channel : Positive; Index : Natural) return Long_Float
     with Pre => Channel <= 2 and then Index < Max_Samples, Inline;

private

   Bands : constant := 32;
   Lines : constant := 576;

   subtype Channel_Index is Positive range 1 .. 2;
   type Sample_Block is array (Natural range <>) of Long_Float;
   type Output_Planes is array (Channel_Index) of Sample_Block (0 .. Max_Samples - 1);
   type Line_Planes is array (Channel_Index) of Sample_Block (0 .. Lines - 1);
   type Phases is array (0 .. 15) of Sample_Block (0 .. 63);
   type Phase_Planes is array (Channel_Index) of Phases;

   --  A scale factor of every band, as sent; short bands count per window.
   type Factor_List is array (0 .. 38) of Natural;
   type Factor_Lists is array (Channel_Index) of Factor_List;

   type Decoder is tagged limited record
      Output    : Output_Planes := [others => [others => 0.0]];
      Overlap   : Line_Planes := [others => [others => 0.0]];
      History   : Phase_Planes := [others => [others => [others => 0.0]]];
      Newest    : Natural range 0 .. 15 := 0;
      Reservoir : Byte_Array (0 .. Reservoir_Bytes - 1) := [others => 0];
      Kept      : Natural range 0 .. Reservoir_Bytes := 0;       --  the last Kept bytes of Reservoir count
      Factors   : Factor_Lists := [others => [others => 0]];     --  of the granule before, for Layer III
      Bits      : MSB_Bits.Reader;
   end record;

   function Sample (Item : Decoder; Channel : Positive; Index : Natural) return Long_Float is
     (Item.Output (Channel) (Index));

end Audiolib.Internal.MPEG_Audio;
