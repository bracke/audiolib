with AUnit;
with AUnit.Test_Cases;

--  @summary
--  Unified Speech and Audio Coding (Extended High Efficiency AAC) against the conformance streams of ISO/IEC 23003-3.
package Audiolib.Testing.Test_USAC is

   --  The test case.
   type Test is new AUnit.Test_Cases.Test_Case with null record;

   overriding function Name (T : Test) return AUnit.Message_String;

   overriding procedure Register_Tests (T : in out Test);

end Audiolib.Testing.Test_USAC;
