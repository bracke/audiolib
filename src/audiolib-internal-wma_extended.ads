with Audiolib.Internal.WMA_Sound;

--  The decoders of Windows Media Audio Pro, Lossless and Voice. There are two bodies of this package: src/patented has
--  the one that makes them, src/patented_off one without.
package Audiolib.Internal.WMA_Extended is

   --  A decoder of one of the three versions, or null where they are left out.
   function New_Core (Version : WMA_Sound.Version_Kind) return WMA_Sound.Core_Access;

end Audiolib.Internal.WMA_Extended;
