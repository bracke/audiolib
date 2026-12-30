package body Audiolib.Internal.Code_Books is

   use Interfaces;

   function Made (Lengths : WMA_Tables.Length_List; Symbols : WMA_Tables.Symbol_List) return Book is
      Next : Unsigned_64 := 0;
      From : Positive := 1;
   begin
      return Result : Book (Lengths'Length) do
         for K in 1 .. Result.Count loop
            Result.Words (K) := Unsigned_32 (Next);
            Result.Lengths (K) := Lengths (Lengths'First + K - 1);
            Result.Symbols (K) := Symbols (Symbols'First + K - 1);
            Next := Next + Shift_Left (Unsigned_64'(1), 32 - Result.Lengths (K));
         end loop;
         pragma Assert (Next = 2 ** 32);
         for S in Result.Starts'Range loop
            while From < Result.Count and then Result.Words (From + 1) <= Shift_Left (S, 32 - Direct_Bits) loop
               From := From + 1;
            end loop;
            Result.Starts (S) := From;
         end loop;
      end return;
   end Made;

   function Made (Lengths : WMA_Tables.Length_List; Symbols, Runs_Of_Level : WMA_Tables.Symbol_List) return Run_Book is
      Next : Positive := 3;
   begin
      return Result : Run_Book (Lengths'Length) do
         Result.Code := Made (Lengths, Symbols);
         Result.Runs := [others => 0];
         Result.Levels := [others => 0];
         for L in Runs_Of_Level'Range loop
            for R in 0 .. Runs_Of_Level (L) - 1 loop
               Result.Runs (Next) := R;
               Result.Levels (Next) := L - Runs_Of_Level'First + 1;
               Next := Next + 1;
            end loop;
         end loop;
         pragma Assert (Next = Result.Count + 1);
      end return;
   end Made;

   procedure Read (Item : Book; From : in out MSB_Bits.Reader; Data : Byte_Array; Symbol : out Natural) is
      Ahead : Unsigned_32;
      Low   : Positive;
      High  : Positive;
   begin
      MSB_Bits.Peek (From, Data, 32, Ahead);
      Low := Item.Starts (Shift_Right (Ahead, 32 - Direct_Bits));
      if Item.Lengths (Low) > Direct_Bits then
         --  The last codeword that is not above the bits ahead.
         High := (if Shift_Right (Ahead, 32 - Direct_Bits) = Item.Starts'Last then Item.Count
                  else Item.Starts (Shift_Right (Ahead, 32 - Direct_Bits) + 1));
         while Low < High loop
            declare
               Middle : constant Positive := Low + (High - Low + 1) / 2;
            begin
               if Item.Words (Middle) <= Ahead then
                  Low := Middle;
               else
                  High := Middle - 1;
               end if;
            end;
         end loop;
      end if;
      MSB_Bits.Skip (From, Data, Item.Lengths (Low));
      Symbol := Item.Symbols (Low);
   end Read;

end Audiolib.Internal.Code_Books;
