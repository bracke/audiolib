with Ada.Containers.Vectors;
with Ada.Finalization;
with Audiolib.Buffers;

--  Playing sound faster or slower at its own pitch: waveform-similarity overlap-add (WSOLA). Frames of 30 ms,
--  windowed (Hann) and overlapped by half, are taken from the input a speed's step apart; each is moved by up to
--  10 ms to where it best continues the frame before it (the largest correlation of the channels' sum), so the
--  waveform joins without a click. At speed 1 the samples pass unchanged.
package Audiolib.Internal.Stretch is

   --  The speeds a stretcher takes.
   subtype Speed_Range is Long_Float range 0.25 .. 4.0;

   type Stretcher is tagged limited private;

   --  Start afresh for a stream of Rate frames a second and Channels channels, played at Speed.
   procedure Configure (Item : in out Stretcher; Rate : Positive; Channels : Channel_Count;
                        Speed : Speed_Range; Preserve_Pitch : Boolean := True);

   --  Drop what is held, keeping the configuration: after a seek.
   procedure Reset (Item : in out Stretcher);

   --  Take the samples of Input, of the configured channels.
   procedure Push (Item : in out Stretcher; Input : Buffers.Buffer)
     with Pre => Input.Channels = Channels (Item);

   --  The end of the stream: what is held is given out by the next Pull, so that all output together is as long as the
   --  input over the speed.
   procedure Finish (Item : in out Stretcher);

   --  Give out every frame ready, at most Max_Frames, as float samples; none when Output.Frames is 0.
   procedure Pull (Item : in out Stretcher; Output : in out Buffers.Buffer; Max_Frames : Positive);

   function Channels (Item : Stretcher) return Channel_Count;

   --  The input frames a frame given out stands for: the speed.
   function Speed (Item : Stretcher) return Speed_Range;

private

   package Sample_Vectors is new Ada.Containers.Vectors (Natural, Long_Float);
   type Channel_Samples is array (Channel_Index range <>) of Sample_Vectors.Vector;
   type Channel_Access is access Channel_Samples;

   type Stretcher is new Ada.Finalization.Limited_Controlled with record
      Count    : Channel_Count := 1;
      Rate     : Positive := 48_000;
      Preserve : Boolean := True;
      Ratio    : Speed_Range := 1.0;
      Window   : Positive := 2;           --  frames of a window, even
      Half     : Positive := 1;           --  the synthesis step: half a window
      Seek     : Natural := 0;            --  how far a frame may move
      Input    : Channel_Access;          --  the input not yet used
      Ready    : Channel_Access;          --  the output not yet given out
      Tail     : Channel_Access;          --  the windowed second half of the last frame
      Place    : Long_Float := 0.0;       --  where the next frame would start in Input, without moving it
      Previous : Integer := 0;            --  where the last frame started in Input (before it once dropped)
      Taken    : Frame_Count := 0;        --  the input frames since the last reset
      Made     : Frame_Count := 0;        --  the output frames since then, when the pitch is kept
      Started  : Boolean := False;        --  a frame has been made since the last reset
      Ended    : Boolean := False;
   end record;

   overriding procedure Finalize (Item : in out Stretcher);

end Audiolib.Internal.Stretch;
