with Interfaces;

--  A most-significant-bit-first bit reader over a byte array (FLAC, RFC 9639 §5). Reading past the end of the
--  data yields zero bits and sets Overrun, so a decoder checks Overrun once per structure instead of each read.
package Audiolib.Internal.MSB_Bits
  with Preelaborate
is

   use type Byte_Offset;

   --  The reader state; the data itself is passed to every operation.
   type Reader is private;

   --  Start reading Data at byte From.
   procedure Start (Item : out Reader; Data : Byte_Array; From : Byte_Offset)
     with Pre => From >= Data'First;

   --  Read Count (0 .. 32) bits as an unsigned number.
   procedure Read (Item : in out Reader; Data : Byte_Array; Count : Natural; Value : out Interfaces.Unsigned_32)
     with Pre => Count <= 32, Inline;

   --  The next Count (0 .. 32) bits, which stay unread; zeros beyond the data.
   procedure Peek (Item : in out Reader; Data : Byte_Array; Count : Natural; Value : out Interfaces.Unsigned_32)
     with Pre => Count <= 32, Inline;

   --  Pass over Count bits.
   procedure Skip (Item : in out Reader; Data : Byte_Array; Count : Natural);

   --  Read Count (1 .. 33) bits as a two's complement number.
   procedure Read_Signed (Item : in out Reader; Data : Byte_Array; Count : Positive;
                          Value : out Interfaces.Integer_64)
     with Pre => Count <= 33;

   --  Count zero bits up to the next one bit, which is consumed. Counting stops after more than Limit zeros (the
   --  result is then Limit and Overrun is set).
   procedure Read_Unary (Item : in out Reader; Data : Byte_Array; Limit : Natural; Value : out Natural)
     with Inline;

   --  Count one bits up to the next zero bit, which is consumed; after Limit (0 .. 32) one bits nothing more is.
   procedure Read_Ones (Item : in out Reader; Data : Byte_Array; Limit : Natural; Value : out Natural)
     with Pre => Limit <= 32, Inline;

   --  Skip to the next byte boundary.
   procedure Align (Item : in out Reader);

   --  Whether the reader is at a byte boundary.
   function Aligned (Item : Reader) return Boolean;

   --  The index of the byte holding the next bit (after Align: the next whole byte).
   function Byte_Position (Item : Reader) return Byte_Offset;

   --  The index of the next bit, counted from the first bit of the byte with index 0.
   function Bit_Position (Item : Reader) return Long_Long_Integer;

   --  Whether a read went beyond the data.
   function Overrun (Item : Reader) return Boolean;

private

   type Reader is record
      Next    : Byte_Offset := 0;            --  the next byte to load into the cache
      Cache   : Interfaces.Unsigned_64 := 0; --  unread bits, left-aligned
      Count   : Natural := 0;                --  valid bits in Cache (0 .. 64)
      Beyond  : Natural := 0;                --  zero bytes supplied past the end
      Overrun : Boolean := False;
   end record;

   function Aligned (Item : Reader) return Boolean is (Item.Count mod 8 = 0);

   function Bit_Position (Item : Reader) return Long_Long_Integer is
     (8 * Long_Long_Integer (Item.Next) - Long_Long_Integer (Item.Count));

   function Overrun (Item : Reader) return Boolean is (Item.Overrun);

end Audiolib.Internal.MSB_Bits;
