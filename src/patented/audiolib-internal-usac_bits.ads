with Audiolib.Internal.AAC_Tables;

--  The bit reader of Unified Speech and Audio Coding. Its arithmetic coder reads ahead of what it uses and steps back,
--  so the position is a plain bit number. Reading past the end gives zeros and sets Overrun, which stays set.
package Audiolib.Internal.USAC_Bits
  with Preelaborate
is

   --  The largest packet the reader takes, in bytes.
   Max_Bytes : constant := 2 ** 27;

   --  The state; the data itself is passed to every operation. Bit 0 is the highest of the first byte.
   type Reader is record
      Position : Natural := 0;
      Limit    : Natural := 0;
      Overrun  : Boolean := False;
   end record;

   --  Start at the first bit of Data.
   procedure Start (Item : out Reader; Data : Byte_Array)
     with Pre => Data'Length <= Max_Bytes;

   --  The bits left.
   function Left (Item : Reader) return Natural is (Natural'Max (Item.Limit, Item.Position) - Item.Position);

   --  The next Count bits as a number.
   function Get (Item : in out Reader; Data : Byte_Array; Count : Natural) return Natural
     with Pre => Count <= 31, Inline;

   --  The next bit as a flag.
   function Flag (Item : in out Reader; Data : Byte_Array) return Boolean is (Get (Item, Data, 1) = 1);

   --  A number of First bits; when all of them are set, Second more bits are added to it, and when those are all set
   --  too, Third more.
   function Escaped (Item : in out Reader; Data : Byte_Array; First, Second, Third : Natural) return Natural
     with Pre => First <= 16 and then Second <= 16 and then Third <= 16;

   --  Move by Count bits, back when it is negative.
   procedure Skip (Item : in out Reader; Count : Integer);

   --  A symbol of a canonical prefix code. When no codeword matches, Overrun is set and the result is 0.
   function Symbol (Item : in out Reader; Data : Byte_Array; Code : AAC_Tables.Prefix_Code) return Natural;

end Audiolib.Internal.USAC_Bits;
