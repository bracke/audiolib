with Audiolib.Descriptions;
with Interfaces;

--  The access units of MLP (Meridian Lossless Packing) and Dolby TrueHD: lossless sound in up to three substreams that
--  build on each other. The first gives two channels, all of them together give every channel.
--
--  No description of the format is freely available. It was learnt from an open decoder; docs/STANDARDS.md names it.
package Audiolib.Internal.MLP is

   use type Byte_Offset;

   Max_Channels : constant := 8;

   --  The most samples of a unit.
   Max_Frames : constant := 160;

   --  The most bytes of a unit, and those that tell its length and whether a major sync starts it.
   Max_Unit_Bytes : constant := 8_190;
   Header_Bytes   : constant := 8;

   --  @enum Nothing No problem.
   --  @enum Waiting No major sync since the start, a damaged unit or the end of a stream.
   --  @enum Cut_Off The unit is not complete.
   --  @enum Damaged The unit is invalid.
   --  @enum Unsupported The unit is valid but beyond this decoder.
   type Failure is (Nothing, Waiting, Cut_Off, Damaged, Unsupported);

   --  For each channel in the order of the stream its place in the output.
   type Channel_Order is array (0 .. Max_Channels - 1) of Natural range 0 .. Max_Channels - 1;
   --  What a major sync says of the stream.
   --  @field TrueHD Dolby TrueHD, otherwise MLP.
   --  @field Bits The bits of a sample: 16, 20 or 24.
   --  @field Positions The loudspeakers in output order.
   --  @field Unit_Frames The samples of a unit; the last one of a stream may have fewer.
   --  @field Substreams The substreams of a unit.
   --  @field Presentations Which substreams give which channels, as TrueHD codes it.
   --  @field Order For each channel in the order of the stream its place in the output.
   type Stream_Info is record
      TrueHD        : Boolean := False;
      Sample_Rate   : Natural := 0;
      Bits          : Natural := 0;
      Channels      : Natural range 0 .. Max_Channels := 0;
      Positions     : Descriptions.Position_Array := [others => Descriptions.Unassigned];
      Unit_Frames   : Natural range 0 .. Max_Frames := 0;
      Substreams    : Natural range 0 .. 15 := 0;
      Presentations : Byte := 0;
      Order         : Channel_Order := [others => 0];
   end record;

   --  The length of the unit at From in bytes, or 0 when none can start there; Major tells whether it begins with a
   --  major sync, where decoding can start.
   procedure Measure (Data : Byte_Array; From : Byte_Offset; Length : out Natural; Major : out Boolean)
     with Pre => From >= Data'First;

   --  Whether the parity over the header of the unit at From, and the checksum of its major sync, are right. Info says
   --  how many substreams there are; that of a major sync comes from itself.
   function Plausible (Data : Byte_Array; From : Byte_Offset; Info : Stream_Info) return Boolean
     with Pre => From >= Data'First;

   --  The most bytes that Plausible looks at.
   Plausible_Bytes : constant := 128;

   --  Read the major sync of the unit at From, which has Bytes bytes.
   procedure Read_Sync
     (Data : Byte_Array; From : Byte_Offset; Info : out Stream_Info; Bytes : out Natural; Problem : out Failure)
     with Pre => From >= Data'First;

   --  Whether the unit Data ends with the mark of the end of a stream; it may then have fewer samples than others.
   --  Other units may look like it, so only decoding makes sure.
   function May_End_Stream (Data : Byte_Array; Info : Stream_Info) return Boolean;

   type Decoder is tagged limited private;

   --  Forget everything; the next unit that gives sound is one with a major sync.
   procedure Reset (Item : in out Decoder);

   --  Whether a major sync was read since the last Reset, damaged unit or end of a stream.
   function Started (Item : Decoder) return Boolean;

   --  Decode the unit Data. After a problem no unit gives sound up to the next major sync.
   procedure Decode (Item : in out Decoder; Data : Byte_Array; Problem : out Failure)
     with Pre => Data'Length <= Max_Unit_Bytes;

   --  What was wrong with the last unit.
   function Reason (Item : Decoder) return String;

   --  Whether the checksum over the sound since the major sync before the last one differs from the encoder's.
   function Check_Failed (Item : Decoder) return Boolean;

   --  The stream, and the samples of the last unit.
   function Info (Item : Decoder) return Stream_Info;
   function Frames (Item : Decoder) return Natural;

   --  Sample At_Frame of the last unit in Channel (1 .. Channels, in output order), with Info.Bits bits.
   function Sample (Item : Decoder; Channel : Positive; At_Frame : Natural) return Integer
     with Pre => Channel <= Info (Item).Channels and then At_Frame < Frames (Item);

