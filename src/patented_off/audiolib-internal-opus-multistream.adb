package body Audiolib.Internal.Opus.Multistream is

   function Is_Tags (Data : Byte_Array) return Boolean is
      pragma Unreferenced (Data);
   begin
      return False;
   end Is_Tags;

end Audiolib.Internal.Opus.Multistream;
