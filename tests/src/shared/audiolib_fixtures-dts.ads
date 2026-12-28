--  @summary
--  DTS core frames for the tests.
--  @description
--  Random frames use every tool of the core, also those that encoders rarely choose: every code book, block codes,
--  transients, prediction, vector quantised and joined subbands, sums and differences, both filters, check words,
--  subframes of any length, and the four ways to store a frame. The Huffman codes come from the caller, so that the
--  tables of the decoder are the only ones.
package Audiolib_Fixtures.DTS is

   --  A Huffman code: the lowest Length bits of Bits.
   type Code is record
      Length : Positive := 1;
      Bits   : Natural := 0;
   end record;

   --  The code of Level in code book Book, counted from 0 in the order A3, A5 .. C5, A7 .. C7, A9 .. C9, A13 .. C13,
   --  A17 .. G17, A25 .. G25, A33 .. G33, A65 .. G65, A129 .. G129, A4 .. D4, A12 .. E12, SA129 .. SE129.
   type Coder is not null access function (Book : Natural; Level : Integer) return Code;

   --  How a frame is stored.
   --  @enum Words_High 16-bit words, high byte first.
   --  @enum Words_Low 16-bit words, low byte first.
   --  @enum Short_High 14 bits in each 16-bit word, high byte first.
   --  @enum Short_Low 14 bits in each 16-bit word, low byte first.
   type Storage is (Words_High, Words_Low, Short_High, Short_Low);

   --  What a random frame looks like.
   --  @field Mode The channel arrangement, 0 to 9.
   --  @field Low_Frequency 0 for no low frequency channel, or the kind of its filter, 1 or 2.
   --  @field Rate_Code The sampling rate (SFREQ), 13 for 48 kHz.
   --  @field Blocks The blocks of 32 samples, a multiple of 8.
   --  @field Stored_As How the frame is stored.
   --  @field Perfect Whether it asks for the filter with perfect reconstruction.
   --  @field Front_Sums Whether the front channels are sum and difference.
   --  @field Side_Sums Whether the surround channels are sum and difference.
   --  @field Checked Whether check words follow the headers.
   --  @field Every_Sync Whether a synchronisation word follows every part of a subframe.
   --  @field Keep_History Whether the predictors go on from the frame before.
   --  @field Lossless Whether the finer quantisation steps are used.
   --  @field Predicted Whether subbands may be predicted.
   --  @field Vectors Whether high subbands may be vector quantised.
   --  @field Joined Whether channels may be joined to an earlier one.
   --  @field Gains Whether a dynamic range word is present.
   type Shape is record
      Mode          : Natural range 0 .. 9 := 2;
      Low_Frequency : Natural range 0 .. 2 := 0;
      Rate_Code     : Natural range 1 .. 13 := 13;
      Blocks        : Positive range 8 .. 128 := 16;
      Stored_As     : Storage := Words_High;
      Perfect       : Boolean := False;
      Front_Sums    : Boolean := False;
      Side_Sums     : Boolean := False;
      Checked       : Boolean := False;
      Every_Sync    : Boolean := False;
      Keep_History  : Boolean := False;
      Lossless      : Boolean := False;
      Predicted     : Boolean := False;
      Vectors       : Boolean := False;
      Joined        : Boolean := False;
      Gains         : Boolean := False;
   end record;

   --  A random frame; Seed determines it.
   function Random_Frame (Item : Shape; Seed : Positive; Codes : Coder) return Byte_Array;

   --  Count random frames one after another.
   function Random_Stream (Item : Shape; Seed, Count : Positive; Codes : Coder) return Byte_Array;

   --  What an extension substream holds.
   --  @enum Express_Sound DTS Express.
   --  @enum Unknown_Sound A kind of sound that no decoder knows.
   type Substream_Kind is (Express_Sound, Unknown_Sound);

   --  The bytes of a substream before what it holds.
   Substream_Header : constant := 18;

   --  An extension substream with one asset, whose channels are not described.
   function Substream (Data : Byte_Array; Kind : Substream_Kind) return Byte_Array;

   --  An extension substream of Bytes bytes, more than Substream_Header, with sound of an unknown kind.
   function Extension (Bytes : Positive) return Byte_Array;

   --  The bytes of a frame that is stored high byte first, stored another way.
   function Store (Frame : Byte_Array; Stored_As : Storage) return Byte_Array;

end Audiolib_Fixtures.DTS;
