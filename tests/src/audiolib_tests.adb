with Ada.Command_Line;
with Ada.Text_IO;
with AUnit;
with AUnit.Options;
with AUnit.Reporter.Text;
with AUnit.Run;
with Audiolib.Testing.Name_Filters;
with Audiolib.Testing.Suite;

--  AUnit's plain runner reports success however many assertions failed; the outcome is carried in the exit
--  status here so alr test fails with it.
--
--  Arguments select test routines: a routine runs when its name ("case : routine", as the report prints it)
--  contains one of them, ignoring case, for example `audiolib_tests M3-02 M1-`. With no arguments the whole
--  suite runs. Arguments that select nothing are a failure, so that a mistyped name cannot pass.
--
--  The suite runs in a task with a large stack: tests hold whole corpus files (up to 43 MB) and generated
--  streams as arrays.
procedure Audiolib_Tests is
   use type AUnit.Status;

   function Run is new AUnit.Run.Test_Runner_With_Status (Audiolib.Testing.Suite.All_Tests);

   task Runner with Storage_Size => 512 * 2 ** 20;

   task body Runner is
      Reporter : AUnit.Reporter.Text.Text_Reporter;
      Filter   : aliased Audiolib.Testing.Name_Filters.Substring_Filter :=
        Audiolib.Testing.Name_Filters.From_Command_Line;
      Options  : constant AUnit.Options.AUnit_Options :=
        (AUnit.Options.Default_Options with delta Filter => Filter'Unchecked_Access);
   begin
      if Run (Reporter, Options) /= AUnit.Success then
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      elsif not Audiolib.Testing.Name_Filters.Selected_Any then
         Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "audiolib_tests: no test routine matches the arguments");
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
      end if;
   end Runner;
begin
   null;
end Audiolib_Tests;
