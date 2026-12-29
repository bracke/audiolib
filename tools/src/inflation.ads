with Ada.Streams;

--  @summary
--  Unpacks Deflate data (RFC 1951).
--  @description
--  fetch_vectors takes single files out of a large ZIP archive with it. What it gives is checked by digest.
package Inflation is

   use type Ada.Streams.Stream_Element_Offset;

   --  Unpack Data.
   --  @param Data The compressed data.
   --  @param Size The bytes they unpack to.
   --  @param Result The unpacked bytes.
   --  @param Valid Whether Data are complete and gave exactly Size bytes.
   procedure Inflate
     (Data   : Ada.Streams.Stream_Element_Array;
      Size   : Ada.Streams.Stream_Element_Offset;
      Result : out Ada.Streams.Stream_Element_Array;
      Valid  : out Boolean)
     with Pre => Result'First = 1 and then Result'Last = Size;

end Inflation;
