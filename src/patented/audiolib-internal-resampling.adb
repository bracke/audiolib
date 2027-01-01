with Ada.Numerics.Long_Elementary_Functions;

package body Audiolib.Internal.Resampling is

   use Ada.Numerics.Long_Elementary_Functions;

   Pi : constant := Ada.Numerics.Pi;

   Weights : Real_Array (0 .. Reach * Steps + 1) := [others => 0.0];

   --  The modified Bessel function of order 0, for Kaiser's window.
   function Bessel (X : Long_Float) return Long_Float is
      Sum, Term : Long_Float := 1.0;
   begin
      for K in 1 .. 40 loop
         Term := Term * (0.5 * X / Long_Float (K)) ** 2;
         Sum := Sum + Term;
      end loop;
      return Sum;
   end Bessel;

   procedure Start (Item : out Converter; From, To : Positive) is
   begin
      Item := (From => From, To => To, others => <>);
      if To < From then
         Item.Cut := Long_Float (To) / Long_Float (From);
         Item.Side := Natural (Long_Float'Ceiling (Long_Float (Reach) / Item.Cut));
      end if;
      --  Silence before the sound.
      Item.Count := Item.Side;
      Item.First := -Long_Long_Integer (Item.Side);
   end Start;

   function Converted (Item : Converter; Count : Long_Long_Integer) return Long_Long_Integer is
     ((Count * Long_Long_Integer (Item.To) + Long_Long_Integer (Item.From) - 1) / Long_Long_Integer (Item.From));

   function Most_Output (Item : Converter; Count : Natural) return Natural is
     (Natural (Converted (Item, Long_Long_Integer (Count + 2 * Item.Side))) + 1);

   function Tail (Item : Converter) return Natural is (Item.Side + 1);

   procedure Convert (Item : in out Converter; Input : Real_Array; Output : in out Real_Array; Last : out Integer) is
      From  : constant Long_Long_Integer := Long_Long_Integer (Item.From);
      To    : constant Long_Long_Integer := Long_Long_Integer (Item.To);
      Taken : Natural := 0;
      Part  : Natural;
      Gone  : Natural;
   begin
      Last := Output'First - 1;
      while Taken < Input'Length loop
         Part := Natural'Min (Room - Item.Count, Input'Length - Taken);
         Item.Held (Item.Count .. Item.Count + Part - 1) :=
           Input (Input'First + Taken .. Input'First + Taken + Part - 1);
         Item.Count := Item.Count + Part;
         Taken := Taken + Part;
         loop
            declare
               Spot   : constant Long_Long_Integer := Item.Next * From / To;
               Off    : constant Long_Float := Long_Float ((Item.Next * From) mod To) / Long_Float (To);
               Middle : constant Long_Long_Integer := Spot - Item.First;
               Sum    : Long_Float := 0.0;
               Place  : Long_Float;
               Spread : Natural;
            begin
               exit when Middle + Long_Long_Integer (Item.Side) >= Long_Long_Integer (Item.Count);
               Last := Last + 1;
               if Item.From = Item.To then
                  Output (Last) := Item.Held (Natural (Middle));
               else
                  for K in 1 - Item.Side .. Item.Side loop
                     Place := abs (Long_Float (K) - Off) * Item.Cut * Long_Float (Steps);
                     if Place < Long_Float (Reach * Steps) then
                        Spread := Natural (Long_Float'Floor (Place));
                        Place := Place - Long_Float (Spread);
                        Sum := Sum + Item.Held (Natural (Middle) + K)
                          * (Weights (Spread) + Place * (Weights (Spread + 1) - Weights (Spread)));
                     end if;
                  end loop;
                  Output (Last) := Sum * Item.Cut;
               end if;
               Item.Next := Item.Next + 1;
            end;
         end loop;
         --  Forget what no new sample needs.
         Gone := Natural (Long_Long_Integer'Max
           (0, Long_Long_Integer'Min (Item.Next * From / To - Long_Long_Integer (Item.Side) - Item.First,
                                      Long_Long_Integer (Item.Count))));
         Item.Held (0 .. Item.Count - Gone - 1) := Item.Held (Gone .. Item.Count - 1);
         Item.Count := Item.Count - Gone;
         Item.First := Item.First + Long_Long_Integer (Gone);
      end loop;
   end Convert;

begin
   --  The quotient falls to a half a little below the edge, so that what folds back is weak.
   for K in 0 .. Reach * Steps loop
      declare
         Edge : constant := 0.95;
         X    : constant Long_Float := Pi * Edge * Long_Float (K) / Long_Float (Steps);
         Side : constant Long_Float := Long_Float (K) / Long_Float (Reach * Steps);
      begin
         Weights (K) := Edge * (if K = 0 then 1.0 else Sin (X) / X) * Bessel (9.0 * Sqrt (1.0 - Side * Side))
           / Bessel (9.0);
      end;
   end loop;
end Audiolib.Internal.Resampling;
