with Ada.Numerics.Long_Elementary_Functions;
with Audiolib.Internal.AAC_Extension_Tables;

package body Audiolib.Internal.AAC_Band_Replication is

   use Ada.Numerics.Long_Elementary_Functions;
   use AAC_Extension_Bits;
   package T renames AAC_Extension_Tables;

   --  The levels are meant for samples of 16 bits.
   Full_Scale : constant := 32_768.0;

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

   --  Where the gain is limited together: the coarse borders and those of the patches, thinned out.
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
         Value := Value + Item.Patch_Size (K);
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

   --  Lay out the bands as Head says. Not Valid when it asks for something impossible.
   procedure Make_Layout (Head : Header; Rate : Positive; Item : out Layout; Valid : out Boolean) is
      Row     : constant Positive :=
        (if Rate <= 16_000 then 1 elsif Rate <= 22_050 then 2 elsif Rate <= 24_000 then 3 elsif Rate <= 32_000 then 4
         elsif Rate <= 64_000 then 5 else 6);
      Hertz   : constant Positive := (if Rate < 32_000 then 3_000 elsif Rate < 64_000 then 4_000 else 5_000);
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
         Per_Octave : constant Long_Float := Long_Float (7 - Head.Scale);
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
      Low := (Hertz * 128 + Rate / 2) / Rate + T.First_Band_Offset (Row, Head.Start_Code);
      High := (Hertz * 256 + Rate / 2) / Rate;
      if Low < 1 or else High > 63 then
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
        or else High - Low > (if Rate <= 32_000 then 48 elsif Rate <= 44_100 then 35 else 32)
      then
         Valid := False;
         return;
      end if;
      if Head.Scale = 0 then
         Even_Steps;
      else
         Growing_Steps;
      end if;
      if not Valid or else Head.Skipped >= Count then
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

   -----------
   -- State --
   -----------

   procedure Turn_Off (Item : in out Element) is
   begin
      Item.Active := False;
      Item.Fresh := False;
      Item.Known := False;
      Item.Bands_Now := (others => <>);
   end Turn_Off;

   procedure Start (Item : in out Element; Rate : Positive; Pair, Compact, Halved : Boolean) is
   begin
      Item.Rate := Rate;
      Item.Slots := (if Compact then 30 else 32);
      Item.Halved := Halved;
      Item.Count := (if Pair then 2 else 1);
      Item.Coupled := False;
      Item.Described := False;
      Item.Renewed := False;
      Turn_Off (Item);
      Reset (Item);
   end Start;

   procedure Reset (Item : in out Element) is
   begin
      Item.Active := False;
      Item.Fresh := False;
      Item.Coupled := False;
      Item.Known := False;
      Item.Head := (others => <>);
      Item.Bands_Now := (others => <>);
      Item.Described := False;
      Item.Old_First := 32;
      Item.Old_Width := 0;
      Item.Renewed := True;
      for Channel of Item.Channels loop
         Channel := (others => <>);
      end loop;
      AAC_Parametric_Stereo.Reset (Item.Stereo);
   end Reset;

   -------------
   -- Reading --
   -------------

   --  Forget all of the frame before but its last envelope and floors.
   procedure Turn_Page (Channel : in out Channel_State) is
   begin
      Channel.Rise_At_Start := Channel.Envelopes > 0 and then Channel.Onset = Channel.Envelopes;
      Channel.Fine (0) := Channel.Fine (Channel.Envelopes);
      for K in 0 .. Max_Steps - 1 loop
         Channel.Levels (0, K) := Channel.Levels (Channel.Envelopes, K);
      end loop;
      for K in 0 .. Max_Floors - 1 loop
         Channel.Floors (0, K) := Channel.Floors (Channel.Floor_Sets, K);
      end loop;
      Channel.Old_Filters := Channel.Filters;
   end Turn_Page;

   procedure Read (Item : in out Element; From : AAC_Extension_Bits.Cursor; Data : Byte_Array; Checked : Boolean) is
      Bits  : AAC_Extension_Bits.Cursor := From;
      Valid : Boolean := True;
      Early : Boolean := False;
      Times : constant Positive := Item.Slots / 2;

      procedure Read_Header is
         Head  : Header;
         First, Second : Boolean;
      begin
         Head.Coarse_Levels := Flag (Bits, Data);
         Head.Start_Code := Get (Bits, Data, 4);
         Head.Stop_Code := Get (Bits, Data, 4);
         Head.Skipped := Get (Bits, Data, 3);
         Skip (Bits, Data, 2);
         First := Flag (Bits, Data);
         Second := Flag (Bits, Data);
         if First then
            Head.Scale := Get (Bits, Data, 2);
            Head.Altered := Flag (Bits, Data);
            Head.Floor_Density := Get (Bits, Data, 2);
         end if;
         if Second then
            Head.Limit_Density := Get (Bits, Data, 2);
            Head.Limit_Gain := Get (Bits, Data, 2);
            Head.Each_Band := Flag (Bits, Data);
            Head.Sudden := Flag (Bits, Data);
         end if;
         if Overrun (Bits) then
            Valid := False;
            return;
         end if;
         if not Item.Known or else Head.Start_Code /= Item.Head.Start_Code or else Head.Stop_Code /= Item.Head.Stop_Code
           or else Head.Skipped /= Item.Head.Skipped or else Head.Scale /= Item.Head.Scale
           or else Head.Altered /= Item.Head.Altered or else Head.Floor_Density /= Item.Head.Floor_Density
         then
            Make_Layout (Head, Item.Rate, Item.Bands_Now, Valid);
            Item.Renewed := True;
         elsif Head.Limit_Density /= Item.Head.Limit_Density then
            Make_Limits (Item.Bands_Now, Head.Limit_Density);
         end if;
         Item.Head := Head;
         Item.Known := Valid;
      end Read_Header;

      --  Read where the envelopes start and end.
      procedure Read_Grid (Channel : in out Channel_State) is
         Kind    : constant Natural := Get (Bits, Data, 2);
         Pointer : Natural := 0;
         Leading, Trailing : Natural := 0;
         Borders : array (Envelope_Index) of Integer := [others => 0];
         Count   : Natural;

         procedure Read_Pointer is
         begin
            Pointer := Get (Bits, Data, (case Count is when 1 => 1, when 2 | 3 => 2, when others => 3));
         end Read_Pointer;
      begin
         Channel.Coarse_Levels := Item.Head.Coarse_Levels;
         if Kind = 0 then
            Count := 2 ** Get (Bits, Data, 2);
            if Count > 4 then
               Valid := False;
               return;
            end if;
            if Count = 1 then
               Channel.Coarse_Levels := False;
            end if;
            for K in 1 .. Count - 1 loop
               Borders (K) := K * ((Times + Count / 2) / Count);
            end loop;
            Borders (Count) := Times;
            Channel.Fine (1) := Flag (Bits, Data);
            for K in 2 .. Count loop
               Channel.Fine (K) := Channel.Fine (1);
            end loop;
         else
            --  The first, the last or both borders vary, and the others are counted from them.
            if Kind >= 2 then
               Borders (0) := Get (Bits, Data, 2);
            end if;
            declare
               Last : constant Integer := Times + (if Kind in 1 | 3 then Get (Bits, Data, 2) else 0);
            begin
               if Kind >= 2 then
                  Leading := Get (Bits, Data, 2);
               end if;
               if Kind in 1 | 3 then
                  Trailing := Get (Bits, Data, 2);
               end if;
               Count := Leading + Trailing + 1;
               if Count > Max_Envelopes then
                  Valid := False;
                  return;
               end if;
               Borders (Count) := Last;
            end;
            for K in 1 .. Leading loop
               Borders (K) := Borders (K - 1) + 2 * Get (Bits, Data, 2) + 2;
            end loop;
            for K in reverse Count - Trailing .. Count - 1 loop
               Borders (K) := Borders (K + 1) - 2 * Get (Bits, Data, 2) - 2;
            end loop;
            Read_Pointer;
            for K in 1 .. Count loop
               Channel.Fine (if Kind = 1 then Count + 1 - K else K) := Flag (Bits, Data);
            end loop;
         end if;
         if Pointer > Count + 1 or else (for some K in 1 .. Count => Borders (K - 1) >= Borders (K))
           or else Borders (0) < 0 or else Borders (Count) > 19
         then
            Valid := False;
            return;
         end if;
         Channel.Envelopes := Count;
         for K in 0 .. Count loop
            Channel.Times (K) := Borders (K);
         end loop;
         Channel.Floor_Sets := (if Count > 1 then 2 else 1);
         Channel.Onset :=
           (if Kind in 1 | 3 and then Pointer > 0 then Count + 1 - Pointer
            elsif Kind = 2 and then Pointer > 1 then Pointer - 1
            else -1);
         if Count > 1 then
            Channel.Floor_Time := Channel.Times
              (case Kind is
                  when 0      => Count / 2,
                  when 2      => (if Pointer = 0 then 1 elsif Pointer = 1 then Count - 1 else Pointer - 1),
                  when others => Count - Integer'Max (Pointer - 1, 1));
         end if;
      end Read_Grid;

      --  After a start, levels that build on earlier ones cannot be used.
      procedure Read_Directions (Channel : in out Channel_State) is
      begin
         for K in 1 .. Channel.Envelopes loop
            Channel.Level_In_Time (K) := Flag (Bits, Data);
         end loop;
         for K in 1 .. Channel.Floor_Sets loop
            Channel.Floor_In_Time (K) := Flag (Bits, Data);
         end loop;
         Early := Early
           or else (not Item.Active and then (Channel.Level_In_Time (1) or else Channel.Floor_In_Time (1)));
      end Read_Directions;

      procedure Read_Filters (Channel : in out Channel_State) is
      begin
         for K in 0 .. Item.Bands_Now.Floor_Count - 1 loop
            Channel.Filters (K) := Get (Bits, Data, 2);
         end loop;
      end Read_Filters;

      function Level_Code (Balance, Coarse, In_Time : Boolean) return T.Step_Code is
        (if Balance then
           (if Coarse then (if In_Time then T.Balance_Time_Coarse else T.Balance_Band_Coarse)
            else (if In_Time then T.Balance_Time_Fine else T.Balance_Band_Fine))
         else
           (if Coarse then (if In_Time then T.Level_Time_Coarse else T.Level_Band_Coarse)
            else (if In_Time then T.Level_Time_Fine else T.Level_Band_Fine)));

      --  A balance has steps of two.
      procedure Read_Levels (Channel : in out Channel_State; Balance : Boolean) is
         Step_Size : constant Positive := (if Balance then 2 else 1);
         Odd       : constant Natural := Item.Bands_Now.Fine_Count mod 2;
         Width     : constant Positive := (if Balance then 5 else 6) + (if Channel.Coarse_Levels then 0 else 1);
         Value     : Integer;
         Before    : Natural;
      begin
         for E in 1 .. Channel.Envelopes loop
            Value := 0;
            for K in 0 .. (if Channel.Fine (E) then Item.Bands_Now.Fine_Count
                           else Item.Bands_Now.Coarse_Count) - 1
            loop
               if Channel.Level_In_Time (E) then
                  --  The group of the envelope before that holds this one.
                  Before := (if Channel.Fine (E) = Channel.Fine (E - 1) then K
                             elsif Channel.Fine (E) then (K + Odd) / 2
                             elsif K = 0 then 0
                             else 2 * K - Odd);
                  Value := Channel.Levels (E - 1, Before)
                    + Step_Size * Step (Bits, Data, Level_Code (Balance, Channel.Coarse_Levels, True));
               elsif K = 0 then
                  Value := Step_Size * Get (Bits, Data, Width);
               else
                  Value := Value + Step_Size * Step (Bits, Data, Level_Code (Balance, Channel.Coarse_Levels, False));
               end if;
               if Value not in 0 .. 127 then
                  Valid := False;
                  return;
               end if;
               Channel.Levels (E, K) := Value;
            end loop;
         end loop;
      end Read_Levels;

      procedure Read_Floors (Channel : in out Channel_State; Balance : Boolean) is
         Step_Size : constant Positive := (if Balance then 2 else 1);
         Value     : Integer;
      begin
         for E in 1 .. Channel.Floor_Sets loop
            Value := 0;
            for K in 0 .. Item.Bands_Now.Floor_Count - 1 loop
               if Channel.Floor_In_Time (E) then
                  Value := Channel.Floors (E - 1, K)
                    + Step_Size * Step (Bits, Data, (if Balance then T.Noise_Balance_Time else T.Noise_Time));
               elsif K = 0 then
                  Value := Step_Size * Get (Bits, Data, 5);
               else
                  Value := Value + Step_Size * Step (Bits, Data, Level_Code (Balance, True, False));
               end if;
               if Value not in 0 .. 31 then
                  Valid := False;
                  return;
               end if;
               Channel.Floors (E, K) := Value;
            end loop;
         end loop;
      end Read_Floors;

      procedure Read_Tones (Channel : in out Channel_State) is
      begin
         Channel.Tones := [others => False];
         if Flag (Bits, Data) then
            for K in 0 .. Item.Bands_Now.Fine_Count - 1 loop
               Channel.Tones ((Item.Bands_Now.Fine (K) + Item.Bands_Now.Fine (K + 1)) / 2) := Flag (Bits, Data);
            end loop;
         end if;
      end Read_Tones;

      procedure Read_Single (Channel : in out Channel_State) is
      begin
         if Flag (Bits, Data) then
            Skip (Bits, Data, 4);
         end if;
         Read_Grid (Channel);
         if Valid then
            Read_Directions (Channel);
            if Early then
               return;
            end if;
            Read_Filters (Channel);
            Read_Levels (Channel, Balance => False);
         end if;
         if Valid then
            Read_Floors (Channel, Balance => False);
         end if;
         if Valid then
            Read_Tones (Channel);
         end if;
      end Read_Single;

      procedure Read_Pair (Left, Right : in out Channel_State) is
      begin
         if Flag (Bits, Data) then
            Skip (Bits, Data, 8);
         end if;
         Item.Coupled := Flag (Bits, Data);
         Read_Grid (Left);
         if not Valid then
            return;
         end if;
         if Item.Coupled then
            Right.Envelopes := Left.Envelopes;
            Right.Floor_Sets := Left.Floor_Sets;
            Right.Times := Left.Times;
            Right.Floor_Time := Left.Floor_Time;
            Right.Fine (1 .. Max_Envelopes) := Left.Fine (1 .. Max_Envelopes);
            Right.Coarse_Levels := Left.Coarse_Levels;
            Right.Onset := Left.Onset;
         else
            Read_Grid (Right);
            if not Valid then
               return;
            end if;
         end if;
         Read_Directions (Left);
         Read_Directions (Right);
         if Early then
            return;
         end if;
         Read_Filters (Left);
         if Item.Coupled then
            Right.Filters := Left.Filters;
            Read_Levels (Left, Balance => False);
            if Valid then
               Read_Floors (Left, Balance => False);
            end if;
            if Valid then
               Read_Levels (Right, Balance => True);
            end if;
            if Valid then
               Read_Floors (Right, Balance => True);
            end if;
         else
            Read_Filters (Right);
            Read_Levels (Left, Balance => False);
            if Valid then
               Read_Levels (Right, Balance => False);
            end if;
            if Valid then
               Read_Floors (Left, Balance => False);
            end if;
            if Valid then
               Read_Floors (Right, Balance => False);
            end if;
         end if;
         if Valid then
            Read_Tones (Left);
            Read_Tones (Right);
         end if;
      end Read_Pair;

      procedure Read_More is
         Left  : Integer := Get (Bits, Data, 4);
         Start : Integer;
      begin
         if Left = 15 then
            Left := Left + Get (Bits, Data, 8);
         end if;
         Left := Integer'Min (8 * Left, Bits.Left);
         while Left > 7 loop
            Start := Bits.Left;
            if Get (Bits, Data, 2) = 2 and then Item.Count = 1 then
               declare
                  Part : AAC_Extension_Bits.Cursor := Bits;
               begin
                  Part.Left := Left - 2;
                  AAC_Parametric_Stereo.Read (Item.Stereo, Part, Data, Item.Slots);
                  Item.Described := Item.Described or else AAC_Parametric_Stereo.Active (Item.Stereo);
                  if Overrun (Part) then
                     return;
                  end if;
                  Bits.Reader := Part.Reader;
                  Bits.Left := Bits.Left - (Left - 2 - Part.Left);
               end;
            else
               --  Only filling is known besides.
               return;
            end if;
            Left := Left - (Start - Bits.Left);
         end loop;
      end Read_More;
   begin
      if Checked then
         Skip (Bits, Data, 10);
      end if;
      if Flag (Bits, Data) then
         Read_Header;
      end if;
      if not Valid then
         Turn_Off (Item);
         return;
      elsif not Item.Known then
         return;
      end if;
      for C in 1 .. Item.Count loop
         --  A second payload for one frame replaces the first.
         if not Item.Fresh then
            Turn_Page (Item.Channels (C));
         end if;
      end loop;
      if Item.Count = 1 then
         Read_Single (Item.Channels (1));
      else
         Read_Pair (Item.Channels (1), Item.Channels (2));
      end if;
      if not Valid or else Overrun (Bits) then
         Turn_Off (Item);
         return;
      elsif Early then
         return;
      end if;
      Item.Active := True;
      Item.Fresh := True;
      if Flag (Bits, Data) then
         Read_More;
      end if;
   end Read;

   --  A frame without a payload goes on with the last levels.
   procedure Repeat (Item : in out Element) is
   begin
      for C in 1 .. Item.Count loop
         declare
            Channel : Channel_State renames Item.Channels (C);
         begin
            Turn_Page (Channel);
            Channel.Times := [0 => Channel.Tail_Slots / 2, others => Item.Slots / 2];
            Channel.Envelopes := 1;
            Channel.Floor_Sets := 1;
            Channel.Fine (1) := Channel.Fine (0);
            Channel.Onset := -1;
            for K in 0 .. Max_Steps - 1 loop
               Channel.Levels (1, K) := Channel.Levels (0, K);
            end loop;
            for K in 0 .. Max_Floors - 1 loop
               Channel.Floors (1, K) := Channel.Floors (0, K);
            end loop;
         end;
      end loop;
   end Repeat;

   ------------
   -- Making --
   ------------

   type Envelope_Values is array (1 .. Max_Envelopes) of Band_Values;
   type High_Spectrum is array (0 .. Max_Slots + 7, Band) of Complex;

   --  The energy a level stands for. No signal needs more than the cap.
   function Energy (Level : Integer; Coarse : Boolean) return Long_Float is
      Exponent : constant Long_Float := (if Coarse then Long_Float (Level) else Long_Float (Level) / 2.0) + 6.0;
   begin
      return (if Exponent > 66.0 then 1.0 else 2.0 ** Exponent);
   end Energy;

   --  The energies wanted in each band, and the parts of them that are noise.
   procedure Get_Targets (Item : Element; C : Positive; Wanted, Noise : out Envelope_Values) is
      Channel : Channel_State renames Item.Channels (C);
      Left    : Channel_State renames Item.Channels (1);
      Right   : Channel_State renames Item.Channels (2);
      Coupled : constant Boolean := Item.Count = 2 and then Item.Coupled;
      Middle  : constant Integer := (if Channel.Coarse_Levels then 12 else 24);

      --  Share twice Total between the channels: Ratio is that of the right to the left one.
      function Share (Total, Ratio : Long_Float) return Long_Float is
        (2.0 * Total / (1.0 + Ratio) * (if C = 1 then 1.0 else Ratio));
      function Ratio_Of (Level : Integer) return Long_Float is
        (2.0 ** (if Channel.Coarse_Levels then Long_Float (Middle - Level) else Long_Float (Middle - Level) / 2.0));

      Value : Long_Float;
      Set   : Positive;
   begin
      Wanted := [others => [others => 0.0]];
      Noise := [others => [others => 0.0]];
      for E in 1 .. Channel.Envelopes loop
         for K in 0 .. (if Channel.Fine (E) then Item.Bands_Now.Fine_Count else Item.Bands_Now.Coarse_Count) - 1 loop
            Value := (if Coupled
                      then Share (Energy (Left.Levels (E, K), Channel.Coarse_Levels), Ratio_Of (Right.Levels (E, K)))
                      else Energy (Channel.Levels (E, K), Channel.Coarse_Levels));
            for B in (if Channel.Fine (E) then Item.Bands_Now.Fine (K) else Item.Bands_Now.Coarse (K))
              .. (if Channel.Fine (E) then Item.Bands_Now.Fine (K + 1) else Item.Bands_Now.Coarse (K + 1)) - 1
            loop
               Wanted (E) (B) := Value;
            end loop;
         end loop;
         Set := (if Channel.Floor_Sets > 1 and then Channel.Times (E - 1) >= Channel.Floor_Time then 2 else 1);
         for K in 0 .. Item.Bands_Now.Floor_Count - 1 loop
            Value := (if Coupled
                      then Share (2.0 ** (6 - Left.Floors (Set, K)), 2.0 ** (12 - Right.Floors (Set, K)))
                      else 2.0 ** (6 - Channel.Floors (Set, K)));
            for B in Item.Bands_Now.Floors (K) .. Item.Bands_Now.Floors (K + 1) - 1 loop
               Noise (E) (B) := Value;
            end loop;
         end loop;
      end loop;
   end Get_Targets;

   --  Copy lower bands up, made less tonal by a predictor of two taps as strong as the floor's filter says.
   procedure Copy_Up (Item : Element; Channel : in out Channel_State; High : out High_Spectrum) is
      type Weight_List is array (0 .. Low_Bands - 1) of Complex;
      Near, Far : Weight_List;
      Length    : constant Positive := Item.Slots + 6;
      Low       : Low_Spectrum renames Channel.Low;

      function Conjugate (X : Complex) return Complex is (X.Re, -X.Im) with Inline;

      procedure Fit (B : Natural) is
         --  Correlations of the signal with itself one and two slots before.
         C01, C02, C12 : Complex;
         C11, C22      : Long_Float := 0.0;
         D             : Long_Float;
         A0, A1        : Complex;
      begin
         for S in 2 .. Length + 1 loop
            C01 := C01 + Low (S, B) * Conjugate (Low (S - 1, B));
            C02 := C02 + Low (S, B) * Conjugate (Low (S - 2, B));
            C12 := C12 + Low (S - 1, B) * Conjugate (Low (S - 2, B));
            C11 := C11 + Low (S - 1, B).Re ** 2 + Low (S - 1, B).Im ** 2;
            C22 := C22 + Low (S - 2, B).Re ** 2 + Low (S - 2, B).Im ** 2;
         end loop;
         D := C22 * C11 - (C12.Re ** 2 + C12.Im ** 2) / 1.000001;
         if D > 0.0 then
            A1 := (1.0 / D) * (C01 * C12 - C11 * C02);
         end if;
         if C11 > 0.0 then
            A0 := (-1.0 / C11) * (C01 + A1 * Conjugate (C12));
         end if;
         if A0.Re ** 2 + A0.Im ** 2 >= 16.0 or else A1.Re ** 2 + A1.Im ** 2 >= 16.0 then
            A0 := (0.0, 0.0);
            A1 := (0.0, 0.0);
         end if;
         Near (B) := A0;
         Far (B) := A1;
      end Fit;

      type Strength_List is array (0 .. 3) of Long_Float;
      Strengths : constant Strength_List := [0.0, 0.75, 0.9, 0.98];
      Target    : Band_Border := Item.Bands_Now.First;
   begin
      High := [others => [others => <>]];
      for B in 0 .. Integer'Min (Item.Bands_Now.Lowest, Low_Bands) - 1 loop
         Fit (B);
      end loop;
      for K in 0 .. Item.Bands_Now.Floor_Count - 1 loop
         declare
            New_Value : Long_Float :=
              (if Channel.Filters (K) + Channel.Old_Filters (K) = 1 then 0.6 else Strengths (Channel.Filters (K)));
         begin
            New_Value := (if New_Value < Channel.Chirps (K) then 0.75 * New_Value + 0.25 * Channel.Chirps (K)
                          else 0.90625 * New_Value + 0.09375 * Channel.Chirps (K));
            Channel.Chirps (K) := (if New_Value < 0.015625 then 0.0 else New_Value);
         end;
      end loop;
      for P in 1 .. Item.Bands_Now.Patches loop
         for X in 0 .. Item.Bands_Now.Patch_Size (P) - 1 loop
            declare
               B       : constant Natural := Item.Bands_Now.Patch_From (P) + X;
               Floor   : Natural := 0;
               W0, W1  : Complex;
            begin
               while Floor < Item.Bands_Now.Floor_Count - 1 and then Target >= Item.Bands_Now.Floors (Floor + 1) loop
                  Floor := Floor + 1;
               end loop;
               W0 := Channel.Chirps (Floor) * Near (B);
               W1 := Channel.Chirps (Floor) ** 2 * Far (B);
               for S in 2 * Channel.Times (0) + Lead .. 2 * Channel.Times (Channel.Envelopes) + Lead - 1 loop
                  High (S, Target) := Low (S, B) + W0 * Low (S - 1, B) + W1 * Low (S - 2, B);
               end loop;
            end;
            Target := Target + 1;
         end loop;
      end loop;
   end Copy_Up;

   --  Give the copies their levels, and add noise and tones.
   procedure Shape
     (Item : Element; C : Positive; Channel : in out Channel_State; High : High_Spectrum; Output : in out Spectrum)
   is
      First  : constant Band_Border := Item.Bands_Now.First;
      Last   : constant Integer := First + Item.Bands_Now.Width - 1;
      Wanted, Floors, Found       : Envelope_Values;
      Gains, Noise, Tones         : Envelope_Values := [others => [others => 0.0]];
      Toned  : array (1 .. Max_Envelopes) of Band_Flags := [others => [others => False]];

      --  Whether an envelope holds a sudden rise: no noise then, and no softened steps.
      function Rising (E : Positive) return Boolean is
        (E - 1 = Channel.Onset or else (E = 1 and then Channel.Rise_At_Start));

      procedure Measure (E : Positive) is
         From : constant Natural := 2 * Channel.Times (E - 1) + Lead;
         To   : constant Natural := 2 * Channel.Times (E) + Lead - 1;
         Sum  : Long_Float;
      begin
         for B in First .. Last loop
            Sum := 0.0;
            for S in From .. To loop
               Sum := Sum + High (S, B).Re ** 2 + High (S, B).Im ** 2;
            end loop;
            Found (E) (B) := Sum / Long_Float (To - From + 1);
         end loop;
      end Measure;

      --  Share the measured energy within each group, and spread a tone's mark over it.
      procedure Group (E : Positive) is
         From, To : Band_Border;
         Sum      : Long_Float;
      begin
         for K in 0 .. (if Channel.Fine (E) then Item.Bands_Now.Fine_Count else Item.Bands_Now.Coarse_Count) - 1 loop
            From := (if Channel.Fine (E) then Item.Bands_Now.Fine (K) else Item.Bands_Now.Coarse (K));
            To := (if Channel.Fine (E) then Item.Bands_Now.Fine (K + 1) else Item.Bands_Now.Coarse (K + 1));
            if not Item.Head.Each_Band then
               Sum := 0.0;
               for B in From .. To - 1 loop
                  Sum := Sum + Found (E) (B);
               end loop;
               for B in From .. To - 1 loop
                  Found (E) (B) := Sum / Long_Float (To - From);
               end loop;
            end if;
            if (for some B in From .. To - 1 => Tones (E) (B) > 0.0) then
               Toned (E) (From .. To - 1) := [others => True];
            end if;
         end loop;
      end Group;

      type Limit_List is array (0 .. 3) of Long_Float;
      Max_Gains : constant Limit_List := [0.70795, 1.0, 1.41254, 1.0E10];
      Tiny      : constant := 1.192_092_9E-7;

      procedure Find_Gains (E : Positive) is
         Noisy : constant Long_Float := (if Rising (E) then 0.0 else 1.0);
         From, To : Band_Border;
         Goal, Sum, Most, Boost, Base : Long_Float;
      begin
         for B in First .. Last loop
            Base := Wanted (E) (B) / (1.0 + Floors (E) (B));
            Noise (E) (B) := Sqrt (Base * Floors (E) (B));
            Tones (E) (B) := Tones (E) (B) * Sqrt (Base);
            Gains (E) (B) :=
              (if Toned (E) (B) then Sqrt (Base * Floors (E) (B) / (1.0 + Found (E) (B)))
               else Sqrt (Wanted (E) (B) / ((1.0 + Found (E) (B)) * (1.0 + Noisy * Floors (E) (B)))));
         end loop;
         for K in 0 .. Item.Bands_Now.Limit_Count - 1 loop
            From := Item.Bands_Now.Limits (K);
            To := Item.Bands_Now.Limits (K + 1);
            Goal := Tiny;
            Sum := Tiny;
            for B in From .. To - 1 loop
               Goal := Goal + Wanted (E) (B);
               Sum := Sum + Found (E) (B);
            end loop;
            Most := Long_Float'Min (100_000.0, Max_Gains (Item.Head.Limit_Gain) * Sqrt (Goal / Sum));
            Sum := Tiny;
            for B in From .. To - 1 loop
               if Gains (E) (B) > Most then
                  Noise (E) (B) := Noise (E) (B) * Most / Gains (E) (B);
                  Gains (E) (B) := Most;
               end if;
               Sum := Sum + Found (E) (B) * Gains (E) (B) ** 2 + Tones (E) (B) ** 2
                 + (if Tones (E) (B) = 0.0 then Noisy * Noise (E) (B) ** 2 else 0.0);
            end loop;
            Boost := Long_Float'Min (1.584893192, Sqrt (Goal / Sum));
            for B in From .. To - 1 loop
               Gains (E) (B) := Gains (E) (B) * Boost;
               Noise (E) (B) := Noise (E) (B) * Boost;
               Tones (E) (B) := Tones (E) (B) * Boost;
            end loop;
         end loop;
      end Find_Gains;

      type Weight_List is array (0 .. 4) of Long_Float;
      Weights : constant Weight_List :=
        [0.33333333333333, 0.30150283239582, 0.21816949906249, 0.11516383427084, 0.03183050093751];

      procedure Assemble (E : Positive) is
         Soft  : constant Boolean := not Item.Head.Sudden and then not Rising (E);
         Gain, Level : Long_Float;
         Place : Natural;
         Value : Complex;
      begin
         for S in 2 * Channel.Times (E - 1) .. 2 * Channel.Times (E) - 1 loop
            for B in First .. Last loop
               Gain := Gains (E) (B);
               Level := Noise (E) (B);
               if Soft then
                  Gain := Gain * Weights (0);
                  Level := Level * Weights (0);
                  for K in Past_Values'Range loop
                     Gain := Gain + Channel.Past_Gains (K) (B) * Weights (K);
                     Level := Level + Channel.Past_Noise (K) (B) * Weights (K);
                  end loop;
               end if;
               Value := Gain * High (S + Lead, B);
               if Tones (E) (B) > 0.0 then
                  --  A tone in the middle of the band turns by a quarter each slot.
                  case Channel.Tone_Phase is
                     when 0 => Value.Re := Value.Re + Tones (E) (B);
                     when 2 => Value.Re := Value.Re - Tones (E) (B);
                     when others =>
                        Value.Im := Value.Im
                          + (if (Channel.Tone_Phase = 1) = (B mod 2 = 0) then Tones (E) (B) else -Tones (E) (B));
                  end case;
               elsif not Rising (E) then
                  Place := (Channel.Noise_Place + B - First + 1) mod 512;
                  Value := Value + Level * Complex'(T.Noise (2 * Place), T.Noise (2 * Place + 1));
               end if;
               Output (S, B) := Value;
            end loop;
            Channel.Noise_Place := (Channel.Noise_Place + Item.Bands_Now.Width) mod 512;
            Channel.Tone_Phase := (Channel.Tone_Phase + 1) mod 4;
            Channel.Past_Gains (2 .. 4) := Channel.Past_Gains (1 .. 3);
            Channel.Past_Noise (2 .. 4) := Channel.Past_Noise (1 .. 3);
            Channel.Past_Gains (1) := Gains (E);
            Channel.Past_Noise (1) := Noise (E);
         end loop;
      end Assemble;
   begin
      Get_Targets (Item, C, Wanted, Floors);
      for E in 1 .. Channel.Envelopes loop
         for B in First .. Last loop
            --  A tone that is new starts with the rise.
            if Channel.Tones (B) and then (E - 1 >= Channel.Onset or else Channel.Old_Tones (B)) then
               Tones (E) (B) := 1.0;
            end if;
         end loop;
         Measure (E);
         Group (E);
         Find_Gains (E);
      end loop;
      if Item.Renewed then
         Channel.Past_Gains := [others => Gains (1)];
         Channel.Past_Noise := [others => Noise (1)];
      end if;
      for E in 1 .. Channel.Envelopes loop
         Assemble (E);
      end loop;
      Channel.Old_Tones := Channel.Tones;
   end Shape;

   --  The first band made now: without envelopes, nothing is.
   function Edge (Item : Element) return Band_Border is (if Item.Active then Item.Bands_Now.First else Low_Bands);

   --  Make the whole spectrum of a channel's frame.
   procedure Make_Spectrum (Item : in out Element; C : Positive; Coded : Coded_Samples; Output : out Spectrum) is
      Channel : Channel_State renames Item.Channels (C);
      Slots   : constant Positive := Item.Slots;
      Input   : Low_Slot;
      Re, Im  : Low_Slot;
      Old     : constant Natural := Channel.Tail_Slots;
      First   : constant Band_Border := Edge (Item);
      High    : High_Spectrum;
      Upper   : Spectrum;
      Ending  : Natural;
   begin
      --  Eight slots of the frame before, then this one.
      for S in 0 .. 7 loop
         for B in 0 .. Low_Bands - 1 loop
            Channel.Low (S, B) := Channel.Low (Slots + S, B);
         end loop;
      end loop;
      for S in 0 .. Slots - 1 loop
         for K in Input'Range loop
            Input (K) := Full_Scale * Coded (32 * S + K);
         end loop;
         Split (Channel.Splitting, Input, Re, Im);
         for B in 0 .. Low_Bands - 1 loop
            Channel.Low (S + 8, B) := (if B < First then (Re (B), Im (B)) else (0.0, 0.0));
         end loop;
      end loop;

      Output := [others => [others => <>]];
      Ending := Slots;
      if Item.Active then
         Copy_Up (Item, Channel, High);
         Shape (Item, C, Channel, High, Upper);
         Ending := Integer'Max (Slots, 2 * Channel.Times (Channel.Envelopes));
      end if;

      --  The last envelope of the frame before may reach into this one, with the layout of then.
      for S in 0 .. Old - 1 loop
         for B in 0 .. Integer'Min (Item.Old_First, Low_Bands) - 1 loop
            Output (S, B) := Channel.Low (S + Lead, B);
         end loop;
         for B in Item.Old_First .. Integer'Min (Item.Old_First + Item.Old_Width, Bands) - 1 loop
            Output (S, B) := Channel.Tail (S, B);
         end loop;
      end loop;
      for S in Old .. Spectrum'Last (1) loop
         for B in 0 .. Integer'Min (First, Low_Bands) - 1 loop
            Output (S, B) := Channel.Low (S + Lead, B);
         end loop;
      end loop;
      if Item.Active then
         for S in Old .. Slots - 1 loop
            for B in First .. First + Item.Bands_Now.Width - 1 loop
               Output (S, B) := Upper (S, B);
            end loop;
         end loop;
      end if;
      Channel.Tail_Slots := Integer'Min (Ending - Slots, Look_Ahead);
      for S in 0 .. Channel.Tail_Slots - 1 loop
         for B in Band loop
            Channel.Tail (S, B) := Upper (Slots + S, B);
         end loop;
      end loop;
   end Make_Spectrum;

   procedure Begin_Frame (Item : in out Element) is
   begin
      if Item.Active and then not Item.Fresh then
         Repeat (Item);
      end if;
   end Begin_Frame;

   procedure End_Frame (Item : in out Element) is
   begin
      Item.Fresh := False;
      Item.Renewed := not Item.Active;
      Item.Old_First := Edge (Item);
      Item.Old_Width := (if Item.Active then Item.Bands_Now.Width else 0);
   end End_Frame;

   procedure Join_Slots
     (Item : Element; Joining : in out Joiner; Data : in out Spectrum; Samples : out Full_Samples)
   is
      Part : Slot_Samples;
   begin
      if Item.Halved then
         for S in 0 .. Item.Slots - 1 loop
            for B in Low_Bands .. Bands - 1 loop
               Data (S, B) := (0.0, 0.0);
            end loop;
         end loop;
      end if;
      Samples := [others => 0.0];
      for S in 0 .. Item.Slots - 1 loop
         Join (Joining, Data, S, Part);
         for K in Part'Range loop
            Samples (64 * S + K) := Part (K) / Full_Scale;
         end loop;
      end loop;
   end Join_Slots;

   procedure Process (Item : in out Element; Coded : Coded_Samples; Samples : out Full_Samples) is
      Data : Spectrum;
   begin
      Begin_Frame (Item);
      Make_Spectrum (Item, 1, Coded, Data);
      End_Frame (Item);
      Join_Slots (Item, Item.Channels (1).Joining, Data, Samples);
   end Process;

   procedure Process_Stereo (Item : in out Element; Coded : Coded_Samples; Left, Right : out Full_Samples) is
      Data, Other : Spectrum;
      Top         : Band_Border;
   begin
      Begin_Frame (Item);
      Make_Spectrum (Item, 1, Coded, Data);
      End_Frame (Item);
      Top := Item.Old_First + Item.Old_Width;
      if AAC_Parametric_Stereo.Active (Item.Stereo) then
         AAC_Parametric_Stereo.Apply (Item.Stereo, Item.Slots, Top, Data, Other);
      else
         Other := Data;
      end if;
      Join_Slots (Item, Item.Channels (1).Joining, Data, Left);
      Join_Slots (Item, Item.Channels (2).Joining, Other, Right);
   end Process_Stereo;

   procedure Process_Pair
     (Item : in out Element; Coded_Left, Coded_Right : Coded_Samples; Left, Right : out Full_Samples)
   is
      Data : Spectrum;
   begin
      Begin_Frame (Item);
      Make_Spectrum (Item, 1, Coded_Left, Data);
      Join_Slots (Item, Item.Channels (1).Joining, Data, Left);
      Make_Spectrum (Item, 2, Coded_Right, Data);
      Join_Slots (Item, Item.Channels (2).Joining, Data, Right);
      End_Frame (Item);
   end Process_Pair;

end Audiolib.Internal.AAC_Band_Replication;
