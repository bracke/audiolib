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
      Item.Started := False;
      Item.Ended := False;
   end Reset;

   --  The rising half of the window at K, and the falling half at K + Half: they add up to one.
   function Rise (Item : Stretcher; K : Natural) return Long_Float is
     (0.5 - 0.5 * Cos (2.0 * Ada.Numerics.Pi * Long_Float (K) / Long_Float (Item.Window)));

   --  The sum of the channels at frame K of the input.
   function Mixed (Item : Stretcher; K : Natural) return Long_Float is
      Sum : Long_Float := 0.0;
   begin
      for C in 1 .. Item.Count loop
         Sum := Sum + Item.Input (C) (K);
      end loop;
      return Sum;
   end Mixed;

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
               --  Where the last frame would naturally go on, and the moved frame most like it.
               declare
                  Next  : constant Natural := Item.Previous + Item.Half;
                  Score : Long_Float := Long_Float'First;
                  Step  : constant := 4;
               begin
                  for Start in Integer'Max (0, Nominal - Item.Seek) .. Nominal + Item.Seek loop
                     declare
                        Sum, Energy : Long_Float := 0.0;
                        K : Natural := 0;
                        Here : Long_Float;
                     begin
                        while K < Item.Half loop
                           Here := Mixed (Item, Start + K);
                           Sum := Sum + Here * Mixed (Item, Next + K);
                           Energy := Energy + Here * Here;
                           K := K + Step;
                        end loop;
                        Here := Sum / Sqrt (Energy + 1.0E-9);
                        if Here > Score then
                           Score := Here;
                           Best := Start;
                        end if;
                     end;
                  end loop;
               end;
            end if;
            for C in 1 .. Item.Count loop
               for K in 0 .. Item.Half - 1 loop
                  Item.Ready (C).Append (Item.Tail (C) (K) + Rise (Item, K) * Item.Input (C) (Best + K));
                  Item.Tail (C).Replace_Element
                    (K, (1.0 - Rise (Item, K)) * Item.Input (C) (Best + Item.Half + K));
               end loop;
            end loop;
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
      elsif not Item.Ended and then Item.Ratio /= 1.0 and then Item.Started then
         for C in 1 .. Item.Count loop
            Item.Ready (C).Append_Vector (Item.Tail (C));
         end loop;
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
