with Interfaces;

--  A least-significant-bit-first bit reader over a byte array (Vorbis I §2.1.4). Reading past the end of the
--  data yields zero bits and sets Overrun, the end-of-packet condition of the specification, so a decoder
--  checks Overrun once per structure instead of each read.
package Audiolib.Internal.LSB_Bits
  with Preelaborate
is

   use type Byte_Offset;

   --  The reader state; the data itself is passed to every operation.
   type Reader is private;

   --  Start reading Data at byte From.
   procedure Start (Item : out Reader; Data : Byte_Array; From : Byte_Offset)
     with Pre => From >= Data'First;

   --  Read Count (0 .. 32) bits as an unsigned number, the first bit read being the least significant.
   procedure Read (Item : in out Reader; Data : Byte_Array; Count : Natural; Value : out Interfaces.Unsigned_32)
     with Pre => Count <= 32, Inline;

   --  Read one bit as a flag.
   procedure Read_Flag (Item : in out Reader; Data : Byte_Array; Value : out Boolean)
     with Inline;

   --  The next Count (0 .. 32) bits without consuming them; bits beyond the data are zero.
   procedure Peek (Item : in out Reader; Data : Byte_Array; Count : Natural; Value : out Interfaces.Unsigned_32)
     with Pre => Count <= 32, Inline;

   --  Consume Count (0 .. 32) bits.
   procedure Skip (Item : in out Reader; Data : Byte_Array; Count : Natural)
     with Pre => Count <= 32, Inline;

   --  Count one bits up to the next zero bit, which is consumed. Counting stops at Limit ones, after which nothing more
   --  is consumed.
   procedure Read_Ones (Item : in out Reader; Data : Byte_Array; Limit : Natural; Value : out Natural);

   --  The bits left before the end of the data (0 after an overrun).
   function Bits_Left (Item : Reader; Data : Byte_Array) return Long_Long_Integer;

   --  Whether a read went beyond the data (the end-of-packet condition).
   function Overrun (Item : Reader) return Boolean;

private

   type Reader is record
      Next    : Byte_Offset := 0;            --  the next byte to load into the cache
      Cache   : Interfaces.Unsigned_64 := 0; --  unread bits, the next one at bit 0
      Count   : Natural := 0;                --  valid bits in Cache (0 .. 64)
      Beyond  : Natural := 0;                --  zero bytes supplied past the end
      Overrun : Boolean := False;
   end record;

   function Overrun (Item : Reader) return Boolean is (Item.Overrun);

end Audiolib.Internal.LSB_Bits;
