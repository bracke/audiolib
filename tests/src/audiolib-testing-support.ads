with Audiolib.Buffers;
with Audiolib.Capabilities;
with Audiolib.Diagnostics;
with Audiolib.Sources;

--  Assertions and mock sources shared by the test packages.
package Audiolib.Testing.Support is

   type Positive_Array is array (Positive range <>) of Positive;

   type String_Access is access constant String;

   type String_Array is array (Positive range <>) of String_Access;

   --  Whether the formats are there that valid patents may cover.
   Patented : constant Boolean := Audiolib.Capabilities.Patented_Formats;

   procedure Check (Condition : Boolean; Message : String);

   procedure Check_Status (Got, Want : Status_Code; Message : String);

   procedure Check_Equal (Got, Want : Long_Long_Integer; Message : String);

   --  Whether a list holds Code; reports the list when not.
   procedure Check_Diagnostic
     (List : Audiolib.Diagnostics.Diagnostic_List; Code : Audiolib.Diagnostics.Diagnostic_Code; Message : String);

   --  A source over fixed bytes that fails from call Fail_At_Call on (0: never) and may hide its size.
   type Scripted_Source (Length : Byte_Offset) is limited new Audiolib.Sources.Source with record
      Data         : Byte_Array (1 .. Length);
      Calls        : Natural := 0;
      Fail_At_Call : Natural := 0;
      Hide_Size    : Boolean := False;
   end record;

   overriding function Size_Known (Item : Scripted_Source) return Boolean is (not Item.Hide_Size);

   overriding function Size (Item : Scripted_Source) return Byte_Count is (Byte_Count (Item.Length));

   overriding procedure Read_At
     (Item   : in out Scripted_Source;
      Offset : Byte_Count;
      Into   : out Byte_Array;
      Last   : out Byte_Offset;
      Status : out Status_Code);

   --  Read a whole stream from a reader opened on Data, Block frames at a time, into one buffer of
   --  Channels x frames (Integer or Float as the stream says). Status is the first non-Ok status other than
   --  End_Of_Stream.
   procedure Read_All
     (Data   : Byte_Array;
      Block  : Positive;
      Into   : in out Audiolib.Buffers.Buffer;
      Status : out Status_Code);

   --  Write bytes to a file (test scaffolding only).
   procedure Write_File (Path : String; Data : Byte_Array);

   --  A scratch path for a test file.
   function Scratch_Path (Name : String) return String;

end Audiolib.Testing.Support;
