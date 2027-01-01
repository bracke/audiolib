package body Audiolib.Internal.WMA_Extended is

   function New_Core (Version : WMA_Sound.Version_Kind) return WMA_Sound.Core_Access is
      pragma Unreferenced (Version);
   begin
      return null;
   end New_Core;

end Audiolib.Internal.WMA_Extended;
