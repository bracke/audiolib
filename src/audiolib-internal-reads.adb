with Ada.Unchecked_Deallocation;

package body Audiolib.Internal.Reads is

   use Interfaces;
   use type Byte_Offset;

   procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Access);

   overriding procedure Finalize (Item : in out Byte_Block) is
   begin
      Free (Item.Data);
   end Finalize;

   procedure Reserve (Item : in out Byte_Block; Size : Byte_Count) is
   begin
      if Item.Data = null or else Item.Data'Length < Size then
         Free (Item.Data);
         Item.Data := new Byte_Array (0 .. Byte_Offset (Byte_Count'Max (Size, 4_096)) - 1);
      end if;
   end Reserve;

   procedure Read_Exact
     (Source : in out Sources.Source'Class;
      Offset : Byte_Count;
      Into   : out Byte_Array;
      Got    : out Natural;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Last : Byte_Offset;
      Read_Status : Status_Code;
   begin
      Got := 0;
      Into := [others => 0];
      Source.Read_At (Offset, Into, Last, Read_Status);
      if Read_Status /= Ok then
         Diagnostics.Add (Diags, Diagnostics.Source_Read_Failed, Detail => "the source failed",
                          Offset => Long_Long_Integer (Offset));
         Status := Io_Error;
         return;
      end if;
      Got := Natural (Last - Into'First + 1);
      if Got < Into'Length then
         Diagnostics.Add (Diags, Diagnostics.Source_Short_Read,
                          Detail => "needed" & Into'Length'Image & " bytes, got" & Got'Image,
                          Offset => Long_Long_Integer (Offset));
         Status := Truncated;
      else
         Status := Ok;
      end if;
   end Read_Exact;

   function B (Data : Byte_Array; At_Byte : Natural) return Unsigned_64 is
     (Unsigned_64 (Data (Data'First + Byte_Offset (At_Byte))));

   function U16_LE (Data : Byte_Array; At_Byte : Natural) return Unsigned_16 is
     (Unsigned_16 (B (Data, At_Byte) or Shift_Left (B (Data, At_Byte + 1), 8)));

   function U32_LE (Data : Byte_Array; At_Byte : Natural) return Unsigned_32 is
     (Unsigned_32 (B (Data, At_Byte) or Shift_Left (B (Data, At_Byte + 1), 8)
                   or Shift_Left (B (Data, At_Byte + 2), 16) or Shift_Left (B (Data, At_Byte + 3), 24)));

   function U64_LE (Data : Byte_Array; At_Byte : Natural) return Unsigned_64 is
     (Unsigned_64 (U32_LE (Data, At_Byte)) or Shift_Left (Unsigned_64 (U32_LE (Data, At_Byte + 4)), 32));

   function U16_BE (Data : Byte_Array; At_Byte : Natural) return Unsigned_16 is
     (Unsigned_16 (Shift_Left (B (Data, At_Byte), 8) or B (Data, At_Byte + 1)));

   function U24_BE (Data : Byte_Array; At_Byte : Natural) return Unsigned_32 is
     (Unsigned_32 (Shift_Left (B (Data, At_Byte), 16) or Shift_Left (B (Data, At_Byte + 1), 8)
                   or B (Data, At_Byte + 2)));

   function U32_BE (Data : Byte_Array; At_Byte : Natural) return Unsigned_32 is
     (Unsigned_32 (Shift_Left (B (Data, At_Byte), 24) or Shift_Left (B (Data, At_Byte + 1), 16)
                   or Shift_Left (B (Data, At_Byte + 2), 8) or B (Data, At_Byte + 3)));

   function U64_BE (Data : Byte_Array; At_Byte : Natural) return Unsigned_64 is
     (Shift_Left (Unsigned_64 (U32_BE (Data, At_Byte)), 32) or Unsigned_64 (U32_BE (Data, At_Byte + 4)));

   function Four_CC (Data : Byte_Array; At_Byte : Natural) return String is
      Result : String (1 .. 4);
   begin
      for K in 1 .. 4 loop
         Result (K) := Character'Val (Data (Data'First + Byte_Offset (At_Byte + K - 1)));
      end loop;
      return Result;
   end Four_CC;

end Audiolib.Internal.Reads;
