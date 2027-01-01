with Audiolib.Internal.Bit_Stores;
with Audiolib.Internal.MSB_Bits;
with Audiolib.Internal.Sound_Sinks;
with Audiolib.Internal.WMA_Sound;

--  What Windows Media Audio Pro and Lossless have in common: packets of one size that are a chain of frames, of which
--  any may continue in the next packets, and frames that every channel divides into blocks of its own.
package Audiolib.Internal.WMA_Frames is

   Max_Channels : constant := 8;
   Max_Blocks   : constant := 32;

   subtype Channel is Positive range 1 .. Max_Channels;

   --  The size of a block as the frame's halved so many times.
   subtype Size_Index is Natural range 0 .. 5;

   subtype Reader is MSB_Bits.Reader;

   function One_Bit (From : in out Reader; Data : Byte_Array) return Boolean;

   --  Count bits, at most 31.
   function Field (From : in out Reader; Data : Byte_Array; Count : Natural) return Natural;

   type Length_List is array (0 .. Max_Blocks - 1) of Natural;

   --  How a channel divides the frame.
   type Block_List is record
      Lengths : Length_List := [others => 0];
      Count   : Natural := 0;
   end record;

   type Block_Lists is array (Channel) of Block_List;

   type Frame_Core is abstract new WMA_Sound.Core with record
      Channels    : Channel := 1;
      Align       : Positive := 1;              --  the bytes of a packet
      Bits        : Positive := 16;             --  of a sample
      Length_Bits : Positive := 4;              --  of a length in bits in the stream
      Frame       : Positive := 1;              --  the samples of a frame
      Sizes       : Positive range 1 .. 6 := 1;
      Prefixed    : Boolean := False;           --  every frame starts with its length
      Ranged      : Boolean := False;           --  and has a gain for quiet surroundings, which is not used
      --  Set by Decode_Frame: how many samples the first one it gave lies before the time of the packet that the frame
      --  begins in.
      Ahead       : Integer := 0;
      --  The past.
      Kept        : Bit_Stores.Store;           --  the beginning of a frame
      Number      : Integer := -1;              --  of the packet before; -1: there is none
      Lost        : Boolean := False;           --  the packet before could not be decoded
   end record;

   --  Take what the two versions say alike from the description of a stream. Frames may span as many packets as fit
   --  into Capacity bytes.
   procedure Take_Format
     (Item     : in out Frame_Core'Class;
      Stream   : WMA_Sound.Format;
      Capacity : Positive;
      Fault    : out WMA_Sound.Problem);

   --  Decode the frame at the position of From, which is Start, and add its samples to Into. More is False when it is
   --  the last one that begins in its packet.
   procedure Decode_Frame
     (Item  : in out Frame_Core;
      From  : in out Reader;
      Data  : Byte_Array;
      Start : Long_Long_Integer;
      Into  : in out Sound_Sinks.Sink;
      More  : out Boolean;
      Fault : in out WMA_Sound.Problem) is abstract;

   --  Read how the channels divide the frame. Halved says how lengths are coded: as the number of times the frame's is
   --  halved, or as the number of shortest blocks less one.
   procedure Read_Blocks
     (Item   : Frame_Core'Class;
      Halved : Boolean;
      Blocks : out Block_Lists;
      From   : in out Reader;
      Data   : Byte_Array;
      Good   : out Boolean);

   --  What follows the last block of a frame, and whether another frame begins in this packet.
   procedure Read_End
     (Item   : Frame_Core'Class;
      From   : in out Reader;
      Data   : Byte_Array;
      Start  : Long_Long_Integer;
      Length : Natural;                         --  as the prefix says
      More   : out Boolean;
      Good   : out Boolean);

   overriding procedure Decode
     (Item   : in out Frame_Core;
      Packet : Byte_Array;
      Into   : in out Sound_Sinks.Sink;
      Where  : out WMA_Sound.Place;
      Fault  : out WMA_Sound.Problem);

   --  Decode the frames that were kept because the next packet might have continued the last of them.
   procedure Decode_Kept
     (Item        : in out Frame_Core'Class;
      All_Of_Them : Boolean;
      Into        : in out Sound_Sinks.Sink;
      More        : out Boolean;
      Fault       : in out WMA_Sound.Problem);

   --  Extensions call this one.
   overriding procedure Reset (Item : in out Frame_Core);

end Audiolib.Internal.WMA_Frames;
