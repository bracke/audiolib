with Audiolib.Buffers;
private with Audiolib.Internal.Stretch;

--  @summary Streaming tempo conversion and variable-rate playback for PCM clients.
--  @description Configure before use. Drain ready samples after each push and after Finish.
--  All channels use a common time mapping. No device or playback task is required.
package Audiolib.Stretch is
   --  Ratio of input frames to output frames.
   subtype Speed_Range is Long_Float range 0.25 .. 4.0;

   --  Independent converter with owned analysis windows and output queue.
   type Stretcher is tagged limited private;

   --  Set the source format and the speed, starting afresh.
   --
   --  @param Item Converter to initialise or reconfigure, discarding pending samples.
   --  @param Rate Source frames per second.
   --  @param Channels Source channel count.
   --  @param Speed Tempo multiplier.
   --  @param Preserve_Pitch Use waveform overlap-add. False uses variable-rate resampling.
   procedure Configure (Item : in out Stretcher; Rate : Positive; Channels : Channel_Count;
                        Speed : Speed_Range; Preserve_Pitch : Boolean := True);

   --  Drop everything pending and keep the configuration, as after a seek.
   --
   --  @param Item Configured converter to empty for a discontinuity.
   procedure Reset (Item : in out Stretcher);

   --  Return the channel count the converter was configured for.
   --
   --  @param Item Configured converter.
   --  @return Required number of input channels.
   function Channels (Item : Stretcher) return Channel_Count;

   --  Take in the next block of source samples.
   --
   --  @param Item Configured converter before Finish.
   --  @param Input Next decoded PCM block.
   procedure Push (Item : in out Stretcher; Input : Buffers.Buffer)
     with Pre => Input.Channels = Channels (Item);

   --  Mark the end of the source, so the last pulls return what is left.
   --
   --  @param Item Converter to flush before the final pulls.
   procedure Finish (Item : in out Stretcher);

   --  Take out converted samples that are ready.
   --
   --  @param Item Configured converter.
   --  @param Output Converted PCM, zero frames if no further output is ready.
   --  @param Max_Frames Upper bound on frames returned in this call.
   procedure Pull (Item : in out Stretcher; Output : in out Buffers.Buffer; Max_Frames : Positive);
private
   type Stretcher is tagged limited record
      Engine : Internal.Stretch.Stretcher;
   end record;
end Audiolib.Stretch;
