with Interfaces;

--  The cyclic redundancy checks of FLAC (RFC 9639 §9.1.8 and §9.3) and Ogg (RFC 3533 §6).
package Audiolib.Internal.CRC is

   --  CRC-8 with polynomial x^8 + x^2 + x + 1, initial value 0, of Data.
   function CRC_8 (Data : Byte_Array) return Interfaces.Unsigned_8;

   --  CRC-16 with polynomial x^16 + x^15 + x^2 + 1, initial value 0, of Data.
   function CRC_16 (Data : Byte_Array) return Interfaces.Unsigned_16;

   --  CRC-32 with polynomial 16#04C1_1DB7#, initial value 0, no reflection and no final complement: the Ogg
   --  page checksum, continued from Initial.
   function CRC_32 (Data : Byte_Array; Initial : Interfaces.Unsigned_32 := 0) return Interfaces.Unsigned_32;

   --  CRC-32 with the same polynomial, reflected, initial value and final complement 16#FFFF_FFFF#: that of ZIP, PNG
   --  and TTA.
   function CRC_32_Reflected (Data : Byte_Array) return Interfaces.Unsigned_32;

end Audiolib.Internal.CRC;
