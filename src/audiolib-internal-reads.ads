with Ada.Finalization;
with Interfaces;
with Audiolib.Diagnostics;
with Audiolib.Sources;

--  Exact reads from a source and little- and big-endian field access.
package Audiolib.Internal.Reads is

   type Byte_Access is access Byte_Array;

   --  Bytes on the heap, kept from one packet to the next: a packet may be larger than a task's stack.
   type Byte_Block is new Ada.Finalization.Limited_Controlled with record
      Data : Byte_Access;  --  null, or indexed from 0
   end record;

   --  Make room for at least Size bytes; what was held is lost. Storage_Error when there is no memory.
   procedure Reserve (Item : in out Byte_Block; Size : Byte_Count);

   overriding procedure Finalize (Item : in out Byte_Block);

   --  Read Into'Length bytes at Offset. A short read gives Truncated (diagnostic Source_Short_Read) with
   --  Got bytes valid; a failing source gives Io_Error (Source_Read_Failed).
   procedure Read_Exact
     (Source : in out Sources.Source'Class;
      Offset : Byte_Count;
      Into   : out Byte_Array;
      Got    : out Natural;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   --  Little-endian fields of Data at the 0-based position At_Byte.
   function U16_LE (Data : Byte_Array; At_Byte : Natural) return Interfaces.Unsigned_16;
   function U32_LE (Data : Byte_Array; At_Byte : Natural) return Interfaces.Unsigned_32;
   function U64_LE (Data : Byte_Array; At_Byte : Natural) return Interfaces.Unsigned_64;

   --  Big-endian fields of Data at the 0-based position At_Byte.
   function U16_BE (Data : Byte_Array; At_Byte : Natural) return Interfaces.Unsigned_16;
   function U24_BE (Data : Byte_Array; At_Byte : Natural) return Interfaces.Unsigned_32;
   function U32_BE (Data : Byte_Array; At_Byte : Natural) return Interfaces.Unsigned_32;
   function U64_BE (Data : Byte_Array; At_Byte : Natural) return Interfaces.Unsigned_64;

   --  The four bytes of Data at At_Byte as text (a FourCC).
   function Four_CC (Data : Byte_Array; At_Byte : Natural) return String;

end Audiolib.Internal.Reads;
