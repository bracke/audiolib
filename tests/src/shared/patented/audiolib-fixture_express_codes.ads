with Audiolib_Fixtures.DTS_Express;

--  @summary
--  The Huffman codes of the library's DTS Express tables, for the random frames of the tests.
package Audiolib.Fixture_Express_Codes is

   --  A row of a code book of DTS Express, as Audiolib_Fixtures.DTS_Express.Coder describes it.
   function Express_Code
     (From : Audiolib_Fixtures.DTS_Express.Book; Number : Positive) return Audiolib_Fixtures.DTS_Express.Code_Row;

end Audiolib.Fixture_Express_Codes;
