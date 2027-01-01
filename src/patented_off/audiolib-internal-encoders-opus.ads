--  The Opus encoder where it is left out (MEDIA_PATENTED_FORMATS=disabled).
--  Audiolib.Encoders refuses it before one is made.
package Audiolib.Internal.Encoders.Opus is

   type Opus_Encoder is new Sound_Encoder with null record;

   overriding procedure Configure (Item : in out Opus_Encoder; Want : Plan) is null;

   overriding procedure Encode
     (Item   : in out Opus_Encoder;
      Input  : Channel_Rooms;
      Frames : Positive;
      Output : in out Bit_Writers.Writer) is null;

   --  No bytes.
   overriding function Setup (Item : Opus_Encoder) return Byte_Array;

   overriding function Packet_Frames (Item : Opus_Encoder) return Natural is (0);

   Portion : constant := 960;

end Audiolib.Internal.Encoders.Opus;
