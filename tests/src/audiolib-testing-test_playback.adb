with Audiolib.Buffers;
with Audiolib.Descriptions;
with Audiolib.Playback;
with Audiolib.Testing.Support;

package body Audiolib.Testing.Test_Playback is

   use Audiolib.Testing.Support;
   use type Byte_Offset;
   use type Byte_Array;
   use type Audiolib.Playback.Player_State;

   --  Plays only silence, so a test run is never heard; on a system without a sound output the playing checks
   --  are left out and opening must say why.

   --  A WAV file of Seconds of silence at Rate frames per second, mono, signed 16-bit.
   function Silence (Rate : Positive; Seconds : Duration) return Byte_Array is
      Size : constant Natural := 2 * Natural (Long_Float (Seconds) * Long_Float (Rate));
      function Field (Value : Natural; Count : Positive) return Byte_Array is
        ([for K in 1 .. Byte_Offset (Count) => Byte ((Value / 256 ** Natural (K - 1)) mod 256)]);
      function Text (Value : String) return Byte_Array is ([for C of Value => Byte (Character'Pos (C))]);
   begin
      return Text ("RIFF") & Field (36 + Size, 4) & Text ("WAVEfmt ") & Field (16, 4) & Field (1, 2) & Field (1, 2)
        & Field (Rate, 4) & Field (2 * Rate, 4) & Field (2, 2) & Field (16, 2) & Text ("data") & Field (Size, 4)
        & [1 .. Byte_Offset (Size) => 0];
   end Silence;

   --  Whether the system's sound output opens here; when it does not, opening said why.
   function Output_Opens return Boolean is
      Probe : Audiolib.Playback.Output;
      Status : Status_Code;
   begin
      Probe.Open (11_025, 1, "audiolib_tests", Status);
      Check (Status in Ok | Unsupported_Feature | Io_Error, "opening gives Ok, Unsupported_Feature or Io_Error");
      Check (Status /= Io_Error or else Probe.Reason /= "", "a refusal says why");
      Check (Status = Ok or else not Probe.Is_Open, "a failed open leaves the output closed");
      return Status = Ok;
   end Output_Opens;

   procedure Output_Heard (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Item : Audiolib.Playback.Output;
      Samples : Audiolib.Buffers.Buffer;
      Status : Status_Code;
      Before : Frame_Count;
   begin
      Item.Write_16 ([1 .. 4 => 0], Status);
      Check_Status (Status, Invalid_State, "a closed output refuses samples");
      Item.Open (7_999, 1, "audiolib_tests", Status);
      Check_Status (Status, Invalid_Argument, "a rate below 8 000 is refused");
      if not Output_Opens then
         return;
      end if;
      Item.Open (48_000, 2, "audiolib_tests", Status);
      Check_Status (Status, Ok, "the output opens at 48 kHz stereo");
      Check (Item.Sample_Rate = 48_000, "the rate is kept");
      Item.Write_16 ([1 .. 3 => 0], Status);
      Check_Status (Status, Invalid_Argument, "part of a frame is refused");
      Audiolib.Buffers.Prepare (Samples, 1, 10, Audiolib.Descriptions.Integer_Samples, 16, Status);
      Audiolib.Buffers.Set_Frames (Samples, 10);
      Item.Write (Samples, Status);
      Check_Status (Status, Invalid_Argument, "a mono buffer on a stereo output is refused");
      Audiolib.Buffers.Prepare (Samples, 2, 4_800, Audiolib.Descriptions.Integer_Samples, 16, Status);
      Audiolib.Buffers.Put (Samples, 1, 0, Audiolib.Buffers.Integer_Samples'(1 .. 4_800 => 0));
      Audiolib.Buffers.Put (Samples, 2, 0, Audiolib.Buffers.Integer_Samples'(1 .. 4_800 => 0));
      Audiolib.Buffers.Set_Frames (Samples, 4_800);
      for Round in 1 .. 3 loop
         Item.Write (Samples, Status);
         Check_Status (Status, Ok, "decoded samples are queued");
      end loop;
      Check (Item.Written = 14_400 and then Item.Heard <= Item.Written, "written counted; never more heard");
      delay 0.15;
      Before := Item.Heard;
      Check (Before > 0, "the sound is heard while it plays");
      Item.Drain (Status);
      Check (Status = Ok and then Item.Heard = Item.Written, "a drain counts everything heard");
      Item.Write (Samples, Status);
      Item.Flush;
      Check (Item.Written = Item.Heard and then Item.Heard >= 14_400 and then Item.Heard < 19_200,
             "a flush drops what is queued and keeps what was heard");
      Item.Close;
      Item.Close;
      Check (not Item.Is_Open and then Item.Sample_Rate = 0, "closing twice closes");
   end Output_Heard;

   procedure Player_Plays (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Item : Audiolib.Playback.Player;
      Status : Status_Code;
      Held : Frame_Count;

      procedure Wait_For (Wanted : Audiolib.Playback.Player_State; Message : String) is
      begin
         for Step in 1 .. 500 loop
            exit when Item.State = Wanted;
            delay 0.01;
         end loop;
         Check (Item.State = Wanted, Message);
      end Wait_For;
   begin
      Item.Play_Memory ([1 .. 64 => 7], Status);
      Check (Status /= Ok and then Item.State = Audiolib.Playback.Idle, "bytes no reader reads are refused");
      if not Output_Opens then
         Item.Play_Memory (Silence (11_025, 0.1), Status);
         Check (Status in Unsupported_Feature | Io_Error and then Item.State = Audiolib.Playback.Idle,
                "without a sound output nothing plays");
         return;
      end if;
      Item.Play_Memory (Silence (11_025, 0.4), Status, "audiolib_tests");
      Check_Status (Status, Ok, "a WAV file plays");
      Check (Item.State = Audiolib.Playback.Playing and then Item.Sample_Rate = 11_025, "playing at its rate");
      delay 0.15;
      Item.Pause;
      Wait_For (Audiolib.Playback.Paused, "paused");
      Held := Item.Position;
      Check (Held > 0 and then Held < 4_410, "the position is within the sound");
      delay 0.1;
      Check (Item.Position = Held, "nothing is heard while paused");
      Item.Resume;
      Wait_For (Audiolib.Playback.Ended, "the sound runs to its end");
      Check (Item.Position = 4_410, "every frame was heard");
      Item.Seek (1_000);
      Wait_For (Audiolib.Playback.Paused, "a seek after the end pauses");
      Check (Item.Position = 1_000, "at the frame sought");
      Item.Resume;
      Wait_For (Audiolib.Playback.Playing, "playing again");
      Item.Stop;
      Item.Stop;
      Check (Item.State = Audiolib.Playback.Idle and then Item.Sample_Rate = 0, "stopping twice stops");
   exception
      when others =>  --  AQ: audited exception boundary. A player left playing would hold up the test program's end.
         Item.Stop;
         raise;
   end Player_Plays;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Output_Heard'Access, "P-01 the sound output plays samples and tells how much was heard");
      Register_Routine (T, Player_Plays'Access, "P-02 a player plays a stream, pauses, seeks and ends");
   end Register_Tests;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Audiolib.Playback");
   end Name;

end Audiolib.Testing.Test_Playback;
