package body Inflation is

   use Ada.Streams;

   Damaged : exception;

   type Number_List is array (Natural range <>) of Natural;

   --  Lengths of codewords, and a prefix code: how many codewords each length has, and the symbols in their order.
   type Code is record
      Counts  : Number_List (0 .. 15) := [others => 0];
      Symbols : Number_List (0 .. 287) := [others => 0];
   end record;

   Length_Bases   : constant Number_List (257 .. 285) :=
     [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227,
      258];
   Length_Extras  : constant Number_List (257 .. 285) :=
     [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0];
   Distance_Bases : constant Number_List (0 .. 29) :=
     [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1_025, 1_537, 2_049, 3_073,
      4_097, 6_145, 8_193, 12_289, 16_385, 24_577];
   Length_Order   : constant Number_List (0 .. 18) :=
     [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];

   function Make (Lengths : Number_List) return Code is
      Result : Code;
      Places : Number_List (0 .. 16) := [others => 0];
   begin
      for Length of Lengths loop
         Result.Counts (Length) := Result.Counts (Length) + 1;
      end loop;
      Result.Counts (0) := 0;
      for K in 1 .. 15 loop
         Places (K + 1) := Places (K) + Result.Counts (K);
      end loop;
      for K in Lengths'Range loop
         if Lengths (K) > 0 then
            Result.Symbols (Places (Lengths (K))) := K - Lengths'First;
            Places (Lengths (K)) := Places (Lengths (K)) + 1;
         end if;
      end loop;
      return Result;
   end Make;

   procedure Inflate
     (Data   : Stream_Element_Array;
      Size   : Stream_Element_Offset;
      Result : out Stream_Element_Array;
      Valid  : out Boolean)
   is
      Next  : Stream_Element_Offset := Data'First;
      Left  : Natural := 0;      --  the bits of Held not used yet
      Held  : Natural := 0;
      Done  : Stream_Element_Offset := 0;

      function Bit return Natural is
         Value : Natural;
      begin
         if Left = 0 then
            if Next > Data'Last then
               raise Damaged;
            end if;
            Held := Natural (Data (Next));
            Next := Next + 1;
            Left := 8;
         end if;
         Value := Held mod 2;
         Held := Held / 2;
         Left := Left - 1;
         return Value;
      end Bit;

      function Get (Count : Natural) return Natural is
         Value : Natural := 0;
      begin
         for K in 0 .. Count - 1 loop
            Value := Value + Bit * 2 ** K;
         end loop;
         return Value;
      end Get;

      function Symbol (Table : Code) return Natural is
         Value, First, Index : Natural := 0;
      begin
         for Length in 1 .. 15 loop
            Value := 2 * Value + Bit;
            if Value - First < Table.Counts (Length) then
               return Table.Symbols (Index + Value - First);
            end if;
            Index := Index + Table.Counts (Length);
            First := 2 * (First + Table.Counts (Length));
            if 2 * Value + 1 < First then
               raise Damaged;
            end if;
         end loop;
         raise Damaged;
      end Symbol;

      procedure Put (Value : Stream_Element) is
      begin
         if Done = Size then
            raise Damaged;
         end if;
         Done := Done + 1;
         Result (Done) := Value;
      end Put;

      procedure Stored is
         Length, Inverse : Natural;
      begin
         Left := 0;
         Length := Get (16);
         Inverse := Get (16);
         if Length + Inverse /= 65_535 then
            raise Damaged;
         end if;
         for K in 1 .. Length loop
            Put (Stream_Element (Get (8)));
         end loop;
      end Stored;

      procedure Coded (Letters, Distances : Code) is
         Item, Length, Distance : Natural;
      begin
         loop
            Item := Symbol (Letters);
            exit when Item = 256;
            if Item < 256 then
               Put (Stream_Element (Item));
            elsif Item > 285 then
               raise Damaged;
            else
               Length := Length_Bases (Item) + Get (Length_Extras (Item));
               Item := Symbol (Distances);
               if Item > 29 then
                  raise Damaged;
               end if;
               Distance := Distance_Bases (Item) + Get (Integer'Max (0, Item / 2 - 1));
               if Stream_Element_Offset (Distance) > Done then
                  raise Damaged;
               end if;
               for K in 1 .. Length loop
                  Put (Result (Done + 1 - Stream_Element_Offset (Distance)));
               end loop;
            end if;
         end loop;
      end Coded;

      procedure Dynamic is
         Letters   : constant Natural := Get (5) + 257;
         Distances : constant Natural := Get (5) + 1;
         Given     : constant Natural := Get (4) + 4;
         Sizes     : Number_List (0 .. 18) := [others => 0];
         Lengths   : Number_List (0 .. 319) := [others => 0];
         Place     : Natural := 0;
         Item      : Natural;
         Value     : Natural;
         Count     : Natural;
      begin
         if Letters > 286 or else Distances > 30 then
            raise Damaged;
         end if;
         for K in 0 .. Given - 1 loop
            Sizes (Length_Order (K)) := Get (3);
         end loop;
         declare
            Table : constant Code := Make (Sizes);
         begin
            while Place < Letters + Distances loop
               Item := Symbol (Table);
               Value := 0;
               Count := 1;
               if Item < 16 then
                  Value := Item;
               elsif Item = 16 then
                  if Place = 0 then
                     raise Damaged;
                  end if;
                  Value := Lengths (Place - 1);
                  Count := 3 + Get (2);
               elsif Item = 17 then
                  Count := 3 + Get (3);
               else
                  Count := 11 + Get (7);
               end if;
               if Place + Count > Letters + Distances then
                  raise Damaged;
               end if;
               Lengths (Place .. Place + Count - 1) := [others => Value];
               Place := Place + Count;
            end loop;
         end;
         Coded (Make (Lengths (0 .. Letters - 1)), Make (Lengths (Letters .. Letters + Distances - 1)));
      end Dynamic;

      Last : Boolean;
   begin
      Result := [others => 0];
      Valid := False;
      loop
         Last := Bit = 1;
         case Get (2) is
            when 0 => Stored;
            when 1 =>
               Coded (Make ([0 .. 143 => 8, 144 .. 255 => 9, 256 .. 279 => 7, 280 .. 287 => 8]),
                      Make ([0 .. 29 => 5]));
            when 2 => Dynamic;
            when others => raise Damaged;
         end case;
         exit when Last;
      end loop;
      Valid := Done = Size;
   exception
      when Damaged => Valid := False;
   end Inflate;

end Inflation;
