with Interfaces;
with Audiolib.Buffers;
with Audiolib.Encoders;

--  Sound for the encoders, and streams that they make of it. The digests are those of streams that FFmpeg 6.1.1 was
--  seen to decode to the same samples (docs/TESTING.md).
package Audiolib_Fixtures.Encoded is

   --  What the sound is like.
   --  @enum Tones Some sine waves, other ones in every channel but alike in the first two.
   --  @enum Noise Random samples of the full range.
   --  @enum Silence Zeros.
   --  @enum Extremes The largest and the smallest sample in turn, for a random time each.
   --  @enum Sparse Zeros with a sample here and there.
   --  @enum Coarse Tones whose low four bits are zero.
   type Sound_Kind is (Tones, Noise, Silence, Extremes, Sparse, Coarse);

   --  A sample of Bits bits; the same on every machine.
   function Sample
     (Kind : Sound_Kind; Channel : Positive; Frame : Natural; Bits : Positive) return Interfaces.Integer_32
     with Pre => Bits in 4 .. 32;

   --  Fill Into with Frames frames from First on.
   procedure Fill
     (Into : in out Audiolib.Buffers.Buffer; Kind : Sound_Kind; Channels, Bits : Positive; First : Natural;
      Frames : Positive);

   type Text is access constant String;

   --  A stream: the sound, its frames and what to encode it with.
   type Case_Info is record
      Name   : Text;
      Kind   : Sound_Kind;
      Frames : Positive;
      Want   : Audiolib.Encoders.Settings;
      Digest : Text;
   end record;

   type Case_Array is array (Positive range <>) of Case_Info;

   --  Streams that whole numbers alone decide, so that they are the same everywhere.
   function Cases return Case_Array;

   --  The setup and the packets of a stream, one after the other.
   function Stream (Item : Case_Info) return Audiolib.Byte_Array;

end Audiolib_Fixtures.Encoded;
