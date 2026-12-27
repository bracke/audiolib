with Audiolib_Fixtures.DTS;

--  @summary
--  The Huffman codes of the library's DTS tables, for the random frames of the tests.
package Audiolib.Fixture_Codes is

   --  The code of Level in code book Book, as Audiolib_Fixtures.DTS.Coder describes it.
   function DTS_Code (Book : Natural; Level : Integer) return Audiolib_Fixtures.DTS.Code;

end Audiolib.Fixture_Codes;
