with Audiolib.Descriptions;
with Interfaces;

--  The loudspeakers of DTS and the order in which its channels are given out.
package Audiolib.Internal.DTS_Speakers is

   --  The loudspeakers, in the order of the bits of a loudspeaker mask (ETSI TS 102 114 V1.6.1, table 7-10 as single
   --  loudspeakers).
   type Speaker is
     (Centre, Left, Right, Left_Surround, Right_Surround, Low, Centre_Surround, Left_Rear, Right_Rear, Left_Side,
      Right_Side, Left_Centre, Right_Centre, Left_Height, Centre_Height, Right_Height, Second_Low, Left_Wide,
      Right_Wide, Overhead, Left_High_Side, Right_High_Side, Centre_High_Rear, Left_High_Rear, Right_High_Rear,
      Centre_Low, Left_Low, Right_Low);

   type Speaker_Set is array (Speaker) of Boolean with Pack;

   Nobody : constant Speaker_Set := [others => False];

   --  The set of a mask with one bit for each loudspeaker. Bits beyond the last are left out.
   function Set_Of (Mask : Interfaces.Unsigned_32) return Speaker_Set;

   function Count (Set : Speaker_Set) return Natural;

   --  The most channels a stream has here.
   Max_Channels : constant := 16;

   type Speaker_List is array (1 .. Max_Channels) of Speaker;

   --  The channels of a stream in output order: the positions in the order of WAVE channel masks, then those that no
   --  mask names or whose position is taken.
   --  @field Dual Two independent mono programmes instead of a stereo pair.
   type Channel_Layout is record
      Count     : Natural range 0 .. Max_Channels := 0;
      Speakers  : Speaker_List := [others => Left];
      Positions : Descriptions.Position_Array := [others => Descriptions.Unassigned];
      Dual      : Boolean := False;
   end record;

   --  The layout of a set of loudspeakers.
   function Layout_Of (Set : Speaker_Set; Dual : Boolean := False) return Channel_Layout
     with Pre => Count (Set) <= Max_Channels;

   --  For each channel of a stream the channel of a frame that has its loudspeaker, or 0.
   type Routing is array (1 .. Max_Channels) of Natural;

   --  Fits tells whether every channel of the frame has a place.
   procedure Route (Stream, Frame : Channel_Layout; Routes : out Routing; Fits : out Boolean);

end Audiolib.Internal.DTS_Speakers;
