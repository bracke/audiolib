with Audiolib.Buffers;
with Audiolib.Internal.DTS;
with Audiolib.Internal.DTS_Express;
with Audiolib.Internal.DTS_Lossless;
with Audiolib.Internal.DTS_Speakers;

--  Whole DTS and DTS-HD frames: a core with the extension substreams behind it, or substreams without a core. The best
--  sound that a frame holds is decoded: the lossless one, else the core with its extensions, else DTS Express.
--
--  A stream keeps one form. Where a frame has no lossless sound, or a damaged one, the core stands in for it, brought
--  to the stream's sampling rate and resolution.
package Audiolib.Internal.DTS_Frames is

   use type Byte_Offset;

   --  What is decoded of a stream.
   --  @enum Everything All that is there.
   --  @enum Without_Heights All but the height channels, which then stay part of the others.
   --  @enum Core_Only The core without any extension.
   type Extent_Of_Sound is (Everything, Without_Heights, Core_Only);

   --  What a stream gives.
   --  @field Bits The resolution of integer samples, 16 or 24, or 0 for float samples.
   --  @field Unit_Frames The sample frames of a frame without a core, which its header does not tell.
   --  @field Known Whether Layout is the stream's; otherwise it was guessed from the channel count.
   type Stream_Info is record
      Sample_Rate : Natural := 0;
      Layout      : DTS_Speakers.Channel_Layout;
      Bits        : Natural := 0;
      Unit_Frames : Natural := 0;
      Known       : Boolean := False;
      Extent      : Extent_Of_Sound := Everything;
   end record;

   --  Why a frame has no sound.
   type Failure is (Nothing, Cut_Off, Damaged, Unsupported, Too_Large);

   --  Where a frame lies.
   --  @field Has_Core Whether it starts with a core, which Header describes.
   --  @field Behind The first byte behind it, or behind the data when these end within it.
   type Unit is record
      Has_Core : Boolean := False;
      Header   : DTS.Frame_Header;
      Behind   : Byte_Offset := 0;
   end record;

   --  Whether an extension substream starts at From, and its number in the frame.
   function Is_Substream (Data : Byte_Array; From : Byte_Offset) return Boolean
     with Pre => From >= Data'First;
   function Substream_Number (Data : Byte_Array; From : Byte_Offset) return Natural
     with Pre => From >= Data'First and then From + 5 <= Data'Last;

   --  Find the end of the frame at From. Problem is that of the core's header if there is no frame.
   procedure Measure (Data : Byte_Array; From : Byte_Offset; Item : out Unit; Problem : out DTS.Problem)
     with Pre => From >= Data'First;

   --  The sample frames that a frame gives in a stream, or 0 when its rate does not go with the stream's.
   function Frames_Of (Item : Unit; Stream : Stream_Info) return Natural;

   type Decoder is tagged limited private;

   --  The memory that every decoder holds. Lossless sound and DTS Express take more when they turn up.
   function Memory return Byte_Count;

   --  Allocate and clear the state; Room is all the memory it may use. May raise Storage_Error.
   procedure Prepare (Item : in out Decoder; Room : Byte_Count)
     with Pre => Room >= Memory;

   function Initialized (Item : Decoder) return Boolean;

   --  Forget the history.
   procedure Reset (Item : in out Decoder)
     with Pre => Initialized (Item);

   --  Find out from the frame at From what its stream gives, within the most channels and the highest sampling rate
   --  where leaving something out can do so. Later tells that the stream has lossless sound which this frame does not
   --  hold yet, so that a later frame describes it better.
   procedure Learn
     (Item          : in out Decoder;
      Data          : Byte_Array;
      From          : Byte_Offset;
      Most_Channels : Natural;
      Highest_Rate  : Natural;
      Stream        : out Stream_Info;
      Later         : out Boolean;
      Result        : out Failure)
     with Pre => Initialized (Item) and then From >= Data'First;

   --  Decode the frame at From. A guessed layout becomes that of the frame, and Adopted then tells so.
   procedure Decode
     (Item    : in out Decoder;
      Data    : Byte_Array;
      From    : Byte_Offset;
      Stream  : in out Stream_Info;
      Adopted : out Boolean;
      Result  : out Failure)
     with Pre => Initialized (Item) and then From >= Data'First;

   --  Why there is no sound, or what was left out of it; empty when all is well.
   function Reason (Item : Decoder) return String;

   --  The sample frames of the last frame.
   function Frames (Item : Decoder) return Natural;

   --  Samples of a channel of the stream from First on. A channel that the frame does not have is silent.
   procedure Get
     (Item : Decoder; Channel : Positive; First : Natural; Into : out Buffers.Float_Samples)
     with Pre => Initialized (Item) and then Channel <= DTS_Speakers.Max_Channels
                 and then First + Into'Length <= Frames (Item);
   procedure Get
     (Item : Decoder; Channel : Positive; First : Natural; Bits : Positive; Into : out Buffers.Integer_Samples)
     with Pre => Initialized (Item) and then Channel <= DTS_Speakers.Max_Channels and then Bits in 16 | 24
                 and then First + Into'Length <= Frames (Item);

private

   --  Which decoder has the last frame.
   type Source_Kind is (No_Source, Plain_Core, Exact_Core, Whole, Low_Rate);

   type Channel_Values is array (1 .. DTS_Speakers.Max_Channels) of Long_Float;

   subtype Reason_Text is String (1 .. 100);

   --  @field Times How often the samples of the core are repeated, with a straight line between them.
   --  @field Past The last sample of each channel of the stream, where such a line starts.
   --  @field Followed Whether the integer synthesis of the core has seen the frame before.
   --  @field Rate The rate at which the core was last decoded beside lossless sound.
   type Decoder is tagged limited record
      Core          : DTS.Decoder;
      Lossless      : DTS_Lossless.Decoder;
      Express       : DTS_Express.Decoder;
      Room          : Byte_Count := 0;
      Has_Lossless  : Boolean := False;
      Mapped        : Boolean := True;
      Source        : Source_Kind := No_Source;
      Routes        : DTS_Speakers.Routing := [others => 0];
      Times         : Positive := 1;
      Past          : Channel_Values := [others => 0.0];
      Followed      : Boolean := False;
      Rate          : DTS.Rate_Choice := DTS.Core_Rate;
      Frames        : Natural := 0;
      Text          : Reason_Text := [others => ' '];
      Text_Length   : Natural range 0 .. Reason_Text'Last := 0;
   end record;

   function Memory return Byte_Count is (DTS.Memory);
   function Initialized (Item : Decoder) return Boolean is (DTS.Initialized (Item.Core));
   function Reason (Item : Decoder) return String is (Item.Text (1 .. Item.Text_Length));
   function Frames (Item : Decoder) return Natural is (Item.Frames);

end Audiolib.Internal.DTS_Frames;
