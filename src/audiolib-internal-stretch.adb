with Ada.Numerics.Long_Elementary_Functions;
with Ada.Unchecked_Deallocation;
with Audiolib.Descriptions;

package body Audiolib.Internal.Stretch is

   use Ada.Numerics.Long_Elementary_Functions;

   procedure Free is new Ada.Unchecked_Deallocation (Channel_Samples, Channel_Access);

   overriding procedure Finalize (Item : in out Stretcher) is
   begin
      Free (Item.Input);
      Free (Item.Ready);
      Free (Item.Tail);
   end Finalize;

   function Channels (Item : Stretcher) return Channel_Count is (Item.Count);

   function Speed (Item : Stretcher) return Speed_Range is (Item.Ratio);

   procedure Configure (Item : in out Stretcher; Rate : Positive; Channels : Channel_Count;
                        Speed : Speed_Range; Preserve_Pitch : Boolean := True) is
   begin
      Item.Finalize;
      Item.Count := Channels;
      Item.Rate := Rate;
      Item.Ratio := Speed;
      Item.Preserve := Preserve_Pitch;
      Item.Window := Positive'Max (2, 2 * (Rate * 30 / 1_000 / 2));
      Item.Half := Item.Window / 2;
      Item.Seek := Rate / 100;
      Item.Input := new Channel_Samples (1 .. Channels);
      Item.Ready := new Channel_Samples (1 .. Channels);
      Item.Tail := new Channel_Samples (1 .. Channels);
      Item.Reset;
   end Configure;

   procedure Reset (Item : in out Stretcher) is
   begin
      if Item.Input /= null then
         for C in 1 .. Item.Count loop
            Item.Input (C).Clear;
            Item.Ready (C).Clear;
            Item.Tail (C).Clear;
            Item.Tail (C).Append (0.0, Ada.Containers.Count_Type (Item.Half));
         end loop;
      end if;
      Item.Place := 0.0;
      Item.Previous := 0;
      Item.Taken := 0;
      Item.Made := 0;
      Item.Started := False;
      Item.Ended := False;
   end Reset;

   --  The rising half of the window at K, and the falling half at K + Half: they add up to one.
   function Rise (Item : Stretcher; K : Natural) return Long_Float is
     (0.5 - 0.5 * Cos (2.0 * Ada.Numerics.Pi * Long_Float (K) / Long_Float (Item.Window)));

   --  The rate at which the first search for a moved frame is made.
   Search_Rate : constant := 12_000;

   type Plane is array (Natural range <>) of Long_Float;

   --  The frame starting within Seek of Nominal that is most like where the last frame would naturally go on. It is
   --  searched for at about Search_Rate first, then around the place found at the sound's own rate: the work for a
   --  second of sound grows with the rate, not with its square.
   function Best_Start (Item : Stretcher; Nominal : Natural) return Natural is
      Next  : constant Natural := Item.Previous + Item.Half;
      First : constant Natural := Integer'Max (0, Nominal - Item.Seek);
      Room  : constant Natural := Nominal + Item.Seek - First;  --  the starts to choose from, less one
      Every : constant Positive := Positive'Max (1, Item.Rate / Search_Rate);

      --  The sum of the channels from frame From of the input on, each value made of Merge frames.
      procedure Mix (From : Natural; Merge : Positive; Into : out Plane) is
         Sum : Long_Float;
      begin
         Into := [others => 0.0];
         for C in 1 .. Item.Count loop
            for K in Into'Range loop
               Sum := 0.0;
               for M in 0 .. Merge - 1 loop
                  Sum := Sum + Item.Input (C) (From + K * Merge + M);
               end loop;
               Into (K) := Into (K) + Sum;
            end loop;
         end loop;
      end Mix;

      --  How like Goal the values of Source from Start on are, judged by one value in Step.
      function Likeness (Source, Goal : Plane; Start : Natural; Step : Positive) return Long_Float is
         Sum, Energy : Long_Float := 0.0;
         K : Natural := 0;
      begin
         while K <= Goal'Last loop
            Sum := Sum + Source (Start + K) * Goal (K);
            Energy := Energy + Source (Start + K) * Source (Start + K);
            K := K + Step;
         end loop;
         return Sum / Sqrt (Energy + 1.0E-9);
      end Likeness;

      --  The best start of Low .. High.
      function Search (Source, Goal : Plane; Low, High : Natural; Step : Positive) return Natural is
         Score : Long_Float := Long_Float'First;
         Here  : Long_Float;
         Best  : Natural := Low;
      begin
         for Start in Low .. High loop
            Here := Likeness (Source, Goal, Start, Step);
            if Here > Score then
               Score := Here;
               Best := Start;
            end if;
         end loop;
         return Best;
      end Search;

      Source : Plane (0 .. (Room + Item.Half) / Every - 1);
      Goal   : Plane (0 .. Item.Half / Every - 1);
      Best   : Natural;
   begin
      Mix (First, Every, Source);
      Mix (Next, Every, Goal);
      Best := Search (Source, Goal, 0, Room / Every, 1) * Every;
      if Every > 1 then
         declare
            Low  : constant Natural := Integer'Max (0, Best - Every);
            High : constant Natural := Natural'Min (Room, Best + Every);
            Near : Plane (0 .. High - Low + Item.Half - 1);
            Full : Plane (0 .. Item.Half - 1);
         begin
            Mix (First + Low, 1, Near);
            Mix (Next, 1, Full);
            Best := Low + Search (Near, Full, 0, High - Low, 4);
         end;
      end if;
      return First + Best;
   end Best_Start;

   --  Make frames of output while the input holds a whole frame and the room to move it.
   procedure Process (Item : in out Stretcher) is
      Held : Natural;
   begin
      loop
         Held := Natural (Item.Input (1).Length);
         declare
            Nominal : constant Natural := Natural (Long_Float'Floor (Item.Place));
            Best    : Natural := Nominal;
         begin
            exit when Nominal + Item.Seek + Item.Window > Held;
            if Item.Started then
               Best := Best_Start (Item, Nominal);
            end if;
            for C in 1 .. Item.Count loop
               for K in 0 .. Item.Half - 1 loop
                  --  The very first frame has nothing to blend with and starts at its full level.
                  Item.Ready (C).Append
                    (Item.Tail (C) (K)
                     + (if Item.Started then Rise (Item, K) else 1.0) * Item.Input (C) (Best + K));
                  Item.Tail (C).Replace_Element
                    (K, (1.0 - Rise (Item, K)) * Item.Input (C) (Best + Item.Half + K));
               end loop;
            end loop;
            Item.Made := Item.Made + Frame_Count (Item.Half);
            Item.Previous := Best;
            Item.Started := True;
            Item.Place := Item.Place + Long_Float (Item.Half) * Item.Ratio;
            --  Drop the input no frame needs any more.
            declare
               Drop : constant Integer :=
                 Integer'Min (Item.Previous + Item.Half, Natural (Long_Float'Floor (Item.Place)) - Item.Seek);
            begin
               if Drop > 0 then
                  for C in 1 .. Item.Count loop
                     Item.Input (C).Delete_First (Ada.Containers.Count_Type (Drop));
                  end loop;
                  Item.Previous := Item.Previous - Drop;
                  Item.Place := Item.Place - Long_Float (Drop);
               end if;
            end;
         end;
      end loop;
   end Process;

   --  Linear interpolation across buffer boundaries for the variable-pitch mode.
   procedure Resample (Item : in out Stretcher; Final : Boolean) is
      Count : constant Natural := Natural (Item.Input (1).Length);
      Drop : Natural;
   begin
      while Item.Place < Long_Float (Count - Boolean'Pos (not Final)) loop
         declare
            I : constant Natural := Natural (Long_Float'Floor (Item.Place));
            J : constant Natural := Natural'Min (I + 1, Count - 1);
            Fraction : constant Long_Float := Item.Place - Long_Float (I);
         begin
            for C in 1 .. Item.Count loop
               Item.Ready (C).Append
                 ((1.0 - Fraction) * Item.Input (C) (I) + Fraction * Item.Input (C) (J));
            end loop;
            Item.Place := Item.Place + Item.Ratio;
         end;
      end loop;
      Drop := Natural'Min (Count, Natural (Long_Float'Floor (Item.Place)));
      for C in 1 .. Item.Count loop
         Item.Input (C).Delete_First (Ada.Containers.Count_Type (Drop));
      end loop;
      Item.Place := Item.Place - Long_Float (Drop);
   end Resample;

   procedure Push (Item : in out Stretcher; Input : Buffers.Buffer) is
   begin
      for C in 1 .. Item.Count loop
         for F in 0 .. Input.Frames - 1 loop
            if Item.Ratio = 1.0 then
               Item.Ready (C).Append (Buffers.Normalised_Sample (Input, C, F));
            else
               Item.Input (C).Append (Buffers.Normalised_Sample (Input, C, F));
            end if;
         end loop;
      end loop;
      Item.Taken := Item.Taken + Frame_Count (Input.Frames);
      if Item.Ratio /= 1.0 then
         if Item.Preserve then
            Process (Item);
         else
            Resample (Item, False);
         end if;
      end if;
   end Push;

   procedure Finish (Item : in out Stretcher) is
   begin
      if not Item.Ended and then not Item.Preserve and then Item.Ratio /= 1.0 then
         Resample (Item, True);
      elsif not Item.Ended and then Item.Ratio /= 1.0 and then Item.Taken > 0 then
         --  Silence behind the end gives the last frames their room; what it adds to the length is cut off again.
         for C in 1 .. Item.Count loop
            Item.Input (C).Append (0.0, Ada.Containers.Count_Type (Item.Seek + Item.Window));
         end loop;
         Process (Item);
         declare
            Want  : constant Frame_Count := Frame_Count (Long_Float (Item.Taken) / Item.Ratio);
            Extra : constant Frame_Count :=
              (if Item.Made > Want then Frame_Count'Min (Item.Made - Want, Frame_Count (Item.Ready (1).Length)) else 0);
         begin
            for C in 1 .. Item.Count loop
               Item.Ready (C).Delete_Last (Ada.Containers.Count_Type (Extra));
            end loop;
         end;
      end if;
      Item.Ended := True;
   end Finish;

   procedure Pull (Item : in out Stretcher; Output : in out Buffers.Buffer; Max_Frames : Positive) is
      Count  : constant Natural := Natural'Min (Max_Frames, Natural (Item.Ready (1).Length));
      Status : Status_Code;
   begin
      Output.Clear;
      if Count = 0 then
         return;
      end if;
      Output.Prepare (Item.Count, Count, Descriptions.Float_Samples, 0, Status);
      if Status /= Ok then
         return;
      end if;
      declare
         Plane : Buffers.Float_Samples (0 .. Count - 1);
      begin
         for C in 1 .. Item.Count loop
            for K in Plane'Range loop
               Plane (K) := Item.Ready (C) (K);
            end loop;
            Output.Put (C, 0, Plane);
            Item.Ready (C).Delete_First (Ada.Containers.Count_Type (Count));
         end loop;
      end;
      Output.Set_Frames (Count);
   end Pull;

end Audiolib.Internal.Stretch;
