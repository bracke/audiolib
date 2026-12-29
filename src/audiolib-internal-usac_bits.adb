package body Audiolib.Internal.USAC_Bits is

   use type Byte_Offset;

   procedure Start (Item : out Reader; Data : Byte_Array) is
   begin
      Item := (Position => 0, Limit => 8 * Data'Length, Overrun => False);
   end Start;

   function Get (Item : in out Reader; Data : Byte_Array; Count : Natural) return Natural is
      Result : Natural := 0;
      Need   : Natural := Count;
   begin
      if Count > Left (Item) then
         Item.Overrun := True;
         Item.Position := Item.Limit;
         return 0;
      end if;
      while Need > 0 loop
         declare
            Used  : constant Natural := Item.Position mod 8;
            Take  : constant Positive := Natural'Min (Need, 8 - Used);
            Value : constant Natural := Natural (Data (Data'First + Byte_Offset (Item.Position / 8)));
         begin
            Result := Result * 2 ** Take + Value / 2 ** (8 - Used - Take) mod 2 ** Take;
            Item.Position := Item.Position + Take;
            Need := Need - Take;
         end;
      end loop;
      return Result;
   end Get;

   function Escaped (Item : in out Reader; Data : Byte_Array; First, Second, Third : Natural) return Natural is
      Result : Natural := Get (Item, Data, First);
      Next   : Natural;
   begin
      if Result = 2 ** First - 1 then
         Next := Get (Item, Data, Second);
         Result := Result + Next;
         if Third > 0 and then Next = 2 ** Second - 1 then
            Result := Result + Get (Item, Data, Third);
         end if;
      end if;
      return Result;
   end Escaped;

   procedure Skip (Item : in out Reader; Count : Integer) is
   begin
      if Count > Left (Item) or else -Count > Item.Position then
         Item.Overrun := True;
         Item.Position := Item.Limit;
      else
         Item.Position := Item.Position + Count;
      end if;
   end Skip;

   function Symbol (Item : in out Reader; Data : Byte_Array; Code : AAC_Tables.Prefix_Code) return Natural is
      Word  : Natural := 0;   --  the bits read, less the first codeword of their length
      Index : Natural := 0;   --  the symbols of shorter codewords
   begin
      for Length in AAC_Tables.Code_Length loop
         Word := 2 * Word + Get (Item, Data, 1);
         if Item.Overrun then
            return 0;
         elsif Word < Code.Counts (Length) then
            return Code.Symbols (Index + Word);
         end if;
         Word := Word - Code.Counts (Length);
         Index := Index + Code.Counts (Length);
      end loop;
      Item.Overrun := True;
      return 0;
   end Symbol;

end Audiolib.Internal.USAC_Bits;
