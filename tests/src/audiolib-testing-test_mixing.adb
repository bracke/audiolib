with AUnit.Assertions;
with Audiolib.Buffers;
with Audiolib.Descriptions;
with Audiolib.Mixing;

package body Audiolib.Testing.Test_Mixing is

   use Audiolib.Descriptions;
   use Audiolib.Mixing;

   procedure Check (Condition : Boolean; Message : String) is
   begin
      AUnit.Assertions.Assert (Condition, Message);
   end Check;

   --  The gains of Recommendation ITU-R BS.775-4, Annex 4, Table 2, for left, right, centre and both surrounds.
   A : constant := 0.7071;
   B : constant := 0.5;
   type Row is array (1 .. 5) of Long_Float;
   Left_Row  : constant Row := [1.0, 0.0, A, A, 0.0];
   Right_Row : constant Row := [0.0, 1.0, A, 0.0, A];
   Mono_Row  : constant Row := [A, A, 1.0, B, B];

   function Near (X, Y : Long_Float) return Boolean is (abs (X - Y) < 0.000_05);

   function Set (List : Position_Array) return Position_Array is (List);

   --  M22-01
   procedure Published_Matrix (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      --  Positions holds the five channels in the order of the table, moved by Places.
      procedure Five (Surround_Left, Surround_Right : Speaker_Position; Name : String) is
         Table  : constant array (1 .. 5) of Speaker_Position :=
           [Front_Left, Front_Right, Front_Center, Surround_Left, Surround_Right];
         Orders : constant array (1 .. 3, 1 .. 5) of Positive := [[1, 2, 3, 4, 5], [3, 1, 2, 4, 5], [5, 4, 3, 2, 1]];
         List   : Position_Array;
         Gain   : Gain_Matrix;
      begin
         for O in Orders'Range (1) loop
            List := [others => Unassigned];
            for K in 1 .. 5 loop
               List (K) := Table (Orders (O, K));
            end loop;
            List (6) := Low_Frequency;
            Gain := Gains (List, 6, Stereo, Published);
            for K in 1 .. 5 loop
               Check (Near (Gain (1, K), Left_Row (Orders (O, K)))
                      and then Near (Gain (2, K), Right_Row (Orders (O, K))),
                      Name & ": stereo gains of channel" & K'Image);
            end loop;
            Check (Gain (1, 6) = 0.0 and then Gain (2, 6) = 0.0, Name & ": low frequencies are left out");
            Gain := Gains (List, 6, Mixing.Mono, Published);
            for K in 1 .. 5 loop
               Check (Near (Gain (1, K), Mono_Row (Orders (O, K))), Name & ": mono gain of channel" & K'Image);
            end loop;
            --  A mix that stays in range: the same proportions, and a sum of one for the loudest side.
            Gain := Gains (List, 6, Stereo, Safe);
            for K in 1 .. 5 loop
               Check (Near (Gain (1, K) * (1.0 + 2.0 * A), Left_Row (Orders (O, K))), Name & ": safe gains");
            end loop;
         end loop;
      end Five;
   begin
      Five (Side_Left, Side_Right, "side surround");
      Five (Back_Left, Back_Right, "back surround");
   end Published_Matrix;

   --  M22-02
   procedure All_Positions (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Gain, Other : Gain_Matrix;

      procedure One (Position : Speaker_Position; Left, Right : Long_Float) is
         List : constant Position_Array := Set ([1 => Position, 2 => Front_Left, others => Unassigned]);
      begin
         Gain := Gains (List, 2, Stereo, Published);
         Check (Near (Gain (1, 1), Left) and then Near (Gain (2, 1), Right), Position'Image);
         Gain := Gains (List, 2, Mixing.Mono, Published);
         Check (Near (Gain (1, 1), A * (Left + Right)), Position'Image & " in mono");
      end One;

      procedure Same_As (Channels : Channel_Count; List : Position_Array) is
      begin
         Gain := Gains ([others => Unassigned], Channels, Stereo);
         Other := Gains (List, Channels, Stereo);
         Check (Gain = Other, "channels without positions:" & Channels'Image);
      end Same_As;
   begin
      for P of Position_Array'[Front_Left, Front_Left_Of_Center, Front_Wide_Left, Bottom_Front_Left,
                               others => Front_Left] loop
         One (P, 1.0, 0.0);
      end loop;
      for P of Position_Array'[Front_Right, Front_Right_Of_Center, Front_Wide_Right, Bottom_Front_Right,
                               others => Front_Right] loop
         One (P, 0.0, 1.0);
      end loop;
      for P of Position_Array'[Side_Left, Back_Left, Surround_Direct_Left, Top_Front_Left, Top_Side_Left, Top_Back_Left,
                               others => Side_Left] loop
         One (P, A, 0.0);
      end loop;
      for P of Position_Array'[Side_Right, Back_Right, Surround_Direct_Right, Top_Front_Right, Top_Side_Right,
                               Top_Back_Right, others => Side_Right] loop
         One (P, 0.0, A);
      end loop;
      for P of Position_Array'[Front_Center, Top_Front_Center, Bottom_Front_Center, others => Unassigned] loop
         One (P, A, A);
      end loop;
      for P of Position_Array'[Back_Center, Top_Center, Top_Back_Center, others => Back_Center] loop
         One (P, B, B);
      end loop;
      One (Low_Frequency, 0.0, 0.0);
      One (Low_Frequency_2, 0.0, 0.0);
      One (Descriptions.Mono, 1.0, 1.0);
      Same_As (2, [Front_Left, Front_Right, others => Unassigned]);
      Same_As (3, [Front_Left, Front_Right, Front_Center, others => Unassigned]);
      Same_As (4, [Front_Left, Front_Right, Back_Left, Back_Right, others => Unassigned]);
      Same_As (5, [Front_Left, Front_Right, Front_Center, Back_Left, Back_Right, others => Unassigned]);
      Same_As (6, [Front_Left, Front_Right, Front_Center, Low_Frequency, Back_Left, Back_Right, others => Unassigned]);
      Same_As (7, [Front_Left, Front_Right, Front_Center, Low_Frequency, Back_Center, Side_Left, Side_Right,
                   others => Unassigned]);
      Same_As (8, [Front_Left, Front_Right, Front_Center, Low_Frequency, Back_Left, Back_Right, Side_Left, Side_Right,
                   others => Unassigned]);
      --  Whatever the layout, a safe mix of samples in range stays in range.
      for Channels in Channel_Index loop
         Gain := Gains ([others => Front_Left], Channels, Stereo);
         declare
            Sum : Long_Float := 0.0;
         begin
            for K in 1 .. Channels loop
               Sum := Sum + Gain (1, K);
            end loop;
            Check (Sum <= 1.0 + 1.0E-9, "the gains add up to one at most");
         end;
      end loop;
   end All_Positions;

   --  More frames than the mixer takes at once.
   Length : constant := 1_300;

   --  A sample of a test signal, in the range of 16 bits.
   function Signal (Channel, Frame : Natural) return Integer is
     ((Frame * (977 + 200 * Channel) + 31 * Channel) mod 65_536 - 32_768);

   procedure Fill (Sound : in out Buffers.Buffer; Channels : Channel_Index; Kind : Sample_Kind) is
      Status : Status_Code;
   begin
      Sound.Prepare (Channels, Length, Kind, 16, Status);
      Check (Status = Ok, "room for the signal");
      for C in 1 .. Channels loop
         if Kind = Integer_Samples then
            Sound.Put (C, 0, Buffers.Integer_Samples'
                               [for N in 0 .. Length - 1 => Buffers.Sample_32 (Signal (C, N))]);
         else
            Sound.Put (C, 0, Buffers.Float_Samples'
                               [for N in 0 .. Length - 1 => Long_Float (Signal (C, N)) / 32_768.0]);
         end if;
      end loop;
      Sound.Set_Frames (Length);
   end Fill;

   Surround : constant Position_Array :=
     [Front_Center, Front_Left, Front_Right, Side_Left, Side_Right, Low_Frequency, others => Unassigned];

   --  M22-03
   procedure Samples_Mixed (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Sound, Mix : Buffers.Buffer;
      Status     : Status_Code;
      Gain       : Gain_Matrix;
      Want       : Long_Float;
      Clamped    : Natural := 0;
   begin
      for Kind in Sample_Kind loop
         Fill (Sound, 6, Kind);
         for Target in Mix_Target loop
            for Level in Mix_Level loop
               Mix_Down (Sound, Surround, Target, Level, Mix, Status);
               Check (Status = Ok and then Mix.Frames = Length and then Mix.Channels = Channels_Of (Target)
                      and then Mix.Kind = Kind and then Mix.Bits = Sound.Bits, "the form of the mix");
               Gain := Gains (Surround, 6, Target, Level);
               for Side in 1 .. Mix.Channels loop
                  for N in 0 .. Length - 1 loop
                     Want := 0.0;
                     for C in 1 .. 6 loop
                        Want := Want + Gain (Side, C) * Long_Float (Signal (C, N));
                     end loop;
                     if Kind = Float_Samples then
                        Check (abs (Mix.Float_Sample (Side, N) - Want / 32_768.0) < 1.0E-12, "a float sample");
                     else
                        if Want > 32_767.5 or else Want < -32_768.5 then
                           Clamped := Clamped + 1;
                           Check (Level = Published, "a safe mix is never clamped");
                        end if;
                        Want := Long_Float'Max (-32_768.0, Long_Float'Min (32_767.0, Want));
                        Check (abs (Long_Float (Mix.Integer_Sample (Side, N)) - Want) <= 0.500_001,
                               "an integer sample is the nearest one");
                     end if;
                  end loop;
               end loop;
            end loop;
         end loop;
         --  Nothing is made of sound with as few channels as the target.
         for Channels in 1 .. 2 loop
            Fill (Sound, Channels, Kind);
            Mix_Down (Sound, Default_Positions (Channels), Stereo, Safe, Mix, Status);
            Check (Status = Ok and then Mix.Channels = Channels and then Mix.Frames = Length, "the same channels");
            for C in 1 .. Channels loop
               for N in 0 .. Length - 1 loop
                  Check (Mix.Normalised_Sample (C, N) = Sound.Normalised_Sample (C, N), "the same samples");
               end loop;
            end loop;
         end loop;
      end loop;
      Check (Clamped > 0, "the signal is loud enough to test the clamping");
      Sound.Clear;
      Mix_Down (Sound, Surround, Stereo, Safe, Mix, Status);
      Check (Status = Ok and then Mix.Frames = 0, "no frames give none");
   end Samples_Mixed;

   --  M22-04
   procedure Channel_Orders (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Places        : Channel_Order := Order (Surround, 6);
      Sound, Result : Buffers.Buffer;
      Status        : Status_Code;
   begin
      Check (Places (1 .. 6) = [2, 3, 1, 6, 4, 5] and then Places (7) = 7, "the order of a channel mask");
      Check (Order ([Unassigned, Front_Right, Unassigned, Front_Left, others => Unassigned], 4) (1 .. 4) = [4, 2, 1, 3],
             "channels without positions come last");
      for Kind in Sample_Kind loop
         Fill (Sound, 6, Kind);
         Arrange (Sound, Places, Result, Status);
         Check (Status = Ok and then Result.Channels = 6 and then Result.Frames = Length and then Result.Kind = Kind,
                "the form stays");
         for C in 1 .. 6 loop
            for N in 0 .. Length - 1 loop
               Check (Result.Normalised_Sample (C, N) = Sound.Normalised_Sample (Places (C), N), "the samples move");
            end loop;
         end loop;
      end loop;
      Places (2) := 7;
      Arrange (Sound, Places, Result, Status);
      Check (Status = Invalid_Argument and then Result.Frames = 0, "a channel that is not there");
   end Channel_Orders;

   overriding function Name (T : Test) return AUnit.Message_String is
      pragma Unreferenced (T);
   begin
      return AUnit.Format ("M22 mixing");
   end Name;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Published_Matrix'Access, "M22-01 the gains equal the matrix of ITU-R BS.775");
      Register_Routine (T, All_Positions'Access, "M22-02 every position and layouts without positions");
      Register_Routine (T, Samples_Mixed'Access, "M22-03 mixed samples, rounding, clamping and range");
      Register_Routine (T, Channel_Orders'Access, "M22-04 channels in the order of a channel mask");
   end Register_Tests;

end Audiolib.Testing.Test_Mixing;
