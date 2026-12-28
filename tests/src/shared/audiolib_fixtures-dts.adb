with Ada.Strings.Unbounded;
with Interfaces;

package body Audiolib_Fixtures.DTS is

   use Ada.Strings.Unbounded;
   use Interfaces;
   use type Ada.Streams.Stream_Element_Offset;
   use type Ada.Streams.Stream_Element;
   use type Ada.Streams.Stream_Element_Array;

   subtype Offset is Ada.Streams.Stream_Element_Offset;

   type Counts_By_Mode is array (0 .. 9) of Positive;
   Channel_Counts : constant Counts_By_Mode := [1, 2, 2, 2, 2, 3, 3, 4, 4, 5];

   --  The quantisation indexes 1 .. 10: the levels, the first book, the number of books and the bits of the choice.
   type Row_10 is array (1 .. 10) of Natural;
   Levels      : constant Row_10 := [3, 5, 7, 9, 13, 17, 25, 33, 65, 129];
   First_Books : constant Row_10 := [0, 1, 4, 7, 10, 13, 20, 27, 34, 41];
   Book_Counts : constant Row_10 := [1, 3, 3, 3, 3, 7, 7, 7, 7, 7];
   Choice_Bits : constant Row_10 := [1, 2, 2, 2, 2, 3, 3, 3, 3, 3];
   Mode_Books       : constant := 48;
   Allocation_Books : constant := 52;
   Factor_Books     : constant := 57;

   type Row_7 is array (1 .. 7) of Positive;
   Block_Bits : constant Row_7 := [7, 10, 12, 13, 15, 17, 19];

   function Random_Frame (Item : Shape; Seed : Positive; Codes : Coder) return Byte_Array is
      Text     : Unbounded_String;
      State    : Unsigned_64 := Unsigned_64 (Seed) * 16#9E37_79B9_7F4A_7C15#;
      Channels : constant Positive := Channel_Counts (Item.Mode);

      type Channel_Numbers is array (1 .. 5) of Natural;
      type Choice_Table is array (1 .. 5, 1 .. 10) of Natural;
      Active, From, Joined, Mode_Book, Factor_Book, Allocation_Book : Channel_Numbers := [others => 0];
      Choice : Choice_Table;

      --  A number in 0 .. Limit - 1.
      function Pick (Limit : Positive) return Natural is
      begin
         State := State xor Shift_Left (State, 13);
         State := State xor Shift_Right (State, 7);
         State := State xor Shift_Left (State, 17);
         return Natural (Shift_Right (State, 20) mod Unsigned_64 (Limit));
      end Pick;

      procedure Put (Value : Natural; Width : Positive) is
         Rest  : Natural := Value;
         Digit : String (1 .. Width);
      begin
         for K in reverse Digit'Range loop
            Digit (K) := (if Rest mod 2 = 1 then '1' else '0');
            Rest := Rest / 2;
         end loop;
         Append (Text, Digit);
      end Put;

      procedure Put (Value : Boolean) is
      begin
         Put (Boolean'Pos (Value), 1);
      end Put;

      procedure Put_Code (Book : Natural; Level : Integer) is
         C : constant Code := Codes (Book, Level);
      begin
         Put (C.Bits, C.Length);
      end Put_Code;

      --  A scale factor of a channel near the middle of its table; Last is the one before it.
      procedure Put_Factor (Book : Natural; Last : in out Integer) is
         Next : constant Integer := (if Book = 6 then 20 + Pick (50) else 10 + Pick (25));
      begin
         case Book is
            when 0 .. 4 => Put_Code (Factor_Books + Book, Next - Last);
            when 5      => Put (Next, 6);
            when others => Put (Next, 7);
         end case;
         Last := Next;
      end Put_Factor;

      procedure Put_Subframe (Parts : Positive) is
         type Band_Table is array (1 .. 5, 0 .. 31) of Natural;
         Predicted  : Band_Table := [others => [others => 0]];
         Allocation : Band_Table := [others => [others => 0]];
         Change     : Band_Table := [others => [others => 0]];
         Most       : constant Positive := (if Item.Blocks > 32 then 8 elsif Item.Lossless then 14 else 27);
         Last       : Integer;
         Joint_Book : Channel_Numbers := [others => 0];
      begin
         Put (Parts - 1, 2);
         Put (0, 3);
         for C in 1 .. Channels loop
            for S in 0 .. Active (C) - 1 loop
               Predicted (C, S) := Boolean'Pos (Item.Predicted and then Pick (3) = 0);
               Put (Predicted (C, S), 1);
            end loop;
         end loop;
         for C in 1 .. Channels loop
            for S in 0 .. Active (C) - 1 loop
               if Predicted (C, S) = 1 then
                  Put (Pick (4_096), 12);
               end if;
            end loop;
         end loop;
         for C in 1 .. Channels loop
            for S in 0 .. From (C) - 1 loop
               case Allocation_Book (C) is
                  when 0 .. 4 =>
                     Allocation (C, S) := 1 + Pick (Natural'Min (12, Most));
                     Put_Code (Allocation_Books + Allocation_Book (C), Allocation (C, S));
                  when 5      =>
                     Allocation (C, S) := Pick (Natural'Min (16, Most));
                     Put (Allocation (C, S), 4);
                  when others =>
                     Allocation (C, S) := Pick (Most);
                     Put (Allocation (C, S), 5);
               end case;
            end loop;
         end loop;
         if Parts > 1 then
            for C in 1 .. Channels loop
               for S in 0 .. From (C) - 1 loop
                  if Allocation (C, S) > 0 then
                     Change (C, S) := (if Pick (2) = 0 then 0 else Pick (Parts));
                     Put_Code (Mode_Books + Mode_Book (C), Change (C, S));
                  end if;
               end loop;
            end loop;
         end if;
         for C in 1 .. Channels loop
            Last := 0;
            for S in 0 .. Natural'Max (Active (C), From (C)) - 1 loop
               if S >= From (C) or else Allocation (C, S) > 0 then
                  Put_Factor (Factor_Book (C), Last);
                  if Change (C, S) > 0 then
                     Put_Factor (Factor_Book (C), Last);
                  end if;
               end if;
            end loop;
         end loop;
         for C in 1 .. Channels loop
            if Joined (C) > 0 then
               Joint_Book (C) := Pick (7);
               Put (Joint_Book (C), 3);
            end if;
         end loop;
         for C in 1 .. Channels loop
            if Joined (C) > 0 then
               for S in Active (C) .. Active (Joined (C)) - 1 loop
                  case Joint_Book (C) is
                     when 0 .. 4 => Put_Code (Factor_Books + Joint_Book (C), Pick (80) - 64);
                     when 5      => Put (Pick (16), 6);
                     when others => Put (Pick (16), 7);
                  end case;
               end loop;
            end if;
         end loop;
         if Item.Gains then
            Put (Pick (256), 8);
         end if;
         if Item.Checked then
            Put (Pick (65_536), 16);
         end if;
         for C in 1 .. Channels loop
            for S in From (C) .. Active (C) - 1 loop
               Put (Pick (1_024), 10);
            end loop;
         end loop;
         if Item.Low_Frequency > 0 then
            for K in 1 .. 2 * Item.Low_Frequency * Parts loop
               Put (Pick (256), 8);
            end loop;
            Put (60 + Pick (30), 8);
         end if;
         for Part in 1 .. Parts loop
            for C in 1 .. Channels loop
               for S in 0 .. From (C) - 1 loop
                  declare
                     Index : constant Natural := Allocation (C, S);
                  begin
                     if Index in 1 .. 10 and then Choice (C, Index) < Book_Counts (Index) then
                        for K in 1 .. 8 loop
                           Put_Code (First_Books (Index) + Choice (C, Index),
                                     Pick (Levels (Index)) - Levels (Index) / 2);
                        end loop;
                     elsif Index in 1 .. 7 then
                        Put (Pick (Levels (Index) ** 4), Block_Bits (Index));
                        Put (Pick (Levels (Index) ** 4), Block_Bits (Index));
                     elsif Index > 7 then
                        for K in 1 .. 8 loop
                           Put (Pick (2 ** (Index - 3)), Index - 3);
                        end loop;
                     end if;
                  end;
               end loop;
            end loop;
            if Part = Parts or else Item.Every_Sync then
               Put (65_535, 16);
            end if;
         end loop;
      end Put_Subframe;

      type Part_List is array (1 .. 16) of Natural;
      Subframes : Natural := 0;
      Part_Of   : Part_List := [others => 0];
      Left      : Natural := Item.Blocks / 8;
   begin
      Put (16#7FFE#, 16);
      Put (16#8001#, 16);
      Put (True);
      Put (31, 5);
      Put (Item.Checked);
      Put (Item.Blocks - 1, 7);
      Put (0, 14);                    --  the size, set at the end
      Put (Item.Mode, 6);
      Put (Item.Rate_Code, 4);
      Put ((if Item.Lossless then 31 else 24), 5);
      Put (False);
      Put (Item.Gains);
      Put (0, 7);
      Put (Item.Every_Sync);
      Put (Item.Low_Frequency, 2);
      Put (Item.Keep_History);
      if Item.Checked then
         Put (Pick (65_536), 16);
      end if;
      Put (Item.Perfect);
      Put (7, 4);
      Put (0, 2);
      Put (0, 3);
      Put (Item.Front_Sums);
      Put (Item.Side_Sums);
      Put (0, 4);

      while Left > 0 loop
         Subframes := Subframes + 1;
         Part_Of (Subframes) :=
           (if Left > 8 then 4 else Natural'Min (Left, 1 + Pick (4)));
         Left := Left - Part_Of (Subframes);
      end loop;
      Put (Subframes - 1, 4);
      Put (Channels - 1, 3);
      for C in 1 .. Channels loop
         Active (C) := 2 + Pick (31);
         Put (Active (C) - 2, 5);
      end loop;
      for C in 1 .. Channels loop
         From (C) := (if Item.Vectors then 1 + Pick (32) else 32);
         Put (From (C) - 1, 5);
      end loop;
      for C in 1 .. Channels loop
         Joined (C) := (if Item.Joined and then C > 1 then Pick (C) else 0);
         Put (Joined (C), 3);
      end loop;
      for C in 1 .. Channels loop
         Mode_Book (C) := Pick (4);
         Put (Mode_Book (C), 2);
      end loop;
      for C in 1 .. Channels loop
         Factor_Book (C) := Pick (7);
         Put (Factor_Book (C), 3);
      end loop;
      for C in 1 .. Channels loop
         Allocation_Book (C) := Pick (7);
         Put (Allocation_Book (C), 3);
      end loop;
      for N in Choice_Bits'Range loop
         for C in 1 .. Channels loop
            Choice (C, N) := Pick (2 ** Choice_Bits (N));
            Put (Choice (C, N), Choice_Bits (N));
         end loop;
      end loop;
      for N in Choice_Bits'Range loop
         for C in 1 .. Channels loop
            if Choice (C, N) < Book_Counts (N) then
               Put (Pick (4), 2);
            end if;
         end loop;
      end loop;
      if Item.Checked then
         Put (Pick (65_536), 16);
      end if;
      for K in 1 .. Subframes loop
         Put_Subframe (Part_Of (K));
      end loop;

      while Length (Text) < 96 * 8 or else Length (Text) mod 32 /= 0 loop
         Append (Text, '0');
      end loop;
      declare
         Bytes  : constant Positive := Length (Text) / 8;
         Result : Byte_Array (1 .. Offset (Bytes)) := [others => 0];
         Size   : Natural := Bytes - 1;
      begin
         for K in reverse 47 .. 60 loop
            Replace_Element (Text, K, (if Size mod 2 = 1 then '1' else '0'));
            Size := Size / 2;
         end loop;
         for K in 1 .. 8 * Bytes loop
            if Element (Text, K) = '1' then
               declare
                  Place : constant Offset := Offset ((K + 7) / 8);
               begin
                  Result (Place) := Result (Place) + 2 ** ((8 - K mod 8) mod 8);
               end;
            end if;
         end loop;
         return Store (Result, Item.Stored_As);
      end;
   end Random_Frame;

   function Store (Frame : Byte_Array; Stored_As : Storage) return Byte_Array is
      Short  : constant Boolean := Stored_As in Short_High | Short_Low;
      Width  : constant Positive := (if Short then 14 else 16);
      Words  : constant Natural := (Frame'Length * 8 + Width - 1) / Width;
      Result : Byte_Array (1 .. Offset (2 * Words)) := [others => 0];
      Cache  : Unsigned_32 := 0;
      Bits   : Natural := 0;
      Source : Offset := Frame'First;
      Word   : Unsigned_32;
   begin
      if Stored_As = Words_High then
         return Frame;
      end if;
      for K in 1 .. Words loop
         while Bits < Width loop
            Cache := Shift_Left (Cache, 8)
              or (if Source <= Frame'Last then Unsigned_32 (Frame (Source)) else 0);
            Source := Source + 1;
            Bits := Bits + 8;
         end loop;
         Bits := Bits - Width;
         Word := Shift_Right (Cache, Bits) and (2 ** Width - 1);
         if Short and then (Word and 16#2000#) /= 0 then
            Word := Word or 16#C000#;       --  the sign of the word is extended
         end if;
         if Stored_As = Short_High then
            Result (Offset (2 * K - 1)) := Ada.Streams.Stream_Element (Word / 256);
            Result (Offset (2 * K)) := Ada.Streams.Stream_Element (Word mod 256);
         else
            Result (Offset (2 * K - 1)) := Ada.Streams.Stream_Element (Word mod 256);
            Result (Offset (2 * K)) := Ada.Streams.Stream_Element (Word / 256);
         end if;
      end loop;
      return Result;
   end Store;

   function Random_Stream (Item : Shape; Seed, Count : Positive; Codes : Coder) return Byte_Array is
     (if Count = 1 then Random_Frame (Item, Seed, Codes)
      else Random_Frame (Item, Seed, Codes) & Random_Stream (Item, Seed + 1, Count - 1, Codes));

   function Substream (Data : Byte_Array; Kind : Substream_Kind) return Byte_Array is
      Header : Byte_Array (0 .. Substream_Header - 1) := [others => 0];
      Place  : Natural := 0;
      Check  : Unsigned_16 := 16#FFFF#;

      procedure Put (Value : Natural; Width : Positive) is
      begin
         for K in reverse 0 .. Width - 1 loop
            if Value / 2 ** K mod 2 = 1 then
               Header (Offset (Place / 8)) :=
                 Header (Offset (Place / 8)) + Ada.Streams.Stream_Element (2 ** (7 - Place mod 8));
            end if;
            Place := Place + 1;
         end loop;
      end Put;
   begin
      Put (16#6458#, 16);
      Put (16#2025#, 16);
      Put (0, 8);                                     --  user bits
      Put (0, 2);                                     --  the first substream
      Put (0, 1);                                     --  short sizes
      Put (Substream_Header - 1, 8);
      Put (Substream_Header + Data'Length - 1, 16);
      Put (0, 1);                                     --  no static fields
      Put (Data'Length - 1, 16);
      Put (6, 9);                                     --  the length of the descriptor, and its asset
      Put (0, 3);
      Put (0, 2);                                     --  no dynamic range and dialogue levels
      Put ((case Kind is when Express_Sound => 2, when Unknown_Sound => 3), 2);
      Put (Data'Length - 1, 14);
      for B of Header (5 .. Substream_Header - 3) loop
         Check := Check xor Shift_Left (Unsigned_16 (B), 8);
         for Bit in 1 .. 8 loop
            Check := (if (Check and 16#8000#) /= 0 then Shift_Left (Check, 1) xor 16#1021# else Shift_Left (Check, 1));
         end loop;
      end loop;
      Header (Substream_Header - 2) := Ada.Streams.Stream_Element (Check / 256);
      Header (Substream_Header - 1) := Ada.Streams.Stream_Element (Check mod 256);
      return Header & Data;
   end Substream;

   function Extension (Bytes : Positive) return Byte_Array is
     (Substream (Byte_Array'(1 .. Offset (Bytes - Substream_Header) => 16#55#), Unknown_Sound));

end Audiolib_Fixtures.DTS;
