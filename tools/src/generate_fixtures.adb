with Ada.Directories;
with Ada.Text_IO;
with Audiolib_Fixtures.Catalogue;
with Audiolib_Tool_Support;

--  Write every catalogue fixture to tests/fixtures/generated/ and print the manifest rows.
--
--     alr --chdir=tools exec -- ./bin/generate_fixtures
--
--  The generated files are not committed (they are rebuilt from the Ada generators); the manifest is, and
--  check_fixtures compares the two.
procedure Generate_Fixtures is
   use Audiolib_Tool_Support;
   Dir : constant String := Root & "/tests/fixtures/generated";
begin
   if Root = "" then
      Ada.Text_IO.Put_Line (Ada.Text_IO.Standard_Error, "generate_fixtures: run inside the audiolib tree");
      return;
   end if;
   Ada.Directories.Create_Path (Dir);
   for I in 1 .. Audiolib_Fixtures.Catalogue.Count loop
      Write_Bytes (Dir & "/" & Audiolib_Fixtures.Catalogue.Name (I), Audiolib_Fixtures.Catalogue.Build (I));
      Ada.Text_IO.Put_Line (Manifest_Row (I));
   end loop;
end Generate_Fixtures;
