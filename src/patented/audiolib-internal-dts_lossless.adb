with Ada.Unchecked_Deallocation;
with Interfaces;
with Audiolib.Internal.DTS_Extension_Tables;
with Audiolib.Internal.MSB_Bits;

package body Audiolib.Internal.DTS_Lossless is

   package Tables renames Audiolib.Internal.DTS_Extension_Tables;

   use DTS_Fixed;
   use DTS_Speakers;
   use type Interfaces.Unsigned_16;
   use type Interfaces.Unsigned_32;
   use type Number;
   use type Wide;

   procedure Free is new Ada.Unchecked_Deallocation (State, State_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Numbers, Numbers_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Bytes_Access);

   function Image (Item : Problem) return String is
     (case Item is
         when No_Problem     => "no problem",
         when Waiting        => "the lossless data of a frame were not seen",
         when Truncated      => "the lossless data end within a frame",
         when Lost_Sync      => "the lossless data do not start with their synchronisation word",
         when Bad_Check      => "a checksum of the lossless data is wrong",
         when Reserved_Value => "a lossless header has a value that it cannot have",
         when Bad_Code       => "a lossless code is out of range",
         when Bad_Sizes      => "the sizes of the lossless segments do not fit",
         when No_Room        => "the lossless frame needs more memory than allowed",
         when Other_Version  => "the lossless data are of a later version",
         when Unusual_Layout => "lossless channels without loudspeakers of their own are not supported",
         when Unusual_Format => "lossless channel sets of different formats are not supported");

   overriding procedure Finalize (Item : in out Decoder) is
   begin
      if Item.Self /= null then
         Free (Item.Self.Samples);
         Free (Item.Self.Lows);
         Free (Item.Self.Joined);
         Free (Item.Self.Kept);
         Free (Item.Self);
      end if;
   end Finalize;

   procedure Prepare (Item : in out Decoder; Room : Byte_Count) is
   begin
      if Item.Self = null then
         Item.Self := new State;
      end if;
      Item.Self.Room := Room;
      Item.Self.Has_Heights := False;
      Item.Self.Frames := 0;
      Item.Self.Layout := (others => <>);
      Reset (Item);
   end Prepare;

   procedure Leave_Heights (Item : in out Decoder; Leave : Boolean) is
   begin
      Item.Self.Flat := Leave;
      Item.Self.Has_Heights := Item.Self.Has_Heights and then not Leave;
   end Leave_Heights;

   procedure Reset (Item : in out Decoder) is
   begin
      if Item.Self /= null then
         Item.Self.Kept_Bytes := 0;
         Item.Self.Kept_Delay := 0;
      end if;
   end Reset;

   type Height_List is array (Member range 0 .. 3) of Speaker;
   Height_Speakers : constant Height_List := [Left_Height, Right_Height, Left_High_Rear, Right_High_Rear];

   --  Where the first sample of a band of a channel stands.
   function Plane (Self : State; Channel : Natural; B : Band_Index) return Natural is
     ((2 * Channel + B) * (Self.Band_Frames + Past) + Past)
     with Inline;

   --  The same of member C of a set, after its pairs were put into order.
   function Plane (Self : State; Set : Channel_Set; C : Member; B : Band_Index) return Natural is
     (Plane (Self, Set.First + Set.Content (B).Places (C), B))
     with Inline;

   function Takes_Part (Set : Channel_Set) return Boolean is
     (not Set.Primary and then Set.Mixed and then Set.Hierarchic);

   --  The next set after K that was mixed into those before it, or 0.
   function Next_Mixed (Self : State; K : Positive) return Natural is
     (if Self.Sets (K).Hierarchic
      then (declare
               Second : constant Boolean := K + 1 <= Self.Set_Count and then Takes_Part (Self.Sets (K + 1));
               Third  : constant Boolean := K + 2 <= Self.Set_Count and then Takes_Part (Self.Sets (K + 2));
            begin
               (if Second then K + 1 elsif Third then K + 2 else 0))
      else 0);

   ---------------
   --  Parsing  --
   ---------------

   Stop : exception;

   --  Read the frame at the start of Data.
   procedure Parse_Frame (Self : in out State; Data : Byte_Array; Mapped : Boolean; Result : out Problem) is
      Reader : MSB_Bits.Reader;

      procedure Fail (Item : Problem) with No_Return is
      begin
         Result := Item;
         raise Stop;
      end Fail;

      function Get_Wide (Count : Natural) return Interfaces.Unsigned_32 is
         Value : Interfaces.Unsigned_32;
      begin
         MSB_Bits.Read (Reader, Data, Count, Value);
         return Value;
      end Get_Wide;

      function Get (Count : Natural) return Natural is (Natural (Get_Wide (Count))) with Pre => Count <= 30;
      function Flag return Boolean is (Get_Wide (1) = 1);

      --  A number up to Most, of any width.
      function Get_Up_To (Most : Natural; Count : Natural) return Natural is
         Value : constant Interfaces.Unsigned_32 := Get_Wide (Count);
      begin
         if Value > Interfaces.Unsigned_32 (Most) then
            Fail (Reserved_Value);
         end if;
         return Natural (Value);
      end Get_Up_To;

      --  The signed number that an unsigned one stands for: 0, -1, 1, -2 and so on.
      function Signed (Value : Interfaces.Unsigned_32) return Number is
        (if (Value and 1) = 0 then Number (Interfaces.Shift_Right (Value, 1))
         else -Number (Interfaces.Shift_Right (Value, 1)) - 1);

      function Get_Linear (Count : Natural) return Number is (Signed (Get_Wide (Count)));

      function Get_Rice (Count : Natural; Limit : Natural) return Number is
         High : Natural;
      begin
         MSB_Bits.Read_Unary (Reader, Data, Limit, High);
         return Signed (Interfaces.Shift_Left (Interfaces.Unsigned_32 (High), Count) or Get_Wide (Count));
      end Get_Rice;

      --  The bytes read so far, a part of one being one.
      function Reached return Byte_Offset is
        (MSB_Bits.Byte_Position (Reader) + (if MSB_Bits.Aligned (Reader) then 0 else 1));

      procedure Go_On_At (Place : Byte_Offset) is
      begin
         if Reached > Place or else Place > Data'Last + 1 then
            Fail (Bad_Sizes);
         end if;
         MSB_Bits.Start (Reader, Data, Place);
      end Go_On_At;

      procedure Check (From : Byte_Offset; Bytes : Natural) is
      begin
         if From + Byte_Offset (Bytes) - 1 > Data'Last then
            Fail (Truncated);
         elsif DTS_Assets.Check (Data (From .. From + Byte_Offset (Bytes) - 1)) /= 0 then
            Fail (Bad_Check);
         end if;
      end Check;

      --  Go over the check word that ends the bytes from Place on.
      procedure Check_Since (Place : Byte_Offset) is
         Final : constant Byte_Offset := Reached + 2;
      begin
         Check (Place, Natural (Final - Place));
         MSB_Bits.Start (Reader, Data, Final);
      end Check_Since;

      procedure Read_Common_Header is
         Bytes       : Natural;
         Segment_Log : Natural;
         Log         : Natural;
      begin
         if Get_Wide (32) /= 16#41A2_9547# then
            Fail (Lost_Sync);
         elsif Get (4) /= 0 then
            Fail (Other_Version);
         end if;
         Bytes := Get (8) + 1;
         if Bytes < 7 then
            Fail (Bad_Sizes);
         end if;
         Check (Data'First + 4, Bytes - 4);
         Self.Frame_Bytes := Get_Up_To (Buffer_Bytes - 1, Get (5) + 1) + 1;
         Self.Set_Count := 0;
         Log := Get (4) + 1;
         if Log > Max_Sets then
            Fail (Unusual_Layout);
         end if;
         Self.Set_Count := Log;
         Segment_Log := Get (4);
         Log := Get (4);
         if Segment_Log > 10 or else Log not in 1 .. 9 or else Segment_Log + Log > 16 then
            Fail (Reserved_Value);
         end if;
         Self.Segments := 2 ** Segment_Log;
         Self.Segment_Log := Log;
         Self.Segment := 2 ** Log;
         Self.Size_Bits := Get (5) + 1;
         Self.Checks := Get (2);
         Self.Split := Flag;
         Self.Mask_Bits := Get (5) + 1;
         Self.Fixed_Low := (if Self.Split then Get (4) else 0);
         Go_On_At (Data'First + Byte_Offset (Bytes));
         if Self.Band_Frames /= Self.Segments * Self.Segment then
            --  The planes have another length now.
            Self.Band_Frames := Self.Segments * Self.Segment;
            Self.Planes := 0;
         end if;
      end Read_Common_Header;

      --  A downmix coefficient's sign and its index in the table.
      procedure Get_Coefficient (Positive_One : out Boolean; Index : out Natural) is
         Code : constant Natural := Get (9);
      begin
         Positive_One := Code >= 256;
         Index := Code mod 256;
         if Index > Tables.Downmix'Last then
            Fail (Reserved_Value);
         end if;
      end Get_Coefficient;

      procedure Read_Mix (Set : in out Channel_Set; Kind : Natural) is
         --  The channels of a primary set's downmix: mono, stereo in two ways, 3.0, 2.1, 2.2 and 3.1.
         type Kind_Counts is array (0 .. 6) of Positive;
         Kinds  : constant Kind_Counts := [1, 2, 2, 3, 3, 4, 4];
         Plus   : Boolean;
         Index  : Natural;
         Undo   : Number := 0;
         Value  : Number;
      begin
         for M in 0 .. (if Set.Primary then Kinds (Kind) else Set.Before) - 1 loop
            if not Set.Primary then
               Get_Coefficient (Plus, Index);
               if Index < Tables.First_Inverse then
                  Fail (Reserved_Value);
               end if;
               Undo := Tables.Inverse_Downmix (Index - Tables.First_Inverse);
               Set.Scales (M) := (if Plus then 1 else -1) * Tables.Downmix (Index);
               Set.Unscales (M) := (if Plus then 1 else -1) * Undo;
            end if;
            for C in 0 .. Set.Count - 1 loop
               Get_Coefficient (Plus, Index);
               Value := Tables.Downmix (Index);
               if not Set.Primary then
                  Value := Product (Undo, Value, 16);
               end if;
               Set.Mix (M, C) := (if Plus then Value else -Value);
            end loop;
         end loop;
      end Read_Mix;

      procedure Read_Band_Header (Set : in out Channel_Set; B : Band_Index) is
         Item  : Band renames Set.Content (B);
         Width : Natural := 0;
         Value : Number;
      begin
         Item := (others => <>);
         Item.Paired := Flag;
         for C in Member loop
            Item.Order (C) := C;
         end loop;
         if Item.Paired and then Set.Count > 1 then
            while 2 ** Width < Set.Count loop
               Width := Width + 1;
            end loop;
            for C in 0 .. Set.Count - 1 loop
               Item.Order (C) := Get_Up_To (Set.Count - 1, Width);
            end loop;
            for K in 0 .. Set.Count / 2 - 1 loop
               if Flag then
                  Item.Pair_Factor (K) := Get_Linear (7);
               end if;
            end loop;
         end if;
         for C in 0 .. Set.Count - 1 loop
            Item.Adaptive (C) := Get (4);
            Item.Highest := Natural'Max (Item.Highest, Item.Adaptive (C));
         end loop;
         if Item.Highest > Self.Segment then
            Fail (Reserved_Value);
         end if;
         for C in 0 .. Set.Count - 1 loop
            if Item.Adaptive (C) = 0 then
               Item.Fixed (C) := Get (2);
            end if;
         end loop;
         for C in 0 .. Set.Count - 1 loop
            for K in 0 .. Item.Adaptive (C) - 1 loop
               Value := Get_Linear (8);
               if Value = -128 then
                  Fail (Reserved_Value);
               end if;
               Item.Reflections (C, K) :=
                 (if Value < 0 then -Tables.Reflections (Natural (-Value)) else Tables.Reflections (Natural (Value)));
            end loop;
         end loop;
         Item.Mixed := Set.Mixed and then (B = 0 or else Flag);
         if (if B = 0 then Self.Split else Flag) then
            Item.Low_Bytes := Get_Up_To (Self.Frame_Bytes, Self.Size_Bits);
            if Item.Low_Bytes > 0 and then Self.Checks > (if B = 0 then 1 else 2) then
               Item.Low_Bytes := Item.Low_Bytes + 2;
            end if;
            for C in 0 .. Set.Count - 1 loop
               Item.Low_Bits (C) := Get (4);
               if Item.Low_Bits (C) > 0 and then Item.Low_Bytes = 0 then
                  Fail (Reserved_Value);
               end if;
            end loop;
         end if;
         if (if B = 0 then Self.Split else Flag) then
            for C in 0 .. Set.Count - 1 loop
               Item.Adjust (C) := Get (4);
            end loop;
         end if;
      end Read_Band_Header;

      procedure Read_Set_Header (Index : Set_Index) is
         Set    : Channel_Set renames Self.Sets (Index);
         First  : Channel_Set renames Self.Sets (1);
         Start  : constant Byte_Offset := Reached;
         Before : constant Natural := Set.Before;
         From   : constant Natural := Set.First;
         Bytes  : Natural;
         Count  : Positive;
         Given  : Boolean;
         Kind   : Natural := 0;
         Names  : Speaker_Set;
         Mask   : Interfaces.Unsigned_32;
         Next   : Natural := 0;
      begin
         Bytes := Get (10) + 1;
         if Bytes < 5 then
            Fail (Bad_Sizes);
         end if;
         Check (Start, Bytes);
         Set := (others => <>);
         Set.Before := Before;
         Set.First := From;
         Count := Get (4) + 1;
         if Count > Max_Set_Size or else (Index = Heights and then Count /= 4) then
            Fail (Unusual_Layout);
         end if;
         Set.Count := Count;
         for C in reverse 0 .. Count - 1 loop
            Set.Whole (C) := Flag;
         end loop;
         Set.Sample_Bits := Get (5) + 1;
         Set.Stored_Bits := Get (5) + 1;
         if Set.Stored_Bits not in 16 | 20 | 24 then
            Fail (Unusual_Format);
         elsif Set.Sample_Bits > Set.Stored_Bits then
            Fail (Reserved_Value);
         end if;
         Set.Rate :=
           (case Get (4) is
               when 0      => 8_000,
               when 1      => 16_000,
               when 2      => 32_000,
               when 3      => 64_000,
               when 4      => 128_000,
               when 5      => 22_050,
               when 6      => 44_100,
               when 7      => 88_200,
               when 8      => 176_400,
               when 10     => 12_000,
               when 11     => 24_000,
               when 12     => 48_000,
               when 13     => 96_000,
               when 14     => 192_000,
               when others => 0);
         if Set.Rate = 0 or else Get (2) /= 0 or else Get (2) /= 0 then
            Fail (Unusual_Format);        --  higher rates, a changed rate, or a set that stands in for another
         end if;
         if Index = Heights then
            if Flag then
               Fail (Unusual_Layout);
            end if;
            for C in 0 .. 3 loop
               Set.Speakers (C) := Height_Speakers (C);
            end loop;
         elsif Mapped then
            Set.Primary := Flag;
            if Set.Primary /= (Index = 1) then
               Fail (Reserved_Value);
            end if;
            Given := Flag;
            Set.Mixed := Given and then Flag;
            if Given and then Set.Primary then
               Kind := Get_Up_To (6, 3);
            end if;
            Set.Hierarchic := Flag;
            if not Set.Hierarchic and then Self.Set_Count > 1 then
               Fail (Unusual_Layout);
            end if;
            if Given then
               Read_Mix (Set, Kind);
            end if;
            if not Flag then
               Fail (Unusual_Layout);
            end if;
            Mask := Get_Wide (Self.Mask_Bits);
            Names := Set_Of (Mask);
            if DTS_Speakers.Count (Names) /= Count then
               Fail (Reserved_Value);
            end if;
            for S in Speaker loop
               if Names (S) then
                  Set.Speakers (Next) := S;
                  exit when Next = Count - 1;
                  Next := Next + 1;
               end if;
            end loop;
         else
            --  A stereo rendering.
            if Count /= 2 or else Self.Set_Count /= 1 or else Flag then
               Fail (Unusual_Layout);
            end if;
            Set.Speakers := [0 => Left, 1 => Right, others => Left];
         end if;
         if Set.Rate > 96_000 then
            if Flag then
               Fail (Unusual_Format);
            end if;
            Set.Bands := 2;
            Set.Rate := Set.Rate / 2;
         end if;
         if Index /= 1
           and then (Set.Bands /= First.Bands or else Set.Rate /= First.Rate
                     or else Set.Stored_Bits /= First.Stored_Bits
                     or else (if Index = Heights then Set.Sample_Bits > First.Sample_Bits
                              else Set.Sample_Bits /= First.Sample_Bits))
         then
            Fail (Unusual_Format);
         end if;
         Set.Code_Bits := (if Set.Stored_Bits > 16 or else Self.Set_Count > 1 or else Set.Bands > 1 then 5 else 4);
         for B in 0 .. Set.Bands - 1 loop
            Read_Band_Header (Set, B);
         end loop;
         Go_On_At (Start + Byte_Offset (Bytes));
      end Read_Set_Header;

      --  Bring the coefficients of a set to the scale of the set after it, which was mixed in later.
      procedure Combine_Mixes (Set : in out Channel_Set; Later : Channel_Set) is
      begin
         for M in 0 .. Set.Before - 1 loop
            Set.Scales (M) := Product (Set.Scales (M), Later.Scales (M), 15);
            Set.Unscales (M) := Product (Set.Unscales (M), Later.Unscales (M), 16);
            for C in 0 .. Set.Count - 1 loop
               Set.Mix (M, C) :=
                 Product (Product (Set.Mix (M, C), Later.Unscales (M), 16), Later.Scales (Set.Before + C), 15);
            end loop;
         end loop;
      end Combine_Mixes;

      --  Have planes for Channels channels.
      procedure Provide (Channels : Positive) is
         Length  : constant Positive := 2 * Channels * (Self.Band_Frames + Past);
         Doubled : constant Positive := 2 * Channels * Self.Band_Frames;
      begin
         if Byte_Count (2 * Length + Doubled) * 4 > Self.Room then
            Fail (No_Room);
         end if;
         if Self.Samples = null or else Self.Samples'Length < Length then
            Free (Self.Samples);
            Free (Self.Lows);
            Self.Samples := new Numbers'(0 .. Length - 1 => 0);
            Self.Lows := new Numbers'(0 .. Length - 1 => 0);
         end if;
         if Self.Bands = 2 and then (Self.Joined = null or else Self.Joined'Length < Doubled) then
            Free (Self.Joined);
            Self.Joined := new Numbers'(0 .. Doubled - 1 => 0);
         end if;
         Self.Planes := Channels;
      end Provide;

      --  Segment Number of a band of a set, whose bytes end before Final.
      procedure Read_Segment (Set : in out Channel_Set; B : Band_Index; Number : Natural; Final : Byte_Offset) is
         Item   : Band renames Set.Content (B);
         K      : Natural;
         Place  : Natural;
         Part_B : Natural;
         Count  : Natural;
         Where  : Natural;
         Limit  : constant Natural := Natural (Final - MSB_Bits.Byte_Position (Reader)) * 8;
      begin
         if Number = 0 or else not Flag then
            Set.Common := Flag;
            for C in 0 .. (if Set.Common then 0 else Set.Count - 1) loop
               Set.Rice (C) := Flag;
               Set.Isolated (C) :=
                 (if not Set.Common and then Set.Rice (C) and then Flag then Get (Set.Code_Bits) + 1 else 0);
            end loop;
            for C in 0 .. (if Set.Common then 0 else Set.Count - 1) loop
               Set.Bits_A (C) := 0;
               Set.Count_A (C) := 0;
               if Number = 0 then
                  Set.Bits_A (C) := Get (Set.Code_Bits);
                  if not Set.Rice (C) and then Set.Bits_A (C) > 0 then
                     Set.Bits_A (C) := Set.Bits_A (C) + 1;
                  end if;
                  Set.Count_A (C) := (if Set.Common then Item.Highest else Item.Adaptive (C));
               end if;
               Set.Bits_B (C) := Get (Set.Code_Bits);
               if not Set.Rice (C) and then Set.Bits_B (C) > 0 then
                  Set.Bits_B (C) := Set.Bits_B (C) + 1;
               end if;
            end loop;
         end if;
         for C in 0 .. Set.Count - 1 loop
            K := (if Set.Common then 0 else C);
            Place := Plane (Self, Set.First + C, B) + Number * Self.Segment;
            Part_B := Place + Set.Count_A (K);
            if not Set.Rice (K) then
               for N in Place .. Part_B - 1 loop
                  Self.Samples (N) := Get_Linear (Set.Bits_A (K));
               end loop;
               for N in Part_B .. Place + Self.Segment - 1 loop
                  Self.Samples (N) := Get_Linear (Set.Bits_B (K));
               end loop;
            else
               for N in Place .. Part_B - 1 loop
                  Self.Samples (N) := Get_Rice (Set.Bits_A (K), Limit);
               end loop;
               if Set.Isolated (K) > 0 then
                  Self.Samples (Part_B .. Place + Self.Segment - 1) := [others => 0];
                  Count := Get (Self.Segment_Log);
                  for N in 1 .. Count loop
                     Where := Get (Self.Segment_Log);
                     if Part_B + Where > Place + Self.Segment - 1 then
                        Fail (Bad_Code);
                     end if;
                     Self.Samples (Part_B + Where) := -1;
                  end loop;
                  for N in Part_B .. Place + Self.Segment - 1 loop
                     Self.Samples (N) :=
                       (if Self.Samples (N) /= 0 then Get_Linear (Set.Isolated (K))
                        else Get_Rice (Set.Bits_B (K), Limit));
                  end loop;
               else
                  for N in Part_B .. Place + Self.Segment - 1 loop
                     Self.Samples (N) := Get_Rice (Set.Bits_B (K), Limit);
                  end loop;
               end if;
            end if;
            if MSB_Bits.Overrun (Reader) or else Reached > Final then
               Fail (Truncated);
            end if;
         end loop;
         if Number = 0 and then B = 1 then
            --  The samples of the lower band before the frame, as the band split needs them.
            declare
               Width : constant Positive := Get (5) + 1;
               Value : Interfaces.Integer_64;
            begin
               for C in 0 .. Set.Count - 1 loop
                  Place := Plane (Self, Set.First + C, 1) - Past;
                  Self.Samples (Place) := 0;
                  for N in Place + 1 .. Place + Past - 1 loop
                     MSB_Bits.Read_Signed (Reader, Data, Width, Value);
                     Self.Samples (N) := DTS_Fixed.Number (Value);
                  end loop;
               end loop;
            end;
         end if;
         if Item.Low_Bytes > 0 then
            Go_On_At (Final - Byte_Offset (Item.Low_Bytes));
            for C in 0 .. Set.Count - 1 loop
               if Item.Low_Bits (C) > 0 then
                  Place := Plane (Self, Set.First + C, B) + Number * Self.Segment;
                  for N in Place .. Place + Self.Segment - 1 loop
                     Self.Lows (N) := DTS_Fixed.Number (Get (Item.Low_Bits (C)));
                  end loop;
               end if;
            end loop;
         end if;
         if Reached > Final then
            Fail (Truncated);
         end if;
      end Read_Segment;

      --  Make a damaged segment silent.
      procedure Clear_Segment (Set : Channel_Set; B : Band_Index; Number : Natural) is
         Place : Natural;
      begin
         for C in 0 .. Set.Count - 1 loop
            Place := Plane (Self, Set.First + C, B) + Number * Self.Segment;
            Self.Samples (Place .. Place + Self.Segment - 1) := [others => 0];
            Self.Lows (Place .. Place + Self.Segment - 1) := [others => 0];
            if Number = 0 and then B = 1 then
               Self.Samples (Place - Past .. Place - 1) := [others => 0];
            end if;
         end loop;
         Self.Damaged := True;
      end Clear_Segment;

      procedure Read_Sets is
         Channels : Natural := 0;
         Total    : Natural := 0;
         Later    : Natural;
      begin
         Self.Bands := 1;
         for K in 1 .. Self.Set_Count loop
            Self.Sets (K).Before := Channels;
            Self.Sets (K).First := Total;
            Read_Set_Header (K);
            Self.Bands := Positive'Max (Self.Bands, Self.Sets (K).Bands);
            Total := Total + Self.Sets (K).Count;
            if Self.Sets (K).Hierarchic then
               Channels := Channels + Self.Sets (K).Count;
            end if;
         end loop;
         for K in reverse 2 .. Self.Set_Count loop
            if Takes_Part (Self.Sets (K)) then
               Later := Next_Mixed (Self, K);
               if Later > 0 then
                  Combine_Mixes (Self.Sets (K), Self.Sets (Later));
               end if;
            end if;
         end loop;
         Self.Sets (Heights).First := Total;
         if Total + 4 > Max_Channels then
            Fail (Unusual_Layout);
         end if;
      end Read_Sets;

      procedure Read_Segments is
         Entries : constant Natural := Self.Bands * Self.Segments * Self.Set_Count;
         Start   : Byte_Offset := Reached;
         Final   : Byte_Offset;
         Item    : Natural := 0;
      begin
         if Entries > Max_Segments then
            Fail (Reserved_Value);
         end if;
         for K in 0 .. Entries - 1 loop
            Self.Sizes (K) := Get_Up_To (Self.Frame_Bytes - 1, Self.Size_Bits) + 1;
         end loop;
         Check_Since (Start);
         Start := Reached;
         Provide (Self.Sets (Heights).First + 4);
         for B in 0 .. Self.Bands - 1 loop
            for Segment in 0 .. Self.Segments - 1 loop
               for K in 1 .. Self.Set_Count loop
                  Final := Start + Byte_Offset (Self.Sizes (Item));
                  if Final > Data'Last + 1 then
                     Fail (Bad_Sizes);
                  end if;
                  begin
                     MSB_Bits.Start (Reader, Data, Start);
                     Read_Segment (Self.Sets (K), B, Segment, Final);
                  exception
                     when Stop =>
                        Result := No_Problem;
                        Clear_Segment (Self.Sets (K), B, Segment);
                  end;
                  Start := Final;
                  Item := Item + 1;
               end loop;
            end loop;
         end loop;
         MSB_Bits.Start (Reader, Data, Start);
      end Read_Segments;

      --  The four height channels of DTS:X, a channel set of its own at the end of the frame, From being where their
      --  synchronisation word stands. No specification describes them.
      procedure Read_Heights (From : Byte_Offset) is
         Start : Byte_Offset;
         Final : Byte_Offset;
      begin
         if Self.Bands /= 1 or else From + 22 > Data'Last then
            Fail (Unusual_Format);
         end if;
         MSB_Bits.Start (Reader, Data, From + 22);
         Read_Set_Header (Heights);
         if (for some C in 0 .. 3 => not Self.Sets (Heights).Whole (C)) then
            Fail (Unusual_Format);
         end if;
         Start := Reached;
         for K in 0 .. Self.Segments - 1 loop
            Self.Sizes (K) := Get_Up_To (Self.Frame_Bytes - 1, Self.Size_Bits) + 1;
         end loop;
         Check_Since (Start);
         Start := Reached;
         for K in 0 .. Self.Segments - 1 loop
            Final := Start + Byte_Offset (Self.Sizes (K));
            if Final > Data'First + Byte_Offset (Self.Frame_Bytes) then
               Fail (Bad_Sizes);
            end if;
            Read_Segment (Self.Sets (Heights), 0, K, Final);
            MSB_Bits.Start (Reader, Data, Final);
            Start := Final;
         end loop;
         if Data'First + Byte_Offset (Self.Frame_Bytes) - Start > 5 then
            Fail (Bad_Sizes);
         end if;
         Self.Heights_Read := True;
      end Read_Heights;

      Tail : Byte_Offset;
   begin
      Result := No_Problem;
      Self.Damaged := False;
      Self.Heights_Read := False;
      if Data'Length < 8 then
         Result := Truncated;
         return;
      end if;
      MSB_Bits.Start (Reader, Data, Data'First);
      Read_Common_Header;
      Read_Sets;
      Read_Segments;
      if Data'Length < Byte_Offset (Self.Frame_Bytes) then
         Fail (Truncated);
      end if;
      Tail := Data'First + (Reached - Data'First + 3) / 4 * 4;
      if Tail + 4 <= Data'First + Byte_Offset (Self.Frame_Bytes) then
         MSB_Bits.Start (Reader, Data, Tail);
         if not Self.Flat and then Get_Wide (32) = 16#0200_0850# then
            Self.Has_Heights := True;
            begin
               Read_Heights (Tail);
            exception
               when Stop => Result := No_Problem;
            end;
            Self.Damaged := Self.Damaged or else not Self.Heights_Read;
         end if;
      end if;
   exception
      when Stop => null;
   end Parse_Frame;

   procedure Parse (Item : in out Decoder; Data : Byte_Array; Asset : DTS_Assets.Asset; Result : out Problem) is
      Self  : State renames Item.Self.all;
      First : constant Byte_Offset := Asset.Parts (DTS_Assets.Lossless).First;
      Bytes : constant Natural := Asset.Parts (DTS_Assets.Lossless).Bytes;
      Last  : constant Byte_Offset := First + Byte_Offset (Bytes) - 1;

      --  Keep the data from From on for the next frame.
      procedure Keep (From : Byte_Offset; Frames : Natural) is
         Count : constant Byte_Offset := Last - From + 1;
      begin
         if Count > Buffer_Bytes then
            Result := No_Room;
            return;
         end if;
         if Self.Kept = null then
            Self.Kept := new Byte_Array'(0 .. Buffer_Bytes - 1 => 0);
         end if;
         Self.Kept (0 .. Count - 1) := Data (From .. Last);
         Self.Kept_Bytes := Natural (Count);
         Self.Kept_Delay := Frames;
      end Keep;

      Start : Byte_Offset := First;
   begin
      if Self.Stream /= Asset.Stream then
         Reset (Item);
         Self.Stream := Asset.Stream;
         Self.Has_Heights := False;
      end if;

      if Self.Kept_Bytes > 0 then
         --  The encoder spread the data of large frames over the smaller ones around them.
         if Bytes > Buffer_Bytes - Self.Kept_Bytes then
            Reset (Item);
            Result := No_Room;
            return;
         end if;
         Self.Kept (Byte_Offset (Self.Kept_Bytes) .. Byte_Offset (Self.Kept_Bytes + Bytes) - 1) := Data (First .. Last);
         Self.Kept_Bytes := Self.Kept_Bytes + Bytes;
         if Self.Kept_Delay > 0 then
            Self.Kept_Delay := Self.Kept_Delay - 1;
            if Self.Kept_Delay > 0 then
               Result := Waiting;
               return;
            end if;
         end if;
         Parse_Frame (Self, Self.Kept (0 .. Byte_Offset (Self.Kept_Bytes) - 1), Asset.Mapped, Result);
         if Result /= No_Problem then
            Reset (Item);
         else
            declare
               Used : constant Byte_Offset := Byte_Offset (Self.Frame_Bytes);
               Left : constant Byte_Offset := Byte_Offset (Self.Kept_Bytes) - Used;
            begin
               Self.Kept (0 .. Left - 1) := Self.Kept (Used .. Used + Left - 1);
               Self.Kept_Bytes := Natural (Left);
            end;
         end if;
         return;
      end if;

      Parse_Frame (Self, Data (First .. Last), Asset.Mapped, Result);
      if Result = Lost_Sync and then Asset.Sync_Known and then Asset.Sync_Place < Bytes then
         --  The data start with the rest of a frame that was not seen.
         Start := First + Byte_Offset (Asset.Sync_Place);
         if Asset.Sync_Delay > 0 then
            Result := Waiting;
            Keep (Start, Asset.Sync_Delay);
            return;
         end if;
         Parse_Frame (Self, Data (Start .. Last), Asset.Mapped, Result);
      end if;
      if Result = No_Problem and then Start + Byte_Offset (Self.Frame_Bytes) <= Last then
         Keep (Start + Byte_Offset (Self.Frame_Bytes), 0);
      end if;
   end Parse;

   function Needs_Core (Item : Decoder) return Boolean is
     (for some K in 1 .. Item.Self.Set_Count =>
        (for some C in 0 .. Item.Self.Sets (K).Count - 1 => not Item.Self.Sets (K).Whole (C)));

   function Core_Rate (Item : Decoder) return Natural is (Item.Self.Sets (1).Rate);
   function Core_Frames (Item : Decoder) return Natural is (Item.Self.Band_Frames);

   -----------------
   --  Finishing  --
   -----------------

   --  Undo the prediction of the channels of a band and join its pairs (clauses 8.5.3 to 8.5.5).
   procedure Restore (Self : in out State; Index : Set_Index; B : Band_Index) is
      Set  : Channel_Set renames Self.Sets (Index);
      Item : Band renames Set.Content (B);
      type Coefficients is array (Natural range 0 .. Max_Order - 1) of Number;
      Direct : Coefficients := [others => 0];
      Place  : Natural;
      Low    : Number;
      High   : Number;
      Total  : Wide;
      Order  : Natural;
   begin
      for C in 0 .. Set.Count - 1 loop
         Place := Plane (Self, Set.First + C, B);
         Order := Item.Adaptive (C);
         if Order > 0 then
            for J in 0 .. Order - 1 loop
               for K in 0 .. (J + 1) / 2 - 1 loop
                  Low := Direct (K);
                  High := Direct (J - K - 1);
                  Direct (K) := Low + Product (Item.Reflections (C, J), High, 16);
                  Direct (J - K - 1) := High + Product (Item.Reflections (C, J), Low, 16);
               end loop;
               Direct (J) := Item.Reflections (C, J);
            end loop;
            for N in Place + Order .. Place + Self.Band_Frames - 1 loop
               Total := 0;
               for K in 1 .. Order loop
                  Total := Total + Wide (Self.Samples (N - K)) * Wide (Direct (K - 1));
               end loop;
               Self.Samples (N) := Limit (Wide (Self.Samples (N)) - Wide (Clip (Rounded (Total, 16))));
            end loop;
         else
            for Pass in 1 .. Item.Fixed (C) loop
               for N in Place + 1 .. Place + Self.Band_Frames - 1 loop
                  Self.Samples (N) := Limit (Wide (Self.Samples (N)) + Wide (Self.Samples (N - 1)));
               end loop;
            end loop;
         end if;
      end loop;
      for C in Member loop
         Item.Places (C) := C;
      end loop;
      if Item.Paired then
         for K in 0 .. Set.Count / 2 - 1 loop
            if Item.Pair_Factor (K) /= 0 then
               declare
                  From : constant Natural := Plane (Self, Set.First + 2 * K, B);
                  Into : constant Natural := Plane (Self, Set.First + 2 * K + 1, B);
               begin
                  for N in 0 .. Self.Band_Frames - 1 loop
                     Self.Samples (Into + N) :=
                       Limit (Wide (Self.Samples (Into + N))
                              + Rounded (Wide (Self.Samples (From + N)) * Wide (Item.Pair_Factor (K)), 3));
                  end loop;
               end;
            end if;
         end loop;
         for C in 0 .. Set.Count - 1 loop
            Item.Places (Item.Order (C)) := C;
         end loop;
      end if;
   end Restore;

   --  The bits by which the coded samples of a channel are shifted (clause 8.6.1).
   function Low_Width (Self : State; Item : Band; C : Member) return Natural is
     (if Self.Fixed_Low > 0 then Self.Fixed_Low
      elsif Item.Low_Bits (C) > 0 and then Item.Adjust (C) > 0 then Item.Low_Bits (C) + Item.Adjust (C) - 1
      else Item.Low_Bits (C) + Item.Adjust (C));

   procedure Add_Low_Bits (Self : in out State; Index : Set_Index; B : Band_Index) is
      Set   : Channel_Set renames Self.Sets (Index);
      Item  : Band renames Set.Content (B);
      Shift : Natural;
      Place : Natural;
      Low   : Natural;                              --  the low bits stand in the order of the channels
   begin
      for C in 0 .. Set.Count - 1 loop
         Shift := Low_Width (Self, Item, C);
         if Shift > 0 then
            Place := Plane (Self, Set, C, B);
            Low := Plane (Self, Set.First + C, B);
            for N in 0 .. Self.Band_Frames - 1 loop
               Self.Samples (Place + N) :=
                 Limit (Wide (Self.Samples (Place + N)) * 2 ** Shift
                        + (if Item.Low_Bits (C) > 0 then Wide (Self.Lows (Low + N)) * 2 ** Item.Adjust (C) else 0));
            end loop;
         end if;
      end loop;
   end Add_Low_Bits;

   procedure Finish
     (Item : in out Decoder; Core : DTS.Decoder; With_Core, Approximate : Boolean; Result : out Problem)
   is
      Self : State renames Item.Self.all;

      --  The channel of the core for a loudspeaker, or 0.
      function Core_Channel (Wanted : Speaker) return Natural is
         Stands_In : constant Speaker :=
           (case Wanted is
               when Left_Side  => Left_Surround,
               when Right_Side => Right_Surround,
               when others     => Wanted);
         Layout    : constant Channel_Layout := DTS.Layout (Core);
      begin
         for Search in 1 .. 2 loop
            for K in 1 .. Layout.Count loop
               if Layout.Speakers (K) = (if Search = 1 then Wanted else Stands_In) then
                  return K;
               end if;
            end loop;
         end loop;
         return 0;
      end Core_Channel;

      --  Add the core to the channels that are the difference from it (clause 8.6.2).
      procedure Add_Core (Set : Channel_Set; Later : Natural) is
         Shift  : Natural;
         From   : Natural;
         Place  : Natural;
         Value  : Number;
         Undo   : Number;
      begin
         if not With_Core or else DTS.Frames (Core) /= Self.Band_Frames then
            Result := Bad_Sizes;
            return;
         end if;
         for C in 0 .. Set.Count - 1 loop
            if not Set.Whole (C) then
               From := Core_Channel (Set.Speakers (C));
               if From = 0 then
                  Result := Bad_Sizes;
                  return;
               end if;
               Shift := 24 - Set.Sample_Bits + Low_Width (Self, Set.Content (0), C);
               if Shift > 31 then
                  --  Nothing of the core would be left: no encoder does that.
                  Result := Bad_Sizes;
                  return;
               end if;
               Place := Plane (Self, Set, C, 0);
               Undo := (if Later > 0 then Self.Sets (Later).Unscales (Set.Before + C) else 0);
               for N in 0 .. Self.Band_Frames - 1 loop
                  Value := DTS.Exact_Sample (Core, From, N);
                  if Later > 0 then
                     Value := Clip (Rounded (Wide (Product (Value, Undo, 16)), Shift));
                  else
                     Value := Number (Rounded (Wide (Value), Shift));
                  end if;
                  Self.Samples (Place + N) := Limit (Wide (Self.Samples (Place + N)) + Wide (Value));
               end loop;
            end if;
         end loop;
      end Add_Core;

      --  Take the channels of a set out of those of the sets before it.
      procedure Unmix (Set : Channel_Set; B : Band_Index) is
         Into, From : Natural;
         Row        : Natural := 0;
         First      : constant Integer := (if B = 1 then -Past else 0);
      begin
         for K in 1 .. Self.Set_Count loop
            exit when Row >= Set.Before;
            if Self.Sets (K).Hierarchic then
               for J in 0 .. Self.Sets (K).Count - 1 loop
                  Into := Plane (Self, Self.Sets (K), J, B);
                  for C in 0 .. Set.Count - 1 loop
                     if Set.Mix (Row, C) /= 0 then
                        From := Plane (Self, Set, C, B);
                        for N in 0 .. Self.Band_Frames - 1 loop
                           Self.Samples (Into + N) :=
                             Limit (Wide (Self.Samples (Into + N))
                                    - Wide (Product (Self.Samples (From + N), Set.Mix (Row, C), 15)));
                        end loop;
                        --  The samples before the frame are stored by channel, not in the order of the pairs.
                        for N in First .. -1 loop
                           declare
                              Old : Number renames Self.Samples (Plane (Self, Self.Sets (K).First + J, 1) + N);
                           begin
                              Old := Limit
                                (Wide (Old)
                                 - Wide (Product (Self.Samples (Plane (Self, Set.First + C, 1) + N),
                                                  Set.Mix (Row, C), 15)));
                           end;
                        end loop;
                     end if;
                  end loop;
                  Row := Row + 1;
               end loop;
            end if;
         end loop;
      end Unmix;

      --  Join the two frequency bands of a channel (clause 8.5.7). Its lower band needs the samples before the
      --  frame, which were stored with the upper one.
      procedure Join_Bands (Set : Channel_Set; C : Member) is
         Low   : constant Natural := Plane (Self, Set, C, 0);
         High  : constant Natural := Plane (Self, Set, C, 1);
         Old   : constant Natural := Plane (Self, Set.First + C, 1) - Past;
         Into  : constant Natural := 2 * (Set.First + C) * Self.Band_Frames;
         Earlier : constant Numbers := Self.Samples (Old .. Old + Past - 1);

         procedure Lift (Target, Source : Natural; Factor : Number; Bits : Positive) is
         begin
            for N in 0 .. Self.Band_Frames - 1 loop
               Self.Samples (Target + N) :=
                 Limit (Wide (Self.Samples (Target + N)) - Wide (Product (Self.Samples (Source + N), Factor, Bits)));
            end loop;
         end Lift;
      begin
         Self.Samples (Low - Past .. Low - 1) := Earlier;
         Lift (Low, High, Tables.Band_Steps (0), 22);
         Lift (High, Low, Tables.Band_Steps (1), 22);
         Lift (Low, High, Tables.Band_Steps (2), 22);
         Lift (High, Low, Tables.Band_Steps (3), 22);
         for K in 0 .. Past - 1 loop
            Lift (Low - K, High, Tables.Band_Steps (4 + K), 23);
            Lift (High, Low - K, Tables.Band_Steps (12 + K), 23);
            Lift (Low - K, High, Tables.Band_Steps (4 + K), 23);
         end loop;
         for N in 0 .. Self.Band_Frames - 1 loop
            Self.Joined (Into + 2 * N) := Self.Samples (High + N);
            Self.Joined (Into + 2 * N + 1) := Self.Samples (Low - Past + 1 + N);
         end loop;
      end Join_Bands;

      Names    : Speaker_Set := Nobody;
      Later    : Natural;
      Shift    : Natural;
      Replaced : constant Boolean := Approximate and then With_Core and then Self.Set_Count > 1;

      --  Give the samples of a channel their final scale and tell where they stand.
      procedure Put_Out (Set : Channel_Set; C : Member) is
         Place : constant Natural :=
           (if Self.Bands = 2 then 2 * (Set.First + C) * Self.Band_Frames else Plane (Self, Set, C, 0));
         Most  : constant Wide := 2 ** (Bits (Item) - 1);

         procedure Scale (Values : in out Numbers) is
         begin
            for Value of Values loop
               Value := Number (Wide'Max (-Most, Wide'Min (Most - 1, Wide (Value) * 2 ** Shift)));
            end loop;
         end Scale;
      begin
         if Self.Bands = 2 then
            Scale (Self.Joined (Place .. Place + Self.Frames - 1));
         else
            Scale (Self.Samples (Place .. Place + Self.Frames - 1));
         end if;
         Names (Set.Speakers (C)) := True;
         Self.Outputs (Set.Speakers (C)) := Place;
      end Put_Out;

      --  The heights are also within the loudspeakers below them, at 0.707.
      procedure Take_Out_Heights is
         type Four is array (Member range 0 .. 3) of Speaker;
         Below : constant Four := [Left, Right, Left_Rear, Right_Rear];
         Set   : Channel_Set renames Self.Sets (Heights);
         Fold  : constant := 23_170;
         From  : Natural;
         Up    : constant Natural := Shift;
         More  : constant Natural := Self.Sets (1).Sample_Bits - Set.Sample_Bits;
      begin
         Restore (Self, Heights, 0);
         if Self.Split then
            Add_Low_Bits (Self, Heights, 0);
         end if;
         --  At the resolution of the output, as the loudspeakers below may have fewer bits.
         for K in 1 .. Self.Set_Count loop
            for C in 0 .. Self.Sets (K).Count - 1 loop
               for H in Below'Range loop
                  if Self.Sets (K).Speakers (C) = Below (H) then
                     From := Plane (Self, Set, H, 0);
                     for N in 0 .. Self.Band_Frames - 1 loop
                        declare
                           Value : Number renames Self.Samples (Plane (Self, Self.Sets (K), C, 0) + N);
                           Above : constant Number := Limit (Wide (Self.Samples (From + N)) * 2 ** (More + Up));
                        begin
                           Value := Limit (Wide (Value) * 2 ** Up - Wide (Product (Above, Fold, 15)));
                        end;
                     end loop;
                  end if;
               end loop;
            end loop;
         end loop;
      end Take_Out_Heights;

      Lowered : Boolean := False;
   begin
      Result := No_Problem;
      Self.Frames := 0;
      Self.Outputs := [others => 0];
      Self.Silent := Nobody;
      if Replaced then
         --  The core alone, for those channels that it has; nothing can be taken out of it.
         Self.Split := False;
         Self.Fixed_Low := 0;
         for K in 1 .. Self.Set_Count loop
            for B in 0 .. Self.Bands - 1 loop
               for S in 0 .. Self.Segments - 1 loop
                  for C in 0 .. Self.Sets (K).Count - 1 loop
                     declare
                        Place : constant Natural := Plane (Self, Self.Sets (K).First + C, B) + S * Self.Segment;
                     begin
                        Self.Samples (Place - (if S = 0 then Past else 0) .. Place + Self.Segment - 1) :=
                          [others => 0];
                     end;
                  end loop;
               end loop;
               Self.Sets (K).Content (B).Low_Bits := [others => 0];
               Self.Sets (K).Content (B).Adjust := [others => 0];
            end loop;
            for C in 0 .. Self.Sets (K).Count - 1 loop
               if Core_Channel (Self.Sets (K).Speakers (C)) > 0 then
                  Self.Sets (K).Whole (C) := False;
               end if;
            end loop;
            if K > 1 then
               Self.Sets (K).Mixed := False;
            end if;
         end loop;
      end if;

      for K in 1 .. Self.Set_Count loop
         Restore (Self, K, 0);
         if (for some C in 0 .. Self.Sets (K).Count - 1 => not Self.Sets (K).Whole (C)) then
            Later := Next_Mixed (Self, K);
            Add_Core (Self.Sets (K), Later);
            if Result /= No_Problem then
               return;
            end if;
         end if;
         if Self.Split then
            Add_Low_Bits (Self, K, 0);
         end if;
         if Self.Bands = 2 then
            Restore (Self, K, 1);
            Add_Low_Bits (Self, K, 1);
         end if;
      end loop;
      for K in 2 .. Self.Set_Count loop
         if Takes_Part (Self.Sets (K)) then
            for B in 0 .. Self.Bands - 1 loop
               if Self.Sets (K).Content (B).Mixed then
                  Unmix (Self.Sets (K), B);
               end if;
            end loop;
         end if;
      end loop;

      Self.Frames := Self.Band_Frames * Self.Bands;
      Shift := Bits (Item) - Self.Sets (1).Sample_Bits;
      if Self.Bands = 2 then
         for K in 1 .. Self.Set_Count loop
            for C in 0 .. Self.Sets (K).Count - 1 loop
               Join_Bands (Self.Sets (K), C);
            end loop;
         end loop;
      end if;
      for K in 1 .. Self.Set_Count loop
         for C in 0 .. Self.Sets (K).Count - 1 loop
            Names (Self.Sets (K).Speakers (C)) := True;
         end loop;
      end loop;
      --  The height channels go with 7.1 channels only.
      if Self.Has_Heights and then Self.Bands = 1 and then Count (Names) = 8
        and then (for all S in Speaker =>
                    (if S in Left | Right | Centre | Low | Left_Rear | Right_Rear then Names (S)
                     elsif S not in Left_Surround | Right_Surround | Left_Side | Right_Side then not Names (S)))
      then
         if Self.Heights_Read and then not Replaced then
            Take_Out_Heights;
            Lowered := True;
         else
            for C in 0 .. 3 loop
               Self.Silent (Height_Speakers (C)) := True;
            end loop;
         end if;
         for C in 0 .. 3 loop
            Names (Height_Speakers (C)) := True;
         end loop;
      end if;
      declare
         Usual : constant Natural := Shift;
      begin
         for K in 1 .. Self.Set_Count loop
            for C in 0 .. Self.Sets (K).Count - 1 loop
               Shift :=
                 (if Lowered and then Self.Sets (K).Speakers (C) in Left | Right | Left_Rear | Right_Rear then 0
                  else Usual);
               Put_Out (Self.Sets (K), C);
            end loop;
         end loop;
         if Lowered then
            Shift := Usual + Self.Sets (1).Sample_Bits - Self.Sets (Heights).Sample_Bits;
            for C in 0 .. 3 loop
               Put_Out (Self.Sets (Heights), C);
            end loop;
         end if;
      end;
      Self.Layout := Layout_Of (Names);
   end Finish;

   function Damaged (Item : Decoder) return Boolean is (Item.Self.Damaged);
   function Layout (Item : Decoder) return DTS_Speakers.Channel_Layout is (Item.Self.Layout);
   function Sample_Rate (Item : Decoder) return Natural is (Item.Self.Sets (1).Rate * Item.Self.Bands);
   function Frames (Item : Decoder) return Natural is (Item.Self.Frames);
   function Bits (Item : Decoder) return Positive is (if Item.Self.Sets (1).Stored_Bits = 16 then 16 else 24);

   function Sample (Item : Decoder; Channel : Positive; Frame : Natural) return DTS_Fixed.Number is
     (declare
         S : constant Speaker := Item.Self.Layout.Speakers (Channel);
      begin
         (if Item.Self.Silent (S) then 0
          elsif Item.Self.Bands = 2 then Item.Self.Joined (Item.Self.Outputs (S) + Frame)
          else Item.Self.Samples (Item.Self.Outputs (S) + Frame)));

end Audiolib.Internal.DTS_Lossless;
