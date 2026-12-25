with Ada.Containers.Vectors;

--  @summary
--  A FLAC encoder for generated fixtures (RFC 9639).
--  @description
--  It writes streams whose every frame uses the coding a Stream_Spec chooses, so that the decoder's paths are
--  exercised on purpose: constant, verbatim, fixed (orders 0 to 4) and linear predictor (orders 1 to 32)
--  subframes, partition orders, 4 and 5-bit Rice parameters, escaped partitions (with 0 bits when a partition
--  is silent), wasted bits, the four channel assignments, every frame header block size and sample rate code,
--  fixed and variable block sizes, seek tables and Vorbis comments. Its CRCs and bit writer are its own; the
--  library's are not used. Sample gives the exact samples every frame holds.
package Audiolib_Fixtures.FLAC is

   --  How subframes are coded.
   --  @enum Constant_Subframe One sample per block (the signal is held constant per block).
   --  @enum Verbatim_Subframe Every sample unencoded.
   --  @enum Fixed_Subframe A fixed predictor of order Order (0 .. 4).
   --  @enum LPC_Subframe A linear predictor of order Order (1 .. 32).
   type Subframe_Kind is (Constant_Subframe, Verbatim_Subframe, Fixed_Subframe, LPC_Subframe);

   --  How the channels of a stereo frame are coded.
   type Assignment_Kind is (Independent, Left_Side, Side_Right, Mid_Side);

   --  What a generated stream holds and how it is coded.
   --  @field Channels 1 to 8.
   --  @field Rate The sample rate.
   --  @field Bits Bits per sample, 4 to 32.
   --  @field Signal_Bits The amplitude of the signal in bits (0: Bits); predictors at 32 bits need less.
   --  @field Frames The samples per channel.
   --  @field Block The block size (the largest one with Variable).
   --  @field Variable Variable block sizes between 16 and Block.
   --  @field Kind The subframe coding.
   --  @field Order The predictor order.
   --  @field Precision The LPC coefficient precision, 1 to 15.
   --  @field Shift The LPC shift, 0 to 15.
   --  @field Partition_Order The partition order wanted (lowered where a block does not allow it).
   --  @field Rice_Five 5-bit Rice parameters.
   --  @field Escape The first partition of every subframe is escaped.
   --  @field Silent_Blocks Every third block is silent.
   --  @field Wasted Wasted bits wanted (the signal has that many zero low bits).
   --  @field Assignment The stereo coding (two channels only).
   --  @field Rate_Code The sample rate is coded in the frame headers where a code exists.
   --  @field Bits_Code The bit depth is coded in the frame headers where a code exists.
   --  @field Uncommon_Block Block sizes are coded as uncommon 8 or 16-bit values.
   --  @field Seek_Table A seek table with a point every Seek_Every frames.
   --  @field Seek_Every Frames between seek points.
   --  @field Comments A Vorbis comment block.
   --  @field Mask A channel mask written as WAVEFORMATEXTENSIBLE_CHANNEL_MASK (0: none).
   --  @field Padding Bytes of a padding block (0: none).
   --  @field MD5 Whether STREAMINFO carries the MD5 (zero otherwise).
   type Stream_Spec is record
      Channels        : Positive := 2;
      Rate            : Positive := 44_100;
      Bits            : Positive := 16;
      Signal_Bits     : Natural := 0;
      Frames          : Natural := 20_000;
      Block           : Positive := 4_096;
      Variable        : Boolean := False;
      Kind            : Subframe_Kind := Fixed_Subframe;
      Order           : Natural := 2;
      Precision       : Positive := 12;
      Shift           : Natural := 10;
      Partition_Order : Natural := 2;
      Rice_Five       : Boolean := False;
      Escape          : Boolean := False;
      Silent_Blocks   : Boolean := False;
      Wasted          : Natural := 0;
      Assignment      : Assignment_Kind := Independent;
      Rate_Code       : Boolean := True;
      Bits_Code       : Boolean := True;
      Uncommon_Block  : Boolean := False;
      Seek_Table      : Boolean := False;
      Seek_Every      : Positive := 3;
      Comments        : Boolean := False;
      Mask            : Interfaces.Unsigned_32 := 0;
      Padding         : Natural := 0;
      MD5             : Boolean := True;
   end record;

   --  Frame start offsets in a generated file.
   package Offset_Vectors is new Ada.Containers.Vectors (Positive, Natural);

   --  The sample of Channel at Frame of a stream generated from Spec.
   function Sample (Spec : Stream_Spec; Channel : Positive; Frame : Natural) return Interfaces.Integer_64;

   --  The block sizes of the stream, in order.
   function Block_Size (Spec : Stream_Spec; Index : Positive) return Positive;

   --  Encode a stream. Audio_Start is the offset of the first frame; Frame_Starts the offset of every frame.
   procedure Encode
     (Spec         : Stream_Spec;
      File         : out Builder;
      Audio_Start  : out Natural;
      Frame_Starts : out Offset_Vectors.Vector);

   --  The whole encoded file.
   function File_Of (Spec : Stream_Spec) return Byte_Array;

   --  The metadata blocks of the stream (everything between "fLaC" and the first frame).
   function Metadata_Of (Spec : Stream_Spec) return Byte_Array;

   --  CRC-8 (x^8 + x^2 + x + 1) and CRC-16 (x^16 + x^15 + x^2 + 1), both from 0, bit by bit.
   function CRC_8 (Data : Byte_Array) return Natural;
   function CRC_16 (Data : Byte_Array) return Natural;

end Audiolib_Fixtures.FLAC;
