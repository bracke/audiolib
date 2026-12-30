with Ada.Numerics.Long_Elementary_Functions;

package body Audiolib.Internal.Encoders.Hearing is

   use Ada.Numerics.Long_Elementary_Functions;

   function Bark (Frequency : Long_Float) return Long_Float is
     (13.0 * Arctan (0.00076 * Frequency) + 3.5 * Arctan ((Frequency / 7_500.0) ** 2));

   function Silence (Frequency : Long_Float; Lines : Positive; Full : Long_Float) return Long_Float is
      F     : constant Long_Float := Long_Float'Max (Frequency, 20.0) / 1_000.0;
      Level : constant Long_Float := 3.64 * F ** (-0.8) - 6.5 * Exp (-0.6 * (F - 3.3) ** 2) + 0.001 * F ** 4;
   begin
      return 10.0 ** ((Long_Float'Min (Level, 60.0) - 100.0) / 10.0) * (Full * Long_Float (Lines)) ** 2;
   end Silence;

   procedure Hide
     (Energy, Logs, Widths, Middles, Quiet : Real_Array;
      Allowed                              : out Real_Array;
      Flat                                 : out Flags)
   is
      Hidden : Long_Float := 0.0;
      Place  : Long_Float := 0.0;
      Next   : Long_Float;
   begin
      for B in Energy'Range loop
         declare
            Sum, Log_Sum, Count, Uneven, Tone : Long_Float := 0.0;
         begin
            --  Noise has a flat spectrum, a tone has peaks. Narrow bands are judged with their neighbours, each
            --  relative to its own mean, so that a slope does not count as a tone.
            for N in Integer'Max (B - 1, Energy'First) .. Integer'Min (B + 1, Energy'Last) loop
               if N = B or else Widths (B) < 16.0 then
                  Sum := Sum + Widths (N) * Log (Energy (N) / Widths (N) + 1.0E-20);
                  Log_Sum := Log_Sum + Logs (N);
                  Count := Count + Widths (N);
               end if;
            end loop;
            Uneven := (Sum - Log_Sum) / Count * 4.342_944_8;
            Tone := Long_Float'Max (0.0, Long_Float'Min (1.0, (Uneven - 5.5) / 9.0));
            Flat (B) := Uneven < 7.5 and then Middles (B) > 4_000.0;
            Allowed (B) := Energy (B) * 10.0 ** (-(6.0 + 14.0 * Tone) / 10.0);
         end;
      end loop;
      --  Sounds hide noise above them well, and below them a little.
      for B in Energy'Range loop
         Next := Bark (Middles (B));
         Hidden := Long_Float'Max (Allowed (B), Hidden * 10.0 ** (-1.5 * (Next - Place)));
         Allowed (B) := Hidden;
         Place := Next;
      end loop;
      for B in reverse Energy'Range loop
         Next := Bark (Middles (B));
         Hidden := Long_Float'Max (Allowed (B), Hidden * 10.0 ** (-3.0 * (Place - Next)));
         Place := Next;
         Allowed (B) := Long_Float'Max (Hidden, Quiet (B));
      end loop;
   end Hide;

   procedure Follow (Item : in out Listener; Part : Real_Array; Sudden : out Boolean) is
      Energy : Long_Float := 0.0;
   begin
      for X of Part loop
         Item.High := 0.5 * Item.High + 0.75 * (X - Item.Last);
         Item.Last := X;
         Energy := Energy + Item.High * Item.High;
      end loop;
      Sudden := Energy > 1.0E-6 and then Energy > 8.0 * Item.Level;
      Item.Level := (if Sudden then Energy else 0.7 * Item.Level + 0.3 * Energy);
   end Follow;

end Audiolib.Internal.Encoders.Hearing;
