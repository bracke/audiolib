with Ada.Directories;
with Ada.Streams.Stream_IO;
with GNAT.SHA256;
with Audiolib.Buffers;
with Audiolib.Readers;
with Audiolib_Fixtures.Catalogue;

package body Audiolib_Tool_Support is

   use type Interfaces.Unsigned_64;
   use type Audiolib.Status_Code;
   use type Audiolib.Frame_Count;

   function Root return String is
      Here : constant String := Ada.Directories.Current_Directory;

      function Search (Dir : String; Depth : Natural) return String is
      begin
         if Ada.Directories.Exists (Dir & "/audiolib.gpr") then
            return Ada.Directories.Full_Name (Dir);
         elsif Depth = 0 then
            return "";
         else
            return Search (Dir & "/..", Depth - 1);
         end if;
      end Search;
   begin
      return Search (Here, 4);
   end Root;

   function Hex (Value : Interfaces.Unsigned_64) return String is
      Digits_Of : constant String := "0123456789abcdef";
      Result    : String (1 .. 16);
      V         : Interfaces.Unsigned_64 := Value;
   begin
      for I in reverse Result'Range loop
         Result (I) := Digits_Of (Natural (V and 15) + 1);
         V := Interfaces.Shift_Right (V, 4);
      end loop;
      return Result;
   end Hex;

   function Image (Value : Long_Long_Integer) return String is
      S : constant String := Long_Long_Integer'Image (Value);
   begin
      return (if S (S'First) = ' ' then S (S'First + 1 .. S'Last) else S);
   end Image;

   procedure Write_Bytes (Path : String; Data : Audiolib_Fixtures.Byte_Array) is
      use Ada.Streams.Stream_IO;
      F : File_Type;
   begin
      Create (F, Out_File, Path);
      Write (F, Data);
      Close (F);
   end Write_Bytes;

   function Read_Bytes (Path : String) return Audiolib_Fixtures.Byte_Array is
      use Ada.Streams.Stream_IO;
      use type Ada.Streams.Stream_Element_Offset;
      F : File_Type;
   begin
      Open (F, In_File, Path);
      declare
         Data : Audiolib_Fixtures.Byte_Array (1 .. Ada.Streams.Stream_Element_Offset (Size (F)));
         Last : Ada.Streams.Stream_Element_Offset;
      begin
         Read (F, Data, Last);
         Close (F);
         return Data (1 .. Last);
      end;
   end Read_Bytes;

   function Manifest_Row (Index : Positive) return String is
      Data : constant Audiolib_Fixtures.Byte_Array := Audiolib_Fixtures.Catalogue.Build (Index);
   begin
      return "| " & Audiolib_Fixtures.Catalogue.Name (Index) & " | " & Image (Long_Long_Integer (Data'Length))
        & " | " & GNAT.SHA256.Digest (Data) & " | " & Audiolib_Fixtures.Catalogue.Description (Index)
        & " | MIT (generated) |";
   end Manifest_Row;

   procedure Decode_All
     (Data   : Audiolib_Fixtures.Byte_Array;
      Bounds : Audiolib.Limits.Limits;
      Frames : out Natural;
      Status : out Audiolib.Status_Code)
   is
      R : Audiolib.Readers.Reader;
      B : Audiolib.Buffers.Buffer;
      S : Audiolib.Status_Code;
   begin
      Frames := 0;
      R.Open_Memory (Data, Status, Bounds);
      if Status /= Audiolib.Ok then
         return;
      end if;
      loop
         R.Read (B, 4_096, Status);
         exit when Status /= Audiolib.Ok;
         Frames := Frames + B.Frames;
      end loop;
      if R.Description.Seekable then
         R.Seek (R.Description.Total_Frames / 2, S);
         R.Read (B, 4_096, S);
         R.Seek (0, S);
         R.Read (B, 4_096, S);
      end if;
   end Decode_All;

   function Manifest_Path return String is (Root & "/tests/fixtures/MANIFEST.md");

end Audiolib_Tool_Support;
