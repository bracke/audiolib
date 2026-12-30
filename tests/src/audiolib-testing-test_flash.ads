with AUnit;
with AUnit.Test_Cases;

--  The sound formats of Flash: its ADPCM, and Nellymoser Asao.
package Audiolib.Testing.Test_Flash is

   type Test is new AUnit.Test_Cases.Test_Case with null record;

   overriding procedure Register_Tests (T : in out Test);

   overriding function Name (T : Test) return AUnit.Message_String;

end Audiolib.Testing.Test_Flash;
