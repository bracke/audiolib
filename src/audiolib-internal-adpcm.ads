with Interfaces;
with Audiolib.Buffers;

--  Adaptive differential PCM with 4-bit codes: Microsoft ADPCM and IMA ADPCM (the DVI algorithm of the IMA Digital
--  Audio Recommended Practices), the latter in the blocks of WAVE files and in those of QuickTime.
package Audiolib.Internal.ADPCM is

   use type Byte_Offset;

   --  The block layouts: Microsoft ADPCM (format tag 2), IMA ADPCM in WAVE blocks (tag 17), in QuickTime's (ima4).
   type Variant is (Microsoft, DVI, QuickTime);

   --  A pair of predictor coefficients, in 256ths.
   type Coefficient_Pair is record
      First, Second : Integer := 0;
   end record;

   type Coefficient_Array is array (Natural range 0 .. 255) of Coefficient_Pair;

   --  The coefficient pairs of every Microsoft ADPCM stream.
   Standard_Pairs : constant := 7;

   --  How a stream is cut into blocks. Block_Bytes and Block_Frames are of all channels together.
   type Block_Format is record
      Kind         : Variant := QuickTime;
      Channels     : Channel_Count := 1;
      Block_Bytes  : Positive := 34;
      Block_Frames : Positive := 64;
      Pairs        : Positive := Standard_Pairs;
      Coefficients : Coefficient_Array;
   end record;

   --  What is wrong with a WAVEFORMATEX.
   type Problem is (No_Problem, Bad_Bits, Bad_Channels, Bad_Align, Bad_Coefficients);

   --  The blocks of an ima4 stream: 34 bytes for each channel in turn.
   function QuickTime_Format (Channels : Channel_Index) return Block_Format is
     (Kind => QuickTime, Channels => Channels, Block_Bytes => 34 * Channels, Block_Frames => 64, others => <>);

   --  Read a WAVEFORMATEX of format tag 2 or 17 with at least 16 bytes and at least one channel.
   procedure Parse (Data : Byte_Array; Result : out Block_Format; Fault : out Problem)
     with Pre => Data'Length >= 16;

   --  The frames in a block of which only the first Bytes bytes are there.
   function Frames_In (Format : Block_Format; Bytes : Natural) return Natural;

   --  The predictor of each channel. Only QuickTime blocks use what the block before left.
   type State is private;

   --  Forget the block before.
   procedure Reset (Item : in out State);

   --  Decode Frames_In (Format, Data'Length) frames of one block into Into from frame At_Frame; Into is prepared for
   --  16-bit integers and has room for them. A block whose header is not valid gives silence, and Valid is False.
   procedure Decode
     (Item     : in out State;
      Format   : Block_Format;
      Data     : Byte_Array;
      Into     : in out Buffers.Buffer;
      At_Frame : Natural;
      Valid    : out Boolean)
     with Pre => Data'Length <= Format.Block_Bytes;

private

   type IMA_State is record
      Predictor : Interfaces.Integer_32 := 0;
      Index     : Natural range 0 .. 88 := 0;
   end record;

   type IMA_State_Array is array (Channel_Index) of IMA_State;

   type State is record
      Known    : Boolean := False;
      Channels : IMA_State_Array;
   end record;

end Audiolib.Internal.ADPCM;
