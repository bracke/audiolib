package Audiolib.PCM_Layouts
  with Preelaborate
is

   --  @summary
   --  Layouts of uncompressed PCM samples.
   --  @description
   --  A Layout says how one sample is stored: its encoding, the bytes it occupies (Container_Bits), how many
   --  of the most significant bits carry the sample (Valid_Bits) and the byte order. Frames store the samples
   --  of every channel one after the other. Integer samples narrower than their container are left-justified
   --  (the low bits are padding); unsigned samples are offset by 2 ** (Valid_Bits - 1).

   --  How samples are encoded.
   --  @enum Signed_Integer Two's complement integers.
   --  @enum Unsigned_Integer Unsigned integers offset by half their range (8-bit WAV).
   --  @enum IEEE_Float IEEE 754 binary32 or binary64.
   type Encoding is (Signed_Integer, Unsigned_Integer, IEEE_Float);

   --  The order of the bytes of one sample.
   --  @enum Little_Endian Least significant byte first.
   --  @enum Big_Endian Most significant byte first.
   type Byte_Order is (Little_Endian, Big_Endian);

   --  The storage of one sample.
   --  @field Kind The encoding.
   --  @field Container_Bits The bits the sample occupies: 8, 16, 24 or 32 for integers, 32 or 64 for floats.
   --  @field Valid_Bits The significant bits of an integer sample (1 .. Container_Bits); equal to
   --  Container_Bits for floats.
   --  @field Order The byte order.
   type Layout is record
      Kind           : Encoding := Signed_Integer;
      Container_Bits : Positive := 16;
      Valid_Bits     : Positive := 16;
      Order          : Byte_Order := Little_Endian;
   end record;

   --  Whether a layout is one audiolib decodes.
   --  @param Item The layout.
   --  @return True for integer containers of 8, 16, 24 or 32 bits with 1 .. Container_Bits valid bits, and
   --  floats of 32 or 64 bits.
   function Valid (Item : Layout) return Boolean is
     (case Item.Kind is
         when Signed_Integer | Unsigned_Integer =>
            Item.Container_Bits in 8 | 16 | 24 | 32 and then Item.Valid_Bits <= Item.Container_Bits,
         when IEEE_Float => Item.Container_Bits in 32 | 64 and then Item.Valid_Bits = Item.Container_Bits);

   --  The bytes of one sample.
   --  @param Item The layout.
   --  @return Container_Bits / 8.
   function Sample_Bytes (Item : Layout) return Positive is (Item.Container_Bits / 8)
     with Pre => Valid (Item);

end Audiolib.PCM_Layouts;
