with Audiolib.Internal.MDCT;
private with Audiolib.Internal.Encoders.Hearing;

--  Vorbis I, the reverse of Audiolib.Internal.Vorbis: floor 1, residue 2 and square polar coupling, in blocks of two
--  sizes, with code books of its own.
--
--  A floor is the size of the quantising step of every line. It follows the noise that the sound itself hides, times
--  one factor for the whole spectrum, which moves slowly so that the stream keeps its bit rate on average. Blocks are
--  cut where attacks were found in the sound, so a packet waits for a few thousand samples after it.
package Audiolib.Internal.Encoders.Vorbis is

   type Vorbis_Encoder is new Sound_Encoder with private;

   overriding procedure Configure (Item : in out Vorbis_Encoder; Want : Plan);

   --  Only collects the sound; the packets come from Continue.
   overriding procedure Encode
     (Item   : in out Vorbis_Encoder;
      Input  : Channel_Rooms;
      Frames : Positive;
      Output : in out Bit_Writers.Writer);

   overriding procedure Continue
     (Item : in out Vorbis_Encoder; Final : Boolean; Output : in out Bit_Writers.Writer; Done : out Boolean);

   --  The identification, comment and setup headers in Xiph lacing.
   overriding function Setup (Item : Vorbis_Encoder) return Byte_Array;

   overriding function Packet_Frames (Item : Vorbis_Encoder) return Natural;

   --  The sound that Encode takes at a time.
   Portion : constant := 1_024;

private

   subtype Real_Array is MDCT.Real_Array;
   type Real_Access is access Real_Array;
   type Channel_Reals is array (Positive range <>) of Real_Access;
   type Channel_Reals_Access is access Channel_Reals;

   --  The most lines of a block, the most posts of a floor and the most bands.
   Max_Lines : constant := 1_024;
   Max_Posts : constant := 64;
   Max_Bands : constant := 80;

   type Numbers is array (Natural range <>) of Integer;
   type Numbers_Access is access Numbers;

   --  What belongs to one block size.
   type Size_Record is record
      Lines  : Positive := 128;
      Posts  : Natural := 2;
      Place  : Numbers (0 .. Max_Posts + 1) := [others => 0];     --  the line of each post, as the list has them
      Order  : Numbers (0 .. Max_Posts + 1) := [others => 0];     --  the posts from the lowest line up
      Low    : Numbers (0 .. Max_Posts + 1) := [others => 0];     --  their neighbours among those before
      High   : Numbers (0 .. Max_Posts + 1) := [others => 0];
      Bands  : Natural := 0;
      Edges  : Numbers (0 .. Max_Bands) := [others => 0];
      Middle : Real_Array (0 .. Max_Bands - 1) := [others => 0.0];
      Quiet  : Real_Array (0 .. Max_Bands - 1) := [others => 0.0];
      Coded  : Natural := 0;                                      --  the lines that are coded
   end record;
   type Size_Records is array (Boolean) of Size_Record;           --  True is the long one

   --  Channels coded together: one, or two that are coupled.
   type Group is record
      First, Second : Channel_Count := 0;
   end record;
   type Group_List is array (1 .. 8) of Group;

   type Listeners is array (Positive range <>) of Hearing.Listener;
   type Listeners_Access is access Listeners;

   type Vorbis_Encoder is new Sound_Encoder with record
      Want       : Plan;
      Sizes      : Size_Records;
      Long_Plan  : MDCT.Plan;
      Short_Plan : MDCT.Plan;
      Groups     : Group_List;
      Group_Count : Natural := 0;
      Sound      : Channel_Reals_Access := null;   --  the sound from sample Origin on
      Attacks    : Numbers_Access := null;         --  for each part of 128 samples of it, 1 for an attack
      Ears       : Listeners_Access := null;
      Origin     : Long_Long_Integer := 0;
      Filled     : Natural := 0;                   --  samples in Sound
      Given      : Long_Long_Integer := 0;         --  samples received
      Ending     : Boolean := False;
      Center     : Long_Long_Integer := 0;         --  the middle of the next block
      Long       : Boolean := False;               --  its size, and that of the one before
      Before     : Boolean := False;
      Started    : Boolean := False;
      Frames     : Natural := 0;
      Lines      : Channel_Reals_Access := null;
      Steps      : Channel_Reals_Access := null;
      Values     : Numbers_Access := null;         --  the quantised lines of the channels, one after the other
      Average    : Long_Float := 0.0;              --  bits of a sample frame
      Saved      : Long_Float := 0.0;              --  bits below the average so far
      Factor     : Long_Float := 0.0;              --  the logarithm of the factor of the floor
      Settled    : Natural := 0;
   end record;

   overriding procedure Finalize (Item : in out Vorbis_Encoder);

   overriding function Packet_Frames (Item : Vorbis_Encoder) return Natural is (Item.Frames);

end Audiolib.Internal.Encoders.Vorbis;
