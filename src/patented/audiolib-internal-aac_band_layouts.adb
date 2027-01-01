with Ada.Numerics.Long_Elementary_Functions;
with Audiolib.Internal.AAC_Extension_Tables;

package body Audiolib.Internal.AAC_Band_Layouts is

   use Ada.Numerics.Long_Elementary_Functions;
   package T renames AAC_Extension_Tables;

   function Log_2 (X : Long_Float) return Long_Float is (Log (X, 2.0));

   ------------
   -- Layout --
   ------------

   procedure Sort (List : in out Border_List; First, Last : Natural) is
      Value : Band_Border;
      Place : Natural;
   begin
      for K in First + 1 .. Last loop
         Value := List (K);
         Place := K;
         while Place > First and then List (Place - 1) > Value loop
            List (Place) := List (Place - 1);
            Place := Place - 1;
         end loop;
         List (Place) := Value;
      end loop;
   end Sort;

   --  The widths, sorted, of Count bands from Low to High that grow by a constant factor; into List (1 .. Count).
   procedure Grow (List : in out Border_List; Low, High : Positive; Count : Positive; Valid : out Boolean) is
      Factor   : constant Long_Float := (Long_Float (High) / Long_Float (Low)) ** (1.0 / Long_Float (Count));
      Place    : Long_Float := Long_Float (Low);
      Previous : Natural := Low;
      Present  : Natural;
   begin
      for K in 1 .. Count loop
         Place := Place * Factor;
         Present := (if K = Count then High else Natural'Max (Previous, Natural (Place)));
         List (K) := Present - Previous;
         Previous := Present;
      end loop;
      Sort (List, 1, Count);
      Valid := List (1) > 0;
   end Grow;

   procedure Make_Limits (Item : in out Layout; Density : Natural) is
      type Density_List is array (1 .. 3) of Long_Float;
      Per_Octave : constant Density_List := [1.2, 2.0, 3.0];
      Seam  : array (Band_Border) of Boolean := [others => False];
      List  : array (0 .. Max_Steps + Max_Patches) of Band_Border := [others => 0];
      Last  : Natural;
      Place : Natural;
      Value : Band_Border := Item.First;

      procedure Remove (Index : Natural) is
      begin
         List (Index .. Last - 1) := List (Index + 1 .. Last);
         Last := Last - 1;
      end Remove;
   begin
      Item.Limits (0) := Item.Coarse (0);
      Item.Limits (1) := Item.Coarse (Item.Coarse_Count);
      Item.Limit_Count := 1;
      if Density = 0 then
         return;
      end if;
      for K in 0 .. Item.Coarse_Count loop
         List (K) := Item.Coarse (K);
      end loop;
      Last := Item.Coarse_Count;
      Seam (Value) := True;
      for K in 1 .. Item.Patches loop
         --  The top counts as the end of the last patch, also when a small one there was left out.
         Value := (if K = Item.Patches then Item.First + Item.Width else Value + Item.Patch_Size (K));
         Seam (Value) := True;
         if K < Item.Patches then
            Place := Last + 1;
            while Place > 0 and then List (Place - 1) > Value loop
               List (Place) := List (Place - 1);
               Place := Place - 1;
            end loop;
            List (Place) := Value;
            Last := Last + 1;
         end if;
      end loop;
      Place := 1;
      while Place <= Last loop
         if Log_2 (Long_Float (List (Place)) / Long_Float (List (Place - 1))) * Per_Octave (Density) >= 0.49 then
            Place := Place + 1;
         elsif List (Place) = List (Place - 1) or else not Seam (List (Place)) then
            Remove (Place);
         elsif not Seam (List (Place - 1)) then
            Remove (Place - 1);
         else
            Place := Place + 1;
         end if;
      end loop;
      if Last in 1 .. Max_Steps then
         for K in 0 .. Last loop
            Item.Limits (K) := List (K);
         end loop;
         Item.Limit_Count := Last;
      end if;
   end Make_Limits;

   --  The rate whose start bands are used for one that is not in the list.
   function Listed_Rate (Rate : Positive) return Positive is
     (if Rate < 18_783 then 16_000 elsif Rate < 23_004 then 22_050 elsif Rate < 27_713 then 24_000
      elsif Rate < 35_777 then 32_000 elsif Rate < 42_000 then 40_000 elsif Rate < 46_009 then 44_100
      elsif Rate < 55_426 then 48_000 elsif Rate < 75_132 then 64_000 elsif Rate < 92_017 then 88_200 else 96_000);

   procedure Make_Layout (Head : Header; Rate : Positive; Rules : Rule_Set; Item : out Layout; Valid : out Boolean) is
      --  With four times the rate, the bands are laid out as for half of it, twice as wide.
      Based   : constant Positive := (if Rules = Unified_Quadruple then (Rate + 1) / 2 else Rate);
      Width   : constant Positive := (if Rules = Unified_Quadruple then 64 else 128);
      Listed  : constant Positive := (if Rules = AAC then Rate else Listed_Rate (Based));
      Row     : constant Positive :=
        (if Listed <= 16_000 then 1 elsif Listed <= 22_050 then 2 elsif Listed <= 24_000 then 3
         elsif Listed <= 32_000 then 4 elsif Listed <= 64_000 then 5 else 6);

      function Hertz (Rate : Positive) return Positive is
        (if Rate < 32_000 then 3_000 elsif Rate < 64_000 then 4_000 else 5_000);

      --  What rates of 40 kHz have instead of Row.
      type Offset_List is array (0 .. 15) of Integer;
      At_40000 : constant Offset_List := [-1, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 11, 13, 15, 17, 19];

      Low     : Integer;
      High    : Integer;
      Master  : Border_List := [others => 0];
      Count   : Natural;

      procedure Even_Steps is
         Step : constant Positive := (if Head.Altered then 2 else 1);
         Rest : Integer;
      begin
         Count := (High - Low + (if Step = 2 then 2 else 0)) / 2 ** Step * 2;
         if Count = 0 or else Count > Max_Steps then
            Valid := False;
            return;
         end if;
         for K in 1 .. Count loop
            Master (K) := Step;
         end loop;
         Rest := High - Low - Count * Step;
         if Rest < 0 then
            Master (1) := Master (1) - 1;
            if Rest < -1 then
               Master (2) := Master (2) - 1;
            end if;
         elsif Rest > 0 then
            Master (Count) := Master (Count) + 1;
         end if;
         Master (0) := Low;
         for K in 1 .. Count loop
            Master (K) := Master (K) + Master (K - 1);
         end loop;
      end Even_Steps;

      procedure Growing_Steps is
         Per_Octave : constant Long_Float := Long_Float
           (if Rules = Unified_Quadruple then Integer'Min (7 - Head.Scale, Low / 2) else 7 - Head.Scale);
         Two        : constant Boolean := 49 * High > 110 * Low;
         Middle     : constant Integer := (if Two then 2 * Low else High);
         First, Second : Border_List := [others => 0];
         More       : Natural := 0;
         Change     : Integer;
      begin
         Count := 2 * Natural (Per_Octave * Log_2 (Long_Float (Middle) / Long_Float (Low)));
         if Count = 0 or else Count > Max_Steps then
            Valid := False;
            return;
         end if;
         Grow (First, Low, Middle, Count, Valid);
         if not Valid then
            return;
         end if;
         if Two then
            More := 2 * Natural (Per_Octave / (if Head.Altered then 1.3 else 1.0)
                                 * Log_2 (Long_Float (High) / Long_Float (Middle)));
            if More = 0 or else Count + More > Max_Steps then
               Valid := False;
               return;
            end if;
            Grow (Second, Middle, High, More, Valid);
            if Second (1) < First (Count) then
               --  The upper steps are not to be smaller than the lower.
               Change := Integer'Min (First (Count) - Second (1), (Second (More) - Second (1)) / 2);
               Second (1) := Second (1) + Change;
               Second (More) := Second (More) - Change;
               Sort (Second, 1, More);
               Valid := Second (1) > 0;
            end if;
            if not Valid then
               return;
            end if;
         end if;
         Master (0) := Low;
         for K in 1 .. Count + More loop
            Master (K) := Master (K - 1) + (if K <= Count then First (K) else Second (K - Count));
         end loop;
         Count := Count + More;
      end Growing_Steps;

      --  Choose what is copied where: the largest pieces that fit below the first band.
      procedure Make_Patches is
         Goal   : constant Natural := (2_048_000 + Rate / 2) / Rate;
         Last   : constant Band_Border := Item.First + Item.Width;
         From   : Natural := Count;
         Top    : Natural := Low;
         Filled : Natural := Item.First;
         Border : Natural;
         Odd    : Natural;
         Size   : Natural;
         Place  : Natural;
         Old_From, Old_Top : Integer := -1;
      begin
         if Goal < Last then
            From := 0;
            while Master (From) < Goal loop
               From := From + 1;
            end loop;
         end if;
         loop
            if (From = Old_From and then Top = Old_Top) or else Item.Patches = Max_Patches then
               Valid := False;
               return;
            end if;
            Old_From := From;
            Old_Top := Top;
            Place := From;
            loop
               Border := Master (Place);
               Odd := (Border + Low) mod 2;
               exit when Border + Odd + 1 <= Low + Top;
               if Place = 0 then
                  Valid := False;
                  return;
               end if;
               Place := Place - 1;
            end loop;
            Size := Integer'Max (Border - Filled, 0);
            if Size > 0 then
               if Low < Odd + Size then
                  Valid := False;
                  return;
               end if;
               Item.Patches := Item.Patches + 1;
               Item.Patch_Size (Item.Patches) := Size;
               Item.Patch_From (Item.Patches) := Low - Odd - Size;
               Filled := Border;
               Top := Border;
            else
               Top := Item.First;
            end if;
            if Master (From) < Border + 3 then
               From := Count;
            end if;
            exit when Border = Last;
         end loop;
         if Item.Patches > 1 and then Item.Patch_Size (Item.Patches) < 3 then
            Item.Patches := Item.Patches - 1;
         end if;
      end Make_Patches;
   begin
      Item := (others => <>);
      Valid := True;
      Low := (Hertz (Listed) * Width + Listed / 2) / Listed
        + (if Rules /= AAC and then Listed = 40_000 then At_40000 (Head.Start_Code)
           else T.First_Band_Offset (Row, Head.Start_Code));
      High := (Hertz (Based) * 2 * Width + Based / 2) / Based;
      if Low < 1 or else High not in 1 .. 63 then
         Valid := False;
         return;
      end if;
      if Head.Stop_Code = 14 then
         High := 2 * Low;
      elsif Head.Stop_Code = 15 then
         High := 3 * Low;
      else
         declare
            Steps : Border_List := [others => 0];
            Fits  : Boolean;
         begin
            Grow (Steps, High, 64, 13, Fits);
            for K in 1 .. (if Fits or else High > 40 then Head.Stop_Code else 0) loop
               High := High + Steps (K);
            end loop;
         end;
      end if;
      High := Integer'Min (High, 64);
      if High <= Low
        or else High - Low >
          (if Rules = Unified_Quadruple then 56
           elsif Rate <= 32_000 or else (Rules = Unified and then Rate < 44_100) then 48
           elsif Rate <= 44_100 then 35 else 32)
      then
         Valid := False;
         return;
      end if;
      if Head.Scale = 0 then
         Even_Steps;
      else
         Growing_Steps;
      end if;
      if not Valid or else Head.Skipped >= Count
        or else (Rules /= AAC and then Master (Count) - Master (Count - 1) > Low - 2)
      then
         Valid := False;
         return;
      end if;

      Item.Lowest := Low;
      Item.Fine_Count := Count - Head.Skipped;
      Item.Coarse_Count := (Item.Fine_Count + 1) / 2;
      for K in 0 .. Item.Fine_Count loop
         Item.Fine (K) := Master (Head.Skipped + K);
      end loop;
      Item.First := Item.Fine (0);
      Item.Width := Item.Fine (Item.Fine_Count) - Item.First;
      if Item.First > 32 or else Item.Width = 0 then
         Valid := False;
         return;
      end if;
      Item.Coarse (0) := Item.First;
      for K in 1 .. Item.Coarse_Count loop
         Item.Coarse (K) := Item.Fine (2 * K - Item.Fine_Count mod 2);
      end loop;
      declare
         Wanted : constant Natural := Natural'Max
           (1, Natural (Long_Float (Head.Floor_Density) * Log_2 (Long_Float (High) / Long_Float (Item.First))));
         Place  : Natural := 0;
      begin
         if Wanted > Max_Floors then
            Valid := False;
            return;
         end if;
         Item.Floor_Count := Wanted;
         Item.Floors (0) := Item.First;
         for K in 1 .. Wanted loop
            Place := Place + (Item.Coarse_Count - Place) / (Wanted + 1 - K);
            Item.Floors (K) := Item.Coarse (Place);
         end loop;
      end;
      Make_Patches;
      if Valid then
         Make_Limits (Item, Head.Limit_Density);
      end if;
   end Make_Layout;

end Audiolib.Internal.AAC_Band_Layouts;
