package body Audiolib.Internal.DTS_Express is

   procedure Decode_Frame
     (Item : in out Decoder; Data : Byte_Array; Place : DTS_Assets.Extent; Result : out Problem)
   is
      pragma Unreferenced (Item, Data, Place);
   begin
      Result := Left_Out;
   end Decode_Frame;

end Audiolib.Internal.DTS_Express;
