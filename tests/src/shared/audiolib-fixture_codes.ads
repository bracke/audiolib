with Audiolib_Fixtures.DTS;
with Audiolib_Fixtures.DTS_Express;

--  @summary
--  The Huffman codes of the library's DTS tables, for the random frames of the tests.
package Audiolib.Fixture_Codes is

   --  The code of Level in code book Book, as Audiolib_Fixtures.DTS.Coder describes it.
   function DTS_Code (Book : Natural; Level : Integer) return Audiolib_Fixtures.DTS.Code;

   --  A row of a code book of DTS Express, as Audiolib_Fixtures.DTS_Express.Coder describes it.
   function Express_Code
     (From : Audiolib_Fixtures.DTS_Express.Book; Number : Positive) return Audiolib_Fixtures.DTS_Express.Code_Row;

end Audiolib.Fixture_Codes;
