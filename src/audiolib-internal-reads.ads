with Interfaces;
with Audiolib.Diagnostics;
with Audiolib.Sources;

--  Exact reads from a source and little- and big-endian field access.
package Audiolib.Internal.Reads is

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
