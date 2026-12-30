with AUnit;
with AUnit.Test_Cases;

--  Windows Media Audio: versions 1 and 2, Pro, Lossless and Voice.
package Audiolib.Testing.Test_WMA is

   type Test is new AUnit.Test_Cases.Test_Case with null record;

   overriding procedure Register_Tests (T : in out Test);

   overriding function Name (T : Test) return AUnit.Message_String;

end Audiolib.Testing.Test_WMA;
