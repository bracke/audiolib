with Ada.Finalization;
with Audiolib.Internal.MSB_Bits;

--  Bits collected from several packets, for frames that continue from one to the next.
package Audiolib.Internal.Bit_Stores is

   use type Byte_Offset;

   type Store is new Ada.Finalization.Limited_Controlled with private;

   --  Make room for Capacity bytes; the store is empty.
   procedure Prepare (Item : in out Store; Capacity : Positive);

   procedure Clear (Item : in out Store);

   --  How many bits are held.
   function Count (Item : Store) return Natural;

   --  Add the next Bits bits of a reader. Fits is False, and nothing is added, when the room does not suffice.
   procedure Append
     (Item : in out Store; From : in out MSB_Bits.Reader; Data : Byte_Array; Bits : Natural; Fits : out Boolean);

   --  The bytes held, the last filled up with zeros.
   function Bytes (Item : Store) return Byte_Array;

private

   type Byte_Access is access Byte_Array;

   type Store is new Ada.Finalization.Limited_Controlled with record
      Data : Byte_Access;
      Bits : Natural := 0;
   end record;

   overriding procedure Finalize (Item : in out Store);

   function Count (Item : Store) return Natural is (Item.Bits);

   function Bytes (Item : Store) return Byte_Array is
     (if Item.Bits = 0 then Byte_Array'(1 .. 0 => 0) else Item.Data (0 .. Byte_Offset ((Item.Bits + 7) / 8) - 1));

end Audiolib.Internal.Bit_Stores;
