package body Audiolib.Descriptions is

   use type Interfaces.Unsigned_32;

   function Make_Tag (Name : String; Value : String) return Tag is
     (Name_Length => Name'Length, Text_Length => Name'Length + Value'Length, Text => Name & Value);

   function Positions_Of_Mask (Mask : Interfaces.Unsigned_32; Channels : Channel_Count) return Position_Array is
      Result : Position_Array := [others => Unassigned];
      Next   : Natural := 0;
   begin
      for Bit in 0 .. Speaker_Position'Pos (Top_Back_Right) loop
         exit when Next >= Channels;
         if (Mask and Interfaces.Shift_Left (1, Bit)) /= 0 then
            Next := Next + 1;
            Result (Next) := Speaker_Position'Val (Bit);
         end if;
      end loop;
      return Result;
   end Positions_Of_Mask;

   function Default_Positions (Channels : Channel_Count) return Position_Array is
      Result : Position_Array := [others => Unassigned];
   begin
      if Channels = 1 then
         Result (1) := Mono;
      elsif Channels = 2 then
         Result (1) := Front_Left;
         Result (2) := Front_Right;
      end if;
      return Result;
   end Default_Positions;

end Audiolib.Descriptions;
