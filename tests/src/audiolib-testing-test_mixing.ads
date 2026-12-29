with AUnit;
with AUnit.Test_Cases;

--  Mixing down to stereo and mono, and the order of channels.
package Audiolib.Testing.Test_Mixing is

   type Test is new AUnit.Test_Cases.Test_Case with null record;

   overriding procedure Register_Tests (T : in out Test);

   overriding function Name (T : Test) return AUnit.Message_String;

end Audiolib.Testing.Test_Mixing;
