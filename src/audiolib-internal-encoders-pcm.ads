--  Uncompressed samples, and those of ITU-T G.711, in any layout that audiolib reads.
package Audiolib.Internal.Encoders.PCM is

   type PCM_Encoder is new Sound_Encoder with private;

   overriding procedure Configure (Item : in out PCM_Encoder; Want : Plan);

   overriding procedure Encode
     (Item   : in out PCM_Encoder;
      Input  : Channel_Rooms;
      Frames : Positive;
      Output : in out Bit_Writers.Writer);

   overriding function Setup (Item : PCM_Encoder) return Byte_Array;

   overriding function Packet_Frames (Item : PCM_Encoder) return Natural;

private

   --  The codes of G.711 in the order of the samples they stand for.
   type Code_Array is array (Natural range 0 .. 255) of Byte;
   type Level_Array is array (Natural range 0 .. 255) of Integer;

   type PCM_Encoder is new Sound_Encoder with record
      Want   : Plan;
      Codes  : Code_Array := [others => 0];
      Levels : Level_Array := [others => 0];
   end record;

   overriding function Packet_Frames (Item : PCM_Encoder) return Natural is (Item.Want.Block_Frames);

end Audiolib.Internal.Encoders.PCM;
