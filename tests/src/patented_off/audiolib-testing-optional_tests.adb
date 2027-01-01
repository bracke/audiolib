with AUnit.Test_Cases;
with Audiolib.Testing.Test_Left_Out;

package body Audiolib.Testing.Optional_Tests is

   procedure Add_To (Suite : not null AUnit.Test_Suites.Access_Test_Suite) is
      procedure Add (Item : AUnit.Test_Cases.Test_Case_Access) is
      begin
         Suite.Add_Test (Item);
      end Add;
   begin
      Add (new Audiolib.Testing.Test_Left_Out.Test);
   end Add_To;

end Audiolib.Testing.Optional_Tests;
