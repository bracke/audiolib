with Audiolib.Internal.WMA_Lossless;
with Audiolib.Internal.WMA_Pro;
with Audiolib.Internal.WMA_Voice;

package body Audiolib.Internal.WMA_Extended is

   function New_Core (Version : WMA_Sound.Version_Kind) return WMA_Sound.Core_Access is
     (case Version is
         when WMA_Sound.Pro      => new WMA_Pro.Pro_Core,
         when WMA_Sound.Lossless => new WMA_Lossless.Lossless_Core,
         when WMA_Sound.Voice    => new WMA_Voice.Voice_Core,
         when others             => null);

end Audiolib.Internal.WMA_Extended;
