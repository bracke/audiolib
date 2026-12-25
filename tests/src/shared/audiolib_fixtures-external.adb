with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded;
with GNAT.SHA256;

package body Audiolib_Fixtures.External is

   --  Whether the file exists with its size and digest.
   function Matches (Directory : String; Item : Corpus_File) return Boolean is
      Path : constant String := Directory & "/" & Item.Name.all;
   begin
      if not Ada.Directories.Exists (Path) or else Natural (Ada.Directories.Size (Path)) /= Item.Size then
         return False;
      end if;
      declare
         use Ada.Streams.Stream_IO;
         use type Ada.Streams.Stream_Element_Offset;
         File    : File_Type;
         Context : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
         Chunk   : Ada.Streams.Stream_Element_Array (1 .. 1_048_576);
         Last    : Ada.Streams.Stream_Element_Offset;
      begin
         Open (File, In_File, Path);
         loop
            Read (File, Chunk, Last);
            exit when Last < Chunk'First;
            GNAT.SHA256.Update (Context, Chunk (1 .. Last));
         end loop;
         Close (File);
         return GNAT.SHA256.Digest (Context) = Item.Digest;
      end;
   end Matches;

   function Mismatches (Directory : String; Files : Corpus_Files) return String is
      use Ada.Strings.Unbounded;
      Result : Unbounded_String;
      Count  : Natural := 0;
   begin
      for F of Files loop
         if not Matches (Directory, F) then
            Count := Count + 1;
            if Count <= 5 then
               Append (Result, (if Count > 1 then ", " else "") & F.Name.all);
            end if;
         end if;
      end loop;
      if Count > 5 then
         Append (Result, " and" & Natural'Image (Count - 5) & " more");
      end if;
      return To_String (Result);
   end Mismatches;

end Audiolib_Fixtures.External;
