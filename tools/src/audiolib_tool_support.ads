with Interfaces;
with Audiolib;
with Audiolib.Limits;
with Audiolib_Fixtures;

--  Helpers shared by the audiolib tools.
package Audiolib_Tool_Support is

   --  The repository root (the directory holding audiolib.gpr), found from the current directory upward,
   --  or "" when there is none.
   function Root return String;

   --  Sixteen lowercase hexadecimal digits.
   function Hex (Value : Interfaces.Unsigned_64) return String;

   --  A decimal image without the leading blank.
   function Image (Value : Long_Long_Integer) return String;

   procedure Write_Bytes (Path : String; Data : Audiolib_Fixtures.Byte_Array);

   --  The bytes of a file.
   function Read_Bytes (Path : String) return Audiolib_Fixtures.Byte_Array;

   --  The manifest row of catalogue fixture Index, as tests/fixtures/MANIFEST.md lists it.
   function Manifest_Row (Index : Positive) return String;

   --  Open Data, read every frame, seek to the middle and to the start and read again. Frames is the number
   --  of frames read; Status the status that ended the first pass (End_Of_Stream when all went well).
   procedure Decode_All
     (Data   : Audiolib_Fixtures.Byte_Array;
      Bounds : Audiolib.Limits.Limits;
      Frames : out Natural;
      Status : out Audiolib.Status_Code);

   --  The path of the fixture manifest below Root.
   function Manifest_Path return String;

end Audiolib_Tool_Support;
