--  @summary
--  DTS Express frames for the tests.
--  @description
--  Random frames in the syntax of ETSI TS 102 114 clause 9 use every tool of the format: tones of all five lengths, the
--  three grids of scale factors, the five ways to code samples, prediction, shared and exchanged pairs and the low
--  frequency channel. The codes come from the caller, so that the tables of the decoder are the only ones.
package Audiolib_Fixtures.DTS_Express is

   --  The code books, in the order of the decoder's tables.
   type Book is
     (Group_0, Group_1, Group_2, Group_3, Group_4, Tone_Scale, Amplitude_Change, Phase_Change, First_Residue,
      Residue_Distance, Residue_Scale, Average_Grid, Stereo_Grid, Second_Grid, Third_Grid, Samples);

   --  A row of a code book: its value, the length of its code and the first word of 16 bits beyond it.
   type Code_Row is record
      Value  : Natural := 0;
      Length : Natural := 0;
      Beyond : Natural := 0;
   end record;

   --  Row Number, from 1 on, of a book; its Length is 0 behind the last one.
   type Coder is not null access function (From : Book; Number : Positive) return Code_Row;

   --  What a random stream looks like.
   --  @field Rate_Code The sampling rate: 0 .. 2 for 8, 16 and 32 kHz, 5 and 6 for 22.05 and 44.1 kHz, 10 .. 12 for
   --  12, 24 and 48 kHz.
   --  @field Centre Whether there is a centre channel.
   --  @field Front Whether there is a front pair.
   --  @field Surround Whether there is a surround pair.
   --  @field Low Whether there is a low frequency channel, which needs 48 kHz.
   --  @field Fine_Low Whether that has 24 bits instead of 16.
   --  @field Limit How often the frequency range is halved, 0 to 2.
   --  @field Downmix Whether a stereo downmix is embedded; it needs three channels.
   --  @field Bit_Rate The bit rate that the encoder says it worked with.
   --  @field Own_Rate The bit rate that the stream says it has.
   --  @field Tones Whether there are tones.
   --  @field Checked Whether a checksum protects each frame.
   type Shape is record
      Rate_Code : Natural range 0 .. 12 := 12;
      Centre    : Boolean := False;
      Front     : Boolean := True;
      Surround  : Boolean := False;
      Low       : Boolean := False;
      Fine_Low  : Boolean := False;
      Limit     : Natural range 0 .. 2 := 0;
      Downmix   : Boolean := False;
      Bit_Rate  : Positive := 96_000;
      Own_Rate  : Positive := 96_000;
      Tones     : Boolean := True;
      Checked   : Boolean := True;
   end record;

   --  The sample frames of a frame.
   function Frame_Length (Item : Shape) return Positive;

   --  Count random frames of 2048 bytes, each in an extension substream. Seed determines them. The first one and some
   --  others describe the stream.
   function Random_Stream (Item : Shape; Seed, Count : Positive; Codes : Coder) return Byte_Array;

end Audiolib_Fixtures.DTS_Express;
