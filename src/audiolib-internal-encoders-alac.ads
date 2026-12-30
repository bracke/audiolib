with Interfaces;

--  Apple Lossless: adaptive prediction and entropy coding, the reverse of Audiolib.Internal.Codecs.ALAC.
package Audiolib.Internal.Encoders.ALAC is

   type ALAC_Encoder is new Sound_Encoder with private;

   overriding procedure Configure (Item : in out ALAC_Encoder; Want : Plan);

   overriding procedure Encode
     (Item   : in out ALAC_Encoder;
      Input  : Channel_Rooms;
      Frames : Positive;
      Output : in out Bit_Writers.Writer);

   --  The configuration of 24 bytes.
   overriding function Setup (Item : ALAC_Encoder) return Byte_Array;

   overriding function Packet_Frames (Item : ALAC_Encoder) return Natural;

private

   --  The orders of prediction to choose from.
   type Order_Choice is (Four, Eight);
   Orders : constant array (Order_Choice) of Positive := [Four => 4, Eight => 8];

   type Weight_Array is array (0 .. 7) of Interfaces.Integer_64;
   type Weights_By_Order is array (Order_Choice) of Weight_Array;
   type Weights_By_Channel is array (1 .. 8) of Weights_By_Order;

   --  The two signals of an element and what is left of them after prediction.
   type Room_Pair is array (1 .. 2) of Samples_Access;
   type Rooms_By_Order is array (Order_Choice) of Room_Pair;

   type ALAC_Encoder is new Sound_Encoder with record
      Want       : Plan;
      Upper      : Room_Pair := [others => null];
      Lower      : Room_Pair := [others => null];
      Errors     : Rooms_By_Order := [others => [others => null]];
      --  What the weights had become at the end of the packet before.
      Weights    : Weights_By_Channel;
      Largest    : Natural := 0;
      Bytes      : Long_Long_Integer := 0;
      Total      : Frame_Count := 0;
   end record;

   overriding procedure Finalize (Item : in out ALAC_Encoder);

   overriding function Packet_Frames (Item : ALAC_Encoder) return Natural is (Item.Want.Block_Frames);

end Audiolib.Internal.Encoders.ALAC;
