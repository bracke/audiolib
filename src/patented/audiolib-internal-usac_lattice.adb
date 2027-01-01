with Audiolib.Internal.USAC_Tables;

package body Audiolib.Internal.USAC_Lattice is

   use USAC_Bits;

   package T renames Audiolib.Internal.USAC_Tables;

   function Unary (Bits : in out USAC_Bits.Reader; Data : Byte_Array) return Natural is
      Ones : Natural := 0;
   begin
      while Flag (Bits, Data) loop
         Ones := Ones + 1;
         if Ones >= Max_Book then
            Bits.Overrun := True;
            return 0;
         end if;
      end loop;
      return (if Ones = 0 then 0 else Ones + 1);
   end Unary;

   --  The last entry of a rising list that is not above Value.
   function Last_Not_Above (List : T.Index_List; First, Count, Value : Natural) return Natural is
      Result : Natural := First;
   begin
      for I in First + 1 .. First + Count - 1 loop
         exit when List (I) > Value;
         Result := I;
      end loop;
      return Result;
   end Last_Not_Above;

   --  The arrangement number Rank of the values of Value.
   procedure Arrange (Rank : Natural; Value : in out Point) is
      type Count_List is array (0 .. 7) of Natural;
      Kinds   : Point := [others => 0];        --  the different values, in the order they first occur
      Left_Of : Count_List := [others => 0];   --  how often each is still to be placed
      Count   : Natural := 0;
      Ways    : Positive := 1;                 --  the arrangements of what is left
      Rest    : Natural;
      Part    : Natural;
   begin
      for V of Value loop
         declare
            Found : Boolean := False;
         begin
            for K in 0 .. Count - 1 loop
               if Kinds (K) = V then
                  Left_Of (K) := Left_Of (K) + 1;
                  Found := True;
               end if;
            end loop;
            if not Found then
               Kinds (Count) := V;
               Left_Of (Count) := 1;
               Count := Count + 1;
            end if;
         end;
      end loop;
      for N in 2 .. 8 loop
         Ways := Ways * N;
      end loop;
      for K in 0 .. Count - 1 loop
         for N in 2 .. Left_Of (K) loop
            Ways := Ways / N;
         end loop;
      end loop;
      Rest := Rank mod Ways;
      for Place in Value'Range loop
         for K in 0 .. Count - 1 loop
            --  The arrangements that go on with this value.
            Part := Ways * Left_Of (K) / (8 - Place);
            if Rest < Part then
               Value (Place) := Kinds (K);
               Left_Of (K) := Left_Of (K) - 1;
               Ways := Part;
               exit;
            end if;
            Rest := Rest - Part;
         end loop;
      end loop;
   end Arrange;

   --  A point of the codebooks 0 to 4.
   function Base_Point (Book, Index : Natural) return Point is
      Leader : Natural;
      Signed : Natural;
      Result : Point;
   begin
      if Book < 2 then
         return [others => 0];
      end if;
      Leader := (if Book = 4 then T.Leaders_4 (Last_Not_Above (T.First_Index_4, 0, T.First_Index_4'Length, Index))
                 else T.Leaders_3 (Last_Not_Above (T.First_Index_3, 0, T.First_Index_3'Length, Index)));
      Signed := Last_Not_Above (T.First_Rank, T.First_Signed (Leader), T.Signed_Count (Leader), Index);
      for I in Result'Range loop
         Result (I) := T.Leaders (Leader, I + 1);
         if T.Signs (Signed) / 2 ** (7 - I) mod 2 = 1 then
            Result (I) := -Result (I);
         end if;
      end loop;
      Arrange (Index - T.First_Rank (Signed), Result);
      return Result;
   end Base_Point;

   type Real_Point is array (0 .. 7) of Long_Float;

   --  The nearest point whose components are even, with a sum divisible by four.
   function Nearest_Even (X : Real_Point) return Point is
      Result  : Point;
      Sum     : Integer := 0;
      Worst   : Natural := 0;
      Largest : Long_Float := -1.0;
   begin
      for I in X'Range loop
         --  Halfway cases go away from zero.
         Result (I) := 2 * Integer (Long_Float'Floor (abs X (I) * 0.5 + 0.5));
         if X (I) < 0.0 then
            Result (I) := -Result (I);
         end if;
         Sum := Sum + Result (I);
         if abs (X (I) - Long_Float (Result (I))) > Largest then
            Largest := abs (X (I) - Long_Float (Result (I)));
            Worst := I;
         end if;
      end loop;
      if Sum mod 4 /= 0 then
         Result (Worst) := Result (Worst) + (if X (Worst) < Long_Float (Result (Worst)) then -2 else 2);
      end if;
      return Result;
   end Nearest_Even;

   --  The nearest point of the lattice.
   function Nearest (X : Real_Point) return Point is
      Even : constant Point := Nearest_Even (X);
      Odd  : Point := Nearest_Even ([for I in 0 .. 7 => X (I) - 1.0]);
      A, B : Long_Float := 0.0;
   begin
      for I in X'Range loop
         Odd (I) := Odd (I) + 1;
         A := A + (X (I) - Long_Float (Even (I))) ** 2;
         B := B + (X (I) - Long_Float (Odd (I))) ** 2;
      end loop;
      return (if A < B then Even else Odd);
   end Nearest;

   procedure Read (Bits : in out USAC_Bits.Reader; Data : Byte_Array; Book : Natural; Value : out Point) is
      Doublings : constant Natural := (if Book > 4 then (Book - 3) / 2 else 0);
      Scale     : constant Positive := 2 ** Doublings;
      Index     : constant Natural := Get (Bits, Data, 4 * (Book - 2 * Doublings));
      Digit     : Point;
      Coset     : Point;
      Place     : Real_Point;
      Near      : Point;
   begin
      Value := Base_Point (Book - 2 * Doublings, Index);
      if Doublings = 0 then
         return;
      end if;
      for D of Digit loop
         D := Get (Bits, Data, Doublings);
      end loop;
      --  The extension names a point modulo Scale times the lattice; the one within the lattice's cell is meant.
      Coset := [others => Digit (7)];
      for I in 1 .. 6 loop
         Coset (I) := Coset (I) + 2 * Digit (I);
         Coset (0) := Coset (0) + 2 * Digit (I);
      end loop;
      Coset (0) := Coset (0) + 4 * Digit (0);
      for I in Place'Range loop
         Place (I) := Long_Float (Coset (I) - (if I = 0 then 2 else 0)) / Long_Float (Scale);
      end loop;
      Near := Nearest (Place);
      for I in Value'Range loop
         Value (I) := Scale * Value (I) + Coset (I) - Scale * Near (I);
      end loop;
   end Read;

end Audiolib.Internal.USAC_Lattice;