private

   subtype Value is Interfaces.Integer_32;
   subtype Word is Interfaces.Unsigned_32;

   Max_Substreams : constant := 3;
   Max_Matrices   : constant := 8;
   Fir_Order      : constant := 8;
   Iir_Order      : constant := 4;

   --  Channels as the matrices see them: two of noise may follow the coded ones.
   subtype Channel_Index is Natural range 0 .. Max_Channels - 1;
   subtype Matrix_Index is Natural range 0 .. Max_Channels + 1;

   type Coefficients is array (1 .. Fir_Order) of Value;

   --  Past holds the values before the next sample, the latest first.
   type Filter is record
      Order : Natural range 0 .. Fir_Order := 0;
      Shift : Natural range 0 .. 15 := 0;
      Coeff : Coefficients := [others => 0];
      Past  : Coefficients := [others => 0];
   end record;

   type Channel_State is record
      Fir, Iir : Filter;
      Offset   : Value := 0;
      Codebook : Natural range 0 .. 3 := 0;
      Low_Bits : Natural range 0 .. 31 := 24;
      Step     : Natural range 0 .. 15 := 0;
   end record;
   type Channel_States is array (Channel_Index) of Channel_State;

   type Matrix_Coefficients is array (Matrix_Index) of Value;
   type Matrix is record
      Target      : Channel_Index := 0;
      Bypass      : Boolean := False;
      Coeff       : Matrix_Coefficients := [others => 0];
      Noise_Shift : Natural range 0 .. 15 := 0;
   end record;
   type Matrix_List is array (1 .. Max_Matrices) of Matrix;

   type Shift_List is array (Channel_Index) of Natural range 0 .. 7;
   type Presence is array (0 .. 7) of Boolean;

   type Substream is record
      Ready       : Boolean := False;     --  a restart header was read since the last major sync
      Table_Noise : Boolean := False;     --  noise from the table instead of two noise channels
      First       : Natural range 0 .. Max_Channels := 0;     --  one more than Last when there are no channels
      Last        : Channel_Index := 0;
      Last_Matrix : Channel_Index := 0;
      Noise_Shift : Natural range 0 .. 15 := 0;
      Seed        : Word := 0;
      Has_Lengths : Boolean := False;
      Present     : Presence := [others => True];
      Block       : Natural range 0 .. Max_Frames := 8;
      Done        : Natural range 0 .. Max_Frames := 0;
      Matrices    : Natural range 0 .. Max_Matrices := 0;
      Matrix      : Matrix_List;
      Out_Shift   : Shift_List := [others => 0];
      Source      : Channel_Order := [others => 0];   --  for each output channel the one of the matrices
      Channel     : Channel_States;
      Ended       : Boolean := False;
   end record;
   type Substream_List is array (0 .. Max_Substreams - 1) of Substream;

   type Plane is array (0 .. Max_Frames - 1) of Value;
   type Plane_List is array (Matrix_Index) of Plane;
   type Bit_Plane is array (0 .. Max_Frames - 1) of Value range 0 .. 1;
   type Bit_Plane_List is array (1 .. Max_Matrices) of Bit_Plane;

   type Decoder is tagged limited record
      Started  : Boolean := False;
      Stream   : Stream_Info;
      Subs     : Substream_List;
      Planes   : Plane_List := [others => [others => 0]];
      Output   : Plane_List := [others => [others => 0]];
      Bypassed : Bit_Plane_List := [others => [others => 0]];
      Frames   : Natural range 0 .. Max_Frames := 0;
      Checking : Boolean := False;        --  Check covers the sound since the last restart header
      Check    : Word := 0;
      Failed   : Boolean := False;
      Text     : String (1 .. 80) := [others => ' '];
      Length   : Natural range 0 .. 80 := 0;
   end record;

   function Started (Item : Decoder) return Boolean is (Item.Started);
   function Check_Failed (Item : Decoder) return Boolean is (Item.Failed);
   function Info (Item : Decoder) return Stream_Info is (Item.Stream);
   function Frames (Item : Decoder) return Natural is (Item.Frames);
   function Sample (Item : Decoder; Channel : Positive; At_Frame : Natural) return Integer is
     (Integer (Item.Output (Channel - 1) (At_Frame)));
   function Reason (Item : Decoder) return String is (Item.Text (1 .. Item.Length));

end Audiolib.Internal.MLP;
