with Ada.Finalization;
with Audiolib.Internal.MDCT;

--  The samples of a packet of sound, collected channel by channel while its frames are decoded.
package Audiolib.Internal.Sound_Sinks is

   --  The samples; what full scale is, is up to the decoder.
   type Sink is limited private;

   --  Start a new packet; at most Limit samples of each channel will be taken.
   procedure Open (Item : in out Sink; Channels : Channel_Index; Limit : Positive);

   --  Make room for Count more samples of every channel, which are silent. Fits is False when that exceeds the limit.
   procedure Extend (Item : in out Sink; Count : Natural; Fits : out Boolean);

   --  Set the samples of a channel from First (counted from 0) on.
   procedure Put (Item : in out Sink; Channel : Channel_Index; First : Natural; Samples : MDCT.Real_Array)
     with Pre => First + Samples'Length <= Frames (Item);

   --  Leave out samples at the front, or at the end.
   procedure Drop_First (Item : in out Sink; Count : Natural)
     with Pre => Count <= Frames (Item);
   procedure Drop_Last (Item : in out Sink; Count : Natural)
     with Pre => Count <= Frames (Item);

   --  Leave out Count samples from First (counted from 0) on; those behind them move up.
   procedure Drop_From (Item : in out Sink; First, Count : Natural)
     with Pre => First <= Frames (Item) and then Count <= Frames (Item) - First;

   function Frames (Item : Sink) return Natural;

   --  Samples First .. First + Into'Length - 1 of a channel.
   procedure Get (Item : Sink; Channel : Channel_Index; First : Natural; Into : out MDCT.Real_Array)
     with Pre => First + Into'Length <= Frames (Item);

private

   type Real_Access is access MDCT.Real_Array;

   type Sink is new Ada.Finalization.Limited_Controlled with record
      Channels : Channel_Index := 1;
      Limit    : Positive := 1;
      Count    : Natural := 0;
      Skipped  : Natural := 0;           --  samples left out at the front
      Room     : Natural := 0;           --  samples of each channel Data has room for
      Data     : Real_Access;            --  sample S of channel C is at (C - 1) * Room + S
   end record;

   overriding procedure Finalize (Item : in out Sink);

   function Frames (Item : Sink) return Natural is (Item.Count - Item.Skipped);

end Audiolib.Internal.Sound_Sinks;
