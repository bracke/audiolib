with Ada.Numerics.Long_Elementary_Functions;
with Ada.Unchecked_Deallocation;
with Interfaces;
with Audiolib.Internal.Encoders.Vorbis_Books;
with Audiolib.Internal.Vorbis;

package body Audiolib.Internal.Encoders.Vorbis is

   use Ada.Numerics.Long_Elementary_Functions;
   use Interfaces;
   use type Byte;
   use type Byte_Array;
   use type Byte_Offset;

   package Books renames Audiolib.Internal.Encoders.Vorbis_Books;

   Pi : constant := Ada.Numerics.Pi;

   procedure Free is new Ada.Unchecked_Deallocation (Real_Array, Real_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Channel_Reals, Channel_Reals_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Numbers, Numbers_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Listeners, Listeners_Access);

   procedure Free_All (Item : in out Channel_Reals_Access) is
   begin
      if Item /= null then
         for R of Item.all loop
            Free (R);
         end loop;
         Free (Item);
      end if;
   end Free_All;

   ----------
   -- Bits --
   ----------

   --  Vorbis packs bits from the least significant end of each byte.
   Room_For_Bytes : constant := 65_536;
   type Packer is record
      Data  : Byte_Array (0 .. Room_For_Bytes - 1) := [others => 0];
      Count : Natural := 0;   --  bits
   end record;
   type Packer_Access is access Packer;
   procedure Free is new Ada.Unchecked_Deallocation (Packer, Packer_Access);

   procedure Put_Word (Item : in out Packer; Value : Unsigned_32; Bits : Natural) is
      Left  : Unsigned_64 := Unsigned_64 (Value) and (Shift_Left (1, Bits) - 1);
      Count : Integer := Bits;
      Spot  : Natural;
      Part  : Positive;
   begin
      while Count > 0 loop
         Spot := Item.Count mod 8;
         Part := Natural'Min (8 - Spot, Count);
         Item.Data (Byte_Offset (Item.Count / 8)) :=
           Item.Data (Byte_Offset (Item.Count / 8)) or Byte (Shift_Left (Left and (2 ** Part - 1), Spot));
         Left := Shift_Right (Left, Part);
         Item.Count := Item.Count + Part;
         Count := Count - Part;
      end loop;
   end Put_Word;

   procedure Put (Item : in out Packer; Value, Bits : Natural) is
   begin
      Put_Word (Item, Unsigned_32 (Value), Bits);
   end Put;

   procedure Put_Name (Item : in out Packer; Kind : Natural) is
   begin
      Put (Item, Kind, 8);
      for C of String'("vorbis") loop
         Put (Item, Character'Pos (C), 8);
      end loop;
   end Put_Name;

   function Contents (Item : Packer) return Byte_Array is (Item.Data (0 .. Byte_Offset ((Item.Count + 7) / 8) - 1));

   -----------
   -- Books --
   -----------

   --  The books of the floors: the choice of value books for four posts, first the few that come first and shape the
   --  curve, then the others; and the values up to 7, 31 and 127. Then the classes of the residue, two at a time, and
   --  its values. A name says how many values an entry has, the largest value and the step between them.
   type Book_Name is
     (First_Choice, Other_Choice, Values_7, Values_31, Values_127, Classes_Pair, Classes_Single,
      Sparse_1, Dense_1, Four_2, Two_4, Two_7, Two_12_Step_5, Two_12_Rest, Two_37_Step_15, Two_37_Rest,
      Two_112_Step_15, Two_1687_Step_225, Two_1687_Step_15, Two_Any_Step_3375, Even_Step_225, Even_Step_15, Even_7);

   type Book_Form is record
      Dimensions : Positive := 1;
      Entries    : Positive := 1;
      Largest    : Natural := 0;    --  0: no values, only numbers of entries
      Step       : Positive := 1;
   end record;

   Classes : constant := 10;

   Forms : constant array (Book_Name) of Book_Form :=
     [First_Choice | Other_Choice => (4, 256, others => <>),
      Values_7          => (1, 8, others => <>),
      Values_31         => (1, 32, others => <>),
      Values_127        => (1, 128, others => <>),
      Classes_Pair | Classes_Single => (2, Classes ** 2, others => <>),
      Sparse_1 | Dense_1 => (4, 81, 1, 1),
      Four_2            => (4, 625, 2, 1),
      Two_4             => (2, 81, 4, 1),
      Two_7             => (2, 225, 7, 1),
      Two_12_Step_5     => (2, 25, 2, 5),
      Two_12_Rest       => (2, 25, 2, 1),
      Two_37_Step_15    => (2, 25, 2, 15),
      Two_37_Rest       => (2, 225, 7, 1),
      Two_112_Step_15   => (2, 225, 7, 15),
      Two_1687_Step_225 => (2, 225, 7, 225),
      Two_1687_Step_15  => (2, 225, 7, 15),
      Two_Any_Step_3375 => (2, 81, 4, 3_375),
      Even_Step_225     => (2, 225, 7, 225),
      Even_Step_15      => (2, 225, 7, 15),
      Even_7            => (2, 225, 7, 1)];

   --  The most a value can be.
   Largest_Value : constant := 4 * 3_375 + 7 * 225 + 7 * 15 + 7;

   --  For each class the books of its passes; None ends them. Peaks are the largest values.
   type Pass_Books is array (0 .. 3) of Integer range -1 .. Book_Name'Pos (Book_Name'Last);
   function N (Name : Book_Name) return Integer is (Book_Name'Pos (Name));
   Class_Books : constant array (0 .. Classes - 1) of Pass_Books :=
     [[others => -1],
      [N (Sparse_1), -1, -1, -1],
      [N (Dense_1), -1, -1, -1],
      [N (Four_2), -1, -1, -1],
      [N (Two_4), -1, -1, -1],
      [N (Two_7), -1, -1, -1],
      [N (Two_12_Step_5), N (Two_12_Rest), -1, -1],
      [N (Two_37_Step_15), N (Two_37_Rest), -1, -1],
      [N (Two_112_Step_15), N (Even_7), -1, -1],
      [N (Two_Any_Step_3375), N (Even_Step_225), N (Even_Step_15), N (Even_7)]];
   Peaks : constant array (0 .. Classes - 1) of Natural := [0, 1, 1, 2, 4, 7, 12, 37, 112, Largest_Value];

   Max_Entries : constant := 625;
   type Codeword is record
      Value : Unsigned_32 := 0;    --  the first bit to be written is the least significant
      Size  : Natural := 0;
   end record;
   type Codeword_List is array (Natural range 0 .. Max_Entries - 1) of Codeword;
   type Codeword_Table is array (Book_Name) of Codeword_List;

   function Length_Of (Name : Book_Name; Item : Natural) return Positive is
     (Books.Lengths (Books.Starts (Book_Name'Pos (Name)) + Item));

   --  The codewords of Vorbis I §3.2.1: each entry takes the lowest one of its length that is free.
   function Words (Name : Book_Name) return Codeword_List is
      Result : Codeword_List;
      Free   : array (1 .. 33) of Unsigned_64 := [others => 0];   --  the next free codeword of each length
      Word   : Unsigned_64;
      Size   : Positive;
      Turned : Unsigned_32;
   begin
      for Item in 0 .. Forms (Name).Entries - 1 loop
         Size := Length_Of (Name, Item);
         Word := Free (Size);
         --  Codewords that lie below this one or above it are gone.
         for K in reverse 1 .. Size loop
            if (Free (K) and 1) = 1 then
               Free (K) := (if K = 1 then Free (K) + 1 else Shift_Left (Free (K - 1), 1));
               exit;
            end if;
            Free (K) := Free (K) + 1;
         end loop;
         declare
            Above : Unsigned_64 := Word;
         begin
            for K in Size + 1 .. 32 loop
               exit when Shift_Right (Free (K), 1) /= Above;
               Above := Free (K);
               Free (K) := Shift_Left (Free (K - 1), 1);
            end loop;
         end;
         Turned := 0;
         for K in 0 .. Size - 1 loop
            if (Shift_Right (Word, K) and 1) = 1 then
               Turned := Turned or Shift_Left (1, Size - 1 - K);
            end if;
         end loop;
         Result (Item) := (Turned, Size);
      end loop;
      return Result;
   end Words;

   Code : constant Codeword_Table := [for Name in Book_Name => Words (Name)];

   procedure Put_Entry (Item : in out Packer; Name : Book_Name; Number : Natural) is
   begin
      Put_Word (Item, Code (Name) (Number).Value, Code (Name) (Number).Size);
   end Put_Entry;

   ------------
   -- Setup --
   ------------

   function Bits_For (Value : Natural) return Natural is (Internal.Vorbis.Ilog (Unsigned_32 (Value)));

   --  A whole number as Vorbis packs floating point.
   function Packed (Value : Integer) return Unsigned_32 is
     ((if Value < 0 then 16#8000_0000# else 0) or Shift_Left (788, 21) or Unsigned_32 (abs Value));

   procedure Put_Book (Item : in out Packer; Name : Book_Name) is
      Form : Book_Form renames Forms (Name);
   begin
      Put (Item, 16#56_4342#, 24);
      Put (Item, Form.Dimensions, 16);
      Put (Item, Form.Entries, 24);
      Put (Item, 0, 2);
      for E in 0 .. Form.Entries - 1 loop
         Put (Item, Length_Of (Name, E) - 1, 5);
      end loop;
      if Form.Largest = 0 then
         Put (Item, 0, 4);
      else
         Put (Item, 1, 4);
         Put_Word (Item, Packed (-(Form.Largest * Form.Step)), 32);
         Put_Word (Item, Packed (Form.Step), 32);
         Put (Item, 3, 4);
         Put (Item, 0, 1);
         for V in 0 .. 2 * Form.Largest loop
            Put (Item, V, 4);
         end loop;
      end if;
   end Put_Book;

   --  The first posts are in a class of their own.
   Posts_In_Partition : constant := 4;

   procedure Put_Floor (Item : in out Packer; Size : Size_Record) is
      Partitions : constant Natural := Size.Posts / Posts_In_Partition;
      Bits       : constant Natural := Bits_For (Size.Lines - 1);
   begin
      Put (Item, 1, 16);
      Put (Item, Partitions, 5);
      for P in 0 .. Partitions - 1 loop
         Put (Item, (if P = 0 then 0 else 1), 4);
      end loop;
      for Class in 0 .. (if Partitions > 1 then 1 else 0) loop
         Put (Item, Posts_In_Partition - 1, 3);
         Put (Item, 2, 2);
         Put (Item, (if Class = 0 then N (First_Choice) else N (Other_Choice)), 8);
         Put (Item, 0, 8);
         Put (Item, N (Values_7) + 1, 8);
         Put (Item, N (Values_31) + 1, 8);
         Put (Item, N (Values_127) + 1, 8);
      end loop;
      Put (Item, 1, 2);
      Put (Item, Bits, 4);
      for P in 2 .. Size.Posts + 1 loop
         Put (Item, Size.Place (P), Bits);
      end loop;
   end Put_Floor;

   --  The values of a residue partition, of one channel or of two together.
   function Partition (Long, Pair : Boolean) return Positive is
     ((if Long then 16 else 8) * (if Pair then 2 else 1));

   procedure Put_Residue (Item : in out Packer; Size : Size_Record; Long, Pair : Boolean) is
      Used : Natural;
   begin
      Put (Item, 2, 16);
      Put (Item, 0, 24);
      Put (Item, Size.Coded * (if Pair then 2 else 1), 24);
      Put (Item, Partition (Long, Pair) - 1, 24);
      Put (Item, Classes - 1, 6);
      Put (Item, N (if Pair then Classes_Pair else Classes_Single), 8);
      for Class in Class_Books'Range loop
         Used := 0;
         for Pass in Pass_Books'Range loop
            Used := Used + (if Class_Books (Class) (Pass) >= 0 then 2 ** Pass else 0);
         end loop;
         Put (Item, Used mod 8, 3);
         Put (Item, (if Used >= 8 then 1 else 0), 1);
         if Used >= 8 then
            Put (Item, Used / 8, 5);
         end if;
      end loop;
      for Class in Class_Books'Range loop
         for Book of Class_Books (Class) loop
            if Book >= 0 then
               Put (Item, Book, 8);
            end if;
         end loop;
      end loop;
   end Put_Residue;

   overriding function Setup (Item : Vorbis_Encoder) return Byte_Array is
      Vendor   : constant String := "audiolib";
      Channels : constant Positive := Item.Want.Channels;
      First, Second, Third : Packer_Access;

      function Lacing (Length : Natural) return Byte_Array is
         Result : Byte_Array (1 .. Byte_Offset (Length / 255 + 1)) := [others => 255];
      begin
         Result (Result'Last) := Byte (Length mod 255);
         return Result;
      end Lacing;
   begin
      First := new Packer;
      Second := new Packer;
      Third := new Packer;
      Put_Name (First.all, 1);
      Put (First.all, 0, 32);
      Put (First.all, Channels, 8);
      Put (First.all, Item.Want.Sample_Rate, 32);
      Put (First.all, 0, 32);
      Put (First.all, Item.Want.Bit_Rate, 32);
      Put (First.all, 0, 32);
      Put (First.all, Bits_For (2 * Item.Sizes (False).Lines) - 1, 4);
      Put (First.all, Bits_For (2 * Item.Sizes (True).Lines) - 1, 4);
      Put (First.all, 1, 1);

      Put_Name (Second.all, 3);
      Put (Second.all, Vendor'Length, 32);
      for C of Vendor loop
         Put (Second.all, Character'Pos (C), 8);
      end loop;
      Put (Second.all, 0, 32);
      Put (Second.all, 1, 1);

      Put_Name (Third.all, 5);
      Put (Third.all, Book_Name'Pos (Book_Name'Last), 8);
      for Name in Book_Name loop
         Put_Book (Third.all, Name);
      end loop;
      Put (Third.all, 0, 6);      --  time domain transforms, of which there is one that does nothing
      Put (Third.all, 0, 16);
      Put (Third.all, 1, 6);
      for Long in Boolean loop
         Put_Floor (Third.all, Item.Sizes (Long));
      end loop;
      Put (Third.all, 3, 6);
      for Long in Boolean loop
         for Pair in Boolean loop
            Put_Residue (Third.all, Item.Sizes (Long), Long, Pair);
         end loop;
      end loop;
      Put (Third.all, 1, 6);
      for Long in Boolean loop
         declare
            Pairs : Natural := 0;
            Mux   : array (1 .. Channels) of Natural := [others => 0];
         begin
            for G in 1 .. Item.Group_Count loop
               Mux (Item.Groups (G).First) := G - 1;
               if Item.Groups (G).Second > 0 then
                  Mux (Item.Groups (G).Second) := G - 1;
                  Pairs := Pairs + 1;
               end if;
            end loop;
            Put (Third.all, 0, 16);
            Put (Third.all, (if Item.Group_Count > 1 then 1 else 0), 1);
            if Item.Group_Count > 1 then
               Put (Third.all, Item.Group_Count - 1, 4);
            end if;
            Put (Third.all, (if Pairs > 0 then 1 else 0), 1);
            if Pairs > 0 then
               Put (Third.all, Pairs - 1, 8);
               for G in 1 .. Item.Group_Count loop
                  if Item.Groups (G).Second > 0 then
                     Put (Third.all, Item.Groups (G).First - 1, Bits_For (Channels - 1));
                     Put (Third.all, Item.Groups (G).Second - 1, Bits_For (Channels - 1));
                  end if;
               end loop;
            end if;
            Put (Third.all, 0, 2);
            if Item.Group_Count > 1 then
               for C in Mux'Range loop
                  Put (Third.all, Mux (C), 4);
               end loop;
            end if;
            for G in 1 .. Item.Group_Count loop
               Put (Third.all, 0, 8);
               Put (Third.all, Boolean'Pos (Long), 8);
               Put (Third.all, 2 * Boolean'Pos (Long) + Boolean'Pos (Item.Groups (G).Second > 0), 8);
            end loop;
         end;
      end loop;
      Put (Third.all, 1, 6);
      for Long in Boolean loop
         Put (Third.all, Boolean'Pos (Long), 1);
         Put (Third.all, 0, 32);
         Put (Third.all, Boolean'Pos (Long), 8);
      end loop;
      Put (Third.all, 1, 1);
      declare
         Result : constant Byte_Array :=
           Byte_Array'([2]) & Lacing (Contents (First.all)'Length) & Lacing (Contents (Second.all)'Length)
           & Contents (First.all) & Contents (Second.all) & Contents (Third.all);
      begin
         Free (First);
         Free (Second);
         Free (Third);
         return Result;
      end;
   end Setup;

   -------------------
   -- Configuration --
   -------------------

   overriding procedure Finalize (Item : in out Vorbis_Encoder) is
   begin
      Free_All (Item.Sound);
      Free_All (Item.Lines);
      Free_All (Item.Steps);
      Free (Item.Attacks);
      Free (Item.Values);
      Free (Item.Ears);
   end Finalize;

   --  Bands and posts of a block size.
   procedure Lay_Out (Item : Vorbis_Encoder; Size : in out Size_Record; Reach : Long_Float) is
      Rate  : constant Long_Float := Long_Float (Item.Want.Sample_Rate);
      Hertz : constant Long_Float := 0.5 * Rate / Long_Float (Size.Lines);
      Long  : constant Boolean := Size.Lines >= 256;
      Room  : constant Positive := (if Long then 16 else 8);
      Marks : Numbers (0 .. Max_Posts) := [others => 0];
      Count : Natural := 0;
      Line  : Natural;
      Used  : Natural := 0;
   begin
      Size.Coded := Natural'Min
        (Size.Lines, (Natural (Long_Float'Ceiling (Reach / Hertz)) + Room - 1) / Room * Room);
      --  Half a unit of hearing, but at least four lines.
      Size.Bands := 0;
      Line := 0;
      Size.Edges (0) := 0;
      while Line < Size.Lines loop
         declare
            Start : constant Natural := Line;
         begin
            Line := Line + 4;
            while Line < Size.Lines
              and then (Hearing.Bark (Long_Float (Line) * Hertz) - Hearing.Bark (Long_Float (Start) * Hertz) < 0.5
                        or else Size.Lines - Line < 4)
            loop
               Line := Line + 1;
            end loop;
            Line := Natural'Min (Line, Size.Lines);
            Size.Bands := Size.Bands + 1;
            Size.Edges (Size.Bands) := Line;
            Size.Middle (Size.Bands - 1) := 0.5 * Long_Float (Start + Line) * Hertz;
            Size.Quiet (Size.Bands - 1) :=
              Hearing.Silence (Size.Middle (Size.Bands - 1), Size.Lines, 1.0) / Long_Float (Size.Lines) ** 2;
         end;
      end loop;
      --  Posts in the middle of the bands that are coded, of short blocks and high bands fewer.
      for B in 0 .. Size.Bands - 1 loop
         exit when Size.Edges (B) >= Size.Coded;
         Line := (Size.Edges (B) + Size.Edges (B + 1)) / 2;
         if Line > 0 and then (Count = 0 or else Line - Marks (Count - 1) >= (if Long then 6 else 4)) then
            Marks (Count) := Line;
            Count := Count + 1;
         end if;
      end loop;
      while Count mod Posts_In_Partition /= 0 loop
         --  Fill up with one post more in the widest gap.
         declare
            Wide : Natural := 0;
            Gap  : Integer := 0;
         begin
            for K in 0 .. Count - 1 loop
               if (if K + 1 < Count then Marks (K + 1) else Size.Lines) - Marks (K) > Gap then
                  Gap := (if K + 1 < Count then Marks (K + 1) else Size.Lines) - Marks (K);
                  Wide := K;
               end if;
            end loop;
            for K in reverse Wide + 1 .. Count - 1 loop
               Marks (K + 1) := Marks (K);
            end loop;
            Marks (Wide + 1) := Marks (Wide) + Gap / 2;
            Count := Count + 1;
         end;
      end loop;
      Size.Posts := Count;
      Size.Place (0) := 0;
      Size.Place (1) := Size.Lines;
      --  The list halves the row of posts again and again, so that each is foretold from near ones.
      declare
         Taken : array (0 .. Max_Posts) of Boolean := [others => False];
         Step  : Natural := 1;
         Spot  : Natural;
      begin
         while Step < Count loop
            Step := 2 * Step;
         end loop;
         while Step >= 1 loop
            Spot := Step / 2;
            while Spot < Count loop
               if not Taken (Spot) then
                  Taken (Spot) := True;
                  Size.Place (2 + Used) := Marks (Spot);
                  Used := Used + 1;
               end if;
               Spot := Spot + Step;
            end loop;
            Step := Step / 2;
         end loop;
         for K in 0 .. Count - 1 loop
            if not Taken (K) then
               Size.Place (2 + Used) := Marks (K);
               Used := Used + 1;
            end if;
         end loop;
      end;
      for P in 0 .. Count + 1 loop
         Size.Order (P) := P;
      end loop;
      for P in 1 .. Count + 1 loop
         declare
            Held : constant Integer := Size.Order (P);
            Q    : Natural := P;
         begin
            while Q > 0 and then Size.Place (Size.Order (Q - 1)) > Size.Place (Held) loop
               Size.Order (Q) := Size.Order (Q - 1);
               Q := Q - 1;
            end loop;
            Size.Order (Q) := Held;
         end;
      end loop;
      for P in 2 .. Count + 1 loop
         Size.Low (P) := 0;
         Size.High (P) := 1;
         for Q in 0 .. P - 1 loop
            if Size.Place (Q) < Size.Place (P) and then Size.Place (Q) > Size.Place (Size.Low (P)) then
               Size.Low (P) := Q;
            elsif Size.Place (Q) > Size.Place (P) and then Size.Place (Q) < Size.Place (Size.High (P)) then
               Size.High (P) := Q;
            end if;
         end loop;
      end loop;
   end Lay_Out;

   overriding procedure Configure (Item : in out Vorbis_Encoder; Want : Plan) is
      Per   : constant Long_Float := Long_Float (Want.Bit_Rate) / Long_Float (Want.Channels);
      Rate  : constant Long_Float := Long_Float (Want.Sample_Rate);
      Reach : constant Long_Float :=
        Long_Float'Min (0.5 * Rate,
                        (if Per >= 80_000.0 then 20_000.0
                         elsif Per >= 48_000.0 then 16_000.0 + (Per - 48_000.0) / 8.0
                         else Long_Float'Max (4_000.0, Per / 3.0)));
      Length : constant Positive :=
        (if Want.Sample_Rate >= 26_000 then 1_024 elsif Want.Sample_Rate >= 13_000 then 512 else 256);
      procedure Add (First : Channel_Index; Second : Channel_Count := 0) is
      begin
         Item.Group_Count := Item.Group_Count + 1;
         Item.Groups (Item.Group_Count) := (First, Second);
      end Add;
   begin
      Finalize (Item);
      Item.Want := Want;
      Item.Group_Count := 0;
      case Want.Channels is
         when 1 => Add (1);
         when 2 => Add (1, 2);
         when 3 => Add (1, 3); Add (2);
         when 4 => Add (1, 2); Add (3, 4);
         when 5 => Add (1, 3); Add (2); Add (4, 5);
         when 6 => Add (1, 3); Add (2); Add (4, 5); Add (6);
         when 7 => Add (1, 3); Add (2); Add (4, 5); Add (6); Add (7);
         when others => Add (1, 3); Add (2); Add (4, 5); Add (6, 7); Add (8);
      end case;
      Item.Sizes (True) := (Lines => Length, others => <>);
      Item.Sizes (False) := (Lines => Length / 8, others => <>);
      for Long in Boolean loop
         Lay_Out (Item, Item.Sizes (Long), Reach);
      end loop;
      Item.Long_Plan.Prepare (2 * Length);
      Item.Short_Plan.Prepare (Length / 4);
      Item.Sound := new Channel_Reals (1 .. Want.Channels);
      Item.Lines := new Channel_Reals (1 .. Want.Channels);
      Item.Steps := new Channel_Reals (1 .. Want.Channels);
      for C in 1 .. Want.Channels loop
         Item.Sound (C) := new Real_Array'(0 .. 8 * Max_Lines - 1 => 0.0);
         Item.Lines (C) := new Real_Array'(0 .. Max_Lines - 1 => 0.0);
         Item.Steps (C) := new Real_Array'(0 .. Max_Lines - 1 => 0.0);
      end loop;
      Item.Attacks := new Numbers'(0 .. 8 * Max_Lines / Hearing.Part_Length - 1 => 0);
      Item.Values := new Numbers'(0 .. Max_Lines * Want.Channels - 1 => 0);
      Item.Ears := new Listeners (1 .. Want.Channels);
      --  Half a long block of silence comes first.
      Item.Origin := -Long_Long_Integer (Length);
      Item.Filled := Length;
      Item.Given := 0;
      Item.Center := 0;
      Item.Ending := False;
      Item.Started := False;
      Item.Long := False;
      Item.Before := False;
      Item.Frames := 0;
      Item.Settled := 0;
      Item.Saved := 0.0;
      Item.Average := Long_Float (Want.Bit_Rate) / Rate;
      Item.Factor := 0.0;
   end Configure;

   overriding procedure Encode
     (Item   : in out Vorbis_Encoder;
      Input  : Channel_Rooms;
      Frames : Positive;
      Output : in out Bit_Writers.Writer)
   is
      pragma Unreferenced (Output);
      Parts  : constant Natural := Item.Filled / Hearing.Part_Length;
      Sudden : Boolean;
      Gone   : Natural;
   begin
      --  Forget what lies before the next block.
      Gone := Natural (Long_Long_Integer'Max
        (0, Item.Center - Long_Long_Integer (Item.Sizes (True).Lines) - Item.Origin));
      Gone := Gone / Hearing.Part_Length * Hearing.Part_Length;
      if Gone > 0 then
         for S of Item.Sound.all loop
            S (0 .. Item.Filled - Gone - 1) := S (Gone .. Item.Filled - 1);
         end loop;
         Item.Attacks (0 .. Parts - Gone / Hearing.Part_Length - 1) :=
           Item.Attacks (Gone / Hearing.Part_Length .. Parts - 1);
         Item.Filled := Item.Filled - Gone;
         Item.Origin := Item.Origin + Long_Long_Integer (Gone);
      end if;
      for P in 0 .. Portion / Hearing.Part_Length - 1 loop
         Item.Attacks (Item.Filled / Hearing.Part_Length + P) := 0;
      end loop;
      for C in Item.Sound'Range loop
         for K in 0 .. Portion - 1 loop
            Item.Sound (C) (Item.Filled + K) := (if K < Frames then Input (C).Values (K) else 0.0);
         end loop;
         for P in 0 .. Portion / Hearing.Part_Length - 1 loop
            Hearing.Follow
              (Item.Ears (C),
               Item.Sound (C) (Item.Filled + P * Hearing.Part_Length
                               .. Item.Filled + (P + 1) * Hearing.Part_Length - 1), Sudden);
            if Sudden then
               Item.Attacks (Item.Filled / Hearing.Part_Length + P) := 1;
            end if;
         end loop;
      end loop;
      Item.Filled := Item.Filled + Portion;
      Item.Given := Item.Given + Long_Long_Integer (Frames);
   end Encode;

   -------------
   -- A block --
   -------------

   --  The steps of the lines of a channel, from what is hidden there.
   procedure Listen (Size : Size_Record; Lines : Real_Array; Steps : in out Real_Array) is
      subtype Band_Values is Real_Array (0 .. Size.Bands - 1);
      Energy, Logs, Widths, Allowed : Band_Values := [others => 0.0];
      Flat                          : Hearing.Flags (Band_Values'Range);
   begin
      for B in Band_Values'Range loop
         for K in Size.Edges (B) .. Size.Edges (B + 1) - 1 loop
            Energy (B) := Energy (B) + Lines (K) ** 2;
            Logs (B) := Logs (B) + Log (Lines (K) ** 2 + 1.0E-20);
         end loop;
         Widths (B) := Long_Float (Size.Edges (B + 1) - Size.Edges (B));
      end loop;
      Hearing.Hide (Energy, Logs, Widths, Size.Middle (Band_Values'Range), Size.Quiet (Band_Values'Range), Allowed,
                    Flat);
      --  Uniform steps make noise of a twelfth of their square.
      for B in Band_Values'Range loop
         for K in Size.Edges (B) .. Size.Edges (B + 1) - 1 loop
            Steps (K) := 0.5 * Log (12.0 * Allowed (B) / Widths (B) * Sqrt (Widths (B) / 8.0));
         end loop;
      end loop;
   end Listen;

   --  Half a decibel or so for each number of the table of floors; the floors here use every other one.
   Per_Number : constant Long_Float := Log (Internal.Vorbis.Inverse_dB (0)) / (-255.0);

   type Post_Values is array (0 .. Max_Posts + 1) of Integer;

   --  Fit the posts to the wanted steps, write them and put the steps that the decoder will use into Steps.
   procedure Put_Floor_Curve
     (Size : Size_Record; Factor : Long_Float; Steps : in out Real_Array; Output : in out Packer)
   is
      Wanted, Final, Told : Post_Values := [others => 0];
      Used                : array (0 .. Max_Posts + 1) of Boolean := [0 .. 1 => True, others => False];

      function Between (P : Natural) return Integer is
         X0  : constant Integer := Size.Place (Size.Low (P));
         X1  : constant Integer := Size.Place (Size.High (P));
         Y0  : constant Integer := Final (Size.Low (P));
         Y1  : constant Integer := Final (Size.High (P));
         Off : constant Integer := abs (Y1 - Y0) * (Size.Place (P) - X0) / (X1 - X0);
      begin
         return (if Y1 < Y0 then Y0 - Off else Y0 + Off);
      end Between;
   begin
      for S in 0 .. Size.Posts + 1 loop
         declare
            P     : constant Natural := Size.Order (S);
            From  : constant Natural :=
              (if S = 0 then 0 else (Size.Place (Size.Order (S - 1)) + Size.Place (P)) / 2);
            To    : constant Natural := Natural'Max
              (From + 1, (if S = Size.Posts + 1 then Size.Lines
                          else (Size.Place (Size.Order (S + 1)) + Size.Place (P) + 1) / 2));
            Sum   : Long_Float := 0.0;
         begin
            for K in Natural'Min (From, Size.Lines - 1) .. Natural'Min (To, Size.Lines) - 1 loop
               Sum := Sum + Steps (K);
            end loop;
            Sum := Sum / Long_Float (Natural'Min (To, Size.Lines) - Natural'Min (From, Size.Lines - 1)) + Factor;
            Wanted (P) := Integer'Max
              (0, Integer'Min (127, Integer
                (Long_Float'Max (-1.0, Long_Float'Min (300.0, 127.5 + Sum / (2.0 * Per_Number))))));
         end;
      end loop;
      Final (0) := Wanted (0);
      Final (1) := Wanted (1);
      for P in 2 .. Size.Posts + 1 loop
         declare
            Guess : constant Integer := Between (P);
            Above : constant Integer := 128 - Guess;
            Room  : constant Integer := Integer'Min (Above, Guess);
            Off   : constant Integer := Wanted (P) - Guess;
         begin
            if abs Off <= 1 then
               Final (P) := Guess;
            else
               Final (P) := Wanted (P);
               Used (P) := True;
               Used (Size.Low (P)) := True;
               Used (Size.High (P)) := True;
               Told (P) :=
                 (if Off > 0 then (if Off < Room then 2 * Off else Off + Room)
                  elsif abs Off <= Room then 2 * abs Off - 1
                  else Room + abs Off - 1);
            end if;
         end;
      end loop;
      Put (Output, 1, 1);
      Put (Output, Final (0), 7);
      Put (Output, Final (1), 7);
      for Part in 0 .. Size.Posts / Posts_In_Partition - 1 loop
         declare
            Choice : Natural := 0;
            Kind   : array (0 .. Posts_In_Partition - 1) of Natural;
         begin
            for K in reverse Kind'Range loop
               declare
                  Value : constant Natural := Told (2 + Part * Posts_In_Partition + K);
               begin
                  Kind (K) := (if Value = 0 then 0 elsif Value < 8 then 1 elsif Value < 32 then 2 else 3);
                  Choice := 4 * Choice + Kind (K);
               end;
            end loop;
            Put_Entry (Output, (if Part = 0 then First_Choice else Other_Choice), Choice);
            for K in Kind'Range loop
               if Kind (K) > 0 then
                  Put_Entry (Output,
                             (case Kind (K) is when 1 => Values_7, when 2 => Values_31, when others => Values_127),
                             Told (2 + Part * Posts_In_Partition + K));
               end if;
            end loop;
         end;
      end loop;
      --  Draw the lines between the posts in use, in whole numbers as the decoder does.
      declare
         Last : Natural := 0;
      begin
         for S in 1 .. Size.Posts + 1 loop
            if Used (Size.Order (S)) then
               declare
                  P    : constant Natural := Size.Order (S);
                  X0   : constant Integer := Size.Place (Last);
                  X1   : constant Integer := Size.Place (P);
                  Y0   : constant Integer := 2 * Final (Last);
                  Dy   : constant Integer := 2 * Final (P) - Y0;
                  Base : constant Integer := Dy / (X1 - X0);
                  Rest : constant Integer := abs Dy - abs Base * (X1 - X0);
                  Y    : Integer := Y0;
                  Over : Integer := 0;
               begin
                  for X in X0 .. X1 - 1 loop
                     if X > X0 then
                        Over := Over + Rest;
                        if Over >= X1 - X0 then
                           Over := Over - (X1 - X0);
                           Y := Y + (if Dy < 0 then Base - 1 else Base + 1);
                        else
                           Y := Y + Base;
                        end if;
                     end if;
                     Steps (X) := Internal.Vorbis.Inverse_dB (Y);
                  end loop;
                  Last := P;
               end;
            end if;
         end loop;
      end;
   end Put_Floor_Curve;

   --  The smallest logarithm of the factor of the steps.
   Least_Factor : constant := -6.0;

   --  Write Count values from First of a partition with a book, and leave the rest in Values. With no Output the bits
   --  are only counted.
   function Bits_In (Values : in out Numbers; First, Count : Natural; Name : Book_Name; Output : access Packer)
     return Natural
   is
      Form   : Book_Form renames Forms (Name);
      Radix  : constant Positive := 2 * Form.Largest + 1;
      Place  : Natural := First;
      Symbol : Natural;
      Scale  : Positive;
      Part   : Integer;
      Total  : Natural := 0;
   begin
      while Place < First + Count loop
         Symbol := 0;
         Scale := 1;
         for K in 0 .. Form.Dimensions - 1 loop
            Part := (if Form.Step = 1 then Values (Place + K)
                     elsif Values (Place + K) >= 0 then (Values (Place + K) + Form.Step / 2) / Form.Step
                     else -((Form.Step / 2 - Values (Place + K)) / Form.Step));
            Part := Integer'Max (-Form.Largest, Integer'Min (Form.Largest, Part));
            Values (Place + K) := Values (Place + K) - Part * Form.Step;
            Symbol := Symbol + (Part + Form.Largest) * Scale;
            Scale := Scale * Radix;
         end loop;
         if Output /= null then
            Put_Entry (Output.all, Name, Symbol);
         end if;
         Total := Total + Code (Name) (Symbol).Size;
         Place := Place + Form.Dimensions;
      end loop;
      return Total;
   end Bits_In;

   --  Write the residue of a group of channels, whose values are given one channel after the other.
   procedure Put_Lines (Values : Numbers; Long, Pair : Boolean; Output : access Packer) is
      Part  : constant Positive := Partition (Long, Pair);
      Parts : constant Natural := Values'Length / Part;
      Class : Numbers (0 .. Parts + 1) := [others => 0];
      Left  : Numbers := Values;
      Trial : Numbers (0 .. Part - 1);
      Peak  : Natural;
      Bits  : Natural;
      Least : Natural;
      Name  : constant Book_Name := (if Pair then Classes_Pair else Classes_Single);
   begin
      for P in 0 .. Parts - 1 loop
         Peak := 0;
         for K in P * Part .. (P + 1) * Part - 1 loop
            Peak := Natural'Max (Peak, abs Values (Values'First + K));
         end loop;
         if Peak > 0 then
            Least := Natural'Last;
            for C in 1 .. Classes - 1 loop
               if Peaks (C) >= Peak then
                  Trial := Values (Values'First + P * Part .. Values'First + (P + 1) * Part - 1);
                  Bits := 0;
                  for Book of Class_Books (C) loop
                     exit when Book < 0;
                     Bits := Bits + Bits_In (Trial, 0, Part, Book_Name'Val (Book), null);
                  end loop;
                  if Bits < Least then
                     Least := Bits;
                     Class (P) := C;
                  end if;
                  exit when Peaks (C) >= 4 * Peak + 3;
               end if;
            end loop;
         end if;
      end loop;
      for Pass in Pass_Books'Range loop
         for P in 0 .. Parts - 1 loop
            if Pass = 0 and then P mod 2 = 0 then
               Put_Entry (Output.all, Name, Class (P) * Classes + Class (P + 1));
            end if;
            if Class_Books (Class (P)) (Pass) >= 0 then
               Bits := Bits_In (Left, Left'First + P * Part, Part, Book_Name'Val (Class_Books (Class (P)) (Pass)),
                                Output);
            end if;
         end loop;
      end loop;
   end Put_Lines;

   --  Write the block around Center; Next is the size of the one after it.
   procedure Encode_Block (Item : in out Vorbis_Encoder; Next : Boolean; Output : in out Bit_Writers.Writer) is
      Size   : Size_Record renames Item.Sizes (Item.Long);
      M      : constant Positive := Size.Lines;
      Left   : constant Positive := Integer'Min (M, Item.Sizes (Item.Before).Lines);
      Right  : constant Positive := Integer'Min (M, Item.Sizes (Next).Lines);
      Start  : constant Integer := Integer (Item.Center - Item.Origin) - M;
      Packet : Packer_Access := new Packer;
      Part   : Real_Array (0 .. 2 * M - 1);
      Silent : array (1 .. Item.Want.Channels) of Boolean := [others => True];
      Used   : Long_Float;
      Excess : Long_Float;

      --  The slope of a window whose changing part has Length samples.
      function Slope (K, Length : Integer) return Long_Float is
        (if K < 0 then 0.0 elsif K >= Length then 1.0
         else Sin (0.5 * Pi * Sin (Pi * (Long_Float (K) + 0.5) / Long_Float (2 * Length)) ** 2));

      --  Differences of a pair may be twice as large as its values.
      Most : constant Long_Float := Long_Float (Largest_Value / 2);

      function Rounded (X : Long_Float) return Integer is
         Size : constant Integer := Integer (Long_Float'Floor (Long_Float'Min (abs X + 0.42, Most)));
      begin
         return (if X < 0.0 then -Size else Size);
      end Rounded;

      --  Make the packet with the current factor. Excess becomes how much larger than the largest value one was.
      procedure Pack is
         Floors : array (1 .. Item.Want.Channels) of Real_Access := [others => null];
      begin
         Packet.all := (others => <>);
         Excess := 0.0;
         Put (Packet.all, 0, 1);
         Put (Packet.all, Boolean'Pos (Item.Long), 1);
         if Item.Long then
            Put (Packet.all, Boolean'Pos (Item.Before), 1);
            Put (Packet.all, Boolean'Pos (Next), 1);
         end if;
         for C in 1 .. Item.Want.Channels loop
            if Silent (C) then
               Put (Packet.all, 0, 1);
            else
               Floors (C) := new Real_Array'(Item.Steps (C).all);
               Put_Floor_Curve (Size, Item.Factor, Floors (C).all, Packet.all);
               for K in 0 .. Size.Coded - 1 loop
                  Excess := Long_Float'Max (Excess, abs Item.Lines (C) (K) / Floors (C) (K) / Most);
               end loop;
            end if;
         end loop;
         for G in 1 .. Item.Group_Count loop
            declare
               One    : constant Channel_Index := Item.Groups (G).First;
               Two    : constant Channel_Count := Item.Groups (G).Second;
               Values : Numbers (0 .. Size.Coded * (if Two > 0 then 2 else 1) - 1) := [others => 0];
               A, B   : Integer;
            begin
               if not (Silent (One) and then (Two = 0 or else Silent (Two))) then
                  for K in 0 .. Size.Coded - 1 loop
                     A := (if Silent (One) then 0 else Rounded (Item.Lines (One) (K) / Floors (One) (K)));
                     if Two = 0 then
                        Values (K) := A;
                     else
                        B := (if Silent (Two) then 0 else Rounded (Item.Lines (Two) (K) / Floors (Two) (K)));
                        --  Square polar coupling: the larger one and the difference.
                        if abs A > abs B then
                           Values (2 * K) := A;
                           Values (2 * K + 1) := (if A > 0 then A - B else B - A);
                        else
                           Values (2 * K) := B;
                           Values (2 * K + 1) := (if B > 0 then A - B else B - A);
                        end if;
                     end if;
                  end loop;
                  Put_Lines (Values, Item.Long, Two > 0, Packet);
               end if;
            end;
         end loop;
         Used := Long_Float (8 * Contents (Packet.all)'Length);
         for Floor of Floors loop
            Free (Floor);
         end loop;
      exception
         when others =>
            for Floor of Floors loop
               Free (Floor);
            end loop;
            raise;
      end Pack;
   begin
      for C in 1 .. Item.Want.Channels loop
         for K in Part'Range loop
            Part (K) := Item.Sound (C) (Start + K)
              * (if K < M then Slope (K - (M - Left) / 2, Left) else Slope (2 * M - 1 - K - (M - Right) / 2, Right));
         end loop;
         if Item.Long then
            Item.Long_Plan.Forward (Part, Item.Lines (C) (0 .. M - 1));
         else
            Item.Short_Plan.Forward (Part, Item.Lines (C) (0 .. M - 1));
         end if;
         for K in 0 .. M - 1 loop
            Item.Lines (C) (K) := Item.Lines (C) (K) * 2.0 / Long_Float (M);
            Silent (C) := Silent (C) and then abs Item.Lines (C) (K) < 1.0E-6;
         end loop;
         Listen (Size, Item.Lines (C).all, Item.Steps (C).all);
      end loop;
      for G in 1 .. Item.Group_Count loop
         if Item.Groups (G).Second > 0 then
            declare
               A : Real_Array renames Item.Steps (Item.Groups (G).First).all;
               B : Real_Array renames Item.Steps (Item.Groups (G).Second).all;
               Both : Long_Float;
            begin
               --  Channels that are alike get the same steps, so that their values are alike too.
               for K in 0 .. M - 1 loop
                  if abs (A (K) - B (K)) < 0.6 then
                     Both := Long_Float'Min (A (K), B (K)) + 0.25 * abs (A (K) - B (K));
                     A (K) := Both;
                     B (K) := Both;
                  end if;
               end loop;
            end;
         end if;
      end loop;
      Item.Frames := (if Item.Started then (M + Item.Sizes (Item.Before).Lines) / 2 else 0);
      Pack;
      --  The first second starts with a guess: come close to the rate at once.
      if Item.Settled < Item.Want.Sample_Rate and then (for some S of Silent => not S) then
         declare
            Due  : constant Long_Float :=
              Item.Average * Long_Float (if Item.Frames > 0 then Item.Frames else M);
            Step : Long_Float := 1.0;
            Up   : Boolean := False;
         begin
            for Trial in 1 .. 8 loop
               exit when Used in 0.7 * Due .. 1.6 * Due or else (Used < Due and then Item.Factor <= Least_Factor);
               if Trial > 1 and then Up /= (Used > Due) then
                  Step := 0.5 * Step;
               end if;
               Up := Used > Due;
               Item.Factor := Long_Float'Max (Least_Factor, Item.Factor + (if Up then Step else -Step));
               Pack;
            end loop;
         end;
      end if;
      --  A value too large to be written needs larger steps.
      for Trial in 1 .. 4 loop
         exit when Excess <= 1.0;
         Item.Factor := Item.Factor + Log (Excess) + 0.05;
         Pack;
      end loop;
      Output.Put_Bytes (Contents (Packet.all));
      Free (Packet);
      if (for some S of Silent => not S) and then Item.Frames > 0 then
         declare
            Share : constant Long_Float := Long_Float (Item.Frames);
            Due   : constant Long_Float := Item.Average * Share;
         begin
            Item.Settled := Natural'Min (Item.Settled + Item.Frames, Item.Want.Sample_Rate);
            --  Follow the average over some seconds, and quickly in the first one.
            Item.Saved := Long_Float'Max
              (-4.0 * Item.Average * Long_Float (Item.Want.Sample_Rate),
               Long_Float'Min (4.0 * Item.Average * Long_Float (Item.Want.Sample_Rate), Item.Saved + Due - Used));
            Item.Factor := Long_Float'Max
              (Least_Factor, Item.Factor
                 - (if Item.Settled < Item.Want.Sample_Rate then 0.12 else 0.015)
                   * Share / 1_024.0 * Long_Float'Max (-2.0, Long_Float'Min (1.0, (Due - Used) / Due))
                 - 0.000_4 * Share / 1_024.0
                   * Long_Float'Max (-20.0, Long_Float'Min (20.0, Item.Saved / (Item.Average * 1_024.0))));
         end;
      end if;
   exception
      when others =>
         Free (Packet);
         raise;
   end Encode_Block;

   overriding procedure Continue
     (Item : in out Vorbis_Encoder; Final : Boolean; Output : in out Bit_Writers.Writer; Done : out Boolean)
   is
      Long  : constant Positive := Item.Sizes (True).Lines;
      Short : constant Positive := Item.Sizes (False).Lines;
      None  : constant Channel_Rooms (1 .. Item.Want.Channels) := [others => <>];
      Next  : Boolean;
      From, To : Integer;
   begin
      Done := Item.Given = 0
        or else Item.Center - Long_Long_Integer (if Item.Started then Item.Sizes (Item.Before).Lines / 2
                                                    + Item.Sizes (Item.Long).Lines / 2 else 1) >= Item.Given;
      if Done then
         return;
      end if;
      --  The next block has to be known, and for its size all that a long one there would cover.
      while Item.Center - Item.Origin + Long_Long_Integer (3 * Long) > Long_Long_Integer (Item.Filled) loop
         if not Final then
            Done := True;
            return;
         end if;
         declare
            Before : constant Long_Long_Integer := Item.Given;
            Silence : Channel_Rooms := None;
         begin
            for S of Silence loop
               S.Values := new Buffers.Float_Samples'(0 .. 0 => 0.0);
            end loop;
            Encode (Item, Silence, 1, Output);
            for S of Silence loop
               Free (S.Values);
            end loop;
            Item.Given := Before;
         end;
      end loop;
      From := Integer (Item.Center - Item.Origin) + (Item.Sizes (Item.Long).Lines - Short) / 2;
      To := Integer (Item.Center - Item.Origin) + (Item.Sizes (Item.Long).Lines + Long) / 2 + (Long + Short) / 2;
      Next := (for all P in From / Hearing.Part_Length .. (To - 1) / Hearing.Part_Length => Item.Attacks (P) = 0);
      Encode_Block (Item, Next, Output);
      Item.Center := Item.Center + Long_Long_Integer ((Item.Sizes (Item.Long).Lines + Item.Sizes (Next).Lines) / 2);
      Item.Before := Item.Long;
      Item.Long := Next;
      Item.Started := True;
   end Continue;

end Audiolib.Internal.Encoders.Vorbis;
