with Audiolib.Internal.Code_Books;
pragma Elaborate_All (Audiolib.Internal.Code_Books);
with Audiolib.Internal.MSB_Bits;
with Audiolib.Internal.WMA_Tables;
with Interfaces;

--  The codes of Windows Media Audio, ready to be read, and what its versions have in common.
package Audiolib.Internal.WMA_Codes is

   package T renames Audiolib.Internal.WMA_Tables;

   --  Those of WMA 1 and 2: numbers 2 K - 1 and 2 K, the second for the difference of two channels.
   type Run_Book_Access is access constant Code_Books.Run_Book;
   type Run_Book_List is array (Positive range <>) of Run_Book_Access;
   Runs : constant Run_Book_List;

   --  Those of WMA Pro.
   Pro_Runs : constant Run_Book_List;

   --  The other codes; see the tables.
   Noise_Level : constant Code_Books.Book;
   Exponent    : constant Code_Books.Book;
   Scale       : constant Code_Books.Book;
   Scale_Run   : constant Code_Books.Book;
   Fours       : constant Code_Books.Book;
   Pairs       : constant Code_Books.Book;
   Single      : constant Code_Books.Book;

   --  An uncoded level of 8, 16, 24 or 31 bits, as its first bits tell.
   procedure Read_Large (From : in out MSB_Bits.Reader; Data : Byte_Array; Value : out Interfaces.Unsigned_32);

   --  The base-2 logarithm, rounded down.
   function Log_2 (Value : Positive) return Natural;

   --  The base-2 logarithm of the samples of a frame: version 1, 2, or 3 for Pro and Lossless, whose flags can double,
   --  halve or quarter it.
   function Frame_Bits (Sample_Rate : Positive; Version : Positive; Flags : Interfaces.Unsigned_16 := 0)
                       return Positive;

private

   Noise_Level : constant Code_Books.Book := Code_Books.Made (T.Noise_Level_Lengths, T.Noise_Level_Symbols);
   Exponent    : constant Code_Books.Book := Code_Books.Made (T.Exponent_Lengths, T.Exponent_Symbols);
   Scale       : constant Code_Books.Book := Code_Books.Made (T.Scale_Lengths, T.Scale_Symbols);
   Scale_Run   : constant Code_Books.Book := Code_Books.Made (T.Scale_Run_Lengths, T.Scale_Run_Symbols);
   Fours       : constant Code_Books.Book := Code_Books.Made (T.Fours_Lengths, T.Fours_Symbols);
   Pairs       : constant Code_Books.Book := Code_Books.Made (T.Pairs_Lengths, T.Pairs_Symbols);
   Single      : constant Code_Books.Book := Code_Books.Made (T.Single_Lengths, T.Single_Symbols);

   Runs : constant Run_Book_List :=
     [new Code_Books.Run_Book'(Code_Books.Made (T.Run_1_Lengths, T.Run_1_Symbols, T.Runs_Of_Level_1)),
      new Code_Books.Run_Book'(Code_Books.Made (T.Run_2_Lengths, T.Run_2_Symbols, T.Runs_Of_Level_2)),
      new Code_Books.Run_Book'(Code_Books.Made (T.Run_3_Lengths, T.Run_3_Symbols, T.Runs_Of_Level_3)),
      new Code_Books.Run_Book'(Code_Books.Made (T.Run_4_Lengths, T.Run_4_Symbols, T.Runs_Of_Level_4)),
      new Code_Books.Run_Book'(Code_Books.Made (T.Run_5_Lengths, T.Run_5_Symbols, T.Runs_Of_Level_5)),
      new Code_Books.Run_Book'(Code_Books.Made (T.Run_6_Lengths, T.Run_6_Symbols, T.Runs_Of_Level_6))];

   Pro_Runs : constant Run_Book_List :=
     [new Code_Books.Run_Book'(Code_Books.Made (T.Pro_Run_1_Lengths, T.Pro_Run_1_Symbols, T.Pro_Runs_Of_Level_1)),
      new Code_Books.Run_Book'(Code_Books.Made (T.Pro_Run_2_Lengths, T.Pro_Run_2_Symbols, T.Pro_Runs_Of_Level_2))];

end Audiolib.Internal.WMA_Codes;
