with Ada.Unchecked_Deallocation;

package body Audiolib.Internal.Bit_Writers is

   use Interfaces;
   use type Byte_Offset;

   procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Bytes_Access);

   overriding procedure Finalize (Item : in out Writer) is
   begin
      Free (Item.Store);
      Item.Used := 0;
   end Finalize;

   procedure Start (Item : in out Writer; Count_Only : Boolean := False) is
   begin
      Item.Used := 0;
      Item.Held := 0;
      Item.Filled := 0;
      Item.Total := 0;
      Item.Counting := Count_Only;
   end Start;

   --  Make room for Count more bytes.
   procedure Extend (Item : in out Writer; Count : Byte_Offset) is
      Larger : Bytes_Access;
   begin
      if Item.Store = null then
         Item.Store := new Byte_Array (0 .. Byte_Offset'Max (4_096, 2 * Count) - 1);
      elsif Item.Store'Length - Item.Used < Count then
         Larger := new Byte_Array (0 .. 2 * (Item.Used + Count) - 1);
         Larger (0 .. Item.Used - 1) := Item.Store (0 .. Item.Used - 1);
         Free (Item.Store);
         Item.Store := Larger;
      end if;
   end Extend;

   --  Write at most 56 bits.
   procedure Put_Some (Item : in out Writer; Value : Unsigned_64; Count : Natural)
     with Pre => Count <= 56, Inline;

   procedure Put_Some (Item : in out Writer; Value : Unsigned_64; Count : Natural) is
      Bits : Natural := Item.Filled + Count;
   begin
      if Count = 0 then
         return;
      end if;
      Item.Held := Shift_Left (Item.Held, Count) or (Value and (Shift_Left (1, Count) - 1));
      if Bits >= 8 then
         Extend (Item, 8);
         while Bits >= 8 loop
            Bits := Bits - 8;
            Item.Store (Item.Used) := Byte (Shift_Right (Item.Held, Bits) and 16#FF#);
            Item.Used := Item.Used + 1;
         end loop;
      end if;
      Item.Filled := Bits;
      Item.Held := Item.Held and (Shift_Left (1, Bits) - 1);
   end Put_Some;

   procedure Put (Item : in out Writer; Value : Unsigned_64; Count : Natural) is
   begin
      Item.Total := Item.Total + Long_Long_Integer (Count);
      if Item.Counting then
         return;
      elsif Count > 32 then
         Put_Some (Item, Shift_Right (Value, 32), Count - 32);
         Put_Some (Item, Value, 32);
      else
         Put_Some (Item, Value, Count);
      end if;
   end Put;

   procedure Put_Signed (Item : in out Writer; Value : Integer_64; Count : Natural) is
   begin
      Put (Item, Unsigned_64'Mod (Value), Count);
   end Put_Signed;

   procedure Put_Run (Item : in out Writer; Count : Natural; One : Boolean) is
      Left : Natural := Count;
      Part : Natural;
   begin
      if Item.Counting then
         Item.Total := Item.Total + Long_Long_Integer (Count);
         return;
      end if;
      while Left > 0 loop
         Part := Natural'Min (Left, 32);
         Put (Item, (if One then Unsigned_64'Last else 0), Part);
         Left := Left - Part;
      end loop;
   end Put_Run;

   procedure Put_Bytes (Item : in out Writer; Data : Byte_Array) is
   begin
      for B of Data loop
         Put (Item, Unsigned_64 (B), 8);
      end loop;
   end Put_Bytes;

   procedure Align (Item : in out Writer) is
      Over : constant Natural := Natural (Item.Total mod 8);
   begin
      if Over > 0 then
         Put (Item, 0, 8 - Over);
      end if;
   end Align;

   function Length_In_Bits (Item : Writer) return Long_Long_Integer is (Item.Total);

   function Data (Item : Writer) return Byte_Array is
     (if Item.Used = 0 then [1 .. 0 => 0] else Item.Store (0 .. Item.Used - 1));

end Audiolib.Internal.Bit_Writers;
