package body Audiolib.Mixing is

   use Audiolib.Descriptions;

   --  What Table 2 of BS.775 rounds to four digits: the square root of one half.
   Half_Power : constant Long_Float := 0.707_106_781_186_547_524_4;

   --  The gains of a position in the left and the right channel.
   type Side_Gains is record
      Left, Right : Long_Float := 0.0;
   end record;

   function Gains_Of (Position : Speaker_Position) return Side_Gains is
     (case Position is
         when Front_Left | Front_Left_Of_Center | Front_Wide_Left | Bottom_Front_Left => (1.0, 0.0),
         when Front_Right | Front_Right_Of_Center | Front_Wide_Right | Bottom_Front_Right => (0.0, 1.0),
         when Back_Left | Side_Left | Surround_Direct_Left | Top_Front_Left | Top_Side_Left | Top_Back_Left =>
           (Half_Power, 0.0),
         when Back_Right | Side_Right | Surround_Direct_Right | Top_Front_Right | Top_Side_Right | Top_Back_Right =>
           (0.0, Half_Power),
         when Front_Center | Top_Front_Center | Bottom_Front_Center | Unassigned => (Half_Power, Half_Power),
         when Back_Center | Top_Center | Top_Back_Center => (0.5, 0.5),
         when Low_Frequency | Low_Frequency_2 => (0.0, 0.0),
         when Descriptions.Mono => (1.0, 1.0));

   --  The positions to go by where the sound has none.
   function Assumed (Positions : Position_Array; Channels : Channel_Count) return Position_Array is
   begin
      if (for some K in 1 .. Channels => Positions (K) /= Unassigned) then
         return Positions;
      end if;
      return
        (case Channels is
            when 1 => [Descriptions.Mono, others => Unassigned],
            when 2 => [Front_Left, Front_Right, others => Unassigned],
            when 3 => [Front_Left, Front_Right, Front_Center, others => Unassigned],
            when 4 => [Front_Left, Front_Right, Back_Left, Back_Right, others => Unassigned],
            when 5 => [Front_Left, Front_Right, Front_Center, Back_Left, Back_Right, others => Unassigned],
            when 6 => [Front_Left, Front_Right, Front_Center, Low_Frequency, Back_Left, Back_Right,
                       others => Unassigned],
            when 7 => [Front_Left, Front_Right, Front_Center, Low_Frequency, Back_Center, Side_Left, Side_Right,
                       others => Unassigned],
            when 8 => [Front_Left, Front_Right, Front_Center, Low_Frequency, Back_Left, Back_Right, Side_Left,
                       Side_Right, others => Unassigned],
            when others => Positions);
   end Assumed;

   function Gains
     (Positions : Position_Array;
      Channels  : Channel_Count;
      Target    : Mix_Target;
      Level     : Mix_Level := Safe) return Gain_Matrix
   is
      Used   : constant Position_Array := Assumed (Positions, Channels);
      Result : Gain_Matrix := [others => [others => 0.0]];
      Side   : Side_Gains;
      Sum    : Long_Float;
      Most   : Long_Float := 1.0;
   begin
      for K in 1 .. Channels loop
         Side := Gains_Of (Used (K));
         if Target = Stereo then
            Result (1, K) := Side.Left;
            Result (2, K) := Side.Right;
         else
            Result (1, K) := Half_Power * (Side.Left + Side.Right);
         end if;
      end loop;
      if Level = Safe then
         for Row in Result'Range (1) loop
            Sum := 0.0;
            for K in 1 .. Channels loop
               Sum := Sum + Result (Row, K);
            end loop;
            Most := Long_Float'Max (Most, Sum);
         end loop;
         for Gain of Result loop
            Gain := Gain / Most;
         end loop;
      end if;
      return Result;
   end Gains;

   procedure Mix_Down
     (From      : Buffers.Buffer;
      Positions : Position_Array;
      Target    : Mix_Target;
      Level     : Mix_Level;
      Into      : in out Buffers.Buffer;
      Status    : out Status_Code)
   is
      Count  : constant Channel_Count := Mixed_Channels (From.Channels, Target);
      Same   : constant Boolean := Count = From.Channels;
      Matrix : constant Gain_Matrix := Gains (Positions, From.Channels, Target, Level);
      Whole  : constant Boolean := From.Kind = Integer_Samples;
      High   : constant Long_Float := (if Whole then 2.0 ** (From.Bits - 1) - 1.0 else 0.0);

      --  Samples are mixed and stored in pieces of this many.
      Piece : constant := 512;
      Done  : Natural := 0;
      Now   : Natural;
      Sums  : Buffers.Float_Samples (0 .. Piece - 1);
      Ints  : Buffers.Integer_Samples (0 .. Piece - 1);
   begin
      Into.Prepare (Count, From.Frames, From.Kind, From.Bits, Status);
      if Status /= Ok then
         return;
      end if;
      while Done < From.Frames loop
         Now := Natural'Min (Piece, From.Frames - Done);
         for Row in 1 .. Count loop
            if Same and then Whole then
               for N in 0 .. Now - 1 loop
                  Ints (N) := From.Integer_Sample (Row, Done + N);
               end loop;
            elsif Same then
               for N in 0 .. Now - 1 loop
                  Sums (N) := From.Float_Sample (Row, Done + N);
               end loop;
            else
               Sums := [others => 0.0];
               for K in 1 .. From.Channels loop
                  declare
                     Gain : constant Long_Float := Matrix (Row, K);
                  begin
                     if Gain > 0.0 and then Whole then
                        for N in 0 .. Now - 1 loop
                           Sums (N) := Sums (N) + Gain * Long_Float (From.Integer_Sample (K, Done + N));
                        end loop;
                     elsif Gain > 0.0 then
                        for N in 0 .. Now - 1 loop
                           Sums (N) := Sums (N) + Gain * From.Float_Sample (K, Done + N);
                        end loop;
                     end if;
                  end;
               end loop;
               if Whole then
                  for N in 0 .. Now - 1 loop
                     Ints (N) := Buffers.Sample_32
                       (Long_Float'Rounding (Long_Float'Min (High, Long_Float'Max (-High - 1.0, Sums (N)))));
                  end loop;
               end if;
            end if;
            if Whole then
               Into.Put (Row, Done, Ints (0 .. Now - 1));
            else
               Into.Put (Row, Done, Sums (0 .. Now - 1));
            end if;
         end loop;
         Done := Done + Now;
      end loop;
      Into.Set_Frames (From.Frames);
   end Mix_Down;

   function Order (Positions : Position_Array; Channels : Channel_Count) return Channel_Order is
      Result : Channel_Order := [for K in Channel_Index => K];
      Next   : Channel_Count := 0;
   begin
      for Position in Speaker_Position loop
         for K in 1 .. Channels loop
            if Positions (K) = Position then
               Next := Next + 1;
               Result (Next) := K;
            end if;
         end loop;
      end loop;
      return Result;
   end Order;

   procedure Arrange
     (From   : Buffers.Buffer;
      Places : Channel_Order;
      Into   : in out Buffers.Buffer;
      Status : out Status_Code)
   is
      Piece : constant := 512;
      Done  : Natural := 0;
      Now   : Natural;
   begin
      if (for some K in 1 .. From.Channels => Places (K) > From.Channels) then
         Into.Clear;
         Status := Invalid_Argument;
         return;
      end if;
      Into.Prepare (From.Channels, From.Frames, From.Kind, From.Bits, Status);
      if Status /= Ok then
         return;
      end if;
      while Done < From.Frames loop
         Now := Natural'Min (Piece, From.Frames - Done);
         for K in 1 .. From.Channels loop
            if From.Kind = Integer_Samples then
               Into.Put (K, Done, Buffers.Integer_Samples'
                                    [for N in 0 .. Now - 1 => From.Integer_Sample (Places (K), Done + N)]);
            else
               Into.Put (K, Done, Buffers.Float_Samples'
                                    [for N in 0 .. Now - 1 => From.Float_Sample (Places (K), Done + N)]);
            end if;
         end loop;
         Done := Done + Now;
      end loop;
      Into.Set_Frames (From.Frames);
   end Arrange;

end Audiolib.Mixing;
