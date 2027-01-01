with Ada.Numerics.Long_Elementary_Functions;
with Ada.Unchecked_Deallocation;
with Audiolib.Internal.AAC_Tables;
with Audiolib.Internal.USAC_Stereo_Parameters;

package body Audiolib.Internal.USAC is

   use type Byte_Offset;
   use Ada.Numerics.Long_Elementary_Functions;
   use USAC_Bits;

   function Image (Item : Problem) return String is
     (case Item is
         when No_Problem         => "no problem",
         when Truncated          => "it ends too early",
         when Reserved_Value     => "a reserved value",
         when Bad_Bands          => "more bands than a window has",
         when Bad_Scale_Factor   => "a scale factor out of range",
         when Bad_Spectrum       => "damaged spectral lines",
         when Bad_Stereo         => "damaged stereo prediction",
         when Bad_Replication    => "damaged band replication data",
         when No_Channels        => "no channels",
         when Unsupported_Tool   => "a coding tool that is not supported",
         when Unsupported_Layout => "a channel layout that is not supported",
         when Unsupported_Change => "a change of the rate or the channels within the stream");

   -------------------
   -- Configuration --
   -------------------

   procedure Set_Positions (Config : in out Configuration; Index : Positive; Result : out Problem) is
      use Descriptions;

      procedure Set (List : Position_Array; Count : Positive) is
      begin
         Config.Positions := List;
         Config.Channels := Count;
      end Set;
   begin
      Result := No_Problem;
      case Index is
         when 1 =>
            Set ([Mono, others => Unassigned], 1);
         when 2 =>
            Set ([Front_Left, Front_Right, others => Unassigned], 2);
         when 3 =>
            Set ([Front_Center, Front_Left, Front_Right, others => Unassigned], 3);
         when 4 =>
            Set ([Front_Center, Front_Left, Front_Right, Back_Center, others => Unassigned], 4);
         when 5 =>
            Set ([Front_Center, Front_Left, Front_Right, Back_Left, Back_Right, others => Unassigned], 5);
         when 6 =>
            Set ([Front_Center, Front_Left, Front_Right, Back_Left, Back_Right, Low_Frequency,
                  others => Unassigned], 6);
         when 7 =>
            Set ([Front_Center, Front_Left_Of_Center, Front_Right_Of_Center, Front_Left, Front_Right,
                  Back_Left, Back_Right, Low_Frequency, others => Unassigned], 8);
         when 8 =>
            Set ([others => Unassigned], 2);
         when 9 =>
            Set ([Front_Left, Front_Right, Back_Center, others => Unassigned], 3);
         when 10 =>
            Set ([Front_Left, Front_Right, Back_Left, Back_Right, others => Unassigned], 4);
         when 11 =>
            Set ([Front_Center, Front_Left, Front_Right, Side_Left, Side_Right, Back_Center, Low_Frequency,
                  others => Unassigned], 7);
         when 12 =>
            Set ([Front_Center, Front_Left, Front_Right, Side_Left, Side_Right, Back_Left, Back_Right,
                  Low_Frequency, others => Unassigned], 8);
         when 13 =>
            Set ([Front_Center, Front_Left_Of_Center, Front_Right_Of_Center, Front_Left, Front_Right,
                  Side_Left, Side_Right, Back_Left, Back_Right, Back_Center, Low_Frequency, Low_Frequency_2,
                  Top_Front_Center, Top_Front_Left, Top_Front_Right, Top_Side_Left, Top_Side_Right, Top_Center,
                  Top_Back_Left, Top_Back_Right, Top_Back_Center, Bottom_Front_Center, Bottom_Front_Left,
                  Bottom_Front_Right, others => Unassigned], 24);
         when others =>
            Result := Unsupported_Layout;
      end case;
   end Set_Positions;

   --  A position of an explicit layout.
   function Position_Of (Code : Natural) return Descriptions.Speaker_Position is
     (case Code is
         when 0      => Descriptions.Front_Left,
         when 1      => Descriptions.Front_Right,
         when 2      => Descriptions.Front_Center,
         when 3      => Descriptions.Low_Frequency,
         when 4      => Descriptions.Side_Left,
         when 5      => Descriptions.Side_Right,
         when 6      => Descriptions.Front_Left_Of_Center,
         when 7      => Descriptions.Front_Right_Of_Center,
         when 8      => Descriptions.Back_Left,
         when 9      => Descriptions.Back_Right,
         when 10     => Descriptions.Back_Center,
         when 11     => Descriptions.Surround_Direct_Left,
         when 12     => Descriptions.Surround_Direct_Right,
         when 13     => Descriptions.Side_Left,
         when 14     => Descriptions.Side_Right,
         when 15     => Descriptions.Front_Wide_Left,
         when 16     => Descriptions.Front_Wide_Right,
         when 17     => Descriptions.Top_Front_Left,
         when 18     => Descriptions.Top_Front_Right,
         when 19     => Descriptions.Top_Front_Center,
         when 20     => Descriptions.Top_Back_Left,
         when 21     => Descriptions.Top_Back_Right,
         when 22     => Descriptions.Top_Back_Center,
         when 23     => Descriptions.Top_Side_Left,
         when 24     => Descriptions.Top_Side_Right,
         when 25     => Descriptions.Top_Center,
         when 26     => Descriptions.Low_Frequency_2,
         when 27     => Descriptions.Bottom_Front_Left,
         when 28     => Descriptions.Bottom_Front_Right,
         when 29     => Descriptions.Bottom_Front_Center,
         when others => Descriptions.Unassigned);

   type Rate_List is array (0 .. 30) of Natural;
   Rates : constant Rate_List :=
     [96_000, 88_200, 64_000, 48_000, 44_100, 32_000, 24_000, 22_050, 16_000, 12_000, 11_025, 8_000, 7_350, 0, 0,
      57_600, 51_200, 40_000, 38_400, 34_150, 28_800, 25_600, 20_000, 19_200, 17_075, 14_400, 12_800, 9_600, 0, 0, 0];

   procedure Parse
     (Bits   : in out USAC_Bits.Reader;
      Data   : Byte_Array;
      Config : out Configuration;
      Result : out Problem)
   is
      Code  : Natural;
      Next  : Positive := 1;   --  the first channel of the next element
      Bands : Natural;         --  the frame length index: how band replication is used
      Valid : Boolean;
   begin
      Config := (others => <>);
      Result := No_Problem;
      Code := Get (Bits, Data, 5);
      Config.Sample_Rate := (if Code = 31 then Get (Bits, Data, 24) else Rates (Code));
      Bands := Get (Bits, Data, 3);
      if Config.Sample_Rate = 0 or else Bands > 4 then
         Result := (if Bits.Overrun then Truncated else Reserved_Value);
         return;
      end if;
      Config.Core_Lines := (if Bands in 0 | 2 then 768 else 1_024);
      Config.Output_Length := (case Bands is when 0 => 768, when 1 => 1_024, when 2 | 3 => 2_048, when others => 4_096);
      Code := Get (Bits, Data, 5);
      if Code = 0 then
         Config.Positions := [others => Descriptions.Unassigned];
         Code := Escaped (Bits, Data, 5, 8, 16);
         if Code not in 1 .. Max_Channels then
            Result := (if Bits.Overrun then Truncated elsif Code = 0 then No_Channels else Unsupported_Layout);
            return;
         end if;
         Config.Channels := Code;
         for C in 1 .. Code loop
            Config.Positions (C) := Position_Of (Get (Bits, Data, 5));
         end loop;
      else
         Set_Positions (Config, Code, Result);
         if Result /= No_Problem then
            return;
         end if;
      end if;
      Code := Escaped (Bits, Data, 4, 8, 16) + 1;
      if Code > Max_Elements then
         Result := (if Bits.Overrun then Truncated else Unsupported_Layout);
         return;
      end if;
      Config.Element_Count := Code;
      for E of Config.Elements (1 .. Config.Element_Count) loop
         E.Kind := Element_Kind'Val (Get (Bits, Data, 2));
         if E.Kind = Extension then
            Code := Escaped (Bits, Data, 4, 8, 16);
            E.Extension := (case Code is when 0 => Filling, when 3 => Pre_Roll, when 4 => Loudness_Control,
                                         when others => Other_Extension);
            Code := Escaped (Bits, Data, 4, 8, 16);
            if Flag (Bits, Data) then
               E.Default_Length := Escaped (Bits, Data, 8, 16, 0) + 1;
            end if;
            E.Fragmented := Flag (Bits, Data);
            Skip (Bits, 8 * Code);
         else
            E.First := Integer'Min (Next, Max_Channels);
            Next := Next + (if E.Kind = Pair then 2 else 1);
            if Next > Config.Channels + 1 then
               Result := (if Bits.Overrun then Truncated else Reserved_Value);
               return;
            end if;
            if E.Kind in Single | Pair then
               if Flag (Bits, Data) then
                  --  Time warping, which the profile excludes.
                  Result := (if Bits.Overrun then Truncated else Unsupported_Tool);
                  return;
               end if;
               E.Filled := Flag (Bits, Data);
               if Bands > 1 then
                  USAC_Band_Replication.Read_Setting (Bits, Data, E.Replication);
                  if E.Kind = Pair then
                     E.Joining := Stereo_Way'Val (Get (Bits, Data, 2));
                  end if;
                  if E.Joining /= Both_Coded then
                     USAC_Stereo_Parameters.Read_Setting
                       (Bits, Data, E.Joining in From_Two | Before_Replication, E.Stereo, Valid);
                     if not Valid then
                        Result := (if Bits.Overrun then Truncated else Reserved_Value);
                        return;
                     end if;
                  end if;
               end if;
            end if;
         end if;
      end loop;
      if Next /= Config.Channels + 1 then
         Result := (if Bits.Overrun then Truncated else Reserved_Value);
         return;
      end if;
      if Flag (Bits, Data) then
         for K in 1 .. Escaped (Bits, Data, 2, 4, 8) + 1 loop
            Code := Escaped (Bits, Data, 4, 8, 16);
            Code := Escaped (Bits, Data, 4, 8, 16);
            Skip (Bits, 8 * Code);
         end loop;
      end if;
      if Bits.Overrun then
         Result := Truncated;
      end if;
   end Parse;

   -------------
   -- Storage --
   -------------

   procedure Free is new Ada.Unchecked_Deallocation (Channel_State, Channel_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Real_Array, Real_Access);
   procedure Free is new Ada.Unchecked_Deallocation (USAC_Band_Replication.Element, Replication_Access);
   procedure Free is new Ada.Unchecked_Deallocation (USAC_Stereo.Element, Stereo_Access);

   overriding procedure Finalize (Item : in out Decoder) is
   begin
      for Channel of Item.Channels loop
         Free (Channel);
      end loop;
      for Replication of Item.Replications loop
         Free (Replication);
      end loop;
      for Pair of Item.Stereos loop
         Free (Pair);
      end loop;
      Free (Item.Long_Kaiser);
      Free (Item.Short_Kaiser);
      Free (Item.Long_Sine);
      Free (Item.Short_Sine);
      Item.Ready := False;
   end Finalize;

   --  The rising half of a Kaiser-Bessel derived window.
   function Kaiser_Slope (Length : Positive; Alpha : Long_Float) return Real_Array is
      Weight : Real_Array (0 .. Length);
      Result : Real_Array (0 .. Length - 1);
      Total  : Long_Float := 0.0;
      Sum    : Long_Float := 0.0;

      function Bessel (X : Long_Float) return Long_Float is
         Term : Long_Float := 1.0;
         Sum  : Long_Float := 1.0;
      begin
         for K in 1 .. 100 loop
            Term := Term * (X / 2.0 / Long_Float (K)) ** 2;
            Sum := Sum + Term;
            exit when Term < Sum * 1.0E-18;
         end loop;
         return Sum;
      end Bessel;
   begin
      for K in Weight'Range loop
         declare
            Place : constant Long_Float := 2.0 * Long_Float (K) / Long_Float (Length) - 1.0;
         begin
            Weight (K) := Bessel (Ada.Numerics.Pi * Alpha * Sqrt (Long_Float'Max (0.0, 1.0 - Place ** 2)));
         end;
         Total := Total + Weight (K);
      end loop;
      for K in Result'Range loop
         Sum := Sum + Weight (K);
         Result (K) := Sqrt (Sum / Total);
      end loop;
      return Result;
   end Kaiser_Slope;

   function Sine_Slope (Length : Positive) return Real_Array is
     [for K in 0 .. Length - 1 =>
        Sin (Ada.Numerics.Pi * (Long_Float (K) + 0.5) / Long_Float (2 * Length))];

   --  A new configuration within the stream has the same channels, but may need more for them than the first.
   function Memory (Config : Configuration) return Byte_Count is
     (Byte_Count (Decoder'Object_Size / 8) + 64 * 1_024
      + Byte_Count (Config.Channels) * Byte_Count (Channel_State'Object_Size / 8)
      + (if Widened (Config)
         then Byte_Count (Config.Channels) * Byte_Count (USAC_Band_Replication.Element'Object_Size / 8)
           + Byte_Count (Config.Channels / 2) * Byte_Count (USAC_Stereo.Element'Object_Size / 8)
         else 0));

   procedure Initialize_For (Item : in out Decoder; Config : Configuration) is
      Lines : constant Positive := Config.Core_Lines;
      --  The rate the core is laid out for: with 768 lines, that of 1024 in the same time.
      Table_Rate : constant Positive :=
        Integer'Max (1, (if not Widened (Config) then (if Lines = 768 then Config.Sample_Rate * 4 / 3
                                                       else Config.Sample_Rate)
                         else Config.Sample_Rate / (Config.Output_Length / 1_024)));
      Core_Rate  : constant Positive :=
        Integer'Max (1, (if Widened (Config) and then Lines = 1_024 then Table_Rate
                         elsif Widened (Config) then Table_Rate * 3 / 4
                         else Config.Sample_Rate));
   begin
      Finalize (Item);
      Item.Config := Config;
      Make_Bands (Table_Rate, Lines,
                  Item.Long_Bands, Item.Short_Bands);
      MDCT.Prepare (Item.Long_Plan, 2 * Lines);
      MDCT.Prepare (Item.Short_Plan, Lines / 4);
      USAC_Speech.Prepare (Item.Speech_Core, Lines, Core_Rate);
      Item.Long_Kaiser := new Real_Array'(Kaiser_Slope (Lines, 4.0));
      Item.Short_Kaiser := new Real_Array'(Kaiser_Slope (Lines / 8, 6.0));
      Item.Long_Sine := new Real_Array'(Sine_Slope (Lines));
      Item.Short_Sine := new Real_Array'(Sine_Slope (Lines / 8));
      for C in 1 .. Config.Channels loop
         Item.Channels (C) := new Channel_State;
      end loop;
      if Widened (Config) then
         for N in 1 .. Config.Element_Count loop
            if Config.Elements (N).Kind /= Extension then
               Item.Replications (N) := new USAC_Band_Replication.Element;
               USAC_Band_Replication.Start
                 (Item  => Item.Replications (N).all,
                  Rate  => Config.Sample_Rate,
                  Width => Lines * 64 / Config.Output_Length,
                  Pair  => Config.Elements (N).Kind = Pair
                           and then Config.Elements (N).Joining in Both_Coded | Before_Replication,
                  Joint => Config.Elements (N).Joining in From_One | From_Two,
                  Using => Config.Elements (N).Replication);
               if Config.Elements (N).Joining /= Both_Coded then
                  Item.Stereos (N) := new USAC_Stereo.Element;
                  USAC_Stereo.Start
                    (Item  => Item.Stereos (N).all,
                     Using => Config.Elements (N).Stereo,
                     Slots => Config.Output_Length / 64,
                     Width => Lines * 64 / Config.Output_Length);
               end if;
            end if;
         end loop;
      end if;
      Item.Ready := True;
      Reset (Item);
   end Initialize_For;

   procedure Reset (Item : in out Decoder) is
   begin
      for C in 1 .. Item.Config.Channels loop
         Item.Channels (C).all := (others => <>);
      end loop;
      for E of Item.Config.Elements (1 .. Item.Config.Element_Count) loop
         if E.Kind = Pair then
            Item.Channels (E.First + 1).Seed := Second_Seed;
         end if;
      end loop;
      Item.Pairs := [others => <>];
      Item.Fresh := True;
      for Replication of Item.Replications loop
         if Replication /= null then
            USAC_Band_Replication.Reset (Replication.all);
         end if;
      end loop;
      for Item_Stereo of Item.Stereos loop
         if Item_Stereo /= null then
            USAC_Stereo.Reset (Item_Stereo.all);
         end if;
      end loop;
   end Reset;

   ----------------------
   -- Frequency domain --
   ----------------------

   --  The rest of a channel stream, after its windows.
   procedure Read_Channel
     (Item        : Decoder;
      Bits        : in out USAC_Bits.Reader;
      Data        : Byte_Array;
      State       : in out Channel_State;
      Global_Gain : Natural;
      Independent : Boolean;
      Shaped      : Boolean;
      Result      : out Problem)
   is
      Short : constant Boolean := State.Layout.Kind = Eight_Short;
      Bands : Band_Layout renames Item.Long_Bands;
      Size  : constant Positive := Item.Config.Core_Lines / Windows (State.Layout);
      Coded : Natural;
      Valid : Boolean;
      Clear : Boolean;
      Value : Integer := Global_Gain;
   begin
      Result := No_Problem;
      for Group in 1 .. State.Layout.Groups loop
         for Band in 1 .. State.Layout.Bands loop
            if Group > 1 or else Band > 1 then
               Value := Value + Symbol (Bits, Data, AAC_Tables.Scale_Code) - 60;
            end if;
            if Value not in 0 .. 255 then
               Result := (if Bits.Overrun then Truncated else Bad_Scale_Factor);
               return;
            end if;
            State.Scales (Group, Band) := Value;
         end loop;
      end loop;
      if Shaped then
         Read_Shaping (Bits, Data, State.Layout, (if Short then Item.Short_Bands else Bands), State.Filters);
      end if;
      Clear := Independent or else Flag (Bits, Data);
      Fit (State.Context, Size, Clear);
      Coded := (if Short then Item.Short_Bands.Ends (State.Layout.Bands) else Bands.Ends (State.Layout.Bands));
      State.Levels := [others => 0];
      for W in 0 .. Windows (State.Layout) - 1 loop
         Read_Window (Bits, Data, State.Context, Coded, State.Levels (W * Size .. (W + 1) * Size - 1), Valid);
         if not Valid then
            Result := (if Bits.Overrun then Truncated else Bad_Spectrum);
            return;
         end if;
      end loop;
      State.Repair.Present := False;
      if Flag (Bits, Data) then
         USAC_Speech.Read_Correction
           (Bits, Data, Item.Config.Core_Lines / (if Short then 16 else 8), True, State.Repair);
      end if;
      if Bits.Overrun then
         Result := Truncated;
      end if;
   end Read_Channel;

   --  From lines to samples: the inverse transform, the slopes and the overlap with the frame before.
   procedure Synthesise (Item : Decoder; State : in out Channel_State) is
      Length : constant Positive := Item.Config.Core_Lines;
      Short  : constant Positive := Length / 8;
      Flat   : constant Positive := (Length - Short) / 2;
      Kind   : constant Window_Kind := State.Layout.Kind;
      Time   : Real_Array (0 .. 2 * Length - 1) := [others => 0.0];

      function Slope (Shape : Window_Shape; Is_Short : Boolean; K : Natural) return Long_Float is
        (if Is_Short then (if Shape = Sine then Item.Short_Sine (K) else Item.Short_Kaiser (K))
         else (if Shape = Sine then Item.Long_Sine (K) else Item.Long_Kaiser (K)));

      --  A rising slope over half a long window, which may be a short one between zeros and ones.
      function Rise (Shape : Window_Shape; Is_Short : Boolean; K : Natural) return Long_Float is
        (if not Is_Short then Slope (Shape, False, K)
         elsif K < Flat then 0.0
         elsif K < Flat + Short then Slope (Shape, True, K - Flat)
         else 1.0);

      Ends_Short : constant Boolean := State.Last_Kind in Long_Start | Eight_Short | Stop_Start;
      Half       : constant Positive := Length / 2;
      Reach      : constant Positive := (if Kind = Eight_Short then Length / 16 else Length / 8);

      --  The slope between the linear prediction domain and a long window: a sine of its own length.
      function Entry_Rise (K : Natural) return Long_Float is
        (if K < Half - Reach then 0.0
         elsif K < Half + Reach
         then Ada.Numerics.Long_Elementary_Functions.Sin
                (Ada.Numerics.Pi * (Long_Float (K - Half + Reach) + 0.5) / Long_Float (4 * Reach))
         else 1.0);

      function Entry_Shape (K : Natural) return Long_Float is
        (if State.Was_Speech then Entry_Rise (K) else Rise (State.Last_Shape, Kind in Long_Stop | Stop_Start, K));
   begin
      if Kind = Eight_Short then
         declare
            Block : Real_Array (0 .. 2 * Short - 1);
            Place : Natural;
         begin
            for W in 0 .. 7 loop
               MDCT.Inverse (Item.Short_Plan, State.Lines (W * Short .. (W + 1) * Short - 1), Block);
               Place := Flat + W * Short;
               for K in 0 .. Short - 1 loop
                  Time (Place + K) := Time (Place + K)
                    + Block (K) / Long_Float (Short)
                      * Slope ((if W = 0 then State.Last_Shape else State.Layout.Shape), True, K);
                  Time (Place + Short + K) := Block (Short + K) / Long_Float (Short)
                    * (if W = 7 then 1.0 else Slope (State.Layout.Shape, True, Short - 1 - K));
               end loop;
            end loop;
         end;
      else
         MDCT.Inverse (Item.Long_Plan, State.Lines (0 .. Length - 1), Time);
         for K in 0 .. Length - 1 loop
            Time (K) := Time (K) / Long_Float (Length)
              * Entry_Shape (K);
            Time (Length + K) := Time (Length + K) / Long_Float (Length);
         end loop;
      end if;
      if State.Was_Speech then
         USAC_Speech.Leave (State.Speech, Item.Speech_Core, State.Overlap (0 .. Length - 1));
         if State.Repair.Present and then USAC_Speech.Ended_In_Speech (State.Speech) then
            declare
               Repair : Real_Array (0 .. 2 * Reach - 1);
            begin
               USAC_Speech.Correct (State.Speech, Item.Speech_Core, State.Repair, Reach, Repair);
               Time (0 .. Half - 1) := [others => 0.0];
               State.Overlap (Half .. Length - 1) := [others => 0.0];
               for K in Repair'Range loop
                  Time (Half + K) := Time (Half + K) + Repair (K);
               end loop;
            end;
         else
            for K in 0 .. Length - 1 loop
               State.Overlap (K) := State.Overlap (K) * Entry_Rise (Length - 1 - K);
            end loop;
         end if;
      else
         for K in 0 .. Length - 1 loop
            State.Overlap (K) := State.Overlap (K) * Rise (State.Last_Shape, Ends_Short, Length - 1 - K);
         end loop;
      end if;
      for K in 0 .. Length - 1 loop
         State.Output (K) := Time (K) + State.Overlap (K);
         State.Overlap (K) := Time (Length + K);
      end loop;
      if State.Was_Speech then
         USAC_Speech.Finish_Bass
           (State.Speech, Item.Speech_Core, Kind = Eight_Short, State.Output (0 .. Length - 1));
         State.Was_Speech := False;
      end if;
      State.Last_Kind := Kind;
      State.Last_Shape := State.Layout.Shape;
   end Synthesise;

   --  A frame of the linear prediction domain.
   procedure Decode_Speech
     (Item        : Decoder;
      Bits        : in out USAC_Bits.Reader;
      Data        : Byte_Array;
      State       : in out Channel_State;
      Independent : Boolean;
      Result      : out Problem)
   is
      Length  : constant Positive := Item.Config.Core_Lines;
      Entered : constant Boolean := not State.Was_Speech;
      Short   : constant Boolean := State.Last_Kind = Eight_Short;
      Before  : constant Real_Array (0 .. Length / 4 - 1) := State.Output (Length - Length / 4 .. Length - 1);
      Valid   : Boolean;
   begin
      Result := No_Problem;
      if not USAC_Speech.Usable (Item.Speech_Core) then
         Result := Unsupported_Tool;
         return;
      end if;
      if Entered then
         USAC_Speech.Enter (State.Speech, Item.Speech_Core, State.Overlap, Short);
      end if;
      USAC_Speech.Decode
        (State.Speech, Item.Speech_Core, Bits, Data, Independent, State.Context, State.Seed, Entered, Short, Before,
         State.Overlap, State.Output (0 .. Length - 1), Valid);
      if not Valid then
         State.Output := [others => 0.0];
         Result := (if Bits.Overrun then Truncated else Bad_Spectrum);
         return;
      end if;
      for K in 0 .. Length - 1 loop
         State.Output (K) := State.Output (K) + State.Overlap (K);
      end loop;
      State.Overlap := [others => 0.0];
      State.Was_Speech := True;
      State.Last_Kind := Eight_Short;
      State.Last_Shape := Sine;
      State.Last_Size := 0;
   end Decode_Speech;

   --  One or two channels.
   procedure Decode_Channels
     (Item        : in out Decoder;
      Bits        : in out USAC_Bits.Reader;
      Data        : Byte_Array;
      Number      : Positive;
      Independent : Boolean;
      Result      : out Problem)
   is
      E      : Element renames Item.Config.Elements (Number);
      Count  : constant Positive := (if E.Kind = Pair and then E.Joining /= From_One then 2 else 1);
      type Pair_Of_Flags is array (0 .. 1) of Boolean;
      Speech : Pair_Of_Flags := [others => False];
      Shaped : Pair_Of_Flags := [others => False];
      Common : Boolean := False;   --  both channels have the same windows
      Alike  : Boolean := False;   --  and the same noise shaping
      After  : Boolean := True;    --  noise shaping is undone after the stereo tools
      Mode   : Stereo;
      Valid  : Boolean;

      function State (C : Natural) return Channel_Access is (Item.Channels (E.First + C));

      procedure Read_Windows (C : Natural) is
      begin
         Read_Layout (Bits, Data, Item.Long_Bands.Count, Item.Short_Bands.Count, State (C).Layout, Valid);
         if not Valid then
            Result := (if Bits.Overrun then Truncated else Bad_Bands);
         end if;
         State (C).Layout.Kind := Following (State (C).Layout.Kind, State (C).Last_Kind);
      end Read_Windows;

      function Bands_Of (C : Natural) return Band_Layout is
        (if State (C).Layout.Kind = Eight_Short then Item.Short_Bands else Item.Long_Bands);
      function Size_Of (C : Natural) return Positive is (Item.Config.Core_Lines / Windows (State (C).Layout));

      --  Read a channel stream and scale its lines.
      procedure Read_Stream (C : Natural) is
         S    : Channel_State renames State (C).all;
         Gain : constant Natural := Get (Bits, Data, 8);
      begin
         S.Noise := 0;
         S.Offset := 0;
         if E.Filled then
            S.Noise := Get (Bits, Data, 3);
            S.Offset := Get (Bits, Data, 5);
         end if;
         if not Common then
            Read_Windows (C);
            if Result /= No_Problem then
               return;
            end if;
         end if;
         Read_Channel (Item, Bits, Data, S, Gain, Independent, Shaped (C), Result);
         if Result = No_Problem then
            Scale_Lines (S.Layout, Bands_Of (C), Size_Of (C), S.Levels (0 .. Item.Config.Core_Lines - 1), S.Scales,
                         E.Filled, S.Noise, S.Offset, S.Seed, S.Lines (0 .. Item.Config.Core_Lines - 1));
         end if;
      end Read_Stream;

      procedure Undo_Shaping (C : Natural) is
      begin
         Shape (State (C).Filters, State (C).Layout, Bands_Of (C), Size_Of (C),
                State (C).Lines (0 .. Item.Config.Core_Lines - 1));
      end Undo_Shaping;
   begin
      Result := No_Problem;
      if E.Kind /= Low_Frequency then
         for C in 0 .. Count - 1 loop
            Speech (C) := Flag (Bits, Data);
         end loop;
      end if;
      for C in 0 .. Count - 1 loop
         State (C).Filters.Used := False;
      end loop;
      if Speech (0) or else Speech (1) then
         Item.Pairs (Number) := (others => <>);
      elsif E.Kind /= Low_Frequency and then Count = 1 then
         Shaped (0) := Flag (Bits, Data);
      elsif Count = 2 then
         declare
            Any    : constant Boolean := Flag (Bits, Data);
            Second : Natural;
         begin
            Common := Flag (Bits, Data);
            if Common then
               Read_Windows (0);
               if Result /= No_Problem then
                  return;
               end if;
               Second := State (0).Layout.Bands;
               if not Flag (Bits, Data) then
                  Second := Get (Bits, Data, (if State (0).Layout.Kind = Eight_Short then 4 else 6));
                  if Second > Bands_Of (0).Count then
                     Result := Bad_Bands;
                     return;
                  end if;
               end if;
               --  A start window follows from each channel's own last one.
               declare
                  Own : constant Window_Kind := State (1).Last_Kind;
               begin
                  State (1).Layout := State (0).Layout;
                  State (1).Layout.Kind := Following (State (1).Layout.Kind, Own);
                  State (1).Layout.Bands := Second;
               end;
               Read_Stereo (Bits, Data, State (0).Layout, Natural'Max (State (0).Layout.Bands, Second), Independent,
                            True, Item.Pairs (Number).Real_Part, Item.Pairs (Number).Imaginary, Mode, Valid);
               if not Valid then
                  Result := (if Bits.Overrun then Truncated else Bad_Stereo);
                  return;
               end if;
            else
               Item.Pairs (Number) := (others => <>);
            end if;
            if Any then
               Alike := Common and then Flag (Bits, Data);
               After := Flag (Bits, Data);
               if Alike then
                  Read_Shaping (Bits, Data, State (0).Layout, Bands_Of (0), State (0).Filters);
                  State (1).Filters := State (0).Filters;
               elsif Flag (Bits, Data) then
                  Shaped := [others => True];
               else
                  Shaped (1) := Flag (Bits, Data);
                  Shaped (0) := not Shaped (1);
               end if;
            end if;
         end;
      end if;
      for C in 0 .. Count - 1 loop
         if Speech (C) then
            Decode_Speech (Item, Bits, Data, State (C).all, Independent, Result);
         else
            if Speech (1 - C) then
               Shaped (C) := Flag (Bits, Data);
            end if;
            Read_Stream (C);
         end if;
         if Result /= No_Problem then
            return;
         end if;
      end loop;
      if not After then
         for C in 0 .. Count - 1 loop
            if not Speech (C) then
               Undo_Shaping (C);
            end if;
         end loop;
      end if;
      if Common then
         declare
            Size   : constant Positive := Size_Of (0);
            Before : Real_Array (0 .. Size - 1) := [others => 0.0];
         begin
            if Mode.Previous and then State (0).Last_Size = Size and then State (1).Last_Size = Size then
               for K in Before'Range loop
                  Before (K) := 0.5 * (State (0).Last_Lines (K)
                                       + (if Mode.From_Sides then -1.0 else 1.0) * State (1).Last_Lines (K));
               end loop;
            end if;
            Join (Mode, State (0).Layout, Bands_Of (0), Size, Before, State (0).Last_Shape,
                  State (0).Lines (0 .. Item.Config.Core_Lines - 1),
                  State (1).Lines (0 .. Item.Config.Core_Lines - 1));
         end;
      end if;
      for C in 0 .. Count - 1 loop
         if not Speech (C) then
            declare
               S    : Channel_State renames State (C).all;
               Size : constant Positive := Size_Of (C);
            begin
               if After then
                  Undo_Shaping (C);
               end if;
               S.Last_Lines (0 .. Size - 1) := S.Lines (Item.Config.Core_Lines - Size .. Item.Config.Core_Lines - 1);
               S.Last_Size := Size;
               Synthesise (Item, S);
            end;
         end if;
      end loop;
   end Decode_Channels;

   --  Make the bands above those of an element. One for low frequencies has none, but gets the higher rate too.
   procedure Widen
     (Item        : in out Decoder;
      Bits        : in out USAC_Bits.Reader;
      Data        : Byte_Array;
      Number      : Positive;
      Independent : Boolean;
      Result      : out Problem)
   is
      E      : Element renames Item.Config.Elements (Number);
      Work   : USAC_Band_Replication.Element renames Item.Replications (Number).all;
      Rows   : USAC_Band_Replication.Band_Rows (0 .. USAC_Band_Replication.Slots (Work) - 1);
      Part   : AAC_Filterbanks.Slot_Samples;
      Valid  : Boolean := True;
      Lines  : constant Positive := Item.Config.Core_Lines;

      procedure Write (State : in out Channel_State; Rows : USAC_Band_Replication.Band_Rows) is
      begin
         for S in Rows'Range loop
            AAC_Filterbanks.Join (State.Joining, Rows (S), Part);
            State.Wide (64 * S .. 64 * S + 63) := Part;
         end loop;
      end Write;

      --  Make two channels of what is coded for one or two.
      procedure Make_Pair is
         Left   : Channel_State renames Item.Channels (E.First).all;
         Right  : Channel_State renames Item.Channels (E.First + 1).all;
         Pairs  : USAC_Stereo.Element renames Item.Stereos (Number).all;
         First  : Real_Array (0 .. Lines - 1) := Left.Output (0 .. Lines - 1);
         Second : Real_Array (0 .. Lines - 1) := Right.Output (0 .. Lines - 1);
         Half   : constant Long_Float := Sqrt (0.5);
         Value  : Long_Float;
         Rest_Rows, Left_Rows, Right_Rows : USAC_Band_Replication.Band_Rows (Rows'Range) :=
           [others => [others => (0.0, 0.0)]];
      begin
         if E.Stereo.Rotated then
            for K in First'Range loop
               Value := First (K);
               First (K) := Half * (Value + Second (K));
               Second (K) := Half * (Value - Second (K));
            end loop;
         end if;
         if E.Joining = Before_Replication then
            USAC_Stereo.Make (Pairs, First, Second, Left_Rows, Right_Rows);
            USAC_Band_Replication.Make (Work, 1, Left_Rows, Rows);
            Write (Left, Rows);
            USAC_Band_Replication.Make (Work, 2, Right_Rows, Rows);
            Write (Right, Rows);
         else
            USAC_Band_Replication.Make (Work, 1, First, Rows);
            if E.Joining = From_Two then
               USAC_Band_Replication.Pass (Work, Second, Rest_Rows);
            end if;
            USAC_Stereo.Make (Pairs, Rows, Rest_Rows, Left_Rows, Right_Rows);
            Write (Left, Left_Rows);
            Write (Right, Right_Rows);
         end if;
      end Make_Pair;
   begin
      if E.Kind /= Low_Frequency then
         USAC_Band_Replication.Read (Work, Bits, Data, Independent, Valid);
      end if;
      if Valid and then E.Joining /= Both_Coded then
         USAC_Stereo.Read (Item.Stereos (Number).all, Bits, Data, Independent, Valid);
      end if;
      Result := (if Valid then No_Problem elsif Bits.Overrun then Truncated else Bad_Replication);
      if E.Joining /= Both_Coded then
         Make_Pair;
      end if;
      for C in 1 .. (if E.Joining /= Both_Coded then 0 elsif E.Kind = Pair then 2 else 1) loop
         declare
            State : Channel_State renames Item.Channels (E.First + C - 1).all;
         begin
            USAC_Band_Replication.Make (Work, C, State.Output (0 .. Lines - 1), Rows);
            Write (State, Rows);
         end;
      end loop;
      USAC_Band_Replication.Finish (Work);
   end Widen;

   procedure Decode_Unit (Item : in out Decoder; Data : Byte_Array; Result : out Problem) is
      Bits        : USAC_Bits.Reader;
      Independent : Boolean;
      Length      : Natural;
   begin
      for C in 1 .. Item.Config.Channels loop
         Item.Channels (C).Output := [others => 0.0];
         Item.Channels (C).Wide := [others => 0.0];
      end loop;
      Start (Bits, Data);
      Result := No_Problem;
      Independent := Flag (Bits, Data);
      for Number in 1 .. Item.Config.Element_Count loop
         declare
            E : Element renames Item.Config.Elements (Number);
         begin
            if E.Kind /= Extension then
               Decode_Channels (Item, Bits, Data, Number, Independent, Result);
               exit when Result /= No_Problem;
               if Widened (Item.Config) then
                  Widen (Item, Bits, Data, Number, Independent, Result);
                  exit when Result /= No_Problem;
               end if;
            elsif Flag (Bits, Data) then
               if Flag (Bits, Data) then
                  Length := E.Default_Length;
               else
                  Length := Get (Bits, Data, 8);
                  if Length = 255 then
                     Length := Length + Get (Bits, Data, 16) - 2;
                  end if;
               end if;
               if Length > 0 and then E.Fragmented then
                  Skip (Bits, 2);
               end if;
               Skip (Bits, 8 * Length);
            end if;
         end;
      end loop;
      if Result = No_Problem and then Bits.Overrun then
         Result := Truncated;
      end if;
   end Decode_Unit;

   --  Use what the unit Data holds for starting with it: a configuration, and the units before.
   procedure Start_Up (Item : in out Decoder; Data : Byte_Array; Result : out Problem) is
      Bits    : USAC_Bits.Reader;
      Within  : USAC_Bits.Reader;
      Length  : Natural;
      Size    : Natural;
      Units   : Natural;
      Config  : Configuration;
      Ignored : Problem;
      use type Descriptions.Position_Array;
   begin
      Result := No_Problem;
      Start (Bits, Data);
      --  Only an independent unit has these, in its first element, which must be there with a length of its own.
      if Item.Config.Elements (1).Kind /= Extension or else Item.Config.Elements (1).Extension /= Pre_Roll
        or else not Flag (Bits, Data) or else not Flag (Bits, Data) or else Flag (Bits, Data)
      then
         return;
      end if;
      Length := Get (Bits, Data, 8);
      if Length = 255 then
         Length := Length + Get (Bits, Data, 16) - 2;
      end if;
      if Item.Config.Elements (1).Fragmented and then not (Flag (Bits, Data) and then Flag (Bits, Data)) then
         return;
      end if;
      if 8 * Length > Left (Bits) then
         Result := Truncated;
         return;
      end if;
      Bits.Limit := Bits.Position + 8 * Length;
      Size := Escaped (Bits, Data, 4, 4, 8);
      if Size > 0 then
         Within := Bits;
         Skip (Bits, 8 * Size);
         Within.Limit := Bits.Position;
         Parse (Within, Data, Config, Result);
         if Result /= No_Problem then
            return;
         elsif Config /= Item.Config then
            if Config.Sample_Rate /= Item.Config.Sample_Rate or else Config.Channels /= Item.Config.Channels
              or else Config.Positions /= Item.Config.Positions
              or else Config.Output_Length /= Item.Config.Output_Length
            then
               Result := Unsupported_Change;
               return;
            end if;
            Initialize_For (Item, Config);
         end if;
      end if;
      if not Item.Fresh then
         return;
      end if;
      Skip (Bits, 2);                    --  whether to fade over from another configuration, and a reserved bit
      Units := Escaped (Bits, Data, 2, 4, 0);
      for Unit in 1 .. Units loop
         Length := Escaped (Bits, Data, 16, 16, 0);
         exit when Bits.Overrun or else 8 * Length > Left (Bits);
         if Length > 0 then
            declare
               type Bytes_Access is access Byte_Array;
               procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Bytes_Access);
               Copy : Bytes_Access := new Byte_Array (0 .. Byte_Offset (Length) - 1);
            begin
               for B of Copy.all loop
                  B := Byte (Get (Bits, Data, 8));
               end loop;
               Decode_Unit (Item, Copy.all, Ignored);
               Free (Copy);
            end;
         end if;
      end loop;
   end Start_Up;

   procedure Decode (Item : in out Decoder; Data : Byte_Array; Result : out Problem) is
   begin
      if Item.Fresh and then Data'Length > 0 and then not Independent (Data (Data'First)) then
         for C in 1 .. Item.Config.Channels loop
            Item.Channels (C).Output := [others => 0.0];
            Item.Channels (C).Wide := [others => 0.0];
         end loop;
         Result := No_Problem;
         return;
      end if;
      Start_Up (Item, Data, Result);
      if Result = No_Problem then
         Decode_Unit (Item, Data, Result);
      end if;
      Item.Fresh := False;
   end Decode;

end Audiolib.Internal.USAC;
