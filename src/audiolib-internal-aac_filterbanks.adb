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

   --  The window and phases for fewer bands: every fourth tap for 16, and for 24 taps between the others.
   function Tap_Between (Place : Long_Float) return Long_Float is
      Before : constant Natural := Natural (Long_Float'Floor (Place));
   begin
      return Window (Before)
        + (if Before < 639 then (Place - Long_Float (Before)) * (Window (Before + 1) - Window (Before)) else 0.0);
   end Tap_Between;

   Window_16 : constant Real_Array (0 .. 159) := [for K in 0 .. 159 => Window (4 * K)];
   Window_24 : constant Real_Array (0 .. 239) := [for K in 0 .. 239 => Tap_Between (Long_Float (K) * 8.0 / 3.0)];

   type Phase_Table is array (Natural range <>, Natural range <>) of Complex;
   function Phases (Width : Positive) return Phase_Table is
     [for N in 0 .. 2 * Width - 1 => [for K in 0 .. Width - 1 =>
        (64.0 / Long_Float (Width))
        * Complex'(Cos (Pi / Long_Float (2 * Width) * (Long_Float (K) + 0.5)
                        * (2.0 * Long_Float (N) - Long_Float (Width) / 64.0)),
                   Sin (Pi / Long_Float (2 * Width) * (Long_Float (K) + 0.5)
                        * (2.0 * Long_Float (N) - Long_Float (Width) / 64.0)))]];
   Phases_16 : constant Phase_Table := Phases (16);
   Phases_24 : constant Phase_Table := Phases (24);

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

   procedure Split
     (Item : in out Splitter; Width : Split_Width; Samples : Real_Array; Re, Im : in out Low_Slot)
   is
      Folded : Slot_Samples := [others => 0.0];

      procedure Turn (Table : Phase_Table) is
      begin
         Re (0 .. Width - 1) := [others => 0.0];
         Im (0 .. Width - 1) := [others => 0.0];
         for N in Table'Range (1) loop
            for K in Table'Range (2) loop
               Re (K) := Re (K) + Folded (N) * Table (N, K).Re;
               Im (K) := Im (K) + Folded (N) * Table (N, K).Im;
            end loop;
         end loop;
      end Turn;
   begin
      if Width = 32 then
         Split (Item, Samples, Re, Im);
         return;
      end if;
      Item.Past (Width .. 10 * Width - 1) := Item.Past (0 .. 9 * Width - 1);
      for K in 0 .. Width - 1 loop
         Item.Past (Width - 1 - K) := Samples (Samples'First + K);
      end loop;
      for Part in 0 .. 4 loop
         for N in 0 .. 2 * Width - 1 loop
            Folded (N) := Folded (N)
              + Item.Past (2 * Width * Part + N)
              * (if Width = 16 then Window_16 (2 * Width * Part + N) else Window_24 (2 * Width * Part + N));
         end loop;
      end loop;
      Turn (if Width = 16 then Phases_16 else Phases_24);
   end Split;

   procedure Join (Item : in out Joiner; Data : Spectrum; Slot : Natural; Samples : out Slot_Samples) is
   begin
      Join (Item, Band_Row'[for K in Band_Row'Range => Data (Slot, K)], Samples);
   end Join;

   procedure Join (Item : in out Joiner; Row : Band_Row; Samples : out Slot_Samples) is
      Even, Odd : Slot_Samples := [others => 0.0];
   begin
      --  The phases of the 128 values are those of 64, but for signs: the second half runs backwards.
      for K in 0 .. Bands - 1 loop
         declare
            Value : Complex renames Row (K);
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
