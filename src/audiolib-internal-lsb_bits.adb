package body Audiolib.Internal.LSB_Bits is

   use Interfaces;

   --  Load whole bytes while at least eight bits fit.
   procedure Refill (Item : in out Reader; Data : Byte_Array) with Inline is
   begin
      while Item.Count <= 56 loop
         if Item.Next <= Data'Last then
            Item.Cache := Item.Cache or Shift_Left (Unsigned_64 (Data (Item.Next)), Item.Count);
         else
            Item.Beyond := Item.Beyond + 1;
         end if;
         Item.Next := Item.Next + 1;
         Item.Count := Item.Count + 8;
      end loop;
   end Refill;

   procedure Start (Item : out Reader; Data : Byte_Array; From : Byte_Offset) is
   begin
      Item := (Next => From, Cache => 0, Count => 0, Beyond => 0, Overrun => False);
      Refill (Item, Data);
   end Start;

   procedure Peek (Item : in out Reader; Data : Byte_Array; Count : Natural; Value : out Unsigned_32) is
   begin
      if Item.Count < Count then
         Refill (Item, Data);
      end if;
      Value := (if Count = 0 then 0
                else Unsigned_32 (Item.Cache and (Shift_Left (Unsigned_64'(1), Count) - 1)));
   end Peek;

   procedure Skip (Item : in out Reader; Data : Byte_Array; Count : Natural) is
   begin
      if Item.Count < Count then
         Refill (Item, Data);
      end if;
      Item.Cache := Shift_Right (Item.Cache, Count);
      Item.Count := Item.Count - Count;
      if Item.Beyond > 0 and then Item.Count < 8 * Item.Beyond then
         Item.Overrun := True;
      end if;
   end Skip;

   procedure Read (Item : in out Reader; Data : Byte_Array; Count : Natural; Value : out Unsigned_32) is
   begin
      Peek (Item, Data, Count, Value);
      Skip (Item, Data, Count);
   end Read;

   procedure Read_Flag (Item : in out Reader; Data : Byte_Array; Value : out Boolean) is
      Bit : Unsigned_32;
   begin
      Read (Item, Data, 1, Bit);
      Value := Bit = 1;
   end Read_Flag;

   procedure Read_Ones (Item : in out Reader; Data : Byte_Array; Limit : Natural; Value : out Natural) is
      Bits : Unsigned_32;
      Here : Natural;
      Most : Natural;
   begin
      Value := 0;
      loop
         Most := Natural'Min (32, Limit - Value);
         exit when Most = 0;
         Peek (Item, Data, Most, Bits);
         Here := 0;
         while Here < Most and then (Bits and 1) = 1 loop
            Here := Here + 1;
            Bits := Shift_Right (Bits, 1);
         end loop;
         Value := Value + Here;
         if Here < Most then
            Skip (Item, Data, Here + 1);
            exit;
         end if;
         Skip (Item, Data, Here);
         exit when Item.Overrun;
      end loop;
   end Read_Ones;

   function Bits_Left (Item : Reader; Data : Byte_Array) return Long_Long_Integer is
      Remaining : constant Long_Long_Integer :=
        Long_Long_Integer (Item.Count) - 8 * Long_Long_Integer (Item.Beyond)
        + 8 * Long_Long_Integer (Byte_Offset'Max (0, Data'Last - Item.Next + 1));
   begin
      return (if Item.Overrun then 0 else Long_Long_Integer'Max (0, Remaining));
   end Bits_Left;

end Audiolib.Internal.LSB_Bits;
