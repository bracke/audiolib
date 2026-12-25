with Ada.Unchecked_Conversion;
with GNAT.MD5;

package body Audiolib_Fixtures.FLAC is

   use Interfaces;
   use type Byte_Array;
   use type Ada.Streams.Stream_Element_Offset;

   type Sample_Array is array (Natural range <>) of Integer_64;

   function To_Unsigned is new Ada.Unchecked_Conversion (Integer_64, Unsigned_64);
   function To_Signed is new Ada.Unchecked_Conversion (Unsigned_64, Integer_64);

   --  Floor division by 2**Count.
   function Shift_Down (Value : Integer_64; Count : Natural) return Integer_64 is
     (To_Signed (Shift_Right_Arithmetic (To_Unsigned (Value), Count)));

   ---------------------------------------------------------------------------------------------------------------
   --  CRCs, bit by bit (independent of the library's table-driven ones).

   function CRC_8 (Data : Byte_Array) return Natural is
      C : Unsigned_8 := 0;
   begin
      for B of Data loop
         C := C xor Unsigned_8 (B);
         for K in 1 .. 8 loop
            C := (if (C and 16#80#) /= 0 then Shift_Left (C, 1) xor 16#07# else Shift_Left (C, 1));
         end loop;
      end loop;
      return Natural (C);
   end CRC_8;

   function CRC_16 (Data : Byte_Array) return Natural is
      C : Unsigned_16 := 0;
   begin
      for B of Data loop
         C := C xor Shift_Left (Unsigned_16 (B), 8);
         for K in 1 .. 8 loop
            C := (if (C and 16#8000#) /= 0 then Shift_Left (C, 1) xor 16#8005# else Shift_Left (C, 1));
         end loop;
      end loop;
      return Natural (C);
   end CRC_16;

   ---------------------------------------------------------------------------------------------------------------
   --  An MSB-first bit writer.

   type Bit_Writer is record
      Out_Bytes : Builder;
      Acc       : Unsigned_64 := 0;
      Count     : Natural := 0;
   end record;

   procedure Put (W : in out Bit_Writer; Value : Unsigned_64; Width : Natural) is
   begin
      for K in reverse 0 .. Width - 1 loop
         W.Acc := Shift_Left (W.Acc, 1) or (Shift_Right (Value, K) and 1);
         W.Count := W.Count + 1;
         if W.Count = 8 then
            W.Out_Bytes.U8 (Natural (W.Acc and 16#FF#));
            W.Acc := 0;
            W.Count := 0;
         end if;
      end loop;
   end Put;

   procedure Put_Signed (W : in out Bit_Writer; Value : Integer_64; Width : Positive) is
   begin
      pragma Assert (Value >= -(2 ** (Width - 1)) and then Value < 2 ** (Width - 1));
      Put (W, To_Unsigned (Value) and (Shift_Left (Unsigned_64'(1), Width) - 1), Width);
   end Put_Signed;

   procedure Put_Unary (W : in out Bit_Writer; Zeros : Natural) is
   begin
      for K in 1 .. Zeros loop
         Put (W, 0, 1);
      end loop;
      Put (W, 1, 1);
   end Put_Unary;

   procedure Align (W : in out Bit_Writer) is
   begin
      if W.Count > 0 then
         Put (W, 0, 8 - W.Count);
      end if;
   end Align;

   ---------------------------------------------------------------------------------------------------------------

   function Width_Of (Spec : Stream_Spec) return Positive is
     (if Spec.Signal_Bits = 0 then Spec.Bits else Natural'Min (Spec.Signal_Bits, Spec.Bits));

   function Block_Size (Spec : Stream_Spec; Index : Positive) return Positive is
   begin
      if not Spec.Variable or else Spec.Block <= 16 then
         return Spec.Block;
      end if;
      return 16 + (Index * 7_919) mod (Spec.Block - 15);
   end Block_Size;

   --  The index (from 1) and first sample of the block holding Frame.
   procedure Locate (Spec : Stream_Spec; Frame : Natural; Index : out Positive; First : out Natural) is
   begin
      if not Spec.Variable then
         Index := Frame / Spec.Block + 1;
         First := (Index - 1) * Spec.Block;
         return;
      end if;
      Index := 1;
      First := 0;
      while First + Block_Size (Spec, Index) <= Frame loop
         First := First + Block_Size (Spec, Index);
         Index := Index + 1;
      end loop;
   end Locate;

   function Sample (Spec : Stream_Spec; Channel : Positive; Frame : Natural) return Integer_64 is
      Width : constant Positive := Width_Of (Spec);
      Index : Positive;
      First : Natural;
      Value : Integer_64;
   begin
      if Spec.Kind = Constant_Subframe or else Spec.Silent_Blocks then
         Locate (Spec, Frame, Index, First);
         if Spec.Silent_Blocks and then Index mod 3 = 0 then
            return 0;
         end if;
         Value := Integer_Signal (Channel, (if Spec.Kind = Constant_Subframe then First else Frame), Width);
      else
         Value := Integer_Signal (Channel, Frame, Width);
      end if;
      if Spec.Wasted > 0 then
         Value := Shift_Down (Value, Spec.Wasted) * 2 ** Spec.Wasted;
      end if;
      return Value;
   end Sample;

   ---------------------------------------------------------------------------------------------------------------

   --  The LPC coefficients of Spec: a dominant first coefficient and small ones of both signs.
   function Coefficient (Spec : Stream_Spec; J : Positive) return Integer_64 is
      Top : constant Integer_64 := 2 ** (Spec.Precision - 1);
      V   : constant Integer_64 := (if J = 1 then Top - 1 else Integer_64 ((J * 37) mod 7) - 3);
   begin
      return Integer_64'Max (-Top, Integer_64'Min (Top - 1, V));
   end Coefficient;

   --  The coded residual of R (Count samples after Order warm-up samples of a block of N).
   procedure Put_Residual (Spec : Stream_Spec; W : in out Bit_Writer; R : Sample_Array; Order, N : Natural) is
      Parameter_Bits : constant Positive := (if Spec.Rice_Five then 5 else 4);
      Escape_Code    : constant Natural := (if Spec.Rice_Five then 31 else 15);
      PO             : Natural := Natural'Min (Spec.Partition_Order, 15);
      Pos            : Natural := R'First;
   begin
      while PO > 0 and then (N mod 2 ** PO /= 0 or else N / 2 ** PO < Order) loop
         PO := PO - 1;
      end loop;
      Put (W, (if Spec.Rice_Five then 1 else 0), 2);
      Put (W, Unsigned_64 (PO), 4);
      for P in 0 .. 2 ** PO - 1 loop
         declare
            Count : constant Natural := N / 2 ** PO - (if P = 0 then Order else 0);
            Part  : Sample_Array renames R (Pos .. Pos + Count - 1);
         begin
            if Spec.Escape and then P = 0 then
               declare
                  Bits : Natural := 0;
               begin
                  for V of Part loop
                     while V < -(2 ** Integer'Max (Bits - 1, 0)) or else V >= 2 ** Integer'Max (Bits - 1, 0)
                       or else (Bits = 0 and then V /= 0)
                     loop
                        Bits := Bits + 1;
                     end loop;
                  end loop;
                  Put (W, Unsigned_64 (Escape_Code), Parameter_Bits);
                  Put (W, Unsigned_64 (Bits), 5);
                  if Bits > 0 then
                     for V of Part loop
                        Put_Signed (W, V, Bits);
                     end loop;
                  end if;
               end;
            else
               declare
                  Max_Folded : Unsigned_64 := 0;
                  K          : Natural := 0;
               begin
                  for V of Part loop
                     Max_Folded := Unsigned_64'Max (Max_Folded, (if V >= 0 then Unsigned_64 (2 * V)
                                                                 else Unsigned_64 ((-2) * V - 1)));
                  end loop;
                  while Shift_Right (Max_Folded, K) > 15 and then K < Escape_Code - 1 loop
                     K := K + 1;
                  end loop;
                  Put (W, Unsigned_64 (K), Parameter_Bits);
                  for V of Part loop
                     declare
                        Folded : constant Unsigned_64 := (if V >= 0 then Unsigned_64 (2 * V)
                                                          else Unsigned_64 ((-2) * V - 1));
                     begin
                        Put_Unary (W, Natural (Shift_Right (Folded, K)));
                        Put (W, Folded and (Shift_Left (Unsigned_64'(1), K) - 1), K);
                     end;
                  end loop;
               end;
            end if;
            Pos := Pos + Count;
         end;
      end loop;
   end Put_Residual;

   --  One subframe of the samples X, Width bits wide.
   procedure Put_Subframe (Spec : Stream_Spec; W : in out Bit_Writer; X : Sample_Array; Width : Positive) is
      N      : constant Natural := X'Length;
      Wasted : Natural := 0;
   begin
      if Spec.Wasted > 0 then
         declare
            Common : Natural := Width - 1;
         begin
            for V of X loop
               declare
                  Zeros : Natural := 0;
               begin
                  if V /= 0 then
                     while Shift_Down (V, Zeros + 1) * 2 ** (Zeros + 1) = V loop
                        Zeros := Zeros + 1;
                     end loop;
                     Common := Natural'Min (Common, Zeros);
                  end if;
               end;
            end loop;
            Wasted := Natural'Min (Spec.Wasted, Common);
         end;
      end if;
      declare
         Coded : constant Positive := Width - Wasted;
         S     : Sample_Array (0 .. N - 1);
         All_Equal : constant Boolean := (for all V of X => V = X (X'First));
         Kind  : constant Subframe_Kind :=
           (if Spec.Kind = Constant_Subframe and then not All_Equal then Verbatim_Subframe else Spec.Kind);

         procedure Header (Type_Bits : Natural) is
         begin
            Put (W, 0, 1);
            Put (W, Unsigned_64 (Type_Bits), 6);
            if Wasted > 0 then
               Put (W, 1, 1);
               Put_Unary (W, Wasted - 1);
            else
               Put (W, 0, 1);
            end if;
         end Header;
      begin
         for K in S'Range loop
            S (K) := Shift_Down (X (X'First + K), Wasted);
         end loop;
         case Kind is
            when Constant_Subframe =>
               Header (0);
               Put_Signed (W, S (0), Coded);
            when Verbatim_Subframe =>
               Header (1);
               for V of S loop
                  Put_Signed (W, V, Coded);
               end loop;
            when Fixed_Subframe =>
               declare
                  Order : constant Natural := Natural'Min (Natural'Min (Spec.Order, 4), N);
                  R     : Sample_Array (Order .. N - 1);
               begin
                  Header (8 + Order);
                  for K in 0 .. Order - 1 loop
                     Put_Signed (W, S (K), Coded);
                  end loop;
                  for K in R'Range loop
                     R (K) := S (K) - (case Order is
                                         when 0 => 0,
                                         when 1 => S (K - 1),
                                         when 2 => 2 * S (K - 1) - S (K - 2),
                                         when 3 => 3 * S (K - 1) - 3 * S (K - 2) + S (K - 3),
                                         when others => 4 * S (K - 1) - 6 * S (K - 2) + 4 * S (K - 3) - S (K - 4));
                  end loop;
                  Put_Residual (Spec, W, R, Order, N);
               end;
            when LPC_Subframe =>
               declare
                  Order : constant Positive := Natural'Max (1, Natural'Min (Natural'Min (Spec.Order, 32), N));
                  R     : Sample_Array (Order .. N - 1);
               begin
                  Header (32 + Order - 1);
                  for K in 0 .. Order - 1 loop
                     Put_Signed (W, S (K), Coded);
                  end loop;
                  Put (W, Unsigned_64 (Spec.Precision - 1), 4);
                  Put_Signed (W, Integer_64 (Spec.Shift), 5);
                  for J in 1 .. Order loop
                     Put_Signed (W, Coefficient (Spec, J), Spec.Precision);
                  end loop;
                  for K in R'Range loop
                     declare
                        Sum : Integer_64 := 0;
                     begin
                        for J in 1 .. Order loop
                           Sum := Sum + Coefficient (Spec, J) * S (K - J);
                        end loop;
                        R (K) := S (K) - Shift_Down (Sum, Spec.Shift);
                     end;
                  end loop;
                  Put_Residual (Spec, W, R, Order, N);
               end;
         end case;
      end;
   end Put_Subframe;

   --  The frame header of a block of N samples, the Index-th, starting at sample First.
   function Frame_Header (Spec : Stream_Spec; N : Positive; Index : Positive; First : Natural) return Byte_Array is
      B          : Builder;
      Block_Code : Natural;
      Rate_Code  : Natural := 0;
      Depth_Code : Natural := 0;
      Channel_Code : constant Natural :=
        (case Spec.Assignment is
            when Independent => Spec.Channels - 1, when Left_Side => 8, when Side_Right => 9, when Mid_Side => 10);
      Number     : constant Unsigned_64 := Unsigned_64 (if Spec.Variable then First else Index - 1);
      Rates      : constant array (1 .. 11) of Natural :=
        [88_200, 176_400, 192_000, 8_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000, 96_000];
   begin
      if Spec.Uncommon_Block then
         Block_Code := (if N <= 256 then 6 else 7);
      elsif N = 192 then
         Block_Code := 1;
      elsif N in 576 | 1_152 | 2_304 | 4_608 then
         Block_Code := (case N is when 576 => 2, when 1_152 => 3, when 2_304 => 4, when others => 5);
      elsif (for some V in 8 .. 15 => N = 2 ** V) then
         Block_Code := 8;
         while 2 ** Block_Code /= N loop
            Block_Code := Block_Code + 1;
         end loop;
      else
         Block_Code := (if N <= 256 then 6 else 7);
      end if;
      if Spec.Rate_Code then
         for K in Rates'Range loop
            if Rates (K) = Spec.Rate then
               Rate_Code := K;
            end if;
         end loop;
         if Rate_Code = 0 then
            if Spec.Rate mod 1_000 = 0 and then Spec.Rate / 1_000 <= 255 then
               Rate_Code := 12;
            elsif Spec.Rate <= 65_535 then
               Rate_Code := 13;
            elsif Spec.Rate mod 10 = 0 and then Spec.Rate / 10 <= 65_535 then
               Rate_Code := 14;
            end if;
         end if;
      end if;
      if Spec.Bits_Code then
         Depth_Code := (case Spec.Bits is
                           when 8 => 1, when 12 => 2, when 16 => 4, when 20 => 5, when 24 => 6, when 32 => 7,
                           when others => 0);
      end if;
      B.U8 (16#FF#);
      B.U8 (if Spec.Variable then 16#F9# else 16#F8#);
      B.U8 (Block_Code * 16 + Rate_Code);
      B.U8 (Channel_Code * 16 + Depth_Code * 2);
      --  The coded number, UTF-8 style (RFC 9639 §9.1.5).
      if Number < 16#80# then
         B.U8 (Natural (Number));
      else
         declare
            Length : Positive := 2;
         begin
            while Number >= Shift_Left (Unsigned_64'(1), 5 * Length + 1) loop
               Length := Length + 1;
            end loop;
            B.U8 (Natural ((Shift_Left (Unsigned_64'(16#FF#), 8 - Length) and 16#FF#)
                  or Shift_Right (Number, 6 * (Length - 1))));
            for K in reverse 0 .. Length - 2 loop
               B.U8 (16#80# + Natural (Shift_Right (Number, 6 * K) and 16#3F#));
            end loop;
         end;
      end if;
      if Block_Code = 6 then
         B.U8 (N - 1);
      elsif Block_Code = 7 then
         B.U16_BE (N - 1);
      end if;
      case Rate_Code is
         when 12 => B.U8 (Spec.Rate / 1_000);
         when 13 => B.U16_BE (Spec.Rate);
         when 14 => B.U16_BE (Spec.Rate / 10);
         when others => null;
      end case;
      declare
         Head : constant Byte_Array := B.To_Array;
      begin
         return Head & Byte (CRC_8 (Head));
      end;
   end Frame_Header;

   procedure Encode
     (Spec         : Stream_Spec;
      File         : out Builder;
      Audio_Start  : out Natural;
      Frame_Starts : out Offset_Vectors.Vector)
   is
      Frames_Data : Builder;
      Starts      : Offset_Vectors.Vector;   --  relative to the first frame
      Sizes       : Offset_Vectors.Vector;
      Firsts      : Offset_Vectors.Vector;
      Min_Block   : Natural := Natural'Last;
      Max_Block   : Natural := 0;
      Min_Frame   : Natural := Natural'Last;
      Max_Frame   : Natural := 0;
      Pos         : Natural := 0;
      Index       : Positive := 1;
      MD5         : GNAT.MD5.Context := GNAT.MD5.Initial_Context;
      Width_Bytes : constant Positive := (Spec.Bits + 7) / 8;
   begin
      while Pos < Spec.Frames loop
         declare
            N      : constant Positive := Natural'Min (Block_Size (Spec, Index), Spec.Frames - Pos);
            W      : Bit_Writer;
            Input  : array (1 .. Spec.Channels) of Sample_Array (0 .. N - 1);
            Raw    : Builder;
         begin
            for C in Input'Range loop
               for K in 0 .. N - 1 loop
                  Input (C) (K) := Sample (Spec, C, Pos + K);
               end loop;
            end loop;
            for K in 0 .. N - 1 loop
               for C in Input'Range loop
                  Raw.Word (To_Unsigned (Input (C) (K)), Width_Bytes, Big_Endian => False);
               end loop;
            end loop;
            GNAT.MD5.Update (MD5, Raw.To_Array);
            W.Out_Bytes.Bytes (Frame_Header (Spec, N, Index, Pos));
            if Spec.Channels = 2 and then Spec.Assignment /= Independent then
               declare
                  L : Sample_Array renames Input (1);
                  R : Sample_Array renames Input (2);
                  Side : Sample_Array (0 .. N - 1);
                  Mid  : Sample_Array (0 .. N - 1);
               begin
                  for K in 0 .. N - 1 loop
                     Side (K) := L (K) - R (K);
                     Mid (K) := Shift_Down (L (K) + R (K), 1);
                  end loop;
                  case Spec.Assignment is
                     when Left_Side =>
                        Put_Subframe (Spec, W, L, Spec.Bits);
                        Put_Subframe (Spec, W, Side, Spec.Bits + 1);
                     when Side_Right =>
                        Put_Subframe (Spec, W, Side, Spec.Bits + 1);
                        Put_Subframe (Spec, W, R, Spec.Bits);
                     when others =>
                        Put_Subframe (Spec, W, Mid, Spec.Bits);
                        Put_Subframe (Spec, W, Side, Spec.Bits + 1);
                  end case;
               end;
            else
               for C in Input'Range loop
                  Put_Subframe (Spec, W, Input (C), Spec.Bits);
               end loop;
            end if;
            Align (W);
            declare
               Frame : constant Byte_Array := W.Out_Bytes.To_Array;
               CRC   : constant Natural := CRC_16 (Frame);
            begin
               Starts.Append (Frames_Data.Length);
               Firsts.Append (Pos);
               Sizes.Append (N);
               Frames_Data.Bytes (Frame);
               Frames_Data.U16_BE (CRC);
               Min_Frame := Natural'Min (Min_Frame, Frame'Length + 2);
               Max_Frame := Natural'Max (Max_Frame, Frame'Length + 2);
            end;
            if Pos + N < Spec.Frames then
               Min_Block := Natural'Min (Min_Block, N);
            end if;
            Max_Block := Natural'Max (Max_Block, N);
            Pos := Pos + N;
            Index := Index + 1;
         end;
      end loop;
      if Min_Block = Natural'Last then
         Min_Block := Natural'Max (Max_Block, 16);
      end if;
      Min_Block := Natural'Max (Min_Block, 16);
      Max_Block := Natural'Max (Max_Block, Min_Block);
      if Spec.Variable then
         Max_Block := Natural'Max (Max_Block, Spec.Block);
      end if;
      File.Text ("fLaC");
      declare
         Has_Table    : constant Boolean := Spec.Seek_Table;
         Has_Comments : constant Boolean := Spec.Comments or else Spec.Mask /= 0;
         Has_Padding  : constant Boolean := Spec.Padding > 0;

         procedure Block_Header (Kind : Natural; Length : Natural; Last : Boolean) is
         begin
            File.U8 ((if Last then 16#80# else 0) + Kind);
            File.U8 (Length / 65_536);
            File.U16_BE (Length mod 65_536);
         end Block_Header;

         Digest : constant String := GNAT.MD5.Digest (MD5);
      begin
         Block_Header (0, 34, not (Has_Table or else Has_Comments or else Has_Padding));
         File.U16_BE (Min_Block);
         File.U16_BE (Max_Block);
         File.U8 (Min_Frame / 65_536);
         File.U16_BE (Min_Frame mod 65_536);
         File.U8 (Max_Frame / 65_536);
         File.U16_BE (Max_Frame mod 65_536);
         File.Word (Shift_Left (Unsigned_64 (Spec.Rate), 44) or Shift_Left (Unsigned_64 (Spec.Channels - 1), 41)
                    or Shift_Left (Unsigned_64 (Spec.Bits - 1), 36) or Unsigned_64 (Spec.Frames), 8,
                    Big_Endian => True);
         for K in 0 .. 15 loop
            File.U8 (if Spec.MD5 then Natural'Value ("16#" & Digest (2 * K + 1 .. 2 * K + 2) & "#") else 0);
         end loop;
         if Has_Table then
            declare
               Points : Natural := 0;
            begin
               for K in 1 .. Natural (Starts.Length) loop
                  if (K - 1) mod Spec.Seek_Every = 0 then
                     Points := Points + 1;
                  end if;
               end loop;
               Block_Header (3, 18 * (Points + 1), not (Has_Comments or else Has_Padding));
               for K in 1 .. Natural (Starts.Length) loop
                  if (K - 1) mod Spec.Seek_Every = 0 then
                     File.Word (Unsigned_64 (Firsts.Element (K)), 8, Big_Endian => True);
                     File.Word (Unsigned_64 (Starts.Element (K)), 8, Big_Endian => True);
                     File.U16_BE (Sizes.Element (K));
                  end if;
               end loop;
               --  A placeholder point.
               File.Word (Unsigned_64'Last, 8, Big_Endian => True);
               File.Word (0, 8, Big_Endian => True);
               File.U16_BE (0);
            end;
         end if;
         if Has_Comments then
            declare
               Body_Bytes : Builder;
               Vendor     : constant String := "audiolib fixtures";
               Hex        : constant String := "0123456789ABCDEF";
               Mask_Text  : String (1 .. 8);
               Fields     : Natural := 2;
            begin
               for K in 0 .. 7 loop
                  Mask_Text (8 - K) := Hex (Natural (Shift_Right (Spec.Mask, 4 * K) and 15) + 1);
               end loop;
               if Spec.Mask /= 0 then
                  Fields := 3;
               end if;
               Body_Bytes.U32_LE (Vendor'Length);
               Body_Bytes.Text (Vendor);
               Body_Bytes.U32_LE (Unsigned_32 (Fields));
               Body_Bytes.U32_LE (15);
               Body_Bytes.Text ("TITLE=Generated");
               Body_Bytes.U32_LE (10);
               Body_Bytes.Text ("ARTIST=Ada");
               if Spec.Mask /= 0 then
                  Body_Bytes.U32_LE (Unsigned_32 (34 + 2 + 8));
                  Body_Bytes.Text ("WAVEFORMATEXTENSIBLE_CHANNEL_MASK=0x" & Mask_Text);
               end if;
               Block_Header (4, Body_Bytes.Length, not Has_Padding);
               File.Bytes (Body_Bytes.To_Array);
            end;
         end if;
         if Has_Padding then
            Block_Header (1, Spec.Padding, True);
            for K in 1 .. Spec.Padding loop
               File.U8 (0);
            end loop;
         end if;
      end;
      Audio_Start := File.Length;
      Frame_Starts.Clear;
      for S of Starts loop
         Frame_Starts.Append (Audio_Start + S);
      end loop;
      File.Bytes (Frames_Data.To_Array);
   end Encode;

   function File_Of (Spec : Stream_Spec) return Byte_Array is
      File   : Builder;
      Start  : Natural;
      Starts : Offset_Vectors.Vector;
   begin
      Encode (Spec, File, Start, Starts);
      return File.To_Array;
   end File_Of;

   function Metadata_Of (Spec : Stream_Spec) return Byte_Array is
      File   : Builder;
      Start  : Natural;
      Starts : Offset_Vectors.Vector;
   begin
      Encode (Spec, File, Start, Starts);
      declare
         All_Bytes : constant Byte_Array := File.To_Array;
      begin
         return All_Bytes (All_Bytes'First + 4 .. All_Bytes'First + Ada.Streams.Stream_Element_Offset (Start) - 1);
      end;
   end Metadata_Of;

end Audiolib_Fixtures.FLAC;
