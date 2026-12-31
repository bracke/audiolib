with Ada.Unchecked_Deallocation;
with Audiolib.Descriptions;
with Audiolib.Internal.Reads;
with Audiolib.Readers;

package body Audiolib.Playback is

   use Ada.Strings.Unbounded;
   use type Byte_Offset;
   use type Hostkit.Audio_Output.Outcome;
   use type Hostkit.Audio_Output.Frame_Count;

   --  The host's frame count as audiolib's; the host never counts past 2 ** 63.
   function Frames_Of (Value : Hostkit.Audio_Output.Frame_Count) return Frame_Count is
     (Frame_Count (Hostkit.Audio_Output.Frame_Count'Min (Value, Hostkit.Audio_Output.Frame_Count (Frame_Count'Last))));

   function Output_Available return Boolean is (Hostkit.Audio_Output.Is_Supported);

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
      Preserve_Pitch : Boolean := True)
   is
      Result : Hostkit.Audio_Output.Outcome;
   begin
      Close (Item);
      Item.Why := Null_Unbounded_String;
      if Balance not in -1.0 .. 1.0 then
         Status := Invalid_Argument;
         return;
      end if;
      if Sample_Rate not in Hostkit.Audio_Output.Sample_Rate or else Channels not in Hostkit.Audio_Output.Channel_Count
      then
         Status := Invalid_Argument;
         return;
      end if;
      Hostkit.Audio_Output.Open (Item.Device, Sample_Rate, Channels, Name, Result, Item.Why, Device_Id);
      case Result is
         when Hostkit.Audio_Output.Done =>
            Item.Stretch.Configure (Sample_Rate, Channels, Speed, Preserve_Pitch);
            Item.Pan := Balance;
            Item.Gain := Volume;
            Item.Rate := Sample_Rate;
            Item.Channels := Channels;
            Status := Ok;
         when Hostkit.Audio_Output.Unsupported =>
            Status := Unsupported_Feature;
         when Hostkit.Audio_Output.Refused | Hostkit.Audio_Output.Failed =>
            Status := Io_Error;
      end case;
   end Open;

   function Is_Open (Item : Output) return Boolean is (Hostkit.Audio_Output.Is_Open (Item.Device));

   function Reason (Item : Output) return String is (To_String (Item.Why));

   function Sample_Rate (Item : Output) return Natural is (if Is_Open (Item) then Item.Rate else 0);

   procedure Write_16 (Item : in out Output; Data : Byte_Array; Status : out Status_Code) is
      Result : Hostkit.Audio_Output.Outcome;
   begin
      if not Is_Open (Item) then
         Status := Invalid_State;
      elsif Data'Length mod (Item.Channels * 2) /= 0 then
         Status := Invalid_Argument;
      elsif Data'Length = 0 then
         Status := Ok;
      else
         Hostkit.Audio_Output.Write (Item.Device, Data, Result, Item.Why);
         Status := (if Result = Hostkit.Audio_Output.Done then Ok else Io_Error);
      end if;
   end Write_16;

   procedure Set_Gain (Item : in out Output; Volume : Gain_Range) is
   begin
      Item.Gain := Volume;
   end Set_Gain;

   procedure Write_Raw (Item : in out Output; Samples : Buffers.Buffer; Status : out Status_Code) is
   begin
      if not Is_Open (Item) then
         Status := Invalid_State;
      elsif Samples.Channels /= Item.Channels then
         Status := Invalid_Argument;
      else
         declare
            Size : constant Byte_Count := Buffers.Interleaved_Bytes (Samples, Buffers.Signed_16);
            Held : Internal.Reads.Byte_Block;  --  a caller's buffer may be too long for the stack
         begin
            Held.Reserve (Size);
            Buffers.Interleave (Samples, Buffers.Signed_16, Held.Data (0 .. Byte_Offset (Size) - 1));
            Write_16 (Item, Held.Data (0 .. Byte_Offset (Size) - 1), Status);
         exception
            when Storage_Error =>
               Status := Out_Of_Memory;
         end;
      end if;
   end Write_Raw;

   procedure Apply_Gain (Shaped : in out Buffers.Buffer; Gain : Gain_Range; Pan : Long_Float := 0.0) is
      Plane : Buffers.Float_Samples (0 .. Shaped.Frames - 1);
   begin
      for C in 1 .. Shaped.Channels loop
         for K in Plane'Range loop
            Plane (K) := Buffers.Float_Sample (Shaped, C, K) * Gain *
              (if Shaped.Channels < 2 then 1.0
               elsif C = 1 and Pan > 0.0 then 1.0 - Pan
               elsif C = 2 and Pan < 0.0 then 1.0 + Pan else 1.0);
         end loop;
         Shaped.Put (C, 0, Plane);
      end loop;
   end Apply_Gain;

   procedure Deliver (Item : in out Output; Status : out Status_Code) is
      Block : Buffers.Buffer;
   begin
      Status := Ok;
      loop
         Item.Stretch.Pull (Block, 4_096);
         exit when Block.Frames = 0;
         if Item.Gain /= 1.0 or Item.Pan /= 0.0 then
            Apply_Gain (Block, Item.Gain, Item.Pan);
         end if;
         Write_Raw (Item, Block, Status);
         exit when Status /= Ok;
      end loop;
   end Deliver;

   procedure Write (Item : in out Output; Samples : Buffers.Buffer; Status : out Status_Code) is
   begin
      if not Item.Is_Open then
         Status := Invalid_State;
      elsif Samples.Channels /= Item.Channels then
         Status := Invalid_Argument;
      elsif Item.Stretch.Speed = 1.0 and then Item.Gain = 1.0 and then Item.Pan = 0.0 then
         Write_Raw (Item, Samples, Status);
      elsif Samples.Frames > 262_144 then
         Status := Over_Limit;
      else
         Item.Stretch.Push (Samples);
         Deliver (Item, Status);
      end if;
   end Write;

   function Heard (Item : Output) return Frame_Count is (Frames_Of (Hostkit.Audio_Output.Played (Item.Device)));

   function Written (Item : Output) return Frame_Count is (Frames_Of (Hostkit.Audio_Output.Written (Item.Device)));

   procedure Flush (Item : in out Output) is
   begin
      Item.Stretch.Reset;
      Hostkit.Audio_Output.Flush (Item.Device);
   end Flush;

   procedure Drain (Item : in out Output; Status : out Status_Code) is
      Result : Hostkit.Audio_Output.Outcome;
   begin
      if not Is_Open (Item) then
         Status := Invalid_State;
         return;
      end if;
      if Item.Stretch.Speed /= 1.0 then
         Item.Stretch.Finish;
         Deliver (Item, Status);
         Item.Stretch.Reset;
         if Status /= Ok then
            return;
         end if;
      end if;
      Hostkit.Audio_Output.Drain (Item.Device, Result);
      if Result = Hostkit.Audio_Output.Done then
         Status := Ok;
      else
         Item.Why := To_Unbounded_String ("the sound output would not say when it had played everything");
         Status := Io_Error;
      end if;
   end Drain;

   procedure Close (Item : in out Output) is
   begin
      Hostkit.Audio_Output.Close (Item.Device);
      Item.Rate := 0;
      Item.Channels := 0;
   end Close;

   overriding procedure Finalize (Item : in out Output) is
   begin
      Close (Item);
   end Finalize;

   type Order is (None, Pause_Order, Resume_Order, Seek_Order, Stop_Order);

   --  What the caller and the playing task share.
   protected type Control is
      procedure Give (Value : Order; Frame : Frame_Count := 0);
      procedure Take (Value : out Order; Frame : out Frame_Count);
      procedure Set (Value : Player_State; Where : Frame_Count; Why : Status_Code);
      procedure Set_Position (Where : Frame_Count);
      procedure Set_Sound (Speed : Speed_Range; Gain : Long_Float);
      function Get_Speed return Speed_Range;
      function Get_Gain return Long_Float;
      function Get_State return Player_State;
      function Get_Position return Frame_Count;
      function Get_Failure return Status_Code;
   private
      Pending : Order := None;
      Target  : Frame_Count := 0;
      Current : Player_State := Idle;
      Where_Now : Frame_Count := 0;
      Why_Not : Status_Code := Ok;
      Pace : Speed_Range := 1.0;
      Loudness : Long_Float := 1.0;
   end Control;

   type Stream_Access is access Byte_Array;

   task type Runner (Link : not null access Control) is
      entry Begin_Play (Data : Stream_Access; File : String; Name : String; Bounds : Limits.Limits);
      entry Opened (Status : out Status_Code; Rate : out Natural);
   end Runner;

   protected body Control is

      procedure Give (Value : Order; Frame : Frame_Count := 0) is
      begin
         if Pending /= Stop_Order then
            Pending := Value;
            Target := Frame;
         end if;
      end Give;

      procedure Take (Value : out Order; Frame : out Frame_Count) is
      begin
         Value := Pending;
         Frame := Target;
         Pending := None;
      end Take;

      procedure Set (Value : Player_State; Where : Frame_Count; Why : Status_Code) is
      begin
         Current := Value;
         Where_Now := Where;
         Why_Not := Why;
      end Set;

      procedure Set_Position (Where : Frame_Count) is
      begin
         Where_Now := Where;
      end Set_Position;

      procedure Set_Sound (Speed : Speed_Range; Gain : Long_Float) is
      begin
         Pace := Speed;
         Loudness := Gain;
      end Set_Sound;

      function Get_Speed return Speed_Range is (Pace);

      function Get_Gain return Long_Float is (Loudness);

      function Get_State return Player_State is (Current);

      function Get_Position return Frame_Count is (Where_Now);

      function Get_Failure return Status_Code is (Why_Not);

   end Control;

   procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Stream_Access);

   task body Runner is
      Reader   : Readers.Reader;
      Sound    : Output;
      Samples  : Buffers.Buffer;
      Status   : Status_Code := Ok;
      Rate     : Natural := 0;
      Current  : Player_State := Playing;
      Request  : Order;
      Target   : Frame_Count;
      --  The stream's frame where the output last started afresh, and the output's count of heard frames then.
      Run_Frame : Frame_Count := 0;
      Run_Heard : Frame_Count := 0;
      --  Every frame has been read and queued.
      All_Read : Boolean := False;
      --  The frames heard at the last turn, and for how many turns that has not changed.
      Last_Heard : Frame_Count := 0;
      Still : Natural := 0;
      --  Speed and volume: the stretcher between the reader and the output, used where either is not 1.
      Stretch : Internal.Stretch.Stretcher;
      Pace : Speed_Range := 1.0;
      Gain : Long_Float := 1.0;
      Shaped : Buffers.Buffer;
      Ended_Input : Boolean := False;

      --  How far the listener has got in the stream: each frame heard stands for Pace frames of it.
      function Where return Frame_Count is
        (if not Sound.Is_Open then Run_Frame
         elsif Pace = 1.0 then Run_Frame + (Sound.Heard - Run_Heard)
         else Run_Frame + Frame_Count (Long_Float (Sound.Heard - Run_Heard) * Pace));

      procedure Change (Value : Player_State; Why : Status_Code := Ok) is
      begin
         Current := Value;
         Link.Set (Value, Where, Why);
      end Change;

      --  The output starts afresh at a frame of the stream: what was queued is dropped.
      procedure Restart_At (Frame : Frame_Count) is
         Moved : Status_Code;
      begin
         Sound.Flush;
         Readers.Seek (Reader, Frame, Moved);
         --  A stream that cannot seek goes on from where reading had got to.
         Run_Frame := (if Moved = Ok then Frame else Readers.Position (Reader));
         Run_Heard := Sound.Heard;
         All_Read := False;
         Ended_Input := False;
         Stretch.Reset;
      end Restart_At;

      --  Write Samples, through the stretcher and the gain where speed or volume is not 1.
      procedure Put (Samples : Buffers.Buffer) is
      begin
         if Pace = 1.0 and then Gain = 1.0 then
            Sound.Write (Samples, Status);
            return;
         end if;
         if Samples.Frames > 0 then
            Stretch.Push (Samples);
         end if;
         loop
            Stretch.Pull (Shaped, 4_096);
            exit when Shaped.Frames = 0;
            if Gain /= 1.0 then
               Apply_Gain (Shaped, Gain);
            end if;
            Sound.Write (Shaped, Status);
            exit when Status /= Ok;
         end loop;
      end Put;

      --  Speed or volume changed: the output starts afresh with them where the listener is.
      procedure Follow_Sound is
         New_Pace : constant Speed_Range := Link.Get_Speed;
         New_Gain : constant Long_Float := Link.Get_Gain;
      begin
         if New_Pace /= Pace or else New_Gain /= Gain then
            declare
               Here : constant Frame_Count := Where;
            begin
               Pace := New_Pace;
               Gain := New_Gain;
               Stretch.Configure (Rate, Readers.Description (Reader).Channels, Internal.Stretch.Speed_Range (Pace));
               if Current in Playing | Paused then
                  Restart_At (Here);
               else
                  --  What was heard so far counts at the old speed.
                  Run_Frame := Here;
                  Run_Heard := Sound.Heard;
               end if;
            end;
         end if;
      end Follow_Sound;

      --  Keep a twentieth of a second queued, a hundredth at a time: well under what the host holds, so writing
      --  never waits and an order is obeyed at once.
      procedure Feed is
         Read_Status : Status_Code;
      begin
         while not All_Read and then Sound.Written - Sound.Heard < Frame_Count (Rate / 20) loop
            Readers.Read (Reader, Samples, Positive'Max (1, Rate / 100), Read_Status);
            if Read_Status = End_Of_Stream then
               if not (Pace = 1.0 and then Gain = 1.0) and then not Ended_Input then
                  --  What the stretcher holds.
                  Ended_Input := True;
                  Stretch.Finish;
                  Samples.Clear;
                  Put (Samples);
                  if Status /= Ok then
                     Change (Failed, Status);
                     return;
                  end if;
               end if;
               All_Read := True;
            elsif Read_Status in Ok | Damage_Status then
               --  A damaged stretch plays what was decoded before the damage; reading goes on after it.
               if Samples.Frames > 0 then
                  Put (Samples);
                  if Status /= Ok then
                     Change (Failed, Status);
                     return;
                  end if;
               elsif Read_Status /= Ok then
                  All_Read := True;
               end if;
            else
               Change (Failed, Read_Status);
               return;
            end if;
         end loop;
      end Feed;

      procedure Obey is
      begin
         case Request is
            when Pause_Order =>
               if Current = Playing then
                  Restart_At (Where);
                  Change (Paused);
               end if;
            when Resume_Order =>
               if Current = Paused then
                  Change (Playing);
               elsif Current = Ended then
                  Restart_At (0);
                  Change (Playing);
               end if;
            when Seek_Order =>
               if Current in Playing | Paused | Ended then
                  Restart_At (Target);
                  if Current = Ended then
                     Change (Paused);
                  else
                     Link.Set_Position (Where);
                  end if;
               end if;
            when None | Stop_Order =>
               null;
         end case;
      end Obey;

      Data  : Stream_Access;
      Shown : Unbounded_String;
   begin
      select
         accept Begin_Play (Data : Stream_Access; File : String; Name : String; Bounds : Limits.Limits) do
            Runner.Data := Data;
            Shown := To_Unbounded_String (Name);
            if Data = null then
               Readers.Open_File (Reader, File, Status, Bounds);
            else
               Readers.Open_Memory (Reader, Data.all, Status, Bounds);
            end if;
         end Begin_Play;
      or
         terminate;
      end select;
      Free (Data);
      if Status = Ok then
         declare
            Info : constant Descriptions.Description := Readers.Description (Reader);
         begin
            Rate := Info.Sample_Rate;
            if Rate = 0 or else Info.Channels = 0 then
               Status := Unsupported_Feature;
            else
               Sound.Open (Rate, Info.Channels, To_String (Shown), Status);
               Pace := Link.Get_Speed;
               Gain := Link.Get_Gain;
               Stretch.Configure (Rate, Info.Channels, Internal.Stretch.Speed_Range (Pace));
            end if;
         end;
      end if;
      --  Playing before the caller hears that the stream opened, so it never sees Idle.
      if Status = Ok then
         Change (Playing);
      end if;
      accept Opened (Status : out Status_Code; Rate : out Natural) do
         Status := Runner.Status;
         Rate := Runner.Rate;
      end Opened;
      if Status /= Ok then
         Link.Set (Idle, 0, Status);
      else
         loop
            Link.Take (Request, Target);
            exit when Request = Stop_Order;
            Follow_Sound;
            Obey;
            if Current = Playing then
               Feed;
            end if;
            if Sound.Heard /= Last_Heard then
               Last_Heard := Sound.Heard;
               Still := 0;
            elsif Still < Natural'Last then
               Still := Still + 1;
            end if;
            --  All queued, and less than a twentieth of a second left, or hearing has stood still for five turns
            --  (a host may count its own delay as not yet heard once nothing is left to play).
            if Current = Playing and then All_Read
              and then (Sound.Written - Sound.Heard <= Frame_Count (Rate / 20) or else Still >= 5)
            then
               --  The rest, and the device's own delay.
               Sound.Drain (Status);
               Change (Ended);
            end if;
            Link.Set_Position (Where);
            delay 0.01;
         end loop;
      end if;
      Sound.Close;
      Readers.Close (Reader);
   exception
      when others =>  --  AQ: audited exception boundary. A player that fails says so and never ends the program.
         Sound.Close;
         Link.Set (Failed, 0, Io_Error);
   end Runner;

   procedure Free_Control is new Ada.Unchecked_Deallocation (Control, Control_Access);
   procedure Free_Runner is new Ada.Unchecked_Deallocation (Runner, Runner_Access);

   --  How long stopping waits for the playing task, before and after aborting it.
   Most_Stop_Wait : constant Duration := 5.0;

   procedure Stop (Item : in out Player) is
   begin
      if Item.Worker /= null then
         Item.Link.Give (Stop_Order);
         --  The task ends at its next step. One stuck in the host is aborted, so it never holds up the program.
         for Step in 1 .. Natural (Most_Stop_Wait / 0.002) loop
            exit when Item.Worker'Terminated;
            delay 0.002;
         end loop;
         if not Item.Worker'Terminated then
            abort Item.Worker.all;
            for Step in 1 .. Natural (Most_Stop_Wait / 0.002) loop
               exit when Item.Worker'Terminated;
               delay 0.002;
            end loop;
         end if;
         if Item.Worker'Terminated then
            Free_Runner (Item.Worker);
            Free_Control (Item.Link);
         else
            --  Never freed while the task may still use them.
            Item.Worker := null;
            Item.Link := null;
         end if;
      end if;
      Free_Control (Item.Link);
      Item.Rate := 0;
   end Stop;

   --  Starts the task on a stream and waits until it has opened the stream and the output.
   procedure Start
     (Item : in out Player; Data : Stream_Access; File, Name : String; Bounds : Limits.Limits;
      Status : out Status_Code)
   is
   begin
      Stop (Item);
      Item.Link := new Control;
      Item.Link.Set_Sound (Item.Pace, Item.Gain);
      Item.Worker := new Runner (Item.Link);
      Item.Worker.Begin_Play (Data, File, Name, Bounds);
      Item.Worker.Opened (Status, Item.Rate);
      if Status /= Ok then
         Stop (Item);
      end if;
   end Start;

   procedure Play_File
     (Item       : in out Player;
      Name       : String;
      Status     : out Status_Code;
      Name_Shown : String := "audiolib";
      Bounds     : Limits.Limits := Limits.Default)
   is
   begin
      Start (Item, null, Name, Name_Shown, Bounds, Status);
   end Play_File;

   procedure Play_Memory
     (Item       : in out Player;
      Data       : Byte_Array;
      Status     : out Status_Code;
      Name_Shown : String := "audiolib";
      Bounds     : Limits.Limits := Limits.Default)
   is
   begin
      Start (Item, new Byte_Array'(Data), "", Name_Shown, Bounds, Status);
   end Play_Memory;

   procedure Pause (Item : in out Player) is
   begin
      if Item.Link /= null then
         Item.Link.Give (Pause_Order);
      end if;
   end Pause;

   procedure Resume (Item : in out Player) is
   begin
      if Item.Link /= null then
         Item.Link.Give (Resume_Order);
      end if;
   end Resume;

   procedure Seek (Item : in out Player; Frame : Frame_Count) is
   begin
      if Item.Link /= null then
         Item.Link.Give (Seek_Order, Frame);
      end if;
   end Seek;

   procedure Set_Speed (Item : in out Player; Speed : Speed_Range) is
   begin
      Item.Pace := Speed;
      if Item.Link /= null then
         Item.Link.Set_Sound (Item.Pace, Item.Gain);
      end if;
   end Set_Speed;

   procedure Set_Volume (Item : in out Player; Volume : Long_Float) is
   begin
      Item.Gain := Volume;
      if Item.Link /= null then
         Item.Link.Set_Sound (Item.Pace, Item.Gain);
      end if;
   end Set_Volume;

   function Speed (Item : Player) return Speed_Range is (Item.Pace);

   function Volume (Item : Player) return Long_Float is (Item.Gain);

   function State (Item : Player) return Player_State is
     (if Item.Link = null then Idle else Item.Link.Get_State);

   function Position (Item : Player) return Frame_Count is
     (if Item.Link = null then 0 else Item.Link.Get_Position);

   function Sample_Rate (Item : Player) return Natural is (Item.Rate);

   function Failure (Item : Player) return Status_Code is
     (if Item.Link = null then Ok else Item.Link.Get_Failure);

   overriding procedure Finalize (Item : in out Player) is
   begin
      Stop (Item);
   end Finalize;

end Audiolib.Playback;
