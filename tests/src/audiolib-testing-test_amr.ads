with AUnit;
with AUnit.Test_Cases;

--  AMR and AMR-WB in their own files, in 3GP files and in packets.
package Audiolib.Testing.Test_AMR is

   type Test is new AUnit.Test_Cases.Test_Case with null record;

   overriding procedure Register_Tests (T : in out Test);

   overriding function Name (T : Test) return AUnit.Message_String;

end Audiolib.Testing.Test_AMR;
