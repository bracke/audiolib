with AUnit;
with AUnit.Test_Cases;

--  A build without the formats that valid patents may cover refuses them, and says why.
package Audiolib.Testing.Test_Left_Out is

   type Test is new AUnit.Test_Cases.Test_Case with null record;

   overriding function Name (T : Test) return AUnit.Message_String;

   overriding procedure Register_Tests (T : in out Test);

end Audiolib.Testing.Test_Left_Out;
