with Audiolib.Internal.MDCT;
with Audiolib.Internal.Sound_Sinks;
with Audiolib.Internal.WMA_Sound;

--  Windows Media Audio 1 and 2 (called Standard since there are others). A frame is 512, 1024 or 2048 samples in one
--  or more blocks, each a transform whose lines are scaled by exponents and coded as runs of zeros and levels; at low
--  rates bands that are left out are filled with noise. The formats have no published specification
--  (docs/STANDARDS.md).
package Audiolib.Internal.WMA_Standard is

   type Standard_Core is new WMA_Sound.Core with private;

   overriding procedure Configure
     (Item   : in out Standard_Core;
      Stream : WMA_Sound.Format;
      Fault  : out WMA_Sound.Problem);

   overriding procedure Decode
     (Item   : in out Standard_Core;
      Packet : Byte_Array;
      Into   : in out Sound_Sinks.Sink;
      Where  : out WMA_Sound.Place;
      Fault  : out WMA_Sound.Problem);

   overriding procedure Drain (Item : in out Standard_Core; Into : in out Sound_Sinks.Sink);

   overriding procedure Reset (Item : in out Standard_Core);

private

   use type Byte_Offset;

   Max_Frame : constant := 2_048;

   --  The bits of a frame that ends in the next packet.
   Max_Kept : constant := 32_768;

   --  The size of a block: the frame's halved so many times.
   subtype Size_Index is Natural range 0 .. 4;
   subtype Band_Index is Positive range 1 .. 25;
   subtype High_Index is Positive range 1 .. 25;
   subtype Pair is Positive range 1 .. 2;

   type Band_List is array (Band_Index) of Natural;

   --  What depends on the size of the block.
   type Size_Info is record
      Bands      : Natural := 0;
      Widths     : Band_List := [others => 0];
      Last_Line  : Natural := 0;             --  the lines that are coded end before this one
      High_Start : Natural := 0;             --  from here on bands may be noise
      Highs      : Natural := 0;
      High_Width : Band_List := [others => 0];
   end record;

   type Size_List is array (Size_Index) of Size_Info;
   type Plan_List is array (Size_Index) of MDCT.Plan;

   subtype Block_Lines is MDCT.Real_Array (0 .. Max_Frame - 1);
   subtype Frame_Room is MDCT.Real_Array (0 .. 2 * Max_Frame - 1);
   type Noise_List is array (Natural range 0 .. 8_191) of Long_Float;

   type Channel_State is record
      Exponents   : Block_Lines := [others => 1.0];
      Exponent_Of : Size_Index := 0;         --  the size of the block they were sent for
      Has_Some    : Boolean := False;
      Highest     : Long_Float := 1.0;
      Room        : Frame_Room := [others => 0.0];
   end record;

   type Channel_States is array (Pair) of Channel_State;

   type Standard_Core is new WMA_Sound.Core with record
      Version_1   : Boolean := False;
      Channels    : Pair := 1;
      Align       : Natural := 0;
      Frame_Bits  : Natural := 11;
      Frame       : Positive := Max_Frame;
      Sizes       : Positive range 1 .. 5 := 1;
      Size_Bits   : Natural := 0;            --  of a size in the stream; 0: all blocks are as long as the frame
      Coded_Exponents : Boolean := False;
      Reservoir   : Boolean := False;        --  frames continue in the next packet
      Offset_Bits : Natural := 0;
      Noisy       : Boolean := False;
      Noise_Scale : Long_Float := 0.0;
      First_Line  : Natural := 0;
      Of_Size     : Size_List;
      Codes       : Positive range 1 .. 5 := 1;     --  the first of the two run codes
      Plans       : Plan_List;
      Windows     : MDCT.Real_Array (0 .. 2 * Max_Frame - 1) := [others => 0.0];  --  that of L samples starts at L
      Noise       : Noise_List := [others => 0.0];
      --  The past.
      Next_Noise  : Natural range 0 .. 8_191 := 0;
      Fresh_Sizes : Boolean := True;
      Before, Now, After : Size_Index := 0;
      Past        : Channel_States;
      Kept        : Byte_Array (0 .. Max_Kept - 1) := [others => 0];
      Kept_Bytes  : Byte_Offset := 0;
      Kept_Skip   : Natural := 0;
      Number      : Integer := -1;
      Lost        : Boolean := False;        --  the packet before could not be decoded
      Begun       : Boolean := False;        --  a frame was decoded since Configure or Reset
      To_Drop     : Natural := 0;            --  samples that lack the block before them
   end record;

end Audiolib.Internal.WMA_Standard;
