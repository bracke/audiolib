private with Ada.Finalization;
private with Ada.Streams.Stream_IO;

package Audiolib.Sources is

   --  @summary
   --  Random-access byte sources: memory, files and caller implementations.
   --  @description
   --  Readers read their input through a Source. Read_At copies bytes from an offset; when the source ends
   --  first it returns fewer bytes (a short read) with status Ok, and when the offset is at or past the end it
   --  returns none: bytes beyond the end are never invented. A failing source returns Io_Error. Sources are
   --  not task-safe: one reader uses a source at a time.

   --  A random-access byte source.
   type Source is limited interface;

   --  A reference to a source; the caller keeps the source alive while a reader uses it.
   type Source_Access is access all Source'Class;

   --  Whether the size of the source is known.
   --  @param Item The source.
   --  @return True when Size is meaningful.
   function Size_Known (Item : Source) return Boolean is abstract;

   --  The size of the source when Size_Known.
   --  @param Item The source.
   --  @return The size in bytes.
   function Size (Item : Source) return Byte_Count is abstract;

   --  Copy bytes starting at Offset into Into (Into'First .. Last). Last < Into'Last means the source ended.
   --  @param Item The source.
   --  @param Offset The first byte to read.
   --  @param Into The destination.
   --  @param Last The last byte written (Into'First - 1 when none).
   --  @param Status Ok, or Io_Error when the source failed.
   procedure Read_At
     (Item   : in out Source;
      Offset : Byte_Count;
      Into   : out Byte_Array;
      Last   : out Byte_Offset;
      Status : out Status_Code) is abstract;

   --  A source over a copy of bytes held in memory.
   type Memory_Source is limited new Source with private;

   --  Make Item hold a copy of Data (replacing what it held).
   --  @param Item The source.
   --  @param Data The bytes.
   procedure Set (Item : in out Memory_Source; Data : Byte_Array);

   --  Whether the size is known.
   --  @param Item The source.
   --  @return Always True.
   overriding function Size_Known (Item : Memory_Source) return Boolean is (True);

   --  The size in bytes.
   --  @param Item The source.
   --  @return The bytes held.
   overriding function Size (Item : Memory_Source) return Byte_Count;

   --  Read bytes at an offset; see Source.Read_At.
   --  @param Item The source.
   --  @param Offset The first byte to read, from 0.
   --  @param Into Receives the bytes.
   --  @param Last The index of the last byte written; less than Into'Last at the end of the data.
   --  @param Status Always Ok.
   overriding procedure Read_At
     (Item   : in out Memory_Source;
      Offset : Byte_Count;
      Into   : out Byte_Array;
      Last   : out Byte_Offset;
      Status : out Status_Code);

   --  A source reading a file.
   type File_Source is limited new Source with private;

   --  Open a file for reading; an open file is closed first.
   --  @param Item The source.
   --  @param Name The file name.
   --  @param Status Ok, or Io_Error when the file cannot be opened.
   procedure Open (Item : in out File_Source; Name : String; Status : out Status_Code);

   --  Close the file; closing a closed source does nothing.
   --  @param Item The source.
   procedure Close (Item : in out File_Source);

   --  Whether a file is open.
   --  @param Item The source.
   --  @return True after a successful Open and before Close.
   function Is_Open (Item : File_Source) return Boolean;

   --  Whether the size is known.
   --  @param Item The source.
   --  @return True while a file is open.
   overriding function Size_Known (Item : File_Source) return Boolean;

   --  The size in bytes.
   --  @param Item The source.
   --  @return The file size, or 0 when no file is open.
   overriding function Size (Item : File_Source) return Byte_Count;

   --  Read bytes at an offset; see Source.Read_At.
   --  @param Item The source.
   --  @param Offset The first byte to read, from 0.
   --  @param Into Receives the bytes.
   --  @param Last The index of the last byte written; less than Into'Last at the end of the data.
   --  @param Status Ok, or Io_Error when no file is open or the read fails.
   overriding procedure Read_At
     (Item   : in out File_Source;
      Offset : Byte_Count;
      Into   : out Byte_Array;
      Last   : out Byte_Offset;
      Status : out Status_Code);

private

   type Byte_Array_Access is access Byte_Array;

   type Memory_Source is limited new Ada.Finalization.Limited_Controlled and Source with record
      Data : Byte_Array_Access;
   end record;

   --  Release the copy.
   --  @param Item The object being finalised.
   overriding procedure Finalize (Item : in out Memory_Source);

   type File_Source is limited new Ada.Finalization.Limited_Controlled and Source with record
      File   : Ada.Streams.Stream_IO.File_Type;
      Length : Byte_Count := 0;
   end record;

   --  Release the file.
   --  @param Item The object being finalised.
   overriding procedure Finalize (Item : in out File_Source);

end Audiolib.Sources;
