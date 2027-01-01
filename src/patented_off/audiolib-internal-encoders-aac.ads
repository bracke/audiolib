--  The AAC encoder where it is left out (MEDIA_PATENTED_FORMATS=disabled).
--  Audiolib.Encoders refuses it before one is made.
package Audiolib.Internal.Encoders.AAC is

   type AAC_Encoder is new Sound_Encoder with null record;

   overriding procedure Configure (Item : in out AAC_Encoder; Want : Plan) is null;

   overriding procedure Encode
     (Item   : in out AAC_Encoder;
      Input  : Channel_Rooms;
      Frames : Positive;
      Output : in out Bit_Writers.Writer) is null;

   --  No bytes.
   overriding function Setup (Item : AAC_Encoder) return Byte_Array;

   overriding function Packet_Frames (Item : AAC_Encoder) return Natural is (0);

   function Known_Rate (Rate : Natural) return Boolean;
   function Layout_Number (Channels : Natural) return Natural;
   function Can_State (Mask : Natural) return Boolean;
   function Configured (Rate, Channels, Mask : Natural) return Byte_Array;

end Audiolib.Internal.Encoders.AAC;
