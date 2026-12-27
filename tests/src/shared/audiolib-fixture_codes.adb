with Audiolib.Internal.DTS_Tables;

package body Audiolib.Fixture_Codes is

   package T renames Audiolib.Internal.DTS_Tables;

   function DTS_Code (Book : Natural; Level : Integer) return Audiolib_Fixtures.DTS.Code is
      use type T.Book;
      B    : constant T.Book := T.Book'Val (Book);
      Last : constant T.Code_Index :=
        (if B = T.Book'Last then T.Code_Index'Last else T.Starts (T.Book'Succ (B)) - 1);
   begin
      for K in T.Starts (B) .. Last loop
         if T.Codes (K).Level = Level then
            return (Length => T.Codes (K).Length, Bits => T.Codes (K).Code);
         end if;
      end loop;
      raise Constraint_Error with "code book" & Book'Image & " has no level" & Level'Image;
   end DTS_Code;

end Audiolib.Fixture_Codes;
