--  The Opus quality metric of RFC 6716 section 6.1 (the opus_compare tool of appendix A) at 48 kHz: a
--  pseudo-NMR over 21 bands of 480-sample windows, with frequency, temporal and cross-talk masking. A quality
--  of 0 is the conformance threshold, 100 an identical decode.
package Audiolib.Testing.Opus_Compare is

   --  16-bit samples as floats (-32768 .. 32767), channels interleaved.
   type Sample_Array is array (Natural range <>) of Float;

   --  The quality of Test against Reference.
   --  @param Reference The reference decode, Channels interleaved.
   --  @param Test The decode under test, the same length.
   --  @param Channels 1 or 2.
   --  @return The quality: below 0 fails.
   function Quality (Reference, Test : Sample_Array; Channels : Positive) return Long_Float
     with Pre => Channels in 1 | 2 and then Reference'Length = Test'Length
                 and then Reference'Length mod Channels = 0 and then Reference'Length / Channels >= 480;

   --  The mono reference of a stereo one: the mean of its channels.
   function Downmix (Stereo : Sample_Array) return Sample_Array
     with Pre => Stereo'Length mod 2 = 0;

end Audiolib.Testing.Opus_Compare;
