with AUnit;
with AUnit.Test_Cases;

--  The sound encoders.
package Audiolib.Testing.Test_Encoders is

   type Test is new AUnit.Test_Cases.Test_Case with null record;

   overriding function Name (T : Test) return AUnit.Message_String;

   overriding procedure Register_Tests (T : in out Test);

end Audiolib.Testing.Test_Encoders;
