with Ada.Finalization;
with Ada.Unchecked_Deallocation;
with Audiolib.Buffers;
with Audiolib.Internal.Bit_Writers;
with Audiolib.PCM_Layouts;

--  The interface every sound encoder implements. Audiolib.Encoders cuts the sound into blocks and brings the channels
--  into the codec's order; an encoder turns one block into one packet.
package Audiolib.Internal.Encoders is

   type Samples_Access is access Buffers.Integer_Samples;
   type Values_Access is access Buffers.Float_Samples;

   --  One channel of a block, from 0. Integers for encoders of integers, Values for the others.
   type Channel_Room is record
      Integers : Samples_Access := null;
      Values   : Values_Access := null;
   end record;

   type Channel_Rooms is array (Channel_Index range <>) of Channel_Room;

   --  How much time to spend on small packets.
   type Effort_Level is (Fast, Normal, Best);

   --  What to encode.
   type Plan is record
      Sample_Rate  : Positive := 48_000;
      Channels     : Channel_Index := 1;
      Bits         : Positive := 16;
      Layout       : PCM_Layouts.Layout;
      Block_Frames : Positive := 4_096;
      Mask_Known   : Boolean := False;
      Mask         : Natural := 0;
      Effort       : Effort_Level := Normal;
      Bit_Rate     : Natural := 0;
   end record;

   type Sound_Encoder is abstract new Ada.Finalization.Limited_Controlled with null record;

   type Encoder_Access is access Sound_Encoder'Class;

   --  Prepare for a stream; Want has been checked.
   procedure Configure (Item : in out Sound_Encoder; Want : Plan) is abstract;

   --  Write the packet of the first Frames samples of every channel. Only the last block is shorter than the others.
   --  An encoder that looks ahead writes nothing for the first blocks, and later the packets of earlier ones.
   procedure Encode
     (Item   : in out Sound_Encoder;
      Input  : Channel_Rooms;
      Frames : Positive;
      Output : in out Bit_Writers.Writer) is abstract;

   --  The configuration a container stores for the stream. After the last packet it may say more than before.
   function Setup (Item : Sound_Encoder) return Byte_Array is abstract;

   --  Write one more packet of what was held back, with Final also those that wait for more sound; Done tells that
   --  there was none.
   procedure Continue
     (Item : in out Sound_Encoder; Final : Boolean; Output : in out Bit_Writers.Writer; Done : out Boolean);

   --  The sample frames that the last packet stands for.
   function Packet_Frames (Item : Sound_Encoder) return Natural is abstract;

   --  The sample frames a decoder gives before the first of the sound.
   function Lead_In (Item : Sound_Encoder) return Natural is (0);

   --  The sample frames that Count of the sound are in the stream, which has a rate of its own for some codecs.
   function Coded_Frames (Item : Sound_Encoder; Count : Frame_Count) return Frame_Count is (Count);

   procedure Free is new Ada.Unchecked_Deallocation (Sound_Encoder'Class, Encoder_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Buffers.Float_Samples, Values_Access);

end Audiolib.Internal.Encoders;
