with Ada.Finalization;
with Audiolib.Internal.DTS;
with Audiolib.Internal.DTS_Assets;
with Audiolib.Internal.DTS_Fixed;
with Audiolib.Internal.DTS_Speakers;

--  The lossless part of DTS-HD Master Audio (ETSI TS 102 114 V1.6.1, clause 8), with the height channels that DTS:X
--  streams add to it. Channels are whole, or the difference from those of a core decoded in integers.
package Audiolib.Internal.DTS_Lossless is

   use type Byte_Offset;

   --  What became of a frame. Waiting means that its data are still to come, or that the frame started in one that
   --  was not seen; the core stands in for it.
   type Problem is
     (No_Problem, Waiting, Truncated, Lost_Sync, Bad_Check, Reserved_Value, Bad_Code, Bad_Sizes, No_Room,
      Other_Version, Unusual_Layout, Unusual_Format);

   subtype Unsupported_Problem is Problem range Other_Version .. Unusual_Format;

   --  A sentence for a problem.
   function Image (Item : Problem) return String;

   type Decoder is new Ada.Finalization.Limited_Controlled with private;

   --  Clear the state. Room is the memory it may use for samples.
   procedure Prepare (Item : in out Decoder; Room : Byte_Count);

   --  Leave height channels as part of the others.
   procedure Leave_Heights (Item : in out Decoder; Leave : Boolean);

   --  Forget the data that were kept for later frames.
   procedure Reset (Item : in out Decoder);

   --  Read the lossless part of Asset, which lies in Data, up to the entropy codes.
   procedure Parse (Item : in out Decoder; Data : Byte_Array; Asset : DTS_Assets.Asset; Result : out Problem)
     with Pre => Asset.Parts (DTS_Assets.Lossless).Bytes > 0;

   --  Whether the last frame needs a core, and the sampling rate and sample frames that the core must have.
   function Needs_Core (Item : Decoder) return Boolean;
   function Core_Rate (Item : Decoder) return Natural;
   function Core_Frames (Item : Decoder) return Natural;

   --  Finish the last frame. Core is the decoder of the same frame's core, decoded exactly, if With_Core. When the
   --  filters of the core have not seen the frame before, Approximate gives its sound instead where channels are
   --  spread over several sets, as one of them would be heard in another otherwise.
   procedure Finish
     (Item : in out Decoder; Core : DTS.Decoder; With_Core, Approximate : Boolean; Result : out Problem);

   --  The finished frame. Segments that were damaged are silent, and Damaged tells so.
   function Damaged (Item : Decoder) return Boolean;
   function Layout (Item : Decoder) return DTS_Speakers.Channel_Layout;
   function Sample_Rate (Item : Decoder) return Natural;
   function Frames (Item : Decoder) return Natural;

   --  The resolution of its samples: 16 or 24 bits.
   function Bits (Item : Decoder) return Positive;

   function Sample (Item : Decoder; Channel : Positive; Frame : Natural) return DTS_Fixed.Number
     with Pre => Channel <= Layout (Item).Count and then Frame < Frames (Item), Inline;

