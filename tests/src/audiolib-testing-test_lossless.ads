with AUnit;
with AUnit.Test_Cases;

--  TTA, WavPack, and the uncompressed files other than WAVE and Core Audio.
package Audiolib.Testing.Test_Lossless is

   type Test is new AUnit.Test_Cases.Test_Case with null record;

   overriding procedure Register_Tests (T : in out Test);

   overriding function Name (T : Test) return AUnit.Message_String;

end Audiolib.Testing.Test_Lossless;
