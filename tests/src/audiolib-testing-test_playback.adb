with Audiolib.Buffers;
with Audiolib.Descriptions;
with Ada.Calendar;
with Ada.Numerics.Long_Elementary_Functions;
with Audiolib.Internal.Stretch;
with Audiolib.Playback;
with Audiolib.Testing.Support;

package body Audiolib.Testing.Test_Playback is

   use Audiolib.Testing.Support;
   use type Byte_Offset;
   use type Byte_Array;
   use type Audiolib.Playback.Player_State;

   type Speed_List is array (Positive range <>) of Long_Float;
   type Frame_List is array (Positive range <>) of Positive;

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
      Item.Open (48_000, 2, "audiolib_tests", Status, Speed => 2.0, Volume => 0.0);
      Check_Status (Status, Ok, "adjustable output");
      Item.Set_Gain (0.25);
      Item.Write (Samples, Status);
      Item.Drain (Status);
      Check (Status = Ok and then Item.Written in 1 .. 4_799, "double speed writes fewer frames");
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

   --  A sine of Frequency at Rate, two channels (the second at half the level), Frames long, in buffers of 1000.
   procedure Stretched
     (Speed : Long_Float; Rate : Positive; Frequency : Long_Float; Frames : Positive; Got : out Natural;
      Crossings : out Natural; Peak : out Long_Float; Exact : out Boolean; Preserve : Boolean := True)
   is
      use Ada.Numerics.Long_Elementary_Functions;
      Item   : Audiolib.Internal.Stretch.Stretcher;
      Input  : Audiolib.Buffers.Buffer;
      Output : Audiolib.Buffers.Buffer;
      Status : Status_Code;
      Last   : Long_Float := 0.0;
      Done   : Natural := 0;

      function Wave (F : Natural) return Long_Float is
        (0.8 * Sin (2.0 * Ada.Numerics.Pi * Frequency * Long_Float (F) / Long_Float (Rate)));

      procedure Take is
      begin
         loop
            Item.Pull (Output, 700);
            exit when Output.Frames = 0;
            for K in 0 .. Output.Frames - 1 loop
               declare
                  V : constant Long_Float := Audiolib.Buffers.Float_Sample (Output, 1, K);
               begin
                  Peak := Long_Float'Max (Peak, abs V);
                  Exact := Exact and then (Speed /= 1.0 or else (V = Wave (Got)
                    and then Audiolib.Buffers.Float_Sample (Output, 2, K) = Wave (Got) / 2.0));
                  --  Rising zero crossings well inside the output, away from its fades.
                  if Got > Rate / 10 and then Last < 0.0 and then V >= 0.0 then
                     Crossings := Crossings + 1;
                  end if;
                  Last := V;
                  Got := Got + 1;
               end;
            end loop;
         end loop;
      end Take;
   begin
      Got := 0;
      Crossings := 0;
      Peak := 0.0;
      Exact := True;
      Item.Configure (Rate, 2, Audiolib.Internal.Stretch.Speed_Range (Speed), Preserve);
      while Done < Frames loop
         declare
            Count : constant Positive := Positive'Min (1_000, Frames - Done);
            One, Two : Audiolib.Buffers.Float_Samples (0 .. Count - 1);
         begin
            for K in One'Range loop
               One (K) := Wave (Done + K);
               Two (K) := One (K) / 2.0;
            end loop;
            Input.Prepare (2, Count, Audiolib.Descriptions.Float_Samples, 0, Status);
            Input.Put (1, 0, One);
            Input.Put (2, 0, Two);
            Input.Set_Frames (Count);
            Item.Push (Input);
            Done := Done + Count;
         end;
         Take;
      end loop;
      Item.Finish;
      Take;
   end Stretched;

   procedure Speeds (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Rate : constant := 16_000;
      Got, Crossings : Natural;
      Peak : Long_Float;
      Exact : Boolean;
   begin
      Stretched (1.0, Rate, 440.0, 3 * Rate, Got, Crossings, Peak, Exact);
      Check (Got = 3 * Rate and then Exact, "at speed 1 every sample passes unchanged:" & Got'Image);
      for Speed of Speed_List'[0.25, 0.5, 0.75, 1.5, 2.0, 4.0] loop
         Stretched (Speed, Rate, 440.0, 3 * Rate, Got, Crossings, Peak, Exact);
         declare
            Want : constant Long_Float := 3.0 * Long_Float (Rate) / Speed;
            Heard : constant Long_Float := Long_Float (Got - Rate / 10) / Long_Float (Rate);
         begin
            Check (abs (Long_Float (Got) - Want) < 0.05 * Want,
                   "at" & Speed'Image & " the length is the input's over the speed:" & Got'Image);
            --  The pitch stays: 440 rising crossings a second of output.
            Check (abs (Long_Float (Crossings) / Heard - 440.0) < 440.0 * 0.03,
                   "at" & Speed'Image & " the pitch stays:" & Long_Float'Image (Long_Float (Crossings) / Heard));
            Check (Peak <= 0.8 + 1.0E-6, "at" & Speed'Image & " no sample louder than the input's:" & Peak'Image);
         end;
      end loop;
      Stretched (2.0, Rate, 440.0, 3 * Rate, Got, Crossings, Peak, Exact, False);
      Check (Got = 24_000 and Crossings in 1_230 .. 1_234, "double pitch across buffer boundaries");
      --  Nothing is lost at the end, and sound shorter than what is moved at once is heard too.
      for Speed of Speed_List'[0.5, 0.75, 1.5, 2.0] loop
         for Frames of Frame_List'[1, 100, 701, 5_000, 20_011] loop
            Stretched (Speed, Rate, 440.0, Frames, Got, Crossings, Peak, Exact);
            Check (abs (Long_Float (Got) - Long_Float (Frames) / Speed) <= 1.0,
                   Frames'Image & " frames at" & Speed'Image & " last" & Got'Image);
            Check (Frames < 100 or else Peak > 0.4, Frames'Image & " frames at" & Speed'Image & " are heard");
         end loop;
      end loop;
   end Speeds;

   procedure Player_Speed (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Item : Audiolib.Playback.Player;
      Status : Status_Code;
      Started : Ada.Calendar.Time;
      use type Ada.Calendar.Time;
   begin
      Check (Item.Speed = 1.0 and then Item.Volume = 1.0, "speed and volume start at 1");
      Item.Set_Speed (2.0);
      Item.Set_Volume (0.5);
      Check (Item.Speed = 2.0 and then Item.Volume = 0.5, "speed and volume are kept");
      if not Output_Opens then
         return;
      end if;
      Started := Ada.Calendar.Clock;
      Item.Play_Memory (Silence (11_025, 0.8), Status, "audiolib_tests");
      Check_Status (Status, Ok, "a WAV file plays at twice its speed");
      for Step in 1 .. 500 loop
         exit when Item.State = Audiolib.Playback.Ended;
         delay 0.01;
      end loop;
      Check (Item.State = Audiolib.Playback.Ended, "it runs to its end");
      Check (Ada.Calendar.Clock - Started < 0.75, "in about half its time");
      Check (Item.Position in 8_000 .. 9_500, "its position counts the stream's frames:" & Item.Position'Image);
      Item.Set_Speed (1.0);
      Item.Seek (0);
      Item.Resume;
      delay 0.1;
      Check (Item.State = Audiolib.Playback.Playing, "playing again at its own speed");
      Item.Stop;
   exception
      when others =>  --  AQ: audited exception boundary. A player left playing would hold up the test program's end.
         Item.Stop;
         raise;
   end Player_Speed;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Output_Heard'Access, "P-01 the sound output plays samples and tells how much was heard");
      Register_Routine (T, Player_Plays'Access, "P-02 a player plays a stream, pauses, seeks and ends");
      Register_Routine (T, Speeds'Access, "P-03 time-stretching keeps the pitch and scales the length by the speed");
      Register_Routine (T, Player_Speed'Access, "P-04 a player plays at another speed and volume");
   end Register_Tests;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("Audiolib.Playback");
   end Name;

end Audiolib.Testing.Test_Playback;
