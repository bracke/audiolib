package body Audiolib.Internal.MSB_Bits is

   use Interfaces;

   --  Load whole bytes while at least eight bits fit.
   procedure Refill (Item : in out Reader; Data : Byte_Array) with Inline is
   begin
      while Item.Count <= 56 loop
         if Item.Next <= Data'Last then
            Item.Cache := Item.Cache or Shift_Left (Unsigned_64 (Data (Item.Next)), 56 - Item.Count);
         else
            Item.Beyond := Item.Beyond + 1;
         end if;
         Item.Next := Item.Next + 1;
         Item.Count := Item.Count + 8;
      end loop;
   end Refill;

   --  Consume Count bits, noting reads into the zero bytes beyond the data.
   procedure Consume (Item : in out Reader; Count : Natural) with Inline is
   begin
      Item.Cache := (if Count = 64 then 0 else Shift_Left (Item.Cache, Count));
      Item.Count := Item.Count - Count;
      if Item.Beyond > 0 and then Item.Count < 8 * Item.Beyond then
         Item.Overrun := True;
      end if;
   end Consume;

   procedure Start (Item : out Reader; Data : Byte_Array; From : Byte_Offset) is
   begin
      Item := (Next => From, Cache => 0, Count => 0, Beyond => 0, Overrun => False);
      Refill (Item, Data);
   end Start;

   procedure Read (Item : in out Reader; Data : Byte_Array; Count : Natural; Value : out Unsigned_32) is
   begin
      if Count = 0 then
         Value := 0;
         return;
      end if;
      if Item.Count < Count then
         Refill (Item, Data);
      end if;
      Value := Unsigned_32 (Shift_Right (Item.Cache, 64 - Count));
      Consume (Item, Count);
   end Read;

   procedure Peek (Item : in out Reader; Data : Byte_Array; Count : Natural; Value : out Unsigned_32) is
   begin
      if Item.Count < Count then
         Refill (Item, Data);
      end if;
      Value := (if Count = 0 then 0 else Unsigned_32 (Shift_Right (Item.Cache, 64 - Count)));
   end Peek;

   procedure Skip (Item : in out Reader; Data : Byte_Array; Count : Natural) is
      Left    : Natural := Count;
      Ignored : Unsigned_32;
   begin
      while Left > 0 loop
         Read (Item, Data, Natural'Min (Left, 32), Ignored);
         Left := Left - Natural'Min (Left, 32);
      end loop;
   end Skip;

   procedure Read_Signed (Item : in out Reader; Data : Byte_Array; Count : Positive; Value : out Integer_64) is
      High, Low : Unsigned_32;
      Raw       : Unsigned_64;
   begin
      if Count > 32 then
         Read (Item, Data, Count - 32, High);
         Read (Item, Data, 32, Low);
         Raw := Shift_Left (Unsigned_64 (High), 32) or Unsigned_64 (Low);
      else
         Read (Item, Data, Count, Low);
         Raw := Unsigned_64 (Low);
      end if;
      if Shift_Right (Raw, Count - 1) mod 2 = 1 then
         Value := Integer_64 (Raw) - Integer_64 (Shift_Left (Unsigned_64'(1), Count));
      else
         Value := Integer_64 (Raw);
      end if;
   end Read_Signed;

   procedure Read_Unary (Item : in out Reader; Data : Byte_Array; Limit : Natural; Value : out Natural) is
      Zeros : Natural := 0;
   begin
      loop
         if Item.Count = 0 or else Item.Cache = 0 then
            --  Every cached bit is zero.
            Zeros := Zeros + Item.Count;
            Item.Cache := 0;
            Item.Count := 0;
            if Zeros >= Limit or else Item.Beyond > 0 then
               Item.Overrun := True;
               Value := Natural'Min (Zeros, Limit);
               return;
            end if;
            Refill (Item, Data);
         else
            declare
               Lead : Natural := 0;
               C    : Unsigned_64 := Item.Cache;
            begin
               if Shift_Right (C, 32) = 0 then
                  Lead := 32;
                  C := Shift_Left (C, 32);
               end if;
               if Shift_Right (C, 48) = 0 then
                  Lead := Lead + 16;
                  C := Shift_Left (C, 16);
               end if;
               if Shift_Right (C, 56) = 0 then
                  Lead := Lead + 8;
                  C := Shift_Left (C, 8);
               end if;
               while Shift_Right (C, 63) = 0 loop
                  Lead := Lead + 1;
                  C := Shift_Left (C, 1);
               end loop;
               Zeros := Zeros + Lead;
               Consume (Item, Lead + 1);
               if Zeros > Limit then
                  Item.Overrun := True;
                  Zeros := Limit;
               end if;
               Value := Zeros;
               return;
            end;
         end if;
      end loop;
   end Read_Unary;

   procedure Read_Ones (Item : in out Reader; Data : Byte_Array; Limit : Natural; Value : out Natural) is
      Bits : Unsigned_64;
   begin
      if Item.Count < Limit + 1 then
         Refill (Item, Data);
      end if;
      Bits := Item.Cache;
      Value := 0;
      while Value < Limit and then Shift_Right (Bits, 63) = 1 loop
         Bits := Shift_Left (Bits, 1);
         Value := Value + 1;
      end loop;
      Consume (Item, (if Value < Limit then Value + 1 else Limit));
   end Read_Ones;

   procedure Align (Item : in out Reader) is
   begin
      Consume (Item, Item.Count mod 8);
   end Align;

   function Byte_Position (Item : Reader) return Byte_Offset is
     (Item.Next - Byte_Offset ((Item.Count + 7) / 8));

end Audiolib.Internal.MSB_Bits;
