--  Unified Speech and Audio Coding where AAC is left out (MEDIA_PATENTED_FORMATS=disabled).
package Audiolib.Internal.USAC is

   --  Whether decoding can start at a packet with this first byte.
   function Independent (First : Byte) return Boolean is (First'Valid);

end Audiolib.Internal.USAC;
