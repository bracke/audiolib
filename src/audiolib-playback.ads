with Ada.Finalization;
with Audiolib.Buffers;
with Audiolib.Limits;
private with Ada.Strings.Unbounded;
private with Hostkit.Audio_Output;
private with Audiolib.Internal.Stretch;

package Audiolib.Playback is

   --  @summary
   --  Playing sound through the system's sound output.
   --  @description
   --  An Output is the system's default sound output, opened for one sample rate and channel count, through
   --  Hostkit.Audio_Output: PulseAudio's simple library on Linux (which PipeWire answers), waveOut on Windows,
   --  an AudioToolbox output queue on macOS. Decoded buffers written to it are converted to signed 16-bit
   --  samples and queued; Heard says how many frames the listener has heard, which is the clock a picture
   --  follows. Write waits while the host's queue is full, so an Output is fed from a task of its own.
   --
   --  A Player plays a whole stream (a file or bytes in memory, in any format Audiolib.Readers reads) on a
   --  task of its own: Pause, Resume, Seek and Stop take effect within a fiftieth of a second, and Position
   --  says how far the listener has got. A Player is stopped when it is finalised.
   --
   --  Where the system has no sound output, opening answers Unsupported_Feature; where the output refuses
   --  (no sound server, no device), Io_Error, with the host's words in Reason.

   --  The system's sound output.
   type Output is tagged limited private;

   --  Whether this system has a sound output Playback can use at all.
   --  @return False where opening always answers Unsupported_Feature.
   function Output_Available return Boolean;

   --  The speeds sound can be played at, as multiples of its own.
   subtype Speed_Range is Long_Float range 0.25 .. 4.0;
   --  A linear gain, from silence to the sound as it is.
   subtype Gain_Range is Long_Float range 0.0 .. 1.0;

   --  Open a sound output. Write_16 always accepts already processed device samples.
   --  @param Device_Id Native sink name, empty for system default.
   --  @param Balance Attenuate left towards +1 or right towards -1. Mono is unchanged.
   --  @param Preserve_Pitch Use waveform overlap instead of variable-pitch interpolation.
   --  @param Speed Playback speed for Write. Heard always counts output frames.
   --  @param Volume Linear gain applied after stretching, zero for mute.
   --  @param Item The output; an open output is closed first.
   --  @param Sample_Rate Frames per second, 8 000 to 192 000.
   --  @param Channels Channels, 1 to 8.
   --  @param Name The name the system shows for the sound, such as the program's.
   --  @param Status Ok; Invalid_Argument for a rate or channel count outside those ranges; Unsupported_Feature
   --  where the system has no sound output; Io_Error when it refused (see Reason).
   procedure Open
     (Item        : in out Output;
      Sample_Rate : Positive;
      Channels    : Channel_Count;
      Name        : String;
      Status      : out Status_Code;
      Device_Id   : String := "";
      Speed       : Speed_Range := 1.0;
      Volume      : Gain_Range := 1.0;
      Balance     : Long_Float := 0.0;
      Preserve_Pitch : Boolean := True);

   --  Adjust the gain of subsequent decoded buffers without resetting the device clock.
   --  @param Item The output.
   --  @param Volume Linear gain from zero to one.
   procedure Set_Gain (Item : in out Output; Volume : Gain_Range);

   --  Whether the output is open.
   --  @param Item The output.
   --  @return True after a successful Open and before Close.
   function Is_Open (Item : Output) return Boolean;

   --  Why the last Open, Write or Drain failed, in the host's words.
   --  @param Item The output.
   --  @return The reason, or "" after success.
   function Reason (Item : Output) return String;

   --  The frames per second the output was opened for.
   --  @param Item The output.
   --  @return The rate, or 0 when closed.
   function Sample_Rate (Item : Output) return Natural;

   --  Queue decoded samples, converted to signed 16-bit; waits while the host's queue is full.
   --  @param Item The output.
   --  @param Samples The samples, with the channel count the output was opened for.
   --  @param Status Ok; Invalid_State when closed; Invalid_Argument for another channel count; Io_Error when
   --  the host failed (see Reason); Out_Of_Memory.
   procedure Write (Item : in out Output; Samples : Buffers.Buffer; Status : out Status_Code);

   --  Queue interleaved signed 16-bit little-endian samples; waits while the host's queue is full.
   --  @param Item The output.
   --  @param Data Whole frames of samples.
   --  @param Status Ok; Invalid_State when closed; Invalid_Argument for a part of a frame; Io_Error.
   procedure Write_16 (Item : in out Output; Data : Byte_Array; Status : out Status_Code);

   --  How many frames written since Open the listener has heard; never more than Written, never less than
   --  before. Once nothing is left to play the host may still count its own delay, a few hundredths of a
   --  second, as not yet heard; Drain settles it.
   --  @param Item The output.
   --  @return Frames heard.
   function Heard (Item : Output) return Frame_Count;

   --  How many frames were queued since Open, less what Flush dropped.
   --  @param Item The output.
   --  @return Frames written.
   function Written (Item : Output) return Frame_Count;

   --  Drop what is queued and not yet heard; Heard stays, and Written comes back to it.
   --  @param Item The output.
   procedure Flush (Item : in out Output);

   --  Wait until all written has been heard, at most three seconds more than it takes to play, and count it
   --  heard: the end of a sound.
   --  @param Item The output.
   --  @param Status Ok; Invalid_State when closed; Io_Error when the host would not say.
   procedure Drain (Item : in out Output; Status : out Status_Code);

   --  Close the output, dropping what is not yet heard. Idempotent.
   --  @param Item The output.
   procedure Close (Item : in out Output);

   --  What a Player is doing.
   --  @enum Idle Nothing is playing.
   --  @enum Playing The sound is being heard.
   --  @enum Paused Paused; Resume goes on from Position.
   --  @enum Ended Every frame has been heard; Seek or Play again.
   --  @enum Failed Reading or the sound output failed; see Failure.
   type Player_State is (Idle, Playing, Paused, Ended, Failed);

   --  A stream being played on a task of its own.
   type Player is tagged limited private;

   --  Start playing a file, stopping what Item played.
   --  @param Item The player.
   --  @param Name The file.
   --  @param Status Ok and Playing; a status of Audiolib.Readers.Open_File; or a status of Output.Open.
   --  @param Name_Shown The name the system shows for the sound.
   --  @param Bounds The reader's limits.
   procedure Play_File
     (Item       : in out Player;
      Name       : String;
      Status     : out Status_Code;
      Name_Shown : String := "audiolib";
      Bounds     : Limits.Limits := Limits.Default);

   --  Start playing a copy of bytes in memory, stopping what Item played.
   --  @param Item The player.
   --  @param Data The stream.
   --  @param Status Ok and Playing; a status of Audiolib.Readers.Open_Memory; or a status of Output.Open.
   --  @param Name_Shown The name the system shows for the sound.
   --  @param Bounds The reader's limits.
   procedure Play_Memory
     (Item       : in out Player;
      Data       : Byte_Array;
      Status     : out Status_Code;
      Name_Shown : String := "audiolib";
      Bounds     : Limits.Limits := Limits.Default);

   --  Pause: the sound stops at once and Position stays. Nothing unless Playing.
   --  @param Item The player.
   procedure Pause (Item : in out Player);

   --  Go on from Position after Pause, or from the start after the end.
   --  @param Item The player.
   procedure Resume (Item : in out Player);

   --  Go to a frame; a Playing player goes on playing from there, an ended one is Paused there.
   --  @param Item The player.
   --  @param Frame The frame; past the end means the end.
   procedure Seek (Item : in out Player; Frame : Frame_Count);

   --  Play faster or slower at the sound's own pitch, now and in later plays. At 1.0 (the default) every sample
   --  is heard as decoded; at any other speed the sound is time-stretched (overlap-add of 30 ms frames, each moved
   --  to where it best joins the one before). Position goes on counting the stream's own frames.
   --  @param Item The player.
   --  @param Speed The speed.
   procedure Set_Speed (Item : in out Player; Speed : Speed_Range);

   --  How loud, now and in later plays: 1.0 (the default) as decoded, 0.0 silent.
   --  @param Item The player.
   --  @param Volume The gain applied to every sample.
   procedure Set_Volume (Item : in out Player; Volume : Long_Float)
     with Pre => Volume in 0.0 .. 1.0;

   --  The speed set.
   --  @param Item The player.
   --  @return The speed.
   function Speed (Item : Player) return Speed_Range;

   --  The volume set.
   --  @param Item The player.
   --  @return The gain.
   function Volume (Item : Player) return Long_Float;

   --  Stop and close; Idle afterwards. Idempotent.
   --  @param Item The player.
   procedure Stop (Item : in out Player);

   --  What the player is doing.
   --  @param Item The player.
   --  @return Its state.
   function State (Item : Player) return Player_State;

   --  How far into the stream the listener has got.
   --  @param Item The player.
   --  @return Frames from the start.
   function Position (Item : Player) return Frame_Count;

   --  The stream's frames per second.
   --  @param Item The player.
   --  @return The rate, or 0 when Idle.
   function Sample_Rate (Item : Player) return Natural;

   --  Why the player Failed.
   --  @param Item The player.
   --  @return The status, or Ok.
   function Failure (Item : Player) return Status_Code;

private

   type Output is new Ada.Finalization.Limited_Controlled with record
      Device   : Hostkit.Audio_Output.Device;
      Stretch  : Internal.Stretch.Stretcher;
      Pan      : Long_Float := 0.0;
      Gain     : Gain_Range := 1.0;
      Rate     : Natural := 0;
      Channels : Natural := 0;
      Why      : Ada.Strings.Unbounded.Unbounded_String;
   end record;

   --  Stops what the object plays and releases it.
   --  @param Item The object being finalised.
   overriding procedure Finalize (Item : in out Output);

   --  What the caller and the playing task share, and the task; completed in the body.
   type Control;
   type Control_Access is access Control;
   type Runner;
   type Runner_Access is access Runner;

   type Player is new Ada.Finalization.Limited_Controlled with record
      Link   : Control_Access;
      Worker : Runner_Access;
      Rate   : Natural := 0;
      Pace   : Speed_Range := 1.0;
      Gain   : Long_Float := 1.0;
   end record;

   --  Stops what the object plays and releases it.
   --  @param Item The object being finalised.
   overriding procedure Finalize (Item : in out Player);

end Audiolib.Playback;
