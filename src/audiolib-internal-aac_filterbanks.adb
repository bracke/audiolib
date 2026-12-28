with Ada.Numerics.Long_Elementary_Functions;
with Audiolib.Internal.AAC_Extension_Tables;

package body Audiolib.Internal.AAC_Filterbanks is

   use Ada.Numerics;
   use Ada.Numerics.Long_Elementary_Functions;

   function Tap (K : Natural) return Long_Float is
     (if K <= 320 then AAC_Extension_Tables.Prototype (K)
      elsif K in 384 | 512 then -AAC_Extension_Tables.Prototype (640 - K)
      else AAC_Extension_Tables.Prototype (640 - K));

   Window       : constant Real_Array (0 .. 639) := [for K in 0 .. 639 => Tap (K)];
   Split_Window : constant Real_Array (0 .. Taps - 1) := [for K in 0 .. Taps - 1 => Window (2 * K)];

   type Split_Table is array (0 .. 63, 0 .. Low_Bands - 1) of Long_Float;
   Split_Re : constant Split_Table :=
     [for N in 0 .. 63 => [for K in 0 .. Low_Bands - 1 =>
        2.0 * Cos (Pi / 64.0 * (Long_Float (K) + 0.5) * (2.0 * Long_Float (N) - 0.5))]];
   Split_Im : constant Split_Table :=
     [for N in 0 .. 63 => [for K in 0 .. Low_Bands - 1 =>
        2.0 * Sin (Pi / 64.0 * (Long_Float (K) + 0.5) * (2.0 * Long_Float (N) - 0.5))]];

   type Join_Table is array (0 .. Bands - 1, 0 .. Bands - 1) of Long_Float;
   Join_Re : constant Join_Table :=
     [for K in 0 .. Bands - 1 => [for N in 0 .. Bands - 1 =>
        Cos (Pi / 64.0 * (Long_Float (K) + 0.5) * (Long_Float (N) + 0.5)) / 64.0]];
   Join_Im : constant Join_Table :=
     [for K in 0 .. Bands - 1 => [for N in 0 .. Bands - 1 =>
        Sin (Pi / 64.0 * (Long_Float (K) + 0.5) * (Long_Float (N) + 0.5)) / 64.0]];

   procedure Split (Item : in out Splitter; Samples : Low_Slot; Re, Im : out Low_Slot) is
      Folded : Slot_Samples := [others => 0.0];
   begin
      Item.Past (Low_Bands .. Taps - 1) := Item.Past (0 .. Taps - Low_Bands - 1);
      for K in Samples'Range loop
         Item.Past (Low_Bands - 1 - K) := Samples (K);
      end loop;
      for Part in 0 .. 4 loop
         for N in Folded'Range loop
            Folded (N) := Folded (N) + Item.Past (64 * Part + N) * Split_Window (64 * Part + N);
         end loop;
      end loop;
      Re := [others => 0.0];
      Im := [others => 0.0];
      for N in Folded'Range loop
         for K in Re'Range loop
            Re (K) := Re (K) + Folded (N) * Split_Re (N, K);
            Im (K) := Im (K) + Folded (N) * Split_Im (N, K);
         end loop;
      end loop;
   end Split;

   procedure Join (Item : in out Joiner; Data : Spectrum; Slot : Natural; Samples : out Slot_Samples) is
      Even, Odd : Slot_Samples := [others => 0.0];
   begin
      --  The phases of the 128 values are those of 64, but for signs: the second half runs backwards.
      for K in 0 .. Bands - 1 loop
         declare
            Value : Complex renames Data (Slot, K);
         begin
            if Value.Re /= 0.0 or else Value.Im /= 0.0 then
               for N in Even'Range loop
                  Even (N) := Even (N) + Value.Re * Join_Re (K, N);
                  Odd (N) := Odd (N) + Value.Im * Join_Im (K, N);
               end loop;
            end if;
         end;
      end loop;
      Item.Newest := (Item.Newest + 9) mod 10;
      for N in Even'Range loop
         Item.Blocks (Item.Newest) (N) := Odd (N) - Even (N);
         Item.Blocks (Item.Newest) (127 - N) := Odd (N) + Even (N);
      end loop;
      Samples := [others => 0.0];
      for Part in 0 .. 9 loop
         declare
            Block : Phase_Block renames Item.Blocks ((Item.Newest + Part) mod 10);
            From  : constant Natural := (if Part mod 2 = 0 then 0 else 64);
         begin
            for N in Samples'Range loop
               Samples (N) := Samples (N) + Block (From + N) * Window (64 * Part + N);
            end loop;
         end;
      end loop;
   end Join;

end Audiolib.Internal.AAC_Filterbanks;
