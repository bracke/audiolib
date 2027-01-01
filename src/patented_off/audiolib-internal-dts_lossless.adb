package body Audiolib.Internal.DTS_Lossless is

   procedure Parse (Item : in out Decoder; Data : Byte_Array; Asset : DTS_Assets.Asset; Result : out Problem) is
      pragma Unreferenced (Item, Data, Asset);
   begin
      Result := Left_Out;
   end Parse;

   procedure Finish
     (Item : in out Decoder; Core : DTS.Decoder; With_Core, Approximate : Boolean; Result : out Problem)
   is
      pragma Unreferenced (Item, Core, With_Core, Approximate);
   begin
      Result := Left_Out;
   end Finish;

end Audiolib.Internal.DTS_Lossless;
