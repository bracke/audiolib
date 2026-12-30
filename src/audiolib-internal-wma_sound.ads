with Ada.Finalization;
with Audiolib.Internal.MDCT;
with Audiolib.Internal.Sound_Sinks;
with Interfaces;

--  What the decoders of Windows Media Audio are given and what they give. The versions differ in how they code sound,
--  but all are described by a WAVEFORMATEX, and all but Voice cut a chain of frames into packets of one size, whose
--  frames continue in the next packet.
package Audiolib.Internal.WMA_Sound is

   --  The versions: format tags 0160, 0161, 0162, 0163 and 000A.
   type Version_Kind is (Version_1, Version_2, Pro, Lossless, Voice);

   --  The bytes after the size field of the WAVEFORMATEX, as far as any version has some.
   subtype Extra_Bytes is Byte_Array (0 .. 63);

   --  The stream, from the WAVEFORMATEX.
   type Format is record
      Version     : Version_Kind := Version_2;
      Sample_Rate : Positive := 44_100;
      Channels    : Channel_Index := 1;
      Bytes_Per_Second : Natural := 0;
      Block_Align : Natural := 0;            --  the size of a packet
      Bits        : Natural := 16;           --  per sample; Pro and Lossless
      Mask        : Interfaces.Unsigned_32 := 0;
      Flags       : Interfaces.Unsigned_16 := 0;  --  how the encoder was set up
      Extra       : Extra_Bytes := [others => 0];
      Extra_Count : Natural := 0;
   end record;

   --  What can be wrong with a packet.
   --  @enum Short A packet shorter than Block_Align, or one that ends inside a frame.
   --  @enum Damaged Values that no encoder writes.
   --  @enum Unknown_Feature Something whose meaning is not known.
   --  @enum Too_Much More samples than Max_Block_Frames.
   --  @enum Gap Packets are missing before this one, whose own frames are decoded.
   type Problem is (No_Problem, Short, Damaged, Unknown_Feature, Too_Much, Gap);

   subtype Failure is Problem range Short .. Too_Much;

   --  Where the samples of a packet lie in time.
   --  @field Known Whether Early means something; if not, the samples follow the previous ones.
   --  @field Strays The packet continues the one before for certain, and its time is that of a steady stream of bytes:
   --  its samples can lie before or after it by as much as frames move between packets.
   --  @field Early How many samples the first one lies before the time of the packet.
   type Place is record
      Known  : Boolean := False;
      Early  : Integer := 0;
      Strays : Boolean := False;
   end record;

   --  A decoder of one version.
   type Core is abstract new Ada.Finalization.Limited_Controlled with null record;

   type Core_Access is access Core'Class;

   --  Prepare for a stream. Fault is Damaged or Unknown_Feature when the format says something impossible or unknown.
   procedure Configure (Item : in out Core; Stream : Format; Fault : out Problem) is abstract;

   --  Decode a packet, adding to Into, which is open. After a Failure what was added before it is good.
   procedure Decode
     (Item   : in out Core;
      Packet : Byte_Array;
      Into   : in out Sound_Sinks.Sink;
      Where  : out Place;
      Fault  : out Problem) is abstract;

   --  After the last packet: the samples still held back.
   procedure Drain (Item : in out Core; Into : in out Sound_Sinks.Sink) is abstract;

   --  Forget the past; the next packet is the first.
   procedure Reset (Item : in out Core) is abstract;

   --  The half sine window that Count samples of two blocks overlap with, rising.
   procedure Make_Window (Into : out MDCT.Real_Array);

end Audiolib.Internal.WMA_Sound;
