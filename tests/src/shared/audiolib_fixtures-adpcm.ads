--  @summary
--  ADPCM blocks for the tests.
--  @description
--  An original encoder for the tests writes a known signal as Microsoft ADPCM, IMA ADPCM in the blocks of WAVE and
--  IMA ADPCM in the blocks of QuickTime, with stretches of arbitrary codes. Along with each code it computes, from the
--  published formulas and apart from the library, the sample that a decoder must give. FFmpeg's decoder has given the
--  same samples (`make_adpcm_oracle`; of IMA ADPCM in WAVE, whose steps FFmpeg rounds in another way, nearly the same),
--  and Digest pins the blocks for which it did.
package Audiolib_Fixtures.ADPCM is

   --  The block layouts.
   type Variant is (Microsoft, DVI, QuickTime);

   --  How a stream is written.
   --  @field Kind The block layout.
   --  @field Channels The channel count.
   --  @field Block_Bytes The bytes of a block, of all channels together.
   --  @field Blocks The number of blocks.
   --  @field Rate The sampling rate.
   --  @field Wild Whether every fourth block has arbitrary codes.
   type Shape is record
      Kind        : Variant := Microsoft;
      Channels    : Positive := 1;
      Block_Bytes : Positive := 256;
      Blocks      : Positive := 9;
      Rate        : Positive := 22_050;
      Wild        : Boolean := True;
   end record;

   --  The frames of a whole block.
   function Block_Frames (Item : Shape) return Positive;

   --  The samples of a stream, by channel and frame.
   type Sample_Array is array (Positive range <>, Natural range <>) of Interfaces.Integer_32;

   --  Write the blocks of a stream and the samples they hold.
   procedure Write (Item : Shape; Data : in out Builder; Samples : out Sample_Array);

   --  The blocks alone.
   function Blocks (Item : Shape) return Byte_Array;

   --  The WAVEFORMATEX of a stream; an ima4 stream has none.
   function Format (Item : Shape) return Byte_Array;

   --  A WAVE file (Microsoft, DVI) or a Core Audio file (QuickTime). Frames, when not 0, is stated in a fact chunk.
   function File (Item : Shape; Frames : Natural := 0) return Byte_Array;

   type Text is access constant String;

   --  A stream that FFmpeg's decoder has confirmed.
   --  @field Name The name.
   --  @field Shape How it is written.
   --  @field Digest The SHA-256 of its blocks.
   type Case_Info is record
      Name   : Text;
      Shape  : ADPCM.Shape;
      Digest : Text;
   end record;

   type Case_Array is array (Positive range <>) of Case_Info;

   function Cases return Case_Array;

end Audiolib_Fixtures.ADPCM;
