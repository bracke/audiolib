package body Audiolib.Internal.DTS_Speakers is

   use Audiolib.Descriptions;
   use type Interfaces.Unsigned_32;

   type Position_Table is array (Speaker) of Speaker_Position;

   Usual_Positions : constant Position_Table :=
     [Centre           => Front_Center,
      Left             => Front_Left,
      Right            => Front_Right,
      Left_Surround    => Side_Left,
      Right_Surround   => Side_Right,
      Low              => Low_Frequency,
      Centre_Surround  => Back_Center,
      Left_Rear        => Back_Left,
      Right_Rear       => Back_Right,
      Left_Side        => Side_Left,
      Right_Side       => Side_Right,
      Left_Centre      => Front_Left_Of_Center,
      Right_Centre     => Front_Right_Of_Center,
      Left_Height      => Top_Front_Left,
      Centre_Height    => Top_Front_Center,
      Right_Height     => Top_Front_Right,
      Second_Low       => Low_Frequency_2,
      Left_Wide        => Front_Left_Of_Center,
      Right_Wide       => Front_Right_Of_Center,
      Overhead         => Top_Center,
      Left_High_Side   => Top_Side_Left,
      Right_High_Side  => Top_Side_Right,
      Centre_High_Rear => Top_Back_Center,
      Left_High_Rear   => Top_Back_Left,
      Right_High_Rear  => Top_Back_Right,
      others           => Unassigned];

   function Set_Of (Mask : Interfaces.Unsigned_32) return Speaker_Set is
     ([for S in Speaker => (Mask and Interfaces.Shift_Left (1, Speaker'Pos (S))) /= 0]);

   function Count (Set : Speaker_Set) return Natural is
      Result : Natural := 0;
   begin
      for Item of Set loop
         Result := Result + Boolean'Pos (Item);
      end loop;
      return Result;
   end Count;

   function Layout_Of (Set : Speaker_Set; Dual : Boolean := False) return Channel_Layout is
      Result : Channel_Layout;
      Left_Over : Speaker_Set := Set;

      procedure Append (Item : Speaker; Position : Speaker_Position) is
      begin
         Result.Count := Result.Count + 1;
         Result.Speakers (Result.Count) := Item;
         Result.Positions (Result.Count) := Position;
         Left_Over (Item) := False;
      end Append;

      --  Two wide loudspeakers beside a plain 5.0 or 5.1 take the front, and the surround ones the back.
      Wide : constant Boolean :=
        Count (Set) - Boolean'Pos (Set (Low)) = 7
        and then (for all S in Speaker =>
                    Set (S) or else S not in Centre .. Right_Surround | Left_Wide | Right_Wide);
   begin
      if Dual then
         Append (Left, Unassigned);
         Append (Right, Unassigned);
         if Set (Low) then
            Append (Low, Low_Frequency);
         end if;
         Result.Dual := True;
         return Result;
      end if;
      for Position in Front_Left .. Bottom_Front_Right loop
         for S in Speaker loop
            if Left_Over (S)
              and then Position =
                (if Wide and then S = Left_Surround then Back_Left
                 elsif Wide and then S = Right_Surround then Back_Right
                 else Usual_Positions (S))
            then
               Append (S, Position);
               exit;
            end if;
         end loop;
      end loop;
      for S in Speaker loop
         if Left_Over (S) then
            Append (S, Unassigned);
         end if;
      end loop;
      if Result.Count = 1 and then Set (Centre) then
         Result.Positions (1) := Mono;
      end if;
      return Result;
   end Layout_Of;

   procedure Route (Stream, Frame : Channel_Layout; Routes : out Routing; Fits : out Boolean) is
      Found : Natural := 0;
   begin
      Routes := [others => 0];
      for C in 1 .. Stream.Count loop
         for K in 1 .. Frame.Count loop
            if Frame.Speakers (K) = Stream.Speakers (C) then
               Routes (C) := K;
               Found := Found + 1;
            end if;
         end loop;
      end loop;
      Fits := Found = Frame.Count;
   end Route;

end Audiolib.Internal.DTS_Speakers;
