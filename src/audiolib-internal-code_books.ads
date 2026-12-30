with Audiolib.Internal.MSB_Bits;
with Audiolib.Internal.WMA_Tables;
with Interfaces;

--  Prefix codes given by the lengths of their codewords in the order of the codewords, read most significant bit first.
package Audiolib.Internal.Code_Books
  with Preelaborate
is

   use type Interfaces.Unsigned_32;

   --  The longest codeword.
   Longest : constant := WMA_Tables.Code_Length'Last;

   --  A code of Count codewords.
   type Book (Count : Positive) is private;

   --  The code whose codeword K has Lengths (K) bits and stands for Symbols (K). It must be complete.
   function Made (Lengths : WMA_Tables.Length_List; Symbols : WMA_Tables.Symbol_List) return Book
     with Pre => Lengths'Length > 0 and then Lengths'First = Symbols'First and then Lengths'Last = Symbols'Last;

   --  Read one codeword.
   procedure Read (Item : Book; From : in out MSB_Bits.Reader; Data : Byte_Array; Symbol : out Natural)
     with Inline;

   --  A code for runs of zeros, each with the level that ends it; symbol 0 is the escape and 1 the end of the block.
   type Symbol_Array is array (Positive range <>) of Natural;
   type Run_Book (Count : Positive) is record
      Code   : Book (Count);
      Runs   : Symbol_Array (1 .. Count);     --  of symbol K at K + 1
      Levels : Symbol_Array (1 .. Count);
   end record;

   --  The run code of Lengths and Symbols, whose symbols from 2 up are the runs from 0 of level 1, then those of
   --  level 2 and so on; Runs_Of_Level tells how many each level has.
   function Made (Lengths : WMA_Tables.Length_List; Symbols, Runs_Of_Level : WMA_Tables.Symbol_List) return Run_Book
     with Pre => Lengths'Length > 0 and then Lengths'First = Symbols'First and then Lengths'Last = Symbols'Last;

private

   --  The codewords up to this many bits are found at once.
   Direct_Bits : constant := 9;

   --  The first codeword a start of Direct_Bits bits can belong to.
   type Start_List is array (Interfaces.Unsigned_32 range 0 .. 2 ** Direct_Bits - 1) of Positive;
   type Word_List is array (Positive range <>) of Interfaces.Unsigned_32;
   type Length_Array is array (Positive range <>) of WMA_Tables.Code_Length;

   type Book (Count : Positive) is record
      Starts  : Start_List;
      Words   : Word_List (1 .. Count);     --  left-aligned in 32 bits, rising
      Lengths : Length_Array (1 .. Count);
      Symbols : Symbol_Array (1 .. Count);
   end record;

end Audiolib.Internal.Code_Books;
