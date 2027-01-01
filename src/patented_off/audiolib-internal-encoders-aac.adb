package body Audiolib.Internal.Encoders.AAC is

   overriding function Setup (Item : AAC_Encoder) return Byte_Array is ([1 .. 0 => 0]);

   function Known_Rate (Rate : Natural) return Boolean is
      pragma Unreferenced (Rate);
   begin
      return False;
   end Known_Rate;

   function Layout_Number (Channels : Natural) return Natural is
      pragma Unreferenced (Channels);
   begin
      return 0;
   end Layout_Number;

   function Can_State (Mask : Natural) return Boolean is
      pragma Unreferenced (Mask);
   begin
      return False;
   end Can_State;

   function Configured (Rate, Channels, Mask : Natural) return Byte_Array is
      pragma Unreferenced (Rate, Channels, Mask);
   begin
      return [1 .. 0 => 0];
   end Configured;

end Audiolib.Internal.Encoders.AAC;