private

   subtype Number is DTS_Fixed.Number;

   Max_Sets       : constant := 3;
   Max_Set_Size   : constant := 8;
   Heights        : constant := 4;                  --  the number of the set of the height channels
   Max_Order      : constant := 16;
   Past           : constant := 8;                  --  the samples of the band split before a frame
   Max_Segments   : constant := 1_024;
   Buffer_Bytes   : constant := 240 * 1_024;

   subtype Set_Index is Positive range 1 .. Heights;
   subtype Member is Natural range 0 .. Max_Set_Size - 1;
   subtype Band_Index is Natural range 0 .. 1;

   type Member_Numbers is array (Member) of Natural;
   type Member_Flags is array (Member) of Boolean;
   type Member_Speakers is array (Member) of DTS_Speakers.Speaker;
   type Pair_Numbers is array (Natural range 0 .. Max_Set_Size / 2 - 1) of Number;
   type Reflection_Table is array (Member, Natural range 0 .. Max_Order - 1) of Number;

   --  One frequency band of a channel set.
   --  @field Places The plane in which each channel stands, as pairs may be stored in another order.
   type Band is record
      Paired       : Boolean := False;
      Order        : Member_Numbers := [others => 0];
      Places       : Member_Numbers := [others => 0];
      Pair_Factor  : Pair_Numbers := [others => 0];
      Adaptive     : Member_Numbers := [others => 0];
      Highest      : Natural := 0;
      Fixed        : Member_Numbers := [others => 0];
      Reflections  : Reflection_Table := [others => [others => 0]];
      Mixed        : Boolean := False;
      Low_Bytes    : Natural := 0;
      Low_Bits     : Member_Numbers := [others => 0];
      Adjust       : Member_Numbers := [others => 0];
   end record;
   type Band_List is array (Band_Index) of Band;

   --  How the channels of a set were mixed into those of the sets before it.
   type Scale_List is array (Natural range 0 .. Max_Sets * Max_Set_Size - 1) of Number;
   type Mix_Table is array (Natural range 0 .. Max_Sets * Max_Set_Size - 1, Member) of Number;

   --  @field Whole Which channels do not need the core.
   --  @field Before The channels of the hierarchy in the sets before this one.
   --  @field First The number of its first channel among all.
   type Channel_Set is record
      Count       : Natural range 0 .. Max_Set_Size := 0;
      Whole       : Member_Flags := [others => True];
      Sample_Bits : Positive := 16;
      Stored_Bits : Positive := 16;
      Rate        : Natural := 0;
      Primary     : Boolean := True;
      Mixed       : Boolean := False;
      Hierarchic  : Boolean := False;
      Before      : Natural := 0;
      First       : Natural := 0;
      Scales      : Scale_List := [others => 0];
      Unscales    : Scale_List := [others => 0];
      Mix         : Mix_Table := [others => [others => 0]];
      Speakers    : Member_Speakers := [others => DTS_Speakers.Left];
      Bands       : Positive range 1 .. 2 := 1;
      Code_Bits   : Positive := 4;
      Content     : Band_List;
      --  The codes of a segment.
      Common      : Boolean := False;
      Rice        : Member_Flags := [others => False];
      Isolated    : Member_Numbers := [others => 0];
      Bits_A      : Member_Numbers := [others => 0];
      Bits_B      : Member_Numbers := [others => 0];
      Count_A     : Member_Numbers := [others => 0];
   end record;
   type Set_List is array (Set_Index) of Channel_Set;

   type Numbers_Access is access DTS_Fixed.Numbers;
   type Bytes_Access is access Byte_Array;
   type Segment_Sizes is array (Natural range 0 .. Max_Segments - 1) of Natural;

   type Output_Planes is array (DTS_Speakers.Speaker) of Natural;

   --  @field Samples A plane for each band of each channel: Past values and the frame's.
   --  @field Lows The low bits of the samples, stored in the same way.
   type State is record
      Sets          : Set_List;
      Set_Count     : Natural range 0 .. Max_Sets := 0;
      Frame_Bytes   : Natural := 0;
      Segments      : Positive := 1;
      Segment_Log   : Positive := 1;
      Segment       : Positive := 2;
      Band_Frames   : Natural := 0;
      Size_Bits     : Positive := 1;
      Checks        : Natural range 0 .. 3 := 0;
      Split         : Boolean := False;
      Mask_Bits     : Positive := 1;
      Fixed_Low     : Natural := 0;
      Bands         : Positive range 1 .. 2 := 1;
      Sizes         : Segment_Sizes := [others => 0];
      Samples       : Numbers_Access;
      Lows          : Numbers_Access;
      Joined        : Numbers_Access;
      Planes        : Natural := 0;
      Room          : Byte_Count := 0;
      Stream        : Natural := 0;
      Has_Heights   : Boolean := False;             --  the stream has them; the frame's were read if Heights_Read
      Heights_Read  : Boolean := False;
      Flat          : Boolean := False;             --  heights are left where they are
      Damaged       : Boolean := False;
      Kept          : Bytes_Access;                 --  data of the frames to come, of which Kept_Bytes are used
      Kept_Bytes    : Natural := 0;
      Kept_Delay    : Natural := 0;
      --  The finished frame.
      Layout        : DTS_Speakers.Channel_Layout;
      Outputs       : Output_Planes := [others => 0];
      Silent        : DTS_Speakers.Speaker_Set := DTS_Speakers.Nobody;
      Frames        : Natural := 0;
   end record;

   type State_Access is access State;

   type Decoder is new Ada.Finalization.Limited_Controlled with record
      Self : State_Access;
   end record;

   overriding procedure Finalize (Item : in out Decoder);

end Audiolib.Internal.DTS_Lossless;
