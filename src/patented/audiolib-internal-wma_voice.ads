with Audiolib.Internal.Bit_Stores;
with Audiolib.Internal.MDCT;
with Audiolib.Internal.Sound_Sinks;
with Audiolib.Internal.WMA_Sound;

--  Windows Media Audio Voice: speech at a few kbit/s. The spectral envelope is a filter of 10 or 16 coefficients, sent
--  as line frequencies; what goes through it is the past sound repeated at the pitch of the voice plus a few pulses,
--  or noise. A filter afterwards smoothes the voice along its pitch and lowers the frequencies between its formants.
--  The format has no published specification (docs/STANDARDS.md).
package Audiolib.Internal.WMA_Voice is

   type Voice_Core is new WMA_Sound.Core with private;

   overriding procedure Configure
     (Item   : in out Voice_Core;
      Stream : WMA_Sound.Format;
      Fault  : out WMA_Sound.Problem);

   overriding procedure Decode
     (Item   : in out Voice_Core;
      Packet : Byte_Array;
      Into   : in out Sound_Sinks.Sink;
      Where  : out WMA_Sound.Place;
      Fault  : out WMA_Sound.Problem);

   overriding procedure Drain (Item : in out Voice_Core; Into : in out Sound_Sinks.Sink);

   overriding procedure Reset (Item : in out Voice_Core);

private

   Frame_Size  : constant := 160;
   Frames_Each : constant := 3;                           --  frames in a group
   Group_Size  : constant := Frame_Size * Frames_Each;
   Half        : constant := Frame_Size / 2;              --  what the last filter takes at a time
   Max_History : constant := 416;
   Max_Lines   : constant := 16;
   Tail_Size   : constant := 47;                          --  how far the last filter reaches into the next half frame

   subtype Real_Array is MDCT.Real_Array;
   subtype Line_List is Real_Array (0 .. Max_Lines - 1);

   --  How the past is repeated: not at all, at a pitch that glides through the frame, or at one for every block.
   type Repetition is (No_Past, Gliding, By_Block);

   --  What the envelope is excited with besides.
   type Innovation is (Silence, Noise, Pitched_Pulses, Pulses);

   --  How a frame is coded.
   --  @field Blocks_Log The logarithm of the number of blocks.
   --  @field Pairs How many of the five places have two pulses instead of one.
   type Frame_Kind is record
      Blocks_Log : Natural range 0 .. 3;
      Past       : Repetition;
      Source     : Innovation;
      Pairs      : Natural range 0 .. 5;
   end record;

   subtype Kind_Index is Natural range 0 .. 16;

   --  The kind of frame that a code word means; -1: none.
   type Kind_Codes is array (0 .. 24) of Integer range -1 .. 16;

   --  What a pitched frame says about where its pulses lie, for each of its two blocks.
   type Two is array (0 .. 1) of Integer;
   type Pulse_Places is record
      Wide     : Boolean := False;                        --  the first place took more bits
      Reach    : Positive range 1 .. 24 := 16;
      Count    : Two := [0, 0];
      First    : Two := [0, 0];
      Next     : Integer := 0;                            --  where the pulses go on in the second block
   end record;

   type Voice_Core is new WMA_Sound.Core with record
      Align       : Positive := 1;
      Before_Bits : Positive := 4;                        --  of the field that says how much belongs to the past
      Lines       : Positive range 10 .. 16 := 10;
      Finish      : Boolean := False;                     --  the last filter is on
      Strength    : Natural range 0 .. 11 := 0;
      Level       : Boolean := False;                     --  the last filter takes the slope of the envelope out
      High_Pass   : Boolean := False;
      Shares_B    : Boolean := False;
      Usual_Set   : Natural range 0 .. 1 := 0;
      Kinds       : Kind_Codes := [others => -1];
      Low         : Positive := 1;                        --  the shortest pitch
      High        : Positive := 1;                        --  the longest
      Pitch_Bits  : Positive := 1;
      Span        : Positive := 16;                       --  how far the pitch of a block is from the one before
      Span_Bits   : Positive := 1;
      Codes       : Positive := 1;                        --  how many codes the pitch of a first block has
      Codes_Bits  : Positive := 1;
      Knee_1      : Natural := 0;                         --  where the steps of the pitch become coarser
      Knee_2      : Natural := 0;
      --  The packets.
      Kept        : Bit_Stores.Store;                     --  the beginning of a group
      Number      : Integer := -1;                        --  of the packet before; -1: there is none
      Lost        : Boolean := False;
      Predicted   : Boolean := False;                     --  the lines of a group are coded together
      --  The past.
      Count       : Natural range 0 .. 16#FFFE# := 0;     --  frames, going round
      Old_Lines   : Line_List := [others => 0.0];
      Pulse_Past  : Real_Array (0 .. 5) := [others => 0.0];
      Excitation  : Real_Array (-Max_History .. Group_Size - 1) := [others => 0.0];
      Speech      : Real_Array (-Max_Lines .. Group_Size - 1) := [others => 0.0];
      Old_Pitch   : Natural := 40;
      Old_Kind    : Repetition := No_Past;
      Quiet       : Long_Float := 0.0;                    --  the gain of silence
      --  The last filter.
      Cleared     : Real_Array (-Max_History .. Group_Size - 1) := [others => 0.0];  --  the speech without its envelope
      Smooth      : Real_Array (-Max_Lines .. Half - 1) := [others => 0.0];
      Tail        : Real_Array (0 .. Tail_Size - 1) := [others => 0.0];
      Gain        : Long_Float := 0.0;
      Pass_1      : Long_Float := 0.0;
      Pass_2      : Long_Float := 0.0;
   end record;

end Audiolib.Internal.WMA_Voice;
