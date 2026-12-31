with Ada.Unchecked_Deallocation;

package body Audiolib.Internal.Sound_Sinks is

   procedure Free is new Ada.Unchecked_Deallocation (MDCT.Real_Array, Real_Access);

   procedure Open (Item : in out Sink; Channels : Channel_Index; Limit : Positive) is
   begin
      if Channels /= Item.Channels then
         Free (Item.Data);
         Item.Room := 0;
      end if;
      Item.Channels := Channels;
      Item.Limit := Limit;
      Item.Count := 0;
      Item.Skipped := 0;
   end Open;

   procedure Extend (Item : in out Sink; Count : Natural; Fits : out Boolean) is
   begin
      Fits := Count <= Item.Limit - Integer'Min (Item.Limit, Item.Count);
      if not Fits or else Count = 0 then
         return;
      end if;
      if Item.Count + Count > Item.Room then
         declare
            Room  : constant Positive := Integer'Max (Item.Count + Count, Integer'Min (Item.Limit, 2 * Item.Room));
            Wider : constant Real_Access := new MDCT.Real_Array (0 .. Item.Channels * Room - 1);
         begin
            for C in 0 .. Item.Channels - 1 loop
               if Item.Count > 0 then
                  Wider (C * Room .. C * Room + Item.Count - 1) :=
                    Item.Data (C * Item.Room .. C * Item.Room + Item.Count - 1);
               end if;
            end loop;
            Free (Item.Data);
            Item.Data := Wider;
            Item.Room := Room;
         end;
      end if;
      for C in 0 .. Item.Channels - 1 loop
         Item.Data (C * Item.Room + Item.Count .. C * Item.Room + Item.Count + Count - 1) := [others => 0.0];
      end loop;
      Item.Count := Item.Count + Count;
   end Extend;

   procedure Put (Item : in out Sink; Channel : Channel_Index; First : Natural; Samples : MDCT.Real_Array) is
      At_Place : constant Natural := (Channel - 1) * Item.Room + Item.Skipped + First;
   begin
      if Samples'Length > 0 then
         Item.Data (At_Place .. At_Place + Samples'Length - 1) := Samples;
      end if;
   end Put;

   procedure Drop_First (Item : in out Sink; Count : Natural) is
   begin
      Item.Skipped := Item.Skipped + Count;
   end Drop_First;

   procedure Drop_Last (Item : in out Sink; Count : Natural) is
   begin
      Item.Count := Item.Count - Count;
   end Drop_Last;

   procedure Drop_From (Item : in out Sink; First, Count : Natural) is
   begin
      if First = 0 then
         Drop_First (Item, Count);
      elsif Count > 0 then
         for C in 0 .. Item.Channels - 1 loop
            declare
               Start : constant Natural := C * Item.Room;
               Hole  : constant Natural := Start + Item.Skipped + First;
            begin
               Item.Data (Hole .. Start + Item.Count - Count - 1) :=
                 Item.Data (Hole + Count .. Start + Item.Count - 1);
            end;
         end loop;
         Drop_Last (Item, Count);
      end if;
   end Drop_From;

   procedure Get (Item : Sink; Channel : Channel_Index; First : Natural; Into : out MDCT.Real_Array) is
      At_Place : constant Natural := (Channel - 1) * Item.Room + Item.Skipped + First;
   begin
      if Into'Length > 0 then
         Into := Item.Data (At_Place .. At_Place + Into'Length - 1);
      end if;
   end Get;

   overriding procedure Finalize (Item : in out Sink) is
   begin
      Free (Item.Data);
   end Finalize;

end Audiolib.Internal.Sound_Sinks;
