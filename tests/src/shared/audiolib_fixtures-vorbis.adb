with Ada.Containers.Vectors;

package body Audiolib_Fixtures.Vorbis is

   use Interfaces;
   use type Ada.Streams.Stream_Element_Offset;

   ---------------------------------------------------------------------------------------------------------------
   --  Bits.

   procedure Put_Bits (W : in out Bit_Writer; Value : Unsigned_64; Count : Natural) is
   begin
      for K in 0 .. Count - 1 loop
         if (Shift_Right (Value, K) and 1) = 1 then
            W.Accum := W.Accum or Shift_Left (1, W.Fill);
         end if;
         W.Fill := W.Fill + 1;
         if W.Fill = 8 then
            W.Data.Append (Byte (W.Accum));
            W.Accum := 0;
            W.Fill := 0;
         end if;
      end loop;
   end Put_Bits;

   function Bytes (W : Bit_Writer) return Byte_Array is
      B : Builder;
   begin
      for X of W.Data loop
         B.U8 (Natural (X));
      end loop;
      if W.Fill > 0 then
         B.U8 (Natural (W.Accum));
      end if;
      return B.To_Array;
   end Bytes;

   procedure Put (W : in out Bit_Writer; Value : Natural; Count : Natural) is
   begin
      Put_Bits (W, Unsigned_64 (Value), Count);
   end Put;

   procedure Put_Text (W : in out Bit_Writer; Value : String) is
   begin
      for C of Value loop
         Put (W, Character'Pos (C), 8);
      end loop;
   end Put_Text;

   function Ilog (Value : Natural) return Natural is
      V      : Natural := Value;
      Result : Natural := 0;
   begin
      while V > 0 loop
         Result := Result + 1;
         V := V / 2;
      end loop;
      return Result;
   end Ilog;

   --  The seeded generator: xorshift32.
   procedure Next (State : in out Unsigned_32; Value : out Unsigned_32) is
   begin
      State := State xor Shift_Left (State, 13);
      State := State xor Shift_Right (State, 17);
      State := State xor Shift_Left (State, 5);
      Value := State;
   end Next;

   function Draw (State : in out Unsigned_32; Bound : Positive) return Natural is
      V : Unsigned_32;
   begin
      Next (State, V);
      return Natural (V mod Unsigned_32 (Bound));
   end Draw;

   function Mix (A, B : Unsigned_32) return Unsigned_32 is
      S : Unsigned_32 := A * 16#9E37_79B9# + B * 16#85EB_CA6B# + 16#2545_F491#;
      V : Unsigned_32;
   begin
      if S = 0 then
         S := 1;
      end if;
      for K in 1 .. 3 loop
         Next (S, V);
      end loop;
      return S;
   end Mix;

   ---------------------------------------------------------------------------------------------------------------
   --  Codebooks.

   package Natural_Vectors is new Ada.Containers.Vectors (Natural, Natural);

   type Book is record
      Dimensions    : Positive := 1;
      Lengths       : Natural_Vectors.Vector;   --  0: unused
      Lookup        : Natural := 0;
      Minimum       : Unsigned_32 := 0;          --  float32 bits (§9.2.2)
      Delta_Value   : Unsigned_32 := 0;
      Value_Bits    : Positive := 1;
      Sequence      : Boolean := False;
      Multiplicands : Natural_Vectors.Vector;
      Ordered       : Boolean := False;
   end record;

   function Entries (B : Book) return Natural is (Natural (B.Lengths.Length));

   --  The float32_unpack encoding of Sign, Mantissa and Exponent: Mantissa * 2 ** (Exponent - 788).
   function Pack (Mantissa : Natural; Exponent : Natural; Negative : Boolean := False) return Unsigned_32 is
     ((if Negative then 16#8000_0000# else 0) or Shift_Left (Unsigned_32 (Exponent), 21) or Unsigned_32 (Mantissa));

   function Lookup1_Values (Entries : Natural; Dimensions : Positive) return Natural is
      R : Natural := 0;
   begin
      while (R + 1) ** Dimensions <= Entries loop
         R := R + 1;
      end loop;
      return R;
   end Lookup1_Values;

   --  The codeword of every entry (Vorbis I §3.2.1): in entry order, the lowest codeword of its length that
   --  neither has an assigned codeword as prefix nor is one's prefix.
   function Codewords (B : Book) return Natural_Vectors.Vector is
      Result : Natural_Vectors.Vector;
   begin
      for E in 0 .. Entries (B) - 1 loop
         declare
            L : constant Natural := B.Lengths (E);
         begin
            Result.Append (0);
            if L > 0 then
               for C in 0 .. 2 ** L - 1 loop
                  declare
                     Free : Boolean := True;
                  begin
                     for F in 0 .. E - 1 loop
                        declare
                           LF : constant Natural := B.Lengths (F);
                           CF : constant Natural := Result (F);
                        begin
                           if LF > 0 then
                              if LF <= L then
                                 Free := Free and then C / 2 ** (L - LF) /= CF;
                              else
                                 Free := Free and then CF / 2 ** (LF - L) /= C;
                              end if;
                           end if;
                        end;
                        exit when not Free;
                     end loop;
                     if Free then
                        Result.Replace_Element (E, C);
                        exit;
                     end if;
                  end;
               end loop;
            end if;
         end;
      end loop;
      return Result;
   end Codewords;

   procedure Put_Book (W : in out Bit_Writer; B : Book; Bad_Sync : Boolean := False; Lookup : Integer := -1) is
      Sparse : constant Boolean := (for some L of B.Lengths => L = 0);
   begin
      Put (W, (if Bad_Sync then 16#56_4343# else 16#56_4342#), 24);
      Put (W, B.Dimensions, 16);
      Put (W, Entries (B), 24);
      Put (W, (if B.Ordered then 1 else 0), 1);
      if B.Ordered then
         declare
            Current : Natural := 0;
            Length  : Natural := B.Lengths (0);
         begin
            Put (W, Length - 1, 5);
            while Current < Entries (B) loop
               declare
                  Number : Natural := 0;
               begin
                  while Current + Number < Entries (B) and then B.Lengths (Current + Number) = Length loop
                     Number := Number + 1;
                  end loop;
                  Put (W, Number, Ilog (Entries (B) - Current));
                  Current := Current + Number;
                  Length := Length + 1;
               end;
            end loop;
         end;
      else
         Put (W, (if Sparse then 1 else 0), 1);
         for L of B.Lengths loop
            if Sparse then
               Put (W, (if L > 0 then 1 else 0), 1);
            end if;
            if L > 0 then
               Put (W, L - 1, 5);
            end if;
         end loop;
      end if;
      Put (W, (if Lookup >= 0 then Lookup else B.Lookup), 4);
      if B.Lookup > 0 and then Lookup < 0 then
         Put_Bits (W, Unsigned_64 (B.Minimum), 32);
         Put_Bits (W, Unsigned_64 (B.Delta_Value), 32);
         Put (W, B.Value_Bits - 1, 4);
         Put (W, (if B.Sequence then 1 else 0), 1);
         for M of B.Multiplicands loop
            Put (W, M, B.Value_Bits);
         end loop;
      end if;
   end Put_Book;

   procedure Put_Codeword (W : in out Bit_Writer; B : Book; Words : Natural_Vectors.Vector; E : Natural) is
      L : constant Natural := B.Lengths (E);
      C : constant Natural := Words (E);
   begin
      for K in reverse 0 .. L - 1 loop
         Put (W, (C / 2 ** K) mod 2, 1);
      end loop;
   end Put_Codeword;

   procedure Append_Run (V : in out Natural_Vectors.Vector; Count : Natural; Length : Natural) is
   begin
      for K in 1 .. Count loop
         V.Append (Length);
      end loop;
   end Append_Run;

   ---------------------------------------------------------------------------------------------------------------
   --  The setup.

   Y_Book        : constant := 0;   --  floor 1 values, 64 entries
   Master_Book   : constant := 1;   --  floor 1 class master, 8 entries
   Class_Book    : constant := 2;   --  residue classifications, 9 entries of 2 dimensions
   Main_Book     : constant := 3;   --  residue pass 0
   Second_Book   : constant := 4;   --  residue pass 3
   LSP_Book      : constant := 5;   --  floor 0 coefficients
   Single_Book   : constant := 6;   --  one used entry, referenced by nothing
   Last_Book     : constant := 6;

   Classifications : constant := 3;
   Amplitude_Bits  : constant := 6;
   Amplitude_Offset : constant := 60;
   Bark_Map_Size   : constant := 256;

   type Book_Array is array (0 .. Last_Book) of Book;

   Partitions      : constant := 4;
   Partition_Class : constant array (0 .. Partitions - 1) of Natural := [0, 1, 0, 1];
   Class_Dims      : constant array (0 .. 1) of Positive := [2, 3];
   Class_Subs      : constant array (0 .. 1) of Natural := [0, 1];
   --  Subclass books, -1 for none.
   Sub_Books       : constant array (0 .. 1, 0 .. 1) of Integer := [[Y_Book, -1], [-1, Y_Book]];

   function Books (Spec : Stream_Spec) return Book_Array is
      Result : Book_Array;
      State  : Unsigned_32 := Mix (Spec.Seed, 16#B00C#);
   begin
      Append_Run (Result (Y_Book).Lengths,
                  (case Spec.Fault is when Over_Specified => 65, when Under_Specified => 63, when others => 64), 6);
      Append_Run (Result (Master_Book).Lengths, 8, 3);
      Result (Class_Book).Dimensions := 2;
      Append_Run (Result (Class_Book).Lengths, 7, 3);
      Append_Run (Result (Class_Book).Lengths, 2, 4);
      --  The residue books.
      declare
         Main   : Book renames Result (Main_Book);
         Second : Book renames Result (Second_Book);
      begin
         if Spec.Lookup = 1 then
            Main.Dimensions := 4;
            Append_Run (Main.Lengths, 47, 6);
            Append_Run (Main.Lengths, 34, 7);
            if Spec.Coding = Sparse then
               --  Nine unused entries among them: 90 entries, three values per dimension still.
               for K in 1 .. 9 loop
                  Main.Lengths.Insert (Before => K * 9, New_Item => 0);
               end loop;
            end if;
            Main.Lookup := 1;
            Main.Minimum := Pack (2 ** 20, 768, Negative => True);    --  -1.0
            Main.Delta_Value := Pack (2 ** 20, 768);                   --  1.0
            Main.Value_Bits := 2;
            for M in 0 .. Lookup1_Values (Entries (Main), 4) - 1 loop
               Main.Multiplicands.Append (M);
            end loop;
            Second.Dimensions := 2;
            Append_Run (Second.Lengths, 4, 2);
            Second.Lookup := 1;
            Second.Minimum := Pack (2 ** 20, 767, Negative => True);  --  -0.5
            Second.Delta_Value := Pack (2 ** 20, 768);                 --  1.0
            Second.Value_Bits := 1;
            Second.Multiplicands.Append (0);
            Second.Multiplicands.Append (1);
         else
            Main.Dimensions := 2;
            Append_Run (Main.Lengths, 16, 4);
            if Spec.Coding = Sparse then
               for K in 1 .. 4 loop
                  Main.Lengths.Insert (Before => K * 4, New_Item => 0);
               end loop;
            end if;
            Main.Lookup := 2;
            Main.Minimum := Pack (2 ** 20, 768, Negative => True);    --  -1.0
            Main.Delta_Value := Pack (2 ** 20, 766);                   --  0.25
            Main.Value_Bits := 3;
            for M in 1 .. Entries (Main) * 2 loop
               Main.Multiplicands.Append (Draw (State, 8));
            end loop;
            Second.Dimensions := 2;
            Append_Run (Second.Lengths, 4, 2);
            Second.Lookup := 2;
            Second.Minimum := Pack (2 ** 20, 767, Negative => True);  --  -0.5
            Second.Delta_Value := Pack (2 ** 20, 767);                 --  0.5
            Second.Value_Bits := 2;
            for M in 1 .. 8 loop
               Second.Multiplicands.Append (Draw (State, 4));
            end loop;
         end if;
         Main.Ordered := Spec.Coding = Ordered;
         Second.Ordered := Spec.Coding = Ordered;
      end;
      --  The LSP book: increments of 0.2 to 0.2375, accumulated (sequence_p): near the even spacing of a
      --  flat spectrum, pi / (order + 1), for orders 11 to 14.
      declare
         LSP : Book renames Result (LSP_Book);
      begin
         LSP.Dimensions := 2;
         Append_Run (LSP.Lengths, 16, 4);
         LSP.Lookup := Spec.Lookup;
         LSP.Minimum := Pack (1_677_722, 765);        --  0.2
         LSP.Delta_Value := Pack (1_677_722, 761);    --  0.0125
         LSP.Value_Bits := 2;
         LSP.Sequence := True;
         if Spec.Lookup = 1 then
            for M in 0 .. 3 loop
               LSP.Multiplicands.Append (M);
            end loop;
         else
            for M in 1 .. 32 loop
               LSP.Multiplicands.Append (Draw (State, 4));
            end loop;
         end if;
      end;
      Append_Run (Result (Single_Book).Lengths, 1, 0);
      Append_Run (Result (Single_Book).Lengths, 1, (if Spec.Fault = Empty_Book then 0 else 1));
      Append_Run (Result (Single_Book).Lengths, 1, 0);
      return Result;
   end Books;

   function Long_Size (Spec : Stream_Spec) return Positive is (2 ** Spec.Long_Exponent);

   --  Residue partitions of a multiple of 4 and 2 (the book dimensions) and, for residue 2, of the channel
   --  count: libvorbis deinterleaves a residue 2 partition from channel 0 of the frame it starts in, so only
   --  partitions that start on a frame decode alike in both (docs/SPECIFICATION.md).
   function Partition_Size (Spec : Stream_Spec) return Positive is
     (if Spec.Residue = 2 then 16 * Spec.Channels else 32);
   function Residue_Begin (Spec : Stream_Spec) return Natural is (Partition_Size (Spec));
   function Short_Size (Spec : Stream_Spec) return Positive is (2 ** Spec.Short_Exponent);

   function Range_Bits (Spec : Stream_Spec) return Natural is (Spec.Long_Exponent - 1);

   function Residue_End (Spec : Stream_Spec) return Natural is
     (if Spec.Residue = 2 then Long_Size (Spec) / 2 * Spec.Channels - 3 * Partition_Size (Spec)
      else Long_Size (Spec) / 2 - Partition_Size (Spec));

   --  The floor 1 X values after the first two, distinct and unsorted.
   type X_Array is array (0 .. 9) of Natural;

   function X_List (Spec : Stream_Spec) return X_Array is
      Result : X_Array := [others => 0];
      State  : Unsigned_32 := Mix (Spec.Seed, 16#F1001#);
      Top    : constant Positive := 2 ** Range_Bits (Spec);
   begin
      for K in Result'Range loop
         loop
            Result (K) := 1 + Draw (State, Top - 1);
            exit when (for all J in 0 .. K - 1 => Result (J) /= Result (K));
         end loop;
      end loop;
      return Result;
   end X_List;

   function Identification (Spec : Stream_Spec) return Byte_Array is
      W : Bit_Writer;
   begin
      Put (W, 1, 8);
      Put_Text (W, "vorbis");
      Put (W, (if Spec.Fault = Bad_Version then 1 else 0), 32);
      Put (W, (if Spec.Fault = Zero_Channels then 0 else Spec.Channels), 8);
      Put (W, Spec.Rate, 32);
      Put (W, 0, 32);
      Put (W, 128_000, 32);
      Put (W, 0, 32);
      if Spec.Fault = Swapped_Blocks then
         Put (W, Spec.Long_Exponent, 4);
         Put (W, Spec.Short_Exponent - 1, 4);
      else
         Put (W, Spec.Short_Exponent, 4);
         Put (W, Spec.Long_Exponent, 4);
      end if;
      Put (W, (if Spec.Fault = No_Identification_Framing then 0 else 1), 1);
      return W.Bytes;
   end Identification;

   function Comment (Spec : Stream_Spec) return Byte_Array is
      pragma Unreferenced (Spec);
      W : Bit_Writer;
      Vendor : constant String := "audiolib fixtures";
      Title  : constant String := "TITLE=Fixture";
      Artist : constant String := "ARTIST=audiolib";
   begin
      Put (W, 3, 8);
      Put_Text (W, "vorbis");
      Put (W, Vendor'Length, 32);
      Put_Text (W, Vendor);
      Put (W, 2, 32);
      Put (W, Title'Length, 32);
      Put_Text (W, Title);
      Put (W, Artist'Length, 32);
      Put_Text (W, Artist);
      Put (W, 1, 1);
      return W.Bytes;
   end Comment;

   function Setup (Spec : Stream_Spec) return Byte_Array is
      W     : Bit_Writer;
      B     : constant Book_Array := Books (Spec);
      X     : constant X_Array := X_List (Spec);
      Steps : constant Natural := (if Spec.Coupling then Spec.Channels / 2 else 0);
   begin
      Put (W, 5, 8);
      Put_Text (W, "vorbis");
      Put (W, Book_Array'Length - 1, 8);
      for K in B'Range loop
         Put_Book (W, B (K), Bad_Sync => Spec.Fault = Bad_Sync and then K = Y_Book,
                   Lookup => (if Spec.Fault = Reserved_Lookup and then K = Y_Book then 3 else -1));
      end loop;
      --  One time domain placeholder.
      Put (W, 0, 6);
      Put (W, (if Spec.Fault = Nonzero_Time then 1 else 0), 16);
      --  One floor.
      Put (W, 0, 6);
      if Spec.Fault = Reserved_Floor then
         Put (W, 2, 16);
      elsif Spec.Floor = Floor_Zero then
         Put (W, 0, 16);
         Put (W, Spec.Floor_Order, 8);
         Put (W, Natural'Min (Spec.Rate, 65_535), 16);
         Put (W, Bark_Map_Size, 16);
         Put (W, Amplitude_Bits, 6);
         Put (W, Amplitude_Offset, 8);
         Put (W, 0, 4);
         Put (W, (if Spec.Fault = Absent_Floor_Book then 50 else LSP_Book), 8);
      else
         Put (W, 1, 16);
         Put (W, Partitions, 5);
         for C of Partition_Class loop
            Put (W, C, 4);
         end loop;
         for C in Class_Dims'Range loop
            Put (W, Class_Dims (C) - 1, 3);
            Put (W, Class_Subs (C), 2);
            if Class_Subs (C) > 0 then
               Put (W, Master_Book, 8);
            end if;
            for J in 0 .. 2 ** Class_Subs (C) - 1 loop
               Put (W, Sub_Books (C, J) + 1, 8);
            end loop;
         end loop;
         Put (W, 1, 2);                    --  multiplier 2
         Put (W, Range_Bits (Spec), 4);
         for K in X'Range loop
            Put (W, (if Spec.Fault = Repeated_X and then K = X'Last then X (0) else X (K)), Range_Bits (Spec));
         end loop;
      end if;
      --  One residue.
      Put (W, 0, 6);
      Put (W, (if Spec.Fault = Reserved_Residue then 3 else Spec.Residue), 16);
      if Spec.Fault = Reversed_Residue then
         Put (W, Residue_End (Spec), 24);
         Put (W, 0, 24);
      else
         Put (W, Residue_Begin (Spec), 24);
         Put (W, Residue_End (Spec), 24);
      end if;
      Put (W, Partition_Size (Spec) - 1, 24);
      Put (W, (if Spec.Fault = Wide_Classbook then Classifications else Classifications - 1), 6);
      Put (W, Class_Book, 8);
      --  Cascades: class 0 none, class 1 pass 0, class 2 passes 0 and 3 (the high bits flag).
      Put (W, 0, 3);
      Put (W, 0, 1);
      Put (W, 1, 3);
      Put (W, 0, 1);
      Put (W, 1, 3);
      Put (W, 1, 1);
      Put (W, 1, 5);
      if Spec.Fault = Wide_Classbook then
         Put (W, 0, 3);
         Put (W, 0, 1);
      end if;
      Put (W, (if Spec.Fault = Valueless_Residue_Book then Y_Book else Main_Book), 8);
      Put (W, Main_Book, 8);
      Put (W, Second_Book, 8);
      --  One mapping.
      Put (W, 0, 6);
      Put (W, (if Spec.Fault = Reserved_Mapping then 1 else 0), 16);
      if Spec.Submaps > 1 then
         Put (W, 1, 1);
         Put (W, Spec.Submaps - 1, 4);
      else
         Put (W, 0, 1);
      end if;
      if Steps > 0 then
         Put (W, 1, 1);
         Put (W, Steps - 1, 8);
         for S in 0 .. Steps - 1 loop
            Put (W, 2 * S, Ilog (Spec.Channels - 1));
            Put (W, (if Spec.Fault = Same_Coupling then 2 * S else 2 * S + 1), Ilog (Spec.Channels - 1));
         end loop;
      else
         Put (W, 0, 1);
      end if;
      Put (W, (if Spec.Fault = Mapping_Reserved_Bits then 2 else 0), 2);
      if Spec.Submaps > 1 then
         for C in 0 .. Spec.Channels - 1 loop
            Put (W, (if Spec.Fault = Absent_Submap and then C = 0 then 3 else C mod Spec.Submaps), 4);
         end loop;
      end if;
      for S in 1 .. Spec.Submaps loop
         Put (W, 0, 8);
         Put (W, 0, 8);
         Put (W, 0, 8);
      end loop;
      --  Two modes: short and long.
      Put (W, 1, 6);
      for Long in 0 .. 1 loop
         Put (W, Long, 1);
         Put (W, (if Spec.Fault = Nonzero_Window and then Long = 1 then 1 else 0), 16);
         Put (W, 0, 16);
         Put (W, (if Spec.Fault = Absent_Mapping and then Long = 1 then 5 else 0), 8);
      end loop;
      Put (W, (if Spec.Fault = No_Setup_Framing then 0 else 1), 1);
      return W.Bytes;
   end Setup;

   function Codec_Private (Spec : Stream_Spec) return Byte_Array is
      Id : constant Byte_Array := Identification (Spec);
      Co : constant Byte_Array := Comment (Spec);
      B  : Builder;

      procedure Lace (Length : Natural) is
         Rest : Natural := Length;
      begin
         while Rest >= 255 loop
            B.U8 (255);
            Rest := Rest - 255;
         end loop;
         B.U8 (Rest);
      end Lace;
   begin
      B.U8 (2);
      Lace (Id'Length);
      Lace (Co'Length);
      B.Bytes (Id);
      B.Bytes (Co);
      B.Bytes (Setup (Spec));
      return B.To_Array;
   end Codec_Private;

   ---------------------------------------------------------------------------------------------------------------
   --  Audio packets.

   function Long_Block (Spec : Stream_Spec; Index : Positive) return Boolean is
     (Index > Spec.Packets or else Mix (Spec.Seed, Unsigned_32 (Index)) mod 8 >= 3);

   function Size_Of (Spec : Stream_Spec; Index : Positive) return Positive is
     (if Long_Block (Spec, Index) then Long_Size (Spec) else Short_Size (Spec));

   function Decoded_Frames (Spec : Stream_Spec; Index : Natural) return Natural is
      Sum : Natural := 0;
   begin
      for K in 2 .. Index loop
         Sum := Sum + Size_Of (Spec, K - 1) / 4 + Size_Of (Spec, K) / 4;
      end loop;
      return Sum;
   end Decoded_Frames;

   function Total_Frames (Spec : Stream_Spec) return Natural is
     (Decoded_Frames (Spec, Spec.Packets) - Spec.Start_Discard - Spec.End_Trim);

   function Audio_Packet (Spec : Stream_Spec; Index : Positive) return Byte_Array is
      W        : Bit_Writer;
      B        : constant Book_Array := Books (Spec);
      Words    : array (Book_Array'Range) of Natural_Vectors.Vector;
      State    : Unsigned_32 := Mix (Spec.Seed, 16#A0D10# + Unsigned_32 (Index));
      Long     : constant Boolean := Long_Block (Spec, Index);
      Half     : constant Positive := Size_Of (Spec, Index) / 2;
      Channels : constant Positive := Spec.Channels;
      type Flags is array (0 .. Channels - 1) of Boolean;
      Unused   : Flags := [others => False];

      procedure Code (Book_Number : Natural; Entry_Number : Natural) is
      begin
         Put_Codeword (W, B (Book_Number), Words (Book_Number), Entry_Number);
      end Code;

      --  A used entry of a book, at random.
      function Any_Entry (Book_Number : Natural) return Natural is
         E : Natural;
      begin
         loop
            E := Draw (State, Entries (B (Book_Number)));
            exit when B (Book_Number).Lengths (E) > 0;
         end loop;
         return E;
      end Any_Entry;
   begin
      for K in Book_Array'Range loop
         Words (K) := Codewords (B (K));
      end loop;
      Put (W, 0, 1);
      Put (W, (if Long then 1 else 0), 1);
      if Long then
         Put (W, (if Index = 1 or else Long_Block (Spec, Index - 1) then 1 else 0), 1);
         Put (W, (if Long_Block (Spec, Index + 1) then 1 else 0), 1);
      end if;
      --  Floors.
      for C in 0 .. Channels - 1 loop
         Unused (C) := Spec.Unused_Every > 0 and then (Index + C) mod Spec.Unused_Every = 0;
         if Spec.Floor = Floor_Zero then
            if Unused (C) then
               Put (W, 0, Amplitude_Bits);
            else
               Put (W, Natural'Max (1, Natural'Min (63, Spec.Level - Draw (State, 4))), Amplitude_Bits);
               Put (W, 0, 1);
               for K in 1 .. (Spec.Floor_Order + 1) / 2 loop
                  Code (LSP_Book, Any_Entry (LSP_Book));
               end loop;
            end if;
         else
            Put (W, (if Unused (C) then 0 else 1), 1);
            if not Unused (C) then
               declare
                  Level : constant Natural := Natural'Min (120, Spec.Level);
               begin
                  Put (W, Natural'Max (0, Level - Draw (State, 8)), 7);
                  Put (W, Natural'Max (0, Level - Draw (State, 8)), 7);
               end;
               for P of Partition_Class loop
                  declare
                     Value : Natural := 0;
                  begin
                     if Class_Subs (P) > 0 then
                        Value := Draw (State, 8);
                        Code (Master_Book, Value);
                     end if;
                     for J in 0 .. Class_Dims (P) - 1 loop
                        declare
                           Sub : constant Natural := Value mod 2 ** Class_Subs (P);
                        begin
                           Value := Value / 2 ** Class_Subs (P);
                           if Sub_Books (P, Sub) >= 0 then
                              Code (Sub_Books (P, Sub), (if Draw (State, 4) = 0 then Draw (State, 64)
                                                          else Draw (State, 10)));
                           end if;
                        end;
                     end loop;
                  end;
               end loop;
            end if;
         end if;
      end loop;
      --  Residues by submap; coupled channels are decoded when either is used.
      declare
         No_Residue : Flags := Unused;
      begin
         if Spec.Coupling then
            for S in 0 .. Channels / 2 - 1 loop
               if not No_Residue (2 * S) or else not No_Residue (2 * S + 1) then
                  No_Residue (2 * S) := False;
                  No_Residue (2 * S + 1) := False;
               end if;
            end loop;
         end if;
         for S in 0 .. Spec.Submaps - 1 loop
            declare
               Members : array (0 .. Channels - 1) of Natural := [others => 0];
               Count   : Natural := 0;
            begin
               for C in 0 .. Channels - 1 loop
                  if C mod Spec.Submaps = S then
                     Members (Count) := C;
                     Count := Count + 1;
                  end if;
               end loop;
               declare
                  Interleave : constant Boolean := Spec.Residue = 2;
                  Actual     : constant Natural := (if Interleave then Half * Count else Half);
                  First      : constant Natural := Natural'Min (Residue_Begin (Spec), Actual);
                  Last       : constant Natural := Natural'Min (Residue_End (Spec), Actual);
                  Parts      : constant Natural :=
                    (if Last > First then (Last - First) / Partition_Size (Spec) else 0);
                  Vectors    : constant Natural := (if Interleave then 1 else Count);
                  Per_Word   : constant Positive := B (Class_Book).Dimensions;
                  Classes    : array (0 .. Vectors - 1, 0 .. Parts + Per_Word) of Natural :=
                    [others => [others => 0]];
                  Active     : array (0 .. Vectors - 1) of Boolean := [others => True];
                  Any        : Boolean := False;
                  Pass_Book  : constant array (0 .. Classifications - 1, 0 .. 7) of Integer :=
                    [[-1, -1, -1, -1, -1, -1, -1, -1],
                     [Main_Book, -1, -1, -1, -1, -1, -1, -1],
                     [Main_Book, -1, -1, Second_Book, -1, -1, -1, -1]];
               begin
                  if Interleave then
                     Active (0) := (for some J in 0 .. Count - 1 => not No_Residue (Members (J)));
                  else
                     for J in 0 .. Count - 1 loop
                        Active (J) := not No_Residue (Members (J));
                     end loop;
                  end if;
                  Any := (for some A of Active => A);
                  for J in Classes'Range (1) loop
                     for P in 0 .. Parts - 1 loop
                        Classes (J, P) := (if Draw (State, 1_000) < Spec.Density then 1 + Draw (State, 2) else 0);
                     end loop;
                  end loop;
                  if Parts > 0 and then Any then
                     for Pass in 0 .. 7 loop
                        declare
                           Partition : Natural := 0;
                        begin
                           while Partition < Parts loop
                              if Pass = 0 then
                                 for J in 0 .. Vectors - 1 loop
                                    if Active (J) then
                                       declare
                                          Value : Natural := 0;
                                       begin
                                          for I in 0 .. Per_Word - 1 loop
                                             Value := Value * Classifications + Classes (J, Partition + I);
                                          end loop;
                                          Code (Class_Book, Value);
                                       end;
                                    end if;
                                 end loop;
                              end if;
                              for I in 0 .. Per_Word - 1 loop
                                 exit when Partition >= Parts;
                                 for J in 0 .. Vectors - 1 loop
                                    if Active (J) then
                                       declare
                                          Book_Number : constant Integer := Pass_Book (Classes (J, Partition), Pass);
                                       begin
                                          if Book_Number >= 0 then
                                             for K in 1 .. Partition_Size (Spec) / B (Book_Number).Dimensions loop
                                                Code (Book_Number, Any_Entry (Book_Number));
                                             end loop;
                                          end if;
                                       end;
                                    end if;
                                 end loop;
                                 Partition := Partition + 1;
                              end loop;
                           end loop;
                        end;
                     end loop;
                  end if;
               end;
            end;
         end loop;
      end;
      declare
         Data : constant Byte_Array := W.Bytes;
      begin
         if Spec.Cut_Every > 0 and then Index mod Spec.Cut_Every = 0 and then Data'Length > 8 then
            return Data (Data'First .. Data'First + Data'Length * 3 / 5 - 1);
         end if;
         return Data;
      end;
   end Audio_Packet;

   function Ogg_Pages (Spec : Stream_Spec; Serial : Unsigned_32 := 16#B0B5#)
                       return Audiolib_Fixtures.Ogg.Page_Vectors.Vector
   is
      package O renames Audiolib_Fixtures.Ogg;
      W : O.Writer;
   begin
      W.Start (Serial, Spec.Max_Body);
      W.Packet (Identification (Spec), 0, Flush => True);
      W.Packet (Comment (Spec), 0);
      W.Packet (Setup (Spec), 0, Flush => True);
      for K in 1 .. Spec.Packets loop
         declare
            G : Integer_64 := Integer_64 (Decoded_Frames (Spec, K)) - Integer_64 (Spec.Start_Discard);
         begin
            if K = Spec.Packets then
               G := G - Integer_64 (Spec.End_Trim);
            end if;
            W.Packet (Audio_Packet (Spec, K), (if G >= 0 then G else -1),
                      Flush => Spec.Start_Discard > 0 and then K = 2);
         end;
      end loop;
      W.Finish;
      return W.Pages;
   end Ogg_Pages;

   function Ogg_File (Spec : Stream_Spec; Serial : Unsigned_32 := 16#B0B5#) return Byte_Array is
     (Audiolib_Fixtures.Ogg.Join (Ogg_Pages (Spec, Serial)));

end Audiolib_Fixtures.Vorbis;
