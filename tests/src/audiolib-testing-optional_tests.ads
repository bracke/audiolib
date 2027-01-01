with AUnit.Test_Suites;

--  The tests that depend on how audiolib was built. There are two bodies: src/patented has the tests of the formats
--  that valid patents may cover, src/patented_off those that they are refused.
package Audiolib.Testing.Optional_Tests is

   procedure Add_To (Suite : not null AUnit.Test_Suites.Access_Test_Suite);

end Audiolib.Testing.Optional_Tests;
