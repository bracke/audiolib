with Ada.Containers.Vectors;
with Ada.Streams;
with Interfaces;

--  @summary
--  Deterministic fixture construction: a byte builder and closed-form sample signals.
--  @description
--  Fixtures are written by original Ada code from formulas, so expected decoded values are computed by
--  the same formulas, independently of the library under test. Nothing here is a production encoder.
package Audiolib_Fixtures is

   subtype Byte is Ada.Streams.Stream_Element;
   subtype Byte_Array is Ada.Streams.Stream_Element_Array;

   package Byte_Vectors is new Ada.Containers.Vectors (Natural, Byte, Ada.Streams."=");

   --  A growing byte buffer.
   type Builder is tagged record
      Data : Byte_Vectors.Vector;
   end record;

   procedure U8 (B : in out Builder; Value : Natural);
   procedure U16_LE (B : in out Builder; Value : Natural);
   procedure U32_LE (B : in out Builder; Value : Interfaces.Unsigned_32);
   procedure U16_BE (B : in out Builder; Value : Natural);
   procedure U32_BE (B : in out Builder; Value : Interfaces.Unsigned_32);
   procedure Text (B : in out Builder; Value : String);
   procedure Bytes (B : in out Builder; Value : Byte_Array);

   --  Append the Width low bytes of Value in the given order.
   procedure Word (B : in out Builder; Value : Interfaces.Unsigned_64; Width : Positive; Big_Endian : Boolean);

   --  Overwrite 4 bytes at Position (0-based), little-endian.
   procedure Patch_U32_LE (B : in out Builder; Position : Natural; Value : Interfaces.Unsigned_32);

   function Length (B : Builder) return Natural is (Natural (B.Data.Length));

   function To_Array (B : Builder) return Byte_Array;

   --  The integer sample of Channel (from 1) at Frame with Bits significant bits: a deterministic mixture of
   --  a slow ramp, pseudo-random values and the extreme values -2 ** (Bits - 1) and 2 ** (Bits - 1) - 1.
   function Integer_Signal (Channel : Positive; Frame : Natural; Bits : Positive) return Interfaces.Integer_64
     with Pre => Bits <= 32;

   --  A float sample exactly representable in binary32 (Single) or binary64, in -1.0 .. 1.0.
   function Float_Signal (Channel : Positive; Frame : Natural; Single : Boolean) return Long_Float;

   --  How a generated WAV file stores its samples.
   --  @field Float_Samples IEEE float (format 3) instead of integer PCM (format 1).
   --  @field Container The stored bits (8, 16, 24, 32, or 32 and 64 for floats).
   --  @field Valid The significant bits (Container unless the file is extensible).
   --  @field Extensible Use WAVE_FORMAT_EXTENSIBLE.
   --  @field Mask The channel mask of an extensible file.
   type WAV_Shape is record
      Float_Samples : Boolean := False;
      Container     : Positive := 16;
      Valid         : Positive := 16;
      Extensible    : Boolean := False;
      Mask          : Interfaces.Unsigned_32 := 0;
   end record;

   --  The byte encoding of one sample of Channel at Frame stored as Shape says (little-endian).
   procedure Put_Sample (B : in out Builder; Shape : WAV_Shape; Channel : Positive; Frame : Natural);

   --  A WAV file of Frames frames: RIFF header, "fmt ", optional LIST INFO tags (Tags), optional odd-sized
   --  "junk" chunk before the data (Odd_Chunk), "data".
   function WAV_File
     (Channels  : Positive;
      Rate      : Positive;
      Frames    : Natural;
      Shape     : WAV_Shape;
      Tags      : Boolean := False;
      Odd_Chunk : Boolean := False) return Byte_Array;

   --  How a generated PCM packet stores its samples.
   --  @field Float_Samples IEEE float samples.
   --  @field Unsigned_Samples Integers offset by half their range.
   --  @field Container The stored bits.
   --  @field Valid The significant bits (left-justified in the container).
   --  @field Big_Endian Most significant byte first.
   type Packet_Shape is record
      Float_Samples    : Boolean := False;
      Unsigned_Samples : Boolean := False;
      Container        : Positive := 16;
      Valid            : Positive := 16;
      Big_Endian       : Boolean := False;
   end record;

   --  Frames interleaved frames of Channels channels of the signals, from frame First.
   function PCM_Packet
     (Channels : Positive;
      Frames   : Natural;
      Shape    : Packet_Shape;
      First    : Natural := 0) return Byte_Array;

   --  64-bit FNV-1a of bytes.
   function FNV (Data : Byte_Array) return Interfaces.Unsigned_64;

end Audiolib_Fixtures;
