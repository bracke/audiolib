--  Bounded, validated text taken from input data.
package Audiolib.Internal.Text
  with Preelaborate
is

   --  Text as UTF-8: well-formed sequences are kept, every malformed byte becomes U+FFFD, NUL bytes and the
   --  bytes after the first NUL are dropped, and the result is cut at Max_Bytes on a character boundary.
   --  Changed is True when a byte was replaced; Cut when the text was cut.
   function Sanitise
     (Data      : Byte_Array;
      Max_Bytes : Natural;
      Changed   : out Boolean;
      Cut       : out Boolean) return String;

   --  Whether Data is well-formed UTF-8 (shortest forms, no surrogates, at most U+10FFFF).
   function Is_UTF8 (Data : Byte_Array) return Boolean;

end Audiolib.Internal.Text;
