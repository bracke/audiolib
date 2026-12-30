with Audiolib.Internal.MDCT;
with Audiolib.Internal.Sound_Sinks;
with Audiolib.Internal.WMA_Frames;
with Audiolib.Internal.WMA_Sound;

--  Windows Media Audio Pro. A frame is 128 to 8192 samples; every channel divides it into blocks of its own, whose
--  lines are coded in groups of four, two and one and then as runs of zeros, scaled by a factor for each band, and
--  mixed between channels. The format has no published specification (docs/STANDARDS.md).
package Audiolib.Internal.WMA_Pro is

   type Pro_Core is new WMA_Frames.Frame_Core with private;

   overriding procedure Configure
     (Item   : in out Pro_Core;
      Stream : WMA_Sound.Format;
      Fault  : out WMA_Sound.Problem);

   overriding procedure Decode_Frame
     (Item  : in out Pro_Core;
      From  : in out WMA_Frames.Reader;
      Data  : Byte_Array;
      Start : Long_Long_Integer;
      Into  : in out Sound_Sinks.Sink;
      More  : out Boolean;
      Fault : in out WMA_Sound.Problem);

   overriding procedure Drain (Item : in out Pro_Core; Into : in out Sound_Sinks.Sink);

   overriding procedure Reset (Item : in out Pro_Core);

private

   use Audiolib.Internal.WMA_Frames;

   Max_Bits      : constant := 13;            --  the base-2 logarithm of the longest frame
   Min_Bits      : constant := 6;             --  and of the shortest block
   Max_Frame     : constant := 2 ** Max_Bits;
   Max_Bands     : constant := 28;

   subtype Band is Natural range 0 .. Max_Bands - 1;

   type Edge_List is array (0 .. Max_Bands) of Natural;
   type Factor_List is array (Band) of Integer;
   type Band_Map is array (Band) of Band;
   type Map_List is array (Size_Index) of Band_Map;

   --  What depends on the size of the block.
   type Size_Info is record
      Bands  : Natural := 0;
      Edges  : Edge_List := [others => 0];      --  band B is lines Edges (B) .. Edges (B + 1) - 1
      Maps   : Map_List := [others => [others => 0]];
      --  Maps (S) (B) is the band of size S that lies where band B does.
      Low_Lines : Natural := 0;                 --  the lines the channel for low frequencies has
   end record;

   type Size_List is array (Size_Index) of Size_Info;
   type Plan_List is array (Size_Index) of MDCT.Plan;
   type Factor_Sets is array (0 .. 1) of Factor_List;

   subtype Room_Samples is MDCT.Real_Array (0 .. Max_Frame + Max_Frame / 2 - 1);

   type Channel_State is record
      Before    : Positive := Max_Frame;        --  the length of the block before
      Blocks    : Block_List;
      Next      : Natural := 0;                 --  the block that comes next
      Done      : Natural := 0;                 --  samples of the frame decoded
      Coded     : Boolean := False;
      Grouped   : Boolean := False;
      Step      : Integer := 0;
      Kept      : Boolean := False;             --  the frame has scale factors already
      Unit      : Positive := 1;                --  of the scale factors
      Highest   : Integer := 0;
      Factors   : Factor_Sets := [others => [others => 0]];
      Sent      : Natural range 0 .. 1 := 0;    --  the set transmitted last
      Used      : Natural range 0 .. 1 := 0;    --  the set for the current block
      Sent_For  : Size_Index := 0;
      Vectors   : Natural := 0;                 --  lines coded in groups
      Room      : Room_Samples := [others => 0.0];
   end record;

   type Channel_States is array (Channel) of Channel_State;
   type Matrix is array (Channel, Channel) of Long_Float;

   type Pro_Core is new WMA_Frames.Frame_Core with record
      Low_Channel : Natural := 0;               --  the channel for low frequencies; 0: none
      Phantom     : Boolean := False;           --  the centre can be made from left and right
      Of_Size     : Size_List;
      Plans       : Plan_List;
      Windows     : MDCT.Real_Array (0 .. 2 * Max_Frame - 1) := [others => 0.0];  --  that of L samples starts at L
      --  The past.
      Past        : Channel_States;
      Primed      : Boolean := False;           --  a frame was decoded since Configure or Reset
      Rest        : Natural := 0;               --  the samples Drain gives
      Mixed       : Boolean := False;           --  the last frame had a matrix, Last_Mix
      Last_Mix    : Matrix := [others => [others => 0.0]];
      Mixed_To    : Natural := 0;               --  samples of Room that have been mixed
      --  Room for the transform.
      Lines       : MDCT.Real_Array (0 .. Max_Frame - 1) := [others => 0.0];
      Sound       : MDCT.Real_Array (0 .. 2 * Max_Frame - 1) := [others => 0.0];
   end record;

end Audiolib.Internal.WMA_Pro;
