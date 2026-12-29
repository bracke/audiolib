with Audiolib.Internal.USAC_Bits;

--  The lattice quantizer of Unified Speech and Audio Coding: eight values at a time are a point of the Gosset lattice
--  RE8, coded by the number of a codebook, an index in it and, for the larger codebooks, an extension.
package Audiolib.Internal.USAC_Lattice is

   type Point is array (0 .. 7) of Integer;

   --  The largest codebook number that is accepted. Each two codebooks double the range; no encoder comes near it.
   Max_Book : constant := 36;

   --  Read a number coded in unary: 0 is one bit, N > 1 is N - 1 ones and a zero. 1 does not occur.
   --  Overrun is set for numbers larger than Max_Book.
   function Unary (Bits : in out USAC_Bits.Reader; Data : Byte_Array) return Natural;

   --  Read a point of codebook Book.
   procedure Read (Bits : in out USAC_Bits.Reader; Data : Byte_Array; Book : Natural; Value : out Point)
     with Pre => Book <= Max_Book;

end Audiolib.Internal.USAC_Lattice;
