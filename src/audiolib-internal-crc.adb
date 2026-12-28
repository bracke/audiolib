package body Audiolib.Internal.CRC is

   use Interfaces;

   type Table_8 is array (Unsigned_8) of Unsigned_8;
   type Table_16 is array (Unsigned_8) of Unsigned_16;
   type Table_32 is array (Unsigned_8) of Unsigned_32;

   function Make_8 return Table_8 is
      Result : Table_8;
   begin
      for I in Unsigned_8 loop
         declare
            C : Unsigned_8 := I;
         begin
            for Bit in 1 .. 8 loop
               C := (if (C and 16#80#) /= 0 then Shift_Left (C, 1) xor 16#07# else Shift_Left (C, 1));
            end loop;
            Result (I) := C;
         end;
      end loop;
      return Result;
   end Make_8;

   function Make_16 return Table_16 is
      Result : Table_16;
   begin
      for I in Unsigned_8 loop
         declare
            C : Unsigned_16 := Shift_Left (Unsigned_16 (I), 8);
         begin
            for Bit in 1 .. 8 loop
               C := (if (C and 16#8000#) /= 0 then Shift_Left (C, 1) xor 16#8005# else Shift_Left (C, 1));
            end loop;
            Result (I) := C;
         end;
      end loop;
      return Result;
   end Make_16;

   function Make_32 return Table_32 is
      Result : Table_32;
   begin
      for I in Unsigned_8 loop
         declare
            C : Unsigned_32 := Shift_Left (Unsigned_32 (I), 24);
         begin
            for Bit in 1 .. 8 loop
               C := (if (C and 16#8000_0000#) /= 0 then Shift_Left (C, 1) xor 16#04C1_1DB7#
                     else Shift_Left (C, 1));
            end loop;
            Result (I) := C;
         end;
      end loop;
      return Result;
   end Make_32;

   function Make_Reflected return Table_32 is
      Result : Table_32;
   begin
      for I in Unsigned_8 loop
         declare
            C : Unsigned_32 := Unsigned_32 (I);
         begin
            for Bit in 1 .. 8 loop
               C := (if (C and 1) /= 0 then Shift_Right (C, 1) xor 16#EDB8_8320# else Shift_Right (C, 1));
            end loop;
            Result (I) := C;
         end;
      end loop;
      return Result;
   end Make_Reflected;

   T8  : constant Table_8 := Make_8;
   T16 : constant Table_16 := Make_16;
   T32 : constant Table_32 := Make_32;
   T32_Reflected : constant Table_32 := Make_Reflected;

   function CRC_8 (Data : Byte_Array) return Unsigned_8 is
      C : Unsigned_8 := 0;
   begin
      for B of Data loop
         C := T8 (C xor Unsigned_8 (B));
      end loop;
      return C;
   end CRC_8;

   function CRC_16 (Data : Byte_Array) return Unsigned_16 is
      C : Unsigned_16 := 0;
   begin
      for B of Data loop
         C := Shift_Left (C, 8) xor T16 (Unsigned_8 (Shift_Right (C, 8)) xor Unsigned_8 (B));
      end loop;
      return C;
   end CRC_16;

   function CRC_32 (Data : Byte_Array; Initial : Unsigned_32 := 0) return Unsigned_32 is
      C : Unsigned_32 := Initial;
   begin
      for B of Data loop
         C := Shift_Left (C, 8) xor T32 (Unsigned_8 (Shift_Right (C, 24)) xor Unsigned_8 (B));
      end loop;
      return C;
   end CRC_32;

   function CRC_32_Reflected (Data : Byte_Array) return Unsigned_32 is
      C : Unsigned_32 := 16#FFFF_FFFF#;
   begin
      for B of Data loop
         C := Shift_Right (C, 8) xor T32_Reflected (Unsigned_8 (C and 16#FF#) xor Unsigned_8 (B));
      end loop;
      return not C;
   end CRC_32_Reflected;

end Audiolib.Internal.CRC;
