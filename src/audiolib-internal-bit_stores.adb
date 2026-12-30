with Ada.Unchecked_Deallocation;
with Interfaces;

package body Audiolib.Internal.Bit_Stores is

   use Interfaces;
   use type Byte;

   procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Access);

   procedure Prepare (Item : in out Store; Capacity : Positive) is
   begin
      Free (Item.Data);
      Item.Data := new Byte_Array'(0 .. Byte_Offset (Capacity) - 1 => 0);
      Item.Bits := 0;
   end Prepare;

   procedure Clear (Item : in out Store) is
   begin
      Item.Bits := 0;
   end Clear;

   procedure Append
     (Item : in out Store; From : in out MSB_Bits.Reader; Data : Byte_Array; Bits : Natural; Fits : out Boolean)
   is
      Left  : Natural := Bits;
      Value : Unsigned_32;
   begin
      Fits := Item.Data /= null and then Bits <= Integer (Item.Data'Length) * 8 - Item.Bits;
      if not Fits then
         return;
      end if;
      while Left > 0 loop
         declare
            Place : constant Byte_Offset := Byte_Offset (Item.Bits / 8);
            Used  : constant Natural := Item.Bits mod 8;
            Now   : constant Positive := Natural'Min (Left, 8 - Used);
         begin
            MSB_Bits.Read (From, Data, Now, Value);
            Item.Data (Place) :=
              (if Used = 0 then 0 else Item.Data (Place))
              or Byte (Shift_Left (Value, 8 - Used - Now));
            Item.Bits := Item.Bits + Now;
            Left := Left - Now;
         end;
      end loop;
   end Append;

   overriding procedure Finalize (Item : in out Store) is
   begin
      Free (Item.Data);
   end Finalize;

end Audiolib.Internal.Bit_Stores;
