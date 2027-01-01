with Interfaces;
with Audiolib.Internal.AAC_Extension_Tables;
with Audiolib.Internal.MSB_Bits;

--  Reading the extension payloads of an AAC block, which have a length of their own.
package Audiolib.Internal.AAC_Extension_Bits is

   --  Left is the bits not read yet; below zero, more was read than there is.
   type Cursor is record
      Reader : MSB_Bits.Reader;
      Left   : Integer := 0;
   end record;

   function Get (Item : in out Cursor; Data : Byte_Array; Count : Natural) return Natural
     with Pre => Count <= 16;
   function Flag (Item : in out Cursor; Data : Byte_Array) return Boolean is (Get (Item, Data, 1) = 1);

   --  Read a difference.
   function Step (Item : in out Cursor; Data : Byte_Array; Code : AAC_Extension_Tables.Step_Code) return Integer;

   procedure Skip (Item : in out Cursor; Data : Byte_Array; Count : Natural);

   function Overrun (Item : Cursor) return Boolean is (Item.Left < 0);

private

   use type Interfaces.Unsigned_32;

end Audiolib.Internal.AAC_Extension_Bits;
