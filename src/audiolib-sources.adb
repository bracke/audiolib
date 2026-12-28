with Ada.IO_Exceptions;
with Ada.Unchecked_Deallocation;

package body Audiolib.Sources is

   use type Byte_Offset;


   procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Array_Access);

   procedure Set (Item : in out Memory_Source; Data : Byte_Array) is
   begin
      Free (Item.Data);
      Item.Data := new Byte_Array (1 .. Data'Length);
      Item.Data.all := Data;
   end Set;

   overriding function Size (Item : Memory_Source) return Byte_Count is
     (if Item.Data = null then 0 else Byte_Count (Item.Data'Length));

   overriding procedure Read_At
     (Item   : in out Memory_Source;
      Offset : Byte_Count;
      Into   : out Byte_Array;
      Last   : out Byte_Offset;
      Status : out Status_Code)
   is
      Total : constant Byte_Count := Item.Size;
   begin
      Status := Ok;
      Last := Into'First - 1;
      if Offset >= Total or else Into'Length = 0 then
         return;
      end if;
      declare
         Count : constant Byte_Count := Byte_Count'Min (Total - Offset, Byte_Count (Into'Length));
         From  : constant Byte_Offset := Item.Data'First + Byte_Offset (Offset);
      begin
         Into (Into'First .. Into'First + Byte_Offset (Count) - 1) :=
           Item.Data (From .. From + Byte_Offset (Count) - 1);
         Last := Into'First + Byte_Offset (Count) - 1;
      end;
   end Read_At;

   overriding procedure Finalize (Item : in out Memory_Source) is
   begin
      Free (Item.Data);
   end Finalize;

   procedure Open (Item : in out File_Source; Name : String; Status : out Status_Code) is
   begin
      Close (Item);
      --  Not shared: several readers may have one file open, each with its own place in it.
      Ada.Streams.Stream_IO.Open
        (Item.File, Ada.Streams.Stream_IO.In_File, Name, Form => "shared=no,encoding=utf8");
      Item.Length := Byte_Count (Ada.Streams.Stream_IO.Size (Item.File));
      Status := Ok;
   exception
      --  Only the failures of opening a file are a status; anything else is a programming error.
      when Ada.IO_Exceptions.Name_Error | Ada.IO_Exceptions.Use_Error | Ada.IO_Exceptions.Device_Error =>
         if Ada.Streams.Stream_IO.Is_Open (Item.File) then
            Ada.Streams.Stream_IO.Close (Item.File);
         end if;
         Item.Length := 0;
         Status := Io_Error;
   end Open;

   procedure Close (Item : in out File_Source) is
   begin
      if Ada.Streams.Stream_IO.Is_Open (Item.File) then
         Ada.Streams.Stream_IO.Close (Item.File);
      end if;
      Item.Length := 0;
   end Close;

   function Is_Open (Item : File_Source) return Boolean is (Ada.Streams.Stream_IO.Is_Open (Item.File));

   overriding function Size_Known (Item : File_Source) return Boolean is (Is_Open (Item));

   overriding function Size (Item : File_Source) return Byte_Count is (Item.Length);

   overriding procedure Read_At
     (Item   : in out File_Source;
      Offset : Byte_Count;
      Into   : out Byte_Array;
      Last   : out Byte_Offset;
      Status : out Status_Code) is
   begin
      Last := Into'First - 1;
      if not Is_Open (Item) then
         Status := Io_Error;
         return;
      end if;
      Status := Ok;
      if Offset >= Item.Length or else Into'Length = 0 then
         return;
      end if;
      Ada.Streams.Stream_IO.Set_Index (Item.File, Ada.Streams.Stream_IO.Positive_Count (Offset + 1));
      Ada.Streams.Stream_IO.Read (Item.File, Into, Last);
   exception
      when Ada.IO_Exceptions.Device_Error | Ada.IO_Exceptions.End_Error | Ada.IO_Exceptions.Use_Error =>
         Last := Into'First - 1;
         Status := Io_Error;
   end Read_At;

   overriding procedure Finalize (Item : in out File_Source) is
   begin
      Close (Item);
   end Finalize;

end Audiolib.Sources;
