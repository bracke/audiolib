with Interfaces;
with Audiolib.Buffers;
with Audiolib.Descriptions;

--  WavPack blocks: the published block format (docs/STANDARDS.md) and the decoding of one block to one or two channels.
package Audiolib.Internal.WavPack is

   use type Byte_Offset;
   use type Interfaces.Unsigned_32;

   --  Why a block is refused.
   type Problem is
     (No_Problem,
      Bad_Header,        --  not a block header, or impossible values in it
      Unsupported_DSD,   --  one-bit sound
      Bad_Data,          --  contradicting or missing parts, or samples that end too early
      Bad_Checksum);     --  the samples differ from what was packed

   --  The bytes of a block header.
   Header_Bytes : constant := 32;

   --  The most samples per channel the format allows in a block.
   Max_Samples : constant := 131_072;

   --  A block header. In Matroska only Samples, Flags and Checksum are stored.
   type Block_Header is record
      Bytes       : Byte_Count := 0;   --  the whole block with its header
      Version     : Natural := 0;
      First       : Frame_Count := 0;  --  the first sample of the block in the file
      Total_Known : Boolean := False;
      Total       : Frame_Count := 0;  --  of the file; meaningful in the block with First = 0
      Samples     : Natural := 0;      --  0 for blocks without sound
      Flags       : Interfaces.Unsigned_32 := 0;
      Checksum    : Interfaces.Unsigned_32 := 0;
   end record;

   function Is_Mono (Flags : Interfaces.Unsigned_32) return Boolean is ((Flags and 16#4#) /= 0);
   function Is_Float (Flags : Interfaces.Unsigned_32) return Boolean is ((Flags and 16#80#) /= 0);
   function Is_First (Flags : Interfaces.Unsigned_32) return Boolean is ((Flags and 16#800#) /= 0);
   function Is_Last (Flags : Interfaces.Unsigned_32) return Boolean is ((Flags and 16#1000#) /= 0);
   function Is_DSD (Flags : Interfaces.Unsigned_32) return Boolean is ((Flags and 16#8000_0000#) /= 0);

   --  The bits of a sample as stored: 8, 16, 24 or 32.
   function Sample_Bits (Flags : Interfaces.Unsigned_32) return Positive is (8 * (Natural (Flags and 3) + 1));

   --  Whether Data holds a plausible block header at At_Byte.
   procedure Parse_Header (Data : Byte_Array; At_Byte : Byte_Offset; Header : out Block_Header; Result : out Problem);

   --  What the parts of the first block of a frame say about the stream.
   type Stream_Info is record
      Sample_Rate : Natural := 0;        --  0 when a rate of its own is missing
      Channels    : Natural := 0;
      Mask_Known  : Boolean := False;
      Mask        : Interfaces.Unsigned_32 := 0;
      Kind        : Descriptions.Sample_Kind := Descriptions.Integer_Samples;
      Bits        : Natural := 0;
   end record;

   --  Read the stream information from the header and the parts of a frame's first block.
   procedure Describe (Header : Block_Header; Parts : Byte_Array; Info : out Stream_Info; Result : out Problem);

   --  Decode a block into channel Channel of Into and, unless it is mono, the next. Into is prepared for the samples;
   --  after a problem its contents mean nothing.
   procedure Decode
     (Header  : Block_Header;
      Parts   : Byte_Array;
      Into    : in out Buffers.Buffer;
      Channel : Channel_Index;
      Result  : out Problem)
     with Pre => Header.Samples in 1 .. Max_Samples and then Into.Capacity >= Header.Samples
                 and then Channel + (if Is_Mono (Header.Flags) then 0 else 1) <= Into.Channels;

end Audiolib.Internal.WavPack;
