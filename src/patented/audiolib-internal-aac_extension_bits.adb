package body Audiolib.Internal.AAC_Extension_Bits is

   function Get (Item : in out Cursor; Data : Byte_Array; Count : Natural) return Natural is
      Value : Interfaces.Unsigned_32;
   begin
      Item.Left := Integer'Max (Item.Left - Count, -1);
      MSB_Bits.Read (Item.Reader, Data, Count, Value);
      return Natural (Value);
   end Get;

   function Step (Item : in out Cursor; Data : Byte_Array; Code : AAC_Extension_Tables.Step_Code) return Integer is
      Longest : constant := AAC_Extension_Tables.Step_Length'Last;
      Ahead   : MSB_Bits.Reader := Item.Reader;
      Value   : Interfaces.Unsigned_32;
      Bound   : Interfaces.Unsigned_32 := 0;
   begin
      MSB_Bits.Read (Ahead, Data, Longest, Value);
      for K in Code.Steps'Range loop
         --  The codewords follow one another, so together they fill the range of the next bits.
         Bound := Bound + 2 ** (Longest - Code.Lengths (K));
         if Value < Bound then
            Skip (Item, Data, Code.Lengths (K));
            return Code.Steps (K);
         end if;
      end loop;
      Item.Left := -1;
      return 0;
   end Step;

   procedure Skip (Item : in out Cursor; Data : Byte_Array; Count : Natural) is
      Rest  : Natural := Count;
      Value : Interfaces.Unsigned_32;
   begin
      Item.Left := Integer'Max (Item.Left - Count, -1);
      while Rest > 0 loop
         MSB_Bits.Read (Item.Reader, Data, Natural'Min (Rest, 32), Value);
         Rest := Rest - Natural'Min (Rest, 32);
      end loop;
   end Skip;

end Audiolib.Internal.AAC_Extension_Bits;
