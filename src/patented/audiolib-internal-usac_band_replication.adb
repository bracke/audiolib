with Ada.Numerics.Long_Elementary_Functions;
with Audiolib.Internal.AAC_Extension_Tables;
with Audiolib.Internal.USAC_Envelope_Tables;

package body Audiolib.Internal.USAC_Band_Replication is

   use Ada.Numerics.Long_Elementary_Functions;
   use USAC_Bits;
   use USAC_Transposer;
   package T renames AAC_Extension_Tables;
   package P renames USAC_Envelope_Tables;

   -----------
   -- State --
   -----------

   --  The part of a header that a default can stand for.
   procedure Read_Header (Bits : in out USAC_Bits.Reader; Data : Byte_Array; Head : in out Header) is
      New_Head : Header :=
        (Coarse_Levels => Head.Coarse_Levels, Skipped => Head.Skipped, others => <>);
      First, Second : Boolean;
   begin
      New_Head.Start_Code := Get (Bits, Data, 4);
      New_Head.Stop_Code := Get (Bits, Data, 4);
      First := Flag (Bits, Data);
      Second := Flag (Bits, Data);
      if First then
         New_Head.Scale := Get (Bits, Data, 2);
         New_Head.Altered := Flag (Bits, Data);
         New_Head.Floor_Density := Get (Bits, Data, 2);
      end if;
      if Second then
         New_Head.Limit_Density := Get (Bits, Data, 2);
         New_Head.Limit_Gain := Get (Bits, Data, 2);
         New_Head.Each_Band := Flag (Bits, Data);
         New_Head.Sudden := Flag (Bits, Data);
      end if;
      Head := New_Head;
   end Read_Header;

   procedure Read_Setting (Bits : in out USAC_Bits.Reader; Data : Byte_Array; Item : out Setting) is
   begin
      Item := (others => <>);
      Item.Harmonic := Flag (Bits, Data);
      Item.Temporal := Flag (Bits, Data);
      Item.Predicted := Flag (Bits, Data);
      Read_Header (Bits, Data, Item.Default);
   end Read_Setting;

   procedure Start
     (Item  : in out Element;
      Rate  : Positive;
      Width : AAC_Filterbanks.Split_Width;
      Pair  : Boolean;
      Joint : Boolean;
      Using : Setting) is
   begin
      Item.Rate := Rate;
      Item.Width := Width;
      Item.Count := (if Pair then 2 else 1);
      Item.Joint := Joint;
      Item.Using := Using;
      Item.Per_Step := (if Width = 16 then 4 else 2);
      Item.Lag := 3 * Item.Per_Step;
      Item.Delayed := (if Using.Harmonic then Slots (Item) else 0);
      Reset (Item);
   end Start;

   procedure Reset (Item : in out Element) is
   begin
      Item.Known := False;
      Item.Active := False;
      Item.Fresh := False;
      Item.Renewed := True;
      Item.Coupled := False;
      Item.Head := (others => <>);
      Item.Flattened := False;
      Item.Mode := 0;
      Item.Extra := 0;
      Item.Bands_Now := (others => <>);
      Item.Stretched_Bands := (others => <>);
      Item.Old_First := 32;
      for Channel of Item.Channels loop
         Channel := (others => <>);
      end loop;
   end Reset;

   --  The first slot the transposer reads, and where it writes.
   function Source_Slot (Item : Element) return Natural is
     (Lead + Item.Lag + Item.Delayed - (if Item.Per_Step = 4 then 32 else 0));
   function Target_Slot (Item : Element) return Natural is (Lead + Item.Lag);

   --  Move the stretched bands back by a frame and add the next.
   procedure Transpose (Item : Element; Channel : in out Channel_State; First : Natural) is
      Offset : constant Positive := Target_Slot (Item);
   begin
      for S in 0 .. Offset - 1 loop
         Channel.High (S) := Channel.High (S + Slots (Item));
      end loop;
      USAC_Transposer.Apply (Channel.Transposer, Channel.Low, First, Channel.Pitch, Channel.High, Offset);
   end Transpose;

   --  The layout as it is limited when the bands are stretched.
   procedure Make_Stretched_Limits (Item : in out Element) is
      Edges   : Edge_List;
      Largest : Positive;
      Count   : Natural := 0;
      Bands   : Layout := Item.Bands_Now;
   begin
      Find_Edges (Bands, Item.Per_Step = 4, Edges, Largest);
      for K in 1 .. (if Item.Per_Step = 4 then 5 else 3) loop
         if Edges (K) /= 0 then
            Count := Count + 1;
         end if;
      end loop;
      Bands.Patches := Integer'Max (Count, 1);
      for K in 1 .. Bands.Patches loop
         Bands.Patch_Size (K) :=
           (if K = Bands.Patches then Bands.First + Bands.Width else Edges (K)) - Edges (K - 1);
      end loop;
      Make_Limits (Bands, Item.Head.Limit_Density);
      Item.Stretched_Bands := Bands;
   end Make_Stretched_Limits;

   -------------
   -- Reading --
   -------------

   --  Forget all of the frame before but its last envelope and floors.
   procedure Turn_Page (Channel : in out Channel_State) is
      Reach : constant Integer := Channel.Times (Channel.Envelopes) - Steps;
   begin
      Channel.Rise_At_Start :=
        not Channel.Predicted and then Channel.Envelopes > 0 and then Channel.Onset = Channel.Envelopes;
      Channel.Times (0) := Integer'Max (Reach, 0);
      Channel.Fine (0) := Channel.Fine (Channel.Envelopes);
      if not Channel.Predicted then
         for K in 0 .. Max_Steps - 1 loop
            Channel.Levels (0, K) := Channel.Levels (Channel.Envelopes, K);
         end loop;
      end if;
      for K in 0 .. Max_Floors - 1 loop
         Channel.Floors (0, K) := Channel.Floors (Channel.Floor_Sets, K);
      end loop;
      Channel.Old_Filters := Channel.Filters;
      Channel.Was_Predicted := Channel.Predicted;
      Channel.Last_Shape := (if Channel.Predicted then Channel.Shapes (Steps - 1) else Channel.Last_Shape);
      Channel.Held_Steps := Channel.Next_Steps;
      Channel.Held_From := Channel.Next_From;
      Channel.Next_Steps := 0;
      Channel.Next_From := 0;
   end Turn_Page;

   --  A damaged frame goes on with the last levels.
   procedure Repeat (Item : in out Element) is
   begin
      Item.Extra := 0;
      for C in 1 .. Item.Count loop
         declare
            Channel : Channel_State renames Item.Channels (C);
         begin
            Channel.Times (1) := Steps;
            Channel.Envelopes := 1;
            Channel.Floor_Sets := 1;
            Channel.Predicted := Channel.Was_Predicted;
            Channel.Fine (1) := Channel.Fine (0);
            Channel.Gammas := [others => 0];
            Channel.Onset := -1;
            Channel.Tones := Channel.Old_Tones;
            Channel.Filters := Channel.Old_Filters;
            Channel.Shapes := [others => Channel.Last_Shape];
            for K in 0 .. Max_Steps - 1 loop
               Channel.Levels (1, K) := Channel.Levels (0, K);
            end loop;
            for K in 0 .. Max_Floors - 1 loop
               Channel.Floors (1, K) := Channel.Floors (0, K);
            end loop;
         end;
      end loop;
   end Repeat;

   procedure Read
     (Item        : in out Element;
      Bits        : in out USAC_Bits.Reader;
      Data        : Byte_Array;
      Independent : Boolean;
      Valid       : out Boolean)
   is
      --  The next step of a code for differences.
      function Step (Code : T.Step_Code) return Integer is
         Longest : constant := T.Step_Length'Last;
         Ahead   : USAC_Bits.Reader := Bits;
         Seen    : constant Natural := Integer'Min (Longest, Left (Bits));
         Value   : constant Natural := Get (Ahead, Data, Seen) * 2 ** (Longest - Seen);
         Bound   : Natural := 0;
      begin
         for K in Code.Steps'Range loop
            Bound := Bound + 2 ** (Longest - Code.Lengths (K));
            if Value < Bound then
               Skip (Bits, Code.Lengths (K));
               return Code.Steps (K);
            end if;
         end loop;
         Valid := False;
         return 0;
      end Step;

      procedure Read_Heads is
         Head    : Header := Item.Head;
         Changed : Boolean;
         Whole   : Boolean := True;
      begin
         if not Independent then
            if not Flag (Bits, Data) then
               return;
            end if;
            Whole := Flag (Bits, Data);
         end if;
         Head.Coarse_Levels := Flag (Bits, Data);
         Head.Skipped := Get (Bits, Data, 4);
         Item.Flattened := Flag (Bits, Data);
         Item.Mode := (if Item.Using.Predicted then Get (Bits, Data, 2) else 0);
         if Item.Mode = 3 then
            Valid := False;
            return;
         end if;
         if Whole then
            if Flag (Bits, Data) then
               declare
                  Info : constant Header := Head;
               begin
                  Head := Item.Using.Default;
                  Head.Coarse_Levels := Info.Coarse_Levels;
                  Head.Skipped := Info.Skipped;
               end;
            else
               Read_Header (Bits, Data, Head);
            end if;
         elsif not Item.Known then
            Valid := False;
            return;
         end if;
         Changed := not Item.Known or else Head.Start_Code /= Item.Head.Start_Code
           or else Head.Stop_Code /= Item.Head.Stop_Code or else Head.Skipped /= Item.Head.Skipped
           or else Head.Scale /= Item.Head.Scale or else Head.Altered /= Item.Head.Altered
           or else Head.Floor_Density /= Item.Head.Floor_Density;
         if Changed then
            Make_Layout (Head, Item.Rate, (if Item.Width = 16 then Unified_Quadruple else Unified), Item.Bands_Now,
                         Valid);
            Valid := Valid and then Item.Bands_Now.First <= Low_Bands and then Item.Bands_Now.Width > 0;
            Item.Renewed := True;
         elsif Head.Limit_Density /= Item.Head.Limit_Density then
            Make_Limits (Item.Bands_Now, Head.Limit_Density);
         end if;
         Item.Head := Head;
         Item.Known := Valid;
         if Valid and then Item.Using.Harmonic then
            Make_Stretched_Limits (Item);
            if Changed then
               --  The transposer starts again, over the slots of the frames before.
               for Channel of Item.Channels (1 .. Item.Count) loop
                  USAC_Transposer.Set_Layout (Channel.Transposer, Item.Bands_Now, Slots (Item), Item.Width);
                  if Item.Per_Step = 2 then
                     Transpose (Item, Channel, Source_Slot (Item) - Slots (Item));
                  end if;
                  Transpose (Item, Channel, Source_Slot (Item));
               end loop;
            end if;
         end if;
      end Read_Heads;

      procedure Read_Harmonic (Channel : in out Channel_State) is
      begin
         Channel.Stretched := False;
         Channel.Pitch := 0;
         if Item.Using.Harmonic and then not Flag (Bits, Data) then
            Channel.Stretched := True;
            Skip (Bits, 1);
            if Flag (Bits, Data) then
               Channel.Pitch := Get (Bits, Data, 7);
            end if;
         end if;
      end Read_Harmonic;

      --  Read where the envelopes start and end.
      procedure Read_Grid (Channel : in out Channel_State) is
         Kind    : constant Natural := Get (Bits, Data, 2);
         Pointer : Natural := 0;
         Leading, Trailing : Natural := 0;
         Borders : array (Envelope_Index) of Integer := [others => 0];
         Count   : Positive;
      begin
         Channel.Predicted := False;
         Channel.Coarse_Levels := Item.Head.Coarse_Levels;
         if Kind = 0 then
            Count := 2 ** Get (Bits, Data, 2);
            if Count = 1 then
               Channel.Coarse_Levels := False;
            end if;
            for K in 1 .. Count loop
               Borders (K) := K * (Steps / Count);
            end loop;
            Channel.Fine (1) := Flag (Bits, Data);
            Channel.Fine (1 .. Count) := [others => Channel.Fine (1)];
         else
            --  The first, the last or both borders vary, and the others are counted from them.
            if Kind >= 2 then
               Borders (0) := Get (Bits, Data, 2);
            end if;
            declare
               Last : constant Integer := Steps + (if Kind in 1 | 3 then Get (Bits, Data, 2) else 0);
            begin
               if Kind >= 2 then
                  Leading := Get (Bits, Data, 2);
               end if;
               if Kind in 1 | 3 then
                  Trailing := Get (Bits, Data, 2);
               end if;
               Count := Leading + Trailing + 1;
               Borders (Count) := Last;
            end;
            for K in 1 .. Leading loop
               Borders (K) := Borders (K - 1) + 2 * Get (Bits, Data, 2) + 2;
            end loop;
            for K in reverse Count - Trailing .. Count - 1 loop
               Borders (K) := Borders (K + 1) - 2 * Get (Bits, Data, 2) - 2;
            end loop;
            Pointer := Get (Bits, Data, (case Count is when 1 => 1, when 2 | 3 => 2, when others => 3));
            for K in 1 .. Count loop
               Channel.Fine (if Kind = 1 then Count + 1 - K else K) := Flag (Bits, Data);
            end loop;
         end if;
         if Pointer > Count + 1 or else (for some K in 1 .. Count => Borders (K - 1) >= Borders (K))
           or else Borders (0) < 0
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

      --  The same for a predicted envelope, which is parted only where the noise changes.
      procedure Read_Predicted_Grid (Channel : in out Channel_State) is
         Border : constant Natural := Get (Bits, Data, 4);
         Extra  : constant Natural := (if Flag (Bits, Data) then Get (Bits, Data, 2) + 1 else 0);
      begin
         if Extra > 3 then
            Valid := False;       --  a reserved value
            return;
         end if;
         Item.Extra := Extra;
         Channel.Predicted := True;
         Channel.Fine (1 .. 2) := [others => False];
         Channel.Onset := -1;
         Channel.Envelopes := (if Border = 0 then 1 else 2);
         Channel.Floor_Sets := Channel.Envelopes;
         if Border /= 0 then
            Channel.Times (1) := Border;
            Channel.Floor_Time := Border;
         end if;
         Channel.Times (Channel.Envelopes) := Steps + Item.Extra;
      end Read_Predicted_Grid;

      procedure Read_Directions (Channel : in out Channel_State) is
      begin
         if not Channel.Predicted then
            for K in 1 .. Channel.Envelopes loop
               Channel.Level_In_Time (K) := (K > 1 or else not Independent) and then Flag (Bits, Data);
            end loop;
         end if;
         for K in 1 .. Channel.Floor_Sets loop
            Channel.Floor_In_Time (K) := (K > 1 or else not Independent) and then Flag (Bits, Data);
         end loop;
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
                    + Step_Size * Step (Level_Code (Balance, Channel.Coarse_Levels, True));
               elsif K = 0 then
                  Value := Step_Size * Get (Bits, Data, Width);
               else
                  Value := Value + Step_Size * Step (Level_Code (Balance, Channel.Coarse_Levels, False));
               end if;
               if Value not in Level then
                  Valid := False;
                  return;
               end if;
               Channel.Levels (E, K) := Value;
            end loop;
            Channel.Gammas (E) :=
              (if Item.Using.Temporal and then Flag (Bits, Data) then Get (Bits, Data, 2) else 0);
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
                    + Step_Size * Step ((if Balance then T.Noise_Balance_Time else T.Noise_Time));
               elsif K = 0 then
                  Value := Step_Size * Get (Bits, Data, 5);
               else
                  Value := Value + Step_Size * Step (Level_Code (Balance, True, False));
               end if;
               if Value not in Level then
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
         if not Flag (Bits, Data) then
            return;
         end if;
         for K in 0 .. Item.Bands_Now.Fine_Count - 1 loop
            Channel.Tones ((Item.Bands_Now.Fine (K) + Item.Bands_Now.Fine (K + 1)) / 2) := Flag (Bits, Data);
         end loop;
         if Channel.Predicted then
            Channel.Tone_Step := (if Flag (Bits, Data) then Get (Bits, Data, 5) else 31);
            Channel.Next_Steps := Item.Extra;
            Channel.Next_From :=
              (if Item.Extra = 0 or else Channel.Tone_Step not in Steps + 1 .. 30
                 or else Channel.Tone_Step = Steps + Item.Extra
               then 0
               else Channel.Tone_Step - Steps);
         end if;
      end Read_Tones;

      --  Which of the 128 shapes each step has.
      procedure Read_Shapes (Channel : in out Channel_State) is
         Division : constant Natural := Get (Bits, Data, 3);
         Place    : Natural := 0;
         Now      : Natural range 0 .. 127;

         procedure Fill (Count : Natural) is
         begin
            for K in Place .. Integer'Min (Place + Count, Steps) - 1 loop
               Channel.Shapes (K) := Now;
            end loop;
            Place := Place + Count;
         end Fill;
      begin
         Channel.Slow_Mean := not Flag (Bits, Data);
         if Division <= 3 then
            Now := (if not Independent and then Flag (Bits, Data) then Channel.Last_Shape else Get (Bits, Data, 7));
            for K in 1 .. Division loop
               Fill (Get (Bits, Data, (if Place >= 13 then 1 elsif Place >= 11 then 2 elsif Place >= 7 then 3 else 4))
                     + 1);
               Now := Get (Bits, Data, 7);
            end loop;
            Valid := Valid and then Place < Steps;
            Fill (Steps);
         else
            Now := Channel.Last_Shape;
            for K in 1 .. 2 ** (Division - 3) loop
               if (K = 1 and then Independent) or else Flag (Bits, Data) then
                  Now := Get (Bits, Data, 7);
               end if;
               Fill (2 ** (7 - Division));
            end loop;
         end if;
      end Read_Shapes;

      procedure Read_Single (Channel : in out Channel_State) is
      begin
         Read_Harmonic (Channel);
         if Item.Mode = 0 then
            Item.Extra := 0;
            Read_Grid (Channel);
         else
            Read_Predicted_Grid (Channel);
         end if;
         if Valid then
            Read_Directions (Channel);
            Read_Filters (Channel);
            if Item.Mode = 0 then
               Read_Levels (Channel, Balance => False);
            else
               Read_Shapes (Channel);
            end if;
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
         Item.Extra := 0;
         Item.Coupled := Flag (Bits, Data);
         Read_Harmonic (Left);
         if Item.Coupled then
            Right.Stretched := Left.Stretched;
            Right.Pitch := Left.Pitch;
         else
            Read_Harmonic (Right);
         end if;
         Read_Grid (Left);
         if not Valid then
            return;
         end if;
         if Item.Coupled then
            Right.Predicted := False;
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
   begin
      Valid := True;
      for C in 1 .. Item.Count loop
         Turn_Page (Item.Channels (C));
      end loop;
      Item.Fresh := True;
      Read_Heads;
      Valid := Valid and then Item.Known and then (Independent or else Item.Active);
      if Valid then
         if Item.Count = 1 then
            Read_Single (Item.Channels (1));
         else
            Read_Pair (Item.Channels (1), Item.Channels (2));
         end if;
         Valid := Valid and then not Bits.Overrun;
      end if;
      if Valid then
         Item.Active := True;
      elsif Item.Known and then Item.Active and then not Item.Renewed then
         Repeat (Item);
      else
         Item.Known := False;
         Item.Active := False;
      end if;
   end Read;

   ------------
   -- Making --
   ------------

   --  The energy a level stands for. No signal needs more than the cap.
   function Energy (Value : Integer; Coarse : Boolean) return Long_Float is
      Exponent : constant Long_Float := (if Coarse then Long_Float (Value) else Long_Float (Value) / 2.0) + 6.0;
   begin
      return (if Exponent > 66.0 then 1.0 else 2.0 ** Exponent);
   end Energy;

   --  The noise of a floor set in each band, as a part of the rest.
   procedure Get_Floors (Item : Element; C : Positive; Set : Natural; Noise : out Band_Values) is
      Coupled : constant Boolean := Item.Count = 2 and then Item.Coupled;
      Value   : Long_Float;
      Ratio   : Long_Float;
   begin
      Noise := [others => 0.0];
      for K in 0 .. Item.Bands_Now.Floor_Count - 1 loop
         if Coupled then
            Ratio := 2.0 ** (12 - Item.Channels (2).Floors (Set, K));
            Value := 2.0 * 2.0 ** (6 - Item.Channels (1).Floors (Set, K)) / (1.0 + Ratio)
              * (if C = 1 then 1.0 else Ratio);
         else
            Value := 2.0 ** (6 - Item.Channels (C).Floors (Set, K));
         end if;
         for B in Item.Bands_Now.Floors (K) .. Item.Bands_Now.Floors (K + 1) - 1 loop
            Noise (B) := Value;
         end loop;
      end loop;
   end Get_Floors;

   --  The energy wanted in each band of an envelope.
   procedure Get_Levels (Item : Element; C : Positive; E : Positive; Wanted : out Band_Values) is
      Channel : Channel_State renames Item.Channels (C);
      Fine    : constant Boolean := Channel.Fine (E);
      Coupled : constant Boolean := Item.Count = 2 and then Item.Coupled;
      Coarse  : constant Boolean := Channel.Coarse_Levels;
      Value   : Long_Float;
      Ratio   : Long_Float;
   begin
      Wanted := [others => 0.0];
      for K in 0 .. (if Fine then Item.Bands_Now.Fine_Count else Item.Bands_Now.Coarse_Count) - 1 loop
         if Coupled then
            Ratio := 2.0 ** (if Coarse then Long_Float (12 - Item.Channels (2).Levels (E, K))
                             else Long_Float (24 - Item.Channels (2).Levels (E, K)) / 2.0);
            Value := 2.0 * Energy (Item.Channels (1).Levels (E, K), Coarse) / (1.0 + Ratio)
              * (if C = 1 then 1.0 else Ratio);
         else
            Value := Energy (Channel.Levels (E, K), Coarse);
         end if;
         for B in (if Fine then Item.Bands_Now.Fine (K) else Item.Bands_Now.Coarse (K))
           .. (if Fine then Item.Bands_Now.Fine (K + 1) else Item.Bands_Now.Coarse (K + 1)) - 1
         loop
            Wanted (B) := Value;
         end loop;
      end loop;
   end Get_Levels;

   function Conjugate (X : Complex) return Complex is (X.Re, -X.Im) with Inline;
   function Power (X : Complex) return Long_Float is (X.Re ** 2 + X.Im ** 2) with Inline;

   type Slot_List is array (Natural range <>) of Complex;

   --  A predictor of two taps for a band. Signal starts two slots before what is predicted.
   procedure Fit (Signal : Slot_List; Near, Far : out Complex) is
      --  Correlations of the signal with itself one and two slots before.
      C01, C02, C12 : Complex;
      C11, C22      : Long_Float := 0.0;
      D             : Long_Float;
   begin
      Near := (0.0, 0.0);
      Far := (0.0, 0.0);
      for S in Signal'First + 2 .. Signal'Last loop
         C01 := C01 + Signal (S) * Conjugate (Signal (S - 1));
         C02 := C02 + Signal (S) * Conjugate (Signal (S - 2));
         C12 := C12 + Signal (S - 1) * Conjugate (Signal (S - 2));
         C11 := C11 + Power (Signal (S - 1));
         C22 := C22 + Power (Signal (S - 2));
      end loop;
      D := C22 * C11 - Power (C12) / 1.000001;
      if D > 1.0E-60 then
         Far := (1.0 / D) * (C01 * C12 - C11 * C02);
      end if;
      if C11 > 1.0E-60 then
         Near := (-1.0 / C11) * (C01 + Far * Conjugate (C12));
      end if;
      if Power (Near) >= 16.0 or else Power (Far) >= 16.0 then
         Near := (0.0, 0.0);
         Far := (0.0, 0.0);
      end if;
   end Fit;

   --  How strongly each floor's bands are made less tonal.
   procedure Update_Chirps (Item : Element; Channel : in out Channel_State) is
      type Strength_List is array (0 .. 3) of Long_Float;
      Strengths : constant Strength_List := [0.0, 0.75, 0.9, 0.98];
      New_Value : Long_Float;
   begin
      for K in 0 .. Item.Bands_Now.Floor_Count - 1 loop
         New_Value :=
           (if Channel.Filters (K) + Channel.Old_Filters (K) = 1 then 0.6 else Strengths (Channel.Filters (K)));
         New_Value := (if New_Value < Channel.Chirps (K) then 0.75 * New_Value + 0.25 * Channel.Chirps (K)
                       else 0.90625 * New_Value + 0.09375 * Channel.Chirps (K));
         Channel.Chirps (K) :=
           (if New_Value < 0.015625 then 0.0 else Long_Float'Min (New_Value, 0.99609375));
      end loop;
   end Update_Chirps;

   function Chirp_Of (Item : Element; Channel : Channel_State; B : Band) return Long_Float is
      Floor : Natural := 0;
   begin
      while Floor < Item.Bands_Now.Floor_Count - 1 and then B >= Item.Bands_Now.Floors (Floor + 1) loop
         Floor := Floor + 1;
      end loop;
      return Channel.Chirps (Floor);
   end Chirp_Of;

   --  The first and the last slot that new bands are made for.
   function First_Slot (Item : Element; Channel : Channel_State) return Natural is
     (Item.Per_Step * Channel.Times (0));
   function Last_Slot (Item : Element; Channel : Channel_State) return Integer is
     (Item.Per_Step * Channel.Times (Channel.Envelopes) - 1);

   type Weight_List is array (0 .. Low_Bands - 1) of Long_Float;

   --  Gains that take the slope out of the lower bands: the distance of a cubic through their levels from the mean.
   function Flattening (Item : Element; Channel : Channel_State) return Weight_List is
      Count  : constant Natural := Integer'Min (Item.Bands_Now.Lowest, Low_Bands);
      type Row is array (0 .. Low_Bands - 1) of Long_Float;
      Basis  : array (0 .. 3) of Row := [others => [others => 0.0]];
      Levels, Curve : Row := [others => 0.0];
      Sum    : Long_Float;
      Mean   : Long_Float := 0.0;
      Result : Weight_List := [others => 1.0];

      function Product (A, B : Row) return Long_Float is
         Total : Long_Float := 0.0;
      begin
         for K in 0 .. Count - 1 loop
            Total := Total + A (K) * B (K);
         end loop;
         return Total;
      end Product;
   begin
      if Count = 0 or else Last_Slot (Item, Channel) < First_Slot (Item, Channel) then
         return Result;
      end if;
      for B in 0 .. Count - 1 loop
         Sum := 0.0;
         for S in First_Slot (Item, Channel) .. Last_Slot (Item, Channel) loop
            Sum := Sum + Power (Channel.Low (Lead + S, B));
         end loop;
         Sum := Sum / Long_Float (Last_Slot (Item, Channel) - First_Slot (Item, Channel) + 1);
         Levels (B) := 10.0 * Log (Sum + 1.0, 10.0);
         Mean := Mean + Levels (B) / Long_Float (Count);
      end loop;
      for Degree in Basis'Range loop
         for B in 0 .. Count - 1 loop
            Basis (Degree) (B) :=
              (if Degree = 0 then 1.0
               else Basis (Degree - 1) (B) * (2.0 * Long_Float (B) / Long_Float (Count) - 1.0));
         end loop;
         for K in 0 .. Degree - 1 loop
            Sum := Product (Basis (Degree), Basis (K));
            for B in 0 .. Count - 1 loop
               Basis (Degree) (B) := Basis (Degree) (B) - Sum * Basis (K) (B);
            end loop;
         end loop;
         Sum := Product (Basis (Degree), Basis (Degree));
         exit when Sum < 1.0E-9;
         for B in 0 .. Count - 1 loop
            Basis (Degree) (B) := Basis (Degree) (B) / Sqrt (Sum);
         end loop;
         Sum := Product (Levels, Basis (Degree));
         for B in 0 .. Count - 1 loop
            Curve (B) := Curve (B) + Sum * Basis (Degree) (B);
         end loop;
      end loop;
      for B in 0 .. Count - 1 loop
         Result (B) := 10.0 ** ((Mean - Curve (B)) / 20.0);
      end loop;
      return Result;
   end Flattening;

   --  Make the upper bands, before they get their levels.
   procedure Fill_Up (Item : Element; Channel : in out Channel_State; Upper : in out Work_Buffer) is
      Length : constant Positive := Slots (Item) + Item.Lag;
      Column : Slot_List (0 .. Length + Lead - 1);
      From   : constant Natural := First_Slot (Item, Channel);
      To     : constant Integer := Last_Slot (Item, Channel);
      Near, Far : Complex;

      procedure Make_Band (Target : Band; Gain : Long_Float) is
         Chirp  : constant Long_Float := Chirp_Of (Item, Channel, Target);
         W0, W1 : Complex;
      begin
         if Chirp > 0.0 then
            Fit (Column, Near, Far);
            W0 := Gain * Chirp * Near;
            W1 := Gain * Chirp ** 2 * Far;
         end if;
         for S in From .. To loop
            Upper (S) (Target) := Gain * Column (S + Lead) + W0 * Column (S + Lead - 1) + W1 * Column (S + Lead - 2);
         end loop;
      end Make_Band;

      Target  : Band_Border := Item.Bands_Now.First;
      Weights : Weight_List := [others => 1.0];
   begin
      for S in From .. To loop
         Upper (S) := [others => (0.0, 0.0)];
      end loop;
      Update_Chirps (Item, Channel);
      if Channel.Stretched then
         for B in Item.Bands_Now.First .. Item.Bands_Now.First + Item.Bands_Now.Width - 1 loop
            for S in Column'Range loop
               Column (S) := Channel.High (S) (B);
            end loop;
            Make_Band (B, 1.0);
         end loop;
         return;
      end if;
      if Item.Flattened then
         Weights := Flattening (Item, Channel);
      end if;
      for K in 1 .. Item.Bands_Now.Patches loop
         for X in 0 .. Item.Bands_Now.Patch_Size (K) - 1 loop
            declare
               B : constant Natural := Item.Bands_Now.Patch_From (K) + X;
            begin
               if B < Low_Bands and then Target in Band then
                  for S in Column'Range loop
                     Column (S) := Channel.Low (S, B);
                  end loop;
                  Make_Band (Target, Weights (B));
               end if;
            end;
            Target := Target + 1;
         end loop;
      end loop;
   end Fill_Up;

   type Step_Values is array (0 .. Steps - 1) of Band_Values;

   --  Predict the energies of a frame's steps from the bands below.
   procedure Predict (Item : Element; Channel : in out Channel_State; First : Natural; Wanted : out Step_Values) is
      Group  : constant Positive := 8 / Item.Per_Step;
      Count  : constant Positive := (if Item.Mode = 1 then 8 else 6);
      Size   : constant Positive := (if Item.Mode = 1 then 8 else 12) / Item.Per_Step;
      Start  : constant Band_Border := Item.Bands_Now.First;
      Length : constant Positive :=
        (if Item.Mode = 1 then (if Channel.Slow_Mean then 16 else 4) else (if Channel.Slow_Mean then 12 else 3));
      Mean   : Energy_List;
      Sum    : Long_Float;
      Shape  : Natural;
      Set    : Natural;
      Place  : Integer;

      function Weight (K : Natural) return Long_Float is
        (if Item.Mode = 1 then (if Channel.Slow_Mean then P.Weights_1_Long (K) else P.Weights_1_Short (K))
         else (if Channel.Slow_Mean then P.Weights_2_Long (K) else P.Weights_2_Short (K)));
   begin
      Channel.Energies (0 .. Steps - 2) := Channel.Energies (Steps .. 2 * Steps - 2);
      for Step in 0 .. Steps - 1 loop
         for G in Energy_List'Range loop
            Place := Start - Group * (P.Low_Groups - G);
            Sum := 0.0;
            if Place >= 0 then
               for B in Place .. Place + Group - 1 loop
                  for S in Item.Per_Step * Step .. Item.Per_Step * Step + Item.Per_Step - 1 loop
                     Sum := Sum + Power (Channel.Low (Lead + S, B));
                  end loop;
               end loop;
               Sum := Sum / 8.0;
            end if;
            Channel.Energies (Steps - 1 + Step) (G) := 10.0 * Log (Long_Float'Max (Sum, 0.1), 10.0);
         end loop;
      end loop;
      if not Channel.Was_Predicted or else Item.Renewed then
         for K in 0 .. Steps - 2 + First loop
            Channel.Energies (K) := Channel.Energies (Steps - 1 + First);
         end loop;
      end if;
      Wanted := [others => [others => 0.0]];
      for Step in 0 .. Steps - 1 loop
         for G in Energy_List'Range loop
            Mean (G) := 0.0;
            for K in 0 .. Length - 1 loop
               Mean (G) := Mean (G) + Channel.Energies (Steps - 1 + Step - K) (G) * Weight (K);
            end loop;
         end loop;
         Shape := Channel.Shapes (Step);
         Set := (if Item.Mode = 1
                 then (if Shape < P.Second_Set_1 then 0 elsif Shape < P.Third_Set_1 then 1 else 2)
                 else (if Shape < P.Second_Set_2 then 0 elsif Shape < P.Third_Set_2 then 1 else 2));
         for K in 0 .. Count - 1 loop
            if Item.Mode = 1 then
               Sum := Long_Float (P.Bases_1 (Shape, K)) * P.Scales_1 (3);
               for G in Energy_List'Range loop
                  Sum := Sum + Long_Float (P.Slopes_1 (Set, G, K)) * P.Scales_1 (G) * Mean (G);
               end loop;
            else
               Sum := Long_Float (P.Bases_2 (Shape, K)) * P.Scales_2 (3);
               for G in Energy_List'Range loop
                  Sum := Sum + Long_Float (P.Slopes_2 (Set, G, K)) * P.Scales_2 (G) * Mean (G);
               end loop;
            end if;
            Sum := 10.0 ** (Sum / 10.0);
            for B in Start + K * Size .. (if K = Count - 1 then Band'Last
                                          else Integer'Min (Start + (K + 1) * Size - 1, Band'Last))
            loop
               Wanted (Step) (B) := Sum;
            end loop;
         end loop;
      end loop;
   end Predict;

   --  Give the bands their levels, and add noise and tones.
   procedure Shape (Item : Element; C : Positive; Channel : in out Channel_State; Upper : in out Work_Buffer) is
      Bands : constant Layout := (if Channel.Stretched then Item.Stretched_Bands else Item.Bands_Now);
      First : constant Band_Border := Bands.First;
      Last  : constant Band := First + Bands.Width - 1;
      Blank : Boolean := Item.Renewed;   --  the memory of the softened steps is still to be filled

      type Limit_List is array (0 .. 3) of Long_Float;
      Max_Gains : constant Limit_List := [0.70795, 1.0, 1.41254, 1.0E10];
      Tiny      : constant := 1.0E-12;
      type Mean_List is array (0 .. 4) of Long_Float;
      Weights   : constant Mean_List :=
        [0.33333333333333, 0.30150283239582, 0.21816949906249, 0.11516383427084, 0.03183050093751];

      --  Work on the slots From .. To. Marked are the bands with a tone.
      procedure Shape_Span
        (From, To : Natural;
         Fine     : Boolean;
         Rising   : Boolean;
         Gamma    : Natural;
         Wanted   : Band_Values;
         Floors   : Band_Values;
         Marked   : Band_Flags)
      is
         Found, Gains, Noise, Tones : Band_Values := [others => 0.0];
         Toned : Band_Flags := [others => False];
         Noisy : constant Long_Float := (if Rising then 0.0 else 1.0);
         Soft  : constant Boolean := not Item.Head.Sudden and then not Rising;
         Lower, Higher : Band_Border;
         Goal, Sum, Most, Boost, Base, Gain, Hiss : Long_Float;
         Place : Natural;
      begin
         for B in First .. Last loop
            Sum := 0.0;
            for S in From .. To loop
               Sum := Sum + Power (Upper (S) (B));
            end loop;
            Found (B) := Sum / Long_Float (To - From + 1);
         end loop;
         --  Share the measured energy within each group, and spread a tone's mark over it.
         for K in 0 .. (if Fine then Bands.Fine_Count else Bands.Coarse_Count) - 1 loop
            Lower := (if Fine then Bands.Fine (K) else Bands.Coarse (K));
            Higher := (if Fine then Bands.Fine (K + 1) else Bands.Coarse (K + 1));
            if not Item.Head.Each_Band then
               Sum := 0.0;
               for B in Lower .. Higher - 1 loop
                  Sum := Sum + Found (B);
               end loop;
               for B in Lower .. Higher - 1 loop
                  Found (B) := Sum / Long_Float (Higher - Lower);
               end loop;
            end if;
            if (for some B in Lower .. Higher - 1 => Marked (B)) then
               for B in Lower .. Higher - 1 loop
                  Toned (B) := True;
               end loop;
            end if;
         end loop;
         for B in First .. Last loop
            Base := Wanted (B) / (1.0 + Floors (B));
            Noise (B) := Sqrt (Base * Floors (B));
            Tones (B) := (if Marked (B) then Sqrt (Base) else 0.0);
            Gains (B) :=
              (if Toned (B) then Sqrt (Base * Floors (B) / (1.0 + Found (B)))
               else Sqrt (Wanted (B) / ((1.0 + Found (B)) * (1.0 + Noisy * Floors (B)))));
         end loop;
         for K in 0 .. Bands.Limit_Count - 1 loop
            Lower := Bands.Limits (K);
            Higher := Bands.Limits (K + 1);
            Goal := Tiny;
            Sum := Tiny;
            for B in Lower .. Higher - 1 loop
               Goal := Goal + Wanted (B);
               Sum := Sum + Found (B);
            end loop;
            Most := Long_Float'Min (100_000.0, Max_Gains (Item.Head.Limit_Gain) * Sqrt (Goal / Sum));
            Sum := Tiny;
            for B in Lower .. Higher - 1 loop
               if Gains (B) > Most then
                  Noise (B) := Noise (B) * Most / Gains (B);
                  Gains (B) := Most;
               end if;
               Sum := Sum + Found (B) * Gains (B) ** 2 + Tones (B) ** 2
                 + (if Tones (B) = 0.0 then Noisy * Noise (B) ** 2 else 0.0);
            end loop;
            Boost := Long_Float'Min (1.584893192, Sqrt (Goal / Sum));
            for B in Lower .. Higher - 1 loop
               Gains (B) := Gains (B) * Boost;
               Noise (B) := Noise (B) * Boost;
               Tones (B) := Tones (B) * Boost;
            end loop;
         end loop;
         if Blank then
            Channel.Past_Gains := [others => Gains];
            Channel.Past_Noise := [others => Noise];
            Blank := False;
         end if;
         for S in From .. To loop
            for B in First .. Last loop
               Gain := Gains (B);
               Hiss := Noise (B);
               if Soft then
                  Gain := Gain * Weights (0);
                  Hiss := Hiss * Weights (0);
                  for K in Past_Values'Range loop
                     Gain := Gain + Channel.Past_Gains (K) (B) * Weights (K);
                     Hiss := Hiss + Channel.Past_Noise (K) (B) * Weights (K);
                  end loop;
               end if;
               Upper (S) (B) := Gain * Upper (S) (B);
               if Tones (B) = 0.0 and then not Rising then
                  Place := (Channel.Noise_Place + B - First + 1) mod 512;
                  Upper (S) (B) := Upper (S) (B) + Hiss * Complex'(T.Noise (2 * Place), T.Noise (2 * Place + 1));
               end if;
            end loop;
            Channel.Noise_Place := (Channel.Noise_Place + Bands.Width) mod 512;
            Channel.Past_Gains (2 .. 4) := Channel.Past_Gains (1 .. 3);
            Channel.Past_Noise (2 .. 4) := Channel.Past_Noise (1 .. 3);
            Channel.Past_Gains (1) := Gains;
            Channel.Past_Noise (1) := Noise;
         end loop;
         if Gamma > 0 then
            Follow : declare
               type Power_List is array (From .. To) of Long_Float;
               Low_Power, High_Power : Power_List := [others => 0.0];
               Low_Sum   : Long_Float := 1.0E-6;
               High_Sum  : Long_Float := 0.0;
               New_Sum   : Long_Float := 1.0E-6;
               Strength  : constant Long_Float := 2.0 ** (Gamma - 1);
            begin
               for S in From .. To loop
                  for B in 0 .. Integer'Min (First, Low_Bands) - 1 loop
                     Low_Power (S) := Low_Power (S) + Power (Channel.Low (Lead + S, B));
                  end loop;
                  for B in First .. Last loop
                     High_Power (S) := High_Power (S) + Power (Upper (S) (B));
                  end loop;
                  Low_Sum := Low_Sum + Low_Power (S);
                  High_Sum := High_Sum + High_Power (S);
               end loop;
               --  From here Low_Power holds the gains.
               for S in From .. To loop
                  Low_Power (S) := Long_Float'Max
                    (0.2, 1.0 + Strength * (Sqrt (Low_Power (S) * Long_Float (To - From + 1) / Low_Sum) - 1.0));
                  New_Sum := New_Sum + High_Power (S) * Low_Power (S) ** 2;
               end loop;
               for S in From .. To loop
                  for B in First .. Last loop
                     Upper (S) (B) := Low_Power (S) * Sqrt (High_Sum / New_Sum) * Upper (S) (B);
                  end loop;
               end loop;
            end Follow;
         end if;
         for S in From .. To loop
            for B in First .. Last loop
               if Tones (B) > 0.0 then
                  --  A tone in the middle of the band turns by a quarter each slot.
                  case Channel.Tone_Phase is
                     when 0 => Upper (S) (B).Re := Upper (S) (B).Re + Tones (B);
                     when 2 => Upper (S) (B).Re := Upper (S) (B).Re - Tones (B);
                     when others =>
                        Upper (S) (B).Im := Upper (S) (B).Im
                          + (if (Channel.Tone_Phase = 1) = (B mod 2 = 0) then Tones (B) else -Tones (B));
                  end case;
               end if;
            end loop;
            Channel.Tone_Phase := (Channel.Tone_Phase + 1) mod 4;
         end loop;
      end Shape_Span;

      Wanted, Floors : Band_Values;
      Marked : Band_Flags;
   begin
      if Item.Renewed then
         Channel.Noise_Place := 0;
      end if;
      if Channel.Predicted then
         declare
            Energies : Step_Values;
            Begin_At : constant Natural := (if Channel.Was_Predicted then 0 else Channel.Times (0));
         begin
            Predict (Item, Channel, Begin_At, Energies);
            for Step in Begin_At .. Steps - 1 loop
               --  The last floors of the frame before reach as far as its envelope did.
               Get_Floors (Item, C, (if Step < Channel.Times (0) then 0
                                     elsif Channel.Floor_Sets = 2 and then Step >= Channel.Floor_Time then 2
                                     else 1), Floors);
               for B in Band loop
                  Marked (B) :=
                    (if Step < Channel.Held_Steps
                     then Channel.Old_Tones (B) and then (Step >= Channel.Held_From or else Channel.Older_Tones (B))
                     else Channel.Tones (B) and then (Step >= Channel.Tone_Step or else Channel.Old_Tones (B)));
               end loop;
               Shape_Span
                 (Item.Per_Step * Step, Item.Per_Step * (Step + 1) - 1, False, False, 0, Energies (Step), Floors,
                  Marked);
            end loop;
         end;
      else
         for E in 1 .. Channel.Envelopes loop
            Get_Levels (Item, C, E, Wanted);
            Get_Floors (Item, C, (if Channel.Floor_Sets > 1 and then Channel.Times (E - 1) >= Channel.Floor_Time
                                  then 2 else 1), Floors);
            for B in Band loop
               --  A tone that is new starts with the rise.
               Marked (B) := Channel.Tones (B) and then (E - 1 >= Channel.Onset or else Channel.Old_Tones (B));
            end loop;
            Shape_Span
              (Item.Per_Step * Channel.Times (E - 1), Item.Per_Step * Channel.Times (E) - 1, Channel.Fine (E),
               E - 1 = Channel.Onset or else (E = 1 and then Channel.Rise_At_Start), Channel.Gammas (E), Wanted,
               Floors, Marked);
         end loop;
      end if;
      Channel.Older_Tones := Channel.Old_Tones;
      Channel.Old_Tones := Channel.Tones;
   end Shape;

   --  Move the coded bands back by a frame and add those of Coded.
   --  Make room for a frame of low bands.
   procedure Move_Low (Item : Element; Channel : in out Channel_State; Kept : Positive) is
   begin
      for S in 0 .. Kept - 1 loop
         for B in 0 .. Low_Bands - 1 loop
            Channel.Low (S, B) := Channel.Low (S + Slots (Item), B);
         end loop;
      end loop;
   end Move_Low;

   procedure Split_Frame (Item : Element; Channel : in out Channel_State; Coded : Real_Array) is
      Kept  : constant Positive := Lead + Item.Lag + Item.Delayed;
      Input : Real_Array (0 .. Item.Width - 1);
      Re, Im : Low_Slot := [others => 0.0];
   begin
      Move_Low (Item, Channel, Kept);
      for S in 0 .. Slots (Item) - 1 loop
         Input := Coded (Coded'First + Item.Width * S .. Coded'First + Item.Width * (S + 1) - 1);
         Split (Channel.Splitting, Item.Width, Input, Re, Im);
         for B in 0 .. Item.Width - 1 loop
            Channel.Low (Kept + S, B) := (Re (B), Im (B));
         end loop;
      end loop;
   end Split_Frame;

   --  Copy the low bands below Edge to a slot of the output.
   procedure Copy_Low (Item : Element; This : Channel_State; S : Natural; Edge : Integer; Row : in out Band_Row) is
   begin
      for B in 0 .. Integer'Min (Edge, Low_Bands) - 1 loop
         Row (B) := This.Low (Lead + S + (if Item.Joint and then B < 3 then 6 else 0), B);
      end loop;
   end Copy_Low;

   --  Make the output when the low bands are there.
   procedure Complete (Item : in out Element; Channel : Positive; Output : out Band_Rows) is
      This  : Channel_State renames Item.Channels (Channel);
      Upper : Work_Buffer := [others => [others => (0.0, 0.0)]];
      Edge  : Band_Border;
   begin
      if Item.Active then
         if Item.Using.Harmonic then
            Transpose (Item, This, Source_Slot (Item));
         end if;
         for S in This.Tail'Range loop
            Upper (S) := This.Tail (S);
         end loop;
         Fill_Up (Item, This, Upper);
         Shape (Item, Channel, This, Upper);
      end if;
      for S in Output'Range loop
         --  The last envelope of the frame before may reach into this one, with the layout of then.
         Edge := (if not Item.Active then Low_Bands
                  elsif S < First_Slot (Item, This) then Item.Old_First
                  else Item.Bands_Now.First);
         Output (S) := Upper (S);
         Copy_Low (Item, This, S, Edge, Output (S));
      end loop;
      for S in This.Tail'Range loop
         This.Tail (S) := Upper (Slots (Item) + S);
      end loop;
   end Complete;

   procedure Make
     (Item    : in out Element;
      Channel : Positive;
      Coded   : AAC_Filterbanks.Real_Array;
      Output  : out Band_Rows) is
   begin
      Split_Frame (Item, Item.Channels (Channel), Coded);
      Complete (Item, Channel, Output);
   end Make;

   procedure Make (Item : in out Element; Channel : Positive; Coded : Band_Rows; Output : out Band_Rows) is
      Kept : constant Positive := Lead + Item.Lag + Item.Delayed;
   begin
      Move_Low (Item, Item.Channels (Channel), Kept);
      for S in Coded'Range loop
         for B in 0 .. Low_Bands - 1 loop
            Item.Channels (Channel).Low (Kept + S, B) := Coded (S) (B);
         end loop;
      end loop;
      Complete (Item, Channel, Output);
   end Make;

   procedure Pass (Item : in out Element; Coded : AAC_Filterbanks.Real_Array; Output : out Band_Rows) is
   begin
      Split_Frame (Item, Item.Channels (2), Coded);
      for S in Output'Range loop
         Output (S) := [others => (0.0, 0.0)];
         Copy_Low (Item, Item.Channels (2), S, Low_Bands, Output (S));
      end loop;
   end Pass;

   procedure Finish (Item : in out Element) is
   begin
      Item.Fresh := False;
      Item.Renewed := not Item.Active;
      Item.Old_First := (if Item.Active then Item.Bands_Now.First else Low_Bands);
   end Finish;

end Audiolib.Internal.USAC_Band_Replication;
