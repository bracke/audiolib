with Ada.Unchecked_Conversion;
with Ada.Unchecked_Deallocation;
with Audiolib.Internal.CRC;
with Audiolib.Internal.MSB_Bits;

package body Audiolib.Internal.FLAC is

   use Interfaces;
   use type Byte;
   use type Byte_Offset;
   use type Diagnostics.Diagnostic_Code;
   package D renames Audiolib.Diagnostics;
   package Bits_IO renames Audiolib.Internal.MSB_Bits;

   procedure Free is new Ada.Unchecked_Deallocation (Sample_Store, Store_Access);

   function To_Unsigned is new Ada.Unchecked_Conversion (Integer_64, Unsigned_64);
   function To_Signed is new Ada.Unchecked_Conversion (Unsigned_64, Integer_64);

   --  Arithmetic right shift (floor division by 2**Count).
   function Shift_Down (Value : Integer_64; Count : Natural) return Integer_64 is
     (To_Signed (Shift_Right_Arithmetic (To_Unsigned (Value), Count)))
     with Inline;

   --  Whether Value is a two's complement number of Width bits.
   function Fits (Value : Integer_64; Width : Positive) return Boolean is
     (Value >= -(2 ** (Width - 1)) and then Value < 2 ** (Width - 1))
     with Inline, Pre => Width <= 62;

   function Big (Data : Byte_Array; At_Byte : Byte_Offset; Count : Positive) return Unsigned_64 is
      Result : Unsigned_64 := 0;
   begin
      for K in 0 .. Byte_Offset (Count) - 1 loop
         Result := Shift_Left (Result, 8) or Unsigned_64 (Data (At_Byte + K));
      end loop;
      return Result;
   end Big;

   procedure Parse_Streaminfo
     (Data   : Byte_Array;
      Bounds : Limits.Limits;
      Info   : out Stream_Info;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      F : constant Byte_Offset := Data'First;
      Packed : constant Unsigned_64 := Big (Data, F + 10, 8);
      --  u(20) rate, u(3) channels - 1, u(5) bits - 1, u(36) total.
      Rate     : constant Natural := Natural (Shift_Right (Packed, 44));
      Channels : constant Natural := Natural (Shift_Right (Packed, 41) and 7) + 1;
      Bits     : constant Natural := Natural (Shift_Right (Packed, 36) and 31) + 1;
   begin
      Info := (others => <>);
      Info.Min_Block := Natural (Big (Data, F, 2));
      Info.Max_Block := Natural (Big (Data, F + 2, 2));
      Info.Min_Frame := Natural (Big (Data, F + 4, 3));
      Info.Max_Frame := Natural (Big (Data, F + 7, 3));
      Info.Sample_Rate := Rate;
      Info.Channels := Channels;
      Info.Total := Frame_Count (Packed and 16#F_FFFF_FFFF#);
      Info.MD5 := Data (F + 18 .. F + 33);
      Info.MD5_Known := (for some B of Info.MD5 => B /= 0);
      if Bits < 4 then
         D.Add (Diags, D.Flac_Bad_Streaminfo, D.Error, Bits'Image & " bits per sample (FLAC allows 4 to 32)");
         Status := Malformed;
         return;
      end if;
      Info.Bits := Bits;
      if Info.Min_Block < 16 or else Info.Max_Block < Info.Min_Block then
         D.Add (Diags, D.Flac_Bad_Streaminfo, D.Error,
                "block sizes" & Info.Min_Block'Image & " to" & Info.Max_Block'Image & " (16 to 65535 required)");
         Status := Malformed;
         return;
      elsif Info.Min_Frame > Info.Max_Frame and then Info.Max_Frame /= 0 then
         D.Add (Diags, D.Flac_Bad_Streaminfo, D.Error, "the minimum frame size exceeds the maximum");
         Status := Malformed;
         return;
      elsif Channels > Bounds.Max_Channels then
         D.Add (Diags, D.Generic_Limit, D.Error, Channels'Image & " channels exceed Max_Channels");
         Status := Over_Limit;
         return;
      elsif Rate > Bounds.Max_Sample_Rate then
         D.Add (Diags, D.Generic_Limit, D.Error, "the sample rate exceeds Max_Sample_Rate");
         Status := Over_Limit;
         return;
      elsif Info.Max_Block > Bounds.Max_Block_Frames then
         D.Add (Diags, D.Generic_Limit, D.Error, "the maximum block size exceeds Max_Block_Frames");
         Status := Over_Limit;
         return;
      end if;
      Status := Ok;
   end Parse_Streaminfo;

   function Is_Sync (Data : Byte_Array; From : Byte_Offset) return Boolean is
     (From >= Data'First and then From < Data'Last and then Data (From) = 16#FF#
      and then Data (From + 1) in 16#F8# | 16#F9#);

   procedure Parse_Header
     (Data   : Byte_Array;
      From   : Byte_Offset;
      Header : out Frame_Header;
      Code   : out Diagnostics.Diagnostic_Code;
      Status : out Status_Code)
   is
      Available : constant Byte_Offset := Data'Last - From + 1;
      Pos       : Byte_Offset;
      Block_Code, Rate_Code, Channel_Code, Depth_Code : Natural;
      Lead      : Natural := 0;
      First     : Byte;

      procedure Fail (Why : Diagnostics.Diagnostic_Code; Result : Status_Code := Malformed) is
      begin
         Code := Why;
         Status := Result;
      end Fail;
   begin
      Header := (others => <>);
      Code := D.No_Diagnostic;
      if Available < 2 or else not Is_Sync (Data, From) then
         Fail ((if Available < 2 then D.Generic_Truncated else D.Flac_Lost_Sync),
               (if Available < 2 then Truncated else Malformed));
         return;
      elsif Available < 6 then
         Fail (D.Generic_Truncated, Truncated);
         return;
      end if;
      Header.Variable := Data (From + 1) = 16#F9#;
      Block_Code := Natural (Data (From + 2) / 16);
      Rate_Code := Natural (Data (From + 2) mod 16);
      Channel_Code := Natural (Data (From + 3) / 16);
      Depth_Code := Natural ((Data (From + 3) / 2) mod 8);
      if Block_Code = 0 or else Rate_Code = 15 or else Channel_Code > 10 or else Depth_Code = 3
        or else Data (From + 3) mod 2 /= 0
      then
         Fail (D.Flac_Bad_Frame_Header);
         return;
      end if;
      --  The coded number (RFC 9639 §9.1.5): a UTF-8-like code of up to seven bytes.
      First := Data (From + 4);
      while Lead < 8 and then (First and Byte (2 ** (7 - Lead))) /= 0 loop
         Lead := Lead + 1;
      end loop;
      if Lead = 1 or else Lead = 8 then
         Fail (D.Flac_Bad_Frame_Header);
         return;
      end if;
      declare
         Length : constant Positive := (if Lead = 0 then 1 else Lead);
         Value  : Unsigned_64 := Unsigned_64 (First and Byte (2 ** (7 - Lead) - 1));
      begin
         if Available < Byte_Offset (4 + Length + 1) then
            Fail (D.Generic_Truncated, Truncated);
            return;
         end if;
         for K in 1 .. Byte_Offset (Length) - 1 loop
            if Data (From + 4 + K) / 64 /= 2 then
               Fail (D.Flac_Bad_Frame_Header);
               return;
            end if;
            Value := Shift_Left (Value, 6) or Unsigned_64 (Data (From + 4 + K) mod 64);
         end loop;
         Header.Number := Value;
         Pos := From + 4 + Byte_Offset (Length);
      end;
      --  The uncommon block size and sample rate, then the CRC-8.
      declare
         Extra : constant Byte_Offset :=
           (if Block_Code = 6 then 1 elsif Block_Code = 7 then 2 else 0)
           + (if Rate_Code = 12 then 1 elsif Rate_Code in 13 | 14 then 2 else 0);
      begin
         if Data'Last < Pos + Extra then
            Fail (D.Generic_Truncated, Truncated);
            return;
         end if;
      end;
      case Block_Code is
         when 1 => Header.Block_Size := 192;
         when 2 .. 5 => Header.Block_Size := 144 * 2 ** Block_Code;
         when 6 =>
            Header.Block_Size := Natural (Data (Pos)) + 1;
            Pos := Pos + 1;
         when 7 =>
            Header.Block_Size := Natural (Big (Data, Pos, 2)) + 1;
            Pos := Pos + 2;
         when others => Header.Block_Size := 2 ** Block_Code;
      end case;
      case Rate_Code is
         when 0 => Header.Sample_Rate := 0;
         when 1 => Header.Sample_Rate := 88_200;
         when 2 => Header.Sample_Rate := 176_400;
         when 3 => Header.Sample_Rate := 192_000;
         when 4 => Header.Sample_Rate := 8_000;
         when 5 => Header.Sample_Rate := 16_000;
         when 6 => Header.Sample_Rate := 22_050;
         when 7 => Header.Sample_Rate := 24_000;
         when 8 => Header.Sample_Rate := 32_000;
         when 9 => Header.Sample_Rate := 44_100;
         when 10 => Header.Sample_Rate := 48_000;
         when 11 => Header.Sample_Rate := 96_000;
         when 12 =>
            Header.Sample_Rate := Natural (Data (Pos)) * 1_000;
            Pos := Pos + 1;
         when 13 =>
            Header.Sample_Rate := Natural (Big (Data, Pos, 2));
            Pos := Pos + 2;
         when others =>
            Header.Sample_Rate := Natural (Big (Data, Pos, 2)) * 10;
            Pos := Pos + 2;
      end case;
      if Channel_Code <= 7 then
         Header.Channels := Channel_Code + 1;
         Header.Assignment := Independent;
      else
         Header.Channels := 2;
         Header.Assignment := (case Channel_Code is when 8 => Left_Side, when 9 => Side_Right, when others => Mid_Side);
      end if;
      Header.Bits := (case Depth_Code is
                         when 1 => 8, when 2 => 12, when 4 => 16, when 5 => 20, when 6 => 24, when 7 => 32,
                         when others => 0);
      Header.Length := Positive (Pos - From + 1);
      if Unsigned_8 (Data (Pos)) /= Internal.CRC.CRC_8 (Data (From .. Pos - 1)) then
         Fail (D.Flac_Header_Crc, Integrity_Error);
         return;
      end if;
      if Header.Block_Size = 65_536 then
         Fail (D.Flac_Block_Size);
         return;
      end if;
      Status := Ok;
   end Parse_Header;

   procedure Allocate (Work : in out Work_Area; Channels : FLAC_Channels; Capacity : Positive;
                       Status : out Status_Code) is
   begin
      --  A frame may code up to eight channels whatever STREAMINFO says, so room for eight is kept.
      pragma Unreferenced (Channels);
      if Work.Store = null or else Work.Room < Capacity then
         Free (Work.Store);
         Work.Room := 0;
         Work.Store := new Sample_Store (0 .. 8 * Capacity - 1);
         Work.Room := Capacity;
      end if;
      Status := Ok;
   exception
      when Storage_Error =>
         Work.Room := 0;
         Status := Out_Of_Memory;
   end Allocate;

   overriding procedure Finalize (Work : in out Work_Area) is
   begin
      Free (Work.Store);
      Work.Room := 0;
   end Finalize;

   procedure Decode_Frame
     (Data   : Byte_Array;
      From   : Byte_Offset;
      Header : Frame_Header;
      Bits   : Positive;
      Work   : in out Work_Area;
      Next   : out Byte_Offset;
      Code   : out Diagnostics.Diagnostic_Code;
      Status : out Status_Code)
   is
      R     : Bits_IO.Reader;
      Block : constant Positive := Header.Block_Size;
      Store : Sample_Store renames Work.Store.all;

      --  Decode one subframe of Width bits into Store (Base .. Base + Block - 1). Ok, or Code is set.
      procedure Subframe (Base : Natural; Width : Positive) is
         V        : Unsigned_32;
         Kind     : Natural;
         Wasted   : Natural := 0;
         Coded    : Positive;

         --  Read Count warm-up or verbatim samples.
         procedure Plain (Count : Natural) is
            S : Integer_64;
         begin
            for N in 0 .. Count - 1 loop
               Bits_IO.Read_Signed (R, Data, Coded, S);
               Store (Base + N) := S;
            end loop;
         end Plain;

         --  The coded residual after Order warm-up samples (RFC 9639 §9.2.7).
         procedure Residual (Order : Natural) is
            Method, Partition_Order, Parameter : Unsigned_32;
            Parameter_Bits, Escape : Natural;
            Partitions, Per_Partition : Natural;
            N : Natural := Order;
         begin
            Bits_IO.Read (R, Data, 2, Method);
            if Method > 1 then
               Code := D.Flac_Bad_Residual;
               return;
            end if;
            Parameter_Bits := (if Method = 0 then 4 else 5);
            Escape := (if Method = 0 then 15 else 31);
            Bits_IO.Read (R, Data, 4, Partition_Order);
            Partitions := 2 ** Natural (Partition_Order);
            Per_Partition := Block / Partitions;
            if Block mod Partitions /= 0 or else Per_Partition < Order then
               Code := D.Flac_Bad_Residual;
               return;
            end if;
            for P in 0 .. Partitions - 1 loop
               Bits_IO.Read (R, Data, Parameter_Bits, Parameter);
               declare
                  Count : constant Natural := Per_Partition - (if P = 0 then Order else 0);
               begin
                  if Natural (Parameter) = Escape then
                     Bits_IO.Read (R, Data, 5, V);
                     for K in 0 .. Count - 1 loop
                        if V = 0 then
                           Store (Base + N) := 0;
                        else
                           Bits_IO.Read_Signed (R, Data, Positive (V), Store (Base + N));
                        end if;
                        N := N + 1;
                     end loop;
                  else
                     declare
                        Rice  : constant Natural := Natural (Parameter);
                        --  A folded residual must stay below 2**32 (RFC 9639 §9.2.7.3).
                        Limit : constant Natural :=
                          Natural (Unsigned_64'Min (Shift_Right (Unsigned_64'(2 ** 32 - 1), Rice),
                                                    Unsigned_64 (Natural'Last)));
                        Q     : Natural;
                        Low   : Unsigned_32;
                        Folded : Unsigned_64;
                     begin
                        for K in 0 .. Count - 1 loop
                           Bits_IO.Read_Unary (R, Data, Limit, Q);
                           Bits_IO.Read (R, Data, Rice, Low);
                           Folded := Shift_Left (Unsigned_64 (Q), Rice) or Unsigned_64 (Low);
                           if Folded > 2 ** 32 - 2 then
                              Code := D.Flac_Bad_Residual;
                              return;
                           end if;
                           Store (Base + N) :=
                             (if Folded mod 2 = 0 then Integer_64 (Folded / 2) else -Integer_64 (Folded / 2) - 1);
                           N := N + 1;
                        end loop;
                     end;
                  end if;
               end;
               if Bits_IO.Overrun (R) then
                  return;
               end if;
            end loop;
         end Residual;

         --  Whether every sample of the subframe fits Coded bits.
         function In_Range return Boolean is
           (for all N in 0 .. Block - 1 => Fits (Store (Base + N), Coded));
      begin
         Bits_IO.Read (R, Data, 1, V);
         if V /= 0 then
            Code := D.Flac_Bad_Subframe;
            return;
         end if;
         Bits_IO.Read (R, Data, 6, V);
         Kind := Natural (V);
         Bits_IO.Read (R, Data, 1, V);
         if V = 1 then
            Bits_IO.Read_Unary (R, Data, Width, Wasted);
            Wasted := Wasted + 1;
            if Wasted >= Width then
               Code := D.Flac_Bad_Subframe;
               return;
            end if;
         end if;
         Coded := Width - Wasted;
         if Kind = 0 then
            declare
               S : Integer_64;
            begin
               Bits_IO.Read_Signed (R, Data, Coded, S);
               for N in 0 .. Block - 1 loop
                  Store (Base + N) := S;
               end loop;
            end;
         elsif Kind = 1 then
            Plain (Block);
         elsif Kind in 8 .. 12 then
            declare
               Order : constant Natural := Kind - 8;
            begin
               if Order > Block then
                  Code := D.Flac_Bad_Subframe;
                  return;
               end if;
               Plain (Order);
               Residual (Order);
               if Code /= D.No_Diagnostic or else Bits_IO.Overrun (R) then
                  return;
               end if;
               case Order is
                  when 0 => null;
                  when 1 =>
                     for N in Base + 1 .. Base + Block - 1 loop
                        Store (N) := Store (N) + Store (N - 1);
                        if not Fits (Store (N), Coded) then
                           Code := D.Flac_Sample_Overflow;
                           return;
                        end if;
                     end loop;
                  when 2 =>
                     for N in Base + 2 .. Base + Block - 1 loop
                        Store (N) := Store (N) + 2 * Store (N - 1) - Store (N - 2);
                        if not Fits (Store (N), Coded) then
                           Code := D.Flac_Sample_Overflow;
                           return;
                        end if;
                     end loop;
                  when 3 =>
                     for N in Base + 3 .. Base + Block - 1 loop
                        Store (N) := Store (N) + 3 * Store (N - 1) - 3 * Store (N - 2) + Store (N - 3);
                        if not Fits (Store (N), Coded) then
                           Code := D.Flac_Sample_Overflow;
                           return;
                        end if;
                     end loop;
                  when others =>
                     for N in Base + 4 .. Base + Block - 1 loop
                        Store (N) := Store (N) + 4 * Store (N - 1) - 6 * Store (N - 2) + 4 * Store (N - 3)
                          - Store (N - 4);
                        if not Fits (Store (N), Coded) then
                           Code := D.Flac_Sample_Overflow;
                           return;
                        end if;
                     end loop;
               end case;
            end;
         elsif Kind >= 32 then
            declare
               Order     : constant Positive := Kind - 31;
               Precision : Natural;
               Shift     : Integer_64;
               Coefs     : array (1 .. Order) of Integer_64;
            begin
               if Order > Block then
                  Code := D.Flac_Bad_Subframe;
                  return;
               end if;
               Plain (Order);
               Bits_IO.Read (R, Data, 4, V);
               Precision := Natural (V) + 1;
               Bits_IO.Read_Signed (R, Data, 5, Shift);
               if Precision = 16 or else Shift < 0 then
                  Code := D.Flac_Bad_Subframe;
                  return;
               end if;
               for C of Coefs loop
                  Bits_IO.Read_Signed (R, Data, Precision, C);
               end loop;
               Residual (Order);
               if Code /= D.No_Diagnostic or else Bits_IO.Overrun (R) then
                  return;
               end if;
               if not (for all N in 0 .. Order - 1 => Fits (Store (Base + N), Coded)) then
                  Code := D.Flac_Sample_Overflow;
                  return;
               end if;
               for N in Base + Order .. Base + Block - 1 loop
                  declare
                     Sum : Integer_64 := 0;
                  begin
                     for J in 1 .. Order loop
                        Sum := Sum + Coefs (J) * Store (N - J);
                     end loop;
                     Store (N) := Store (N) + Shift_Down (Sum, Natural (Shift));
                     if not Fits (Store (N), Coded) then
                        Code := D.Flac_Sample_Overflow;
                        return;
                     end if;
                  end;
               end loop;
            end;
         else
            Code := D.Flac_Bad_Subframe;
            return;
         end if;
         if Bits_IO.Overrun (R) then
            return;
         end if;
         if Kind in 8 .. 12 and then not In_Range then
            Code := D.Flac_Sample_Overflow;
            return;
         end if;
         if Wasted > 0 then
            for N in Base .. Base + Block - 1 loop
               Store (N) := Store (N) * 2 ** Wasted;
            end loop;
         end if;
      end Subframe;

      Channels : constant FLAC_Channels := Header.Channels;
   begin
      Next := From;
      Code := D.No_Diagnostic;
      if Block > Work.Room then
         Code := D.Generic_Limit;
         Status := Over_Limit;
         return;
      end if;
      Bits_IO.Start (R, Data, From + Byte_Offset (Header.Length));
      for C in 1 .. Channels loop
         declare
            Side : constant Boolean :=
              (Header.Assignment = Left_Side and then C = 2) or else (Header.Assignment = Side_Right and then C = 1)
              or else (Header.Assignment = Mid_Side and then C = 2);
         begin
            Subframe ((C - 1) * Work.Room, Bits + (if Side then 1 else 0));
         end;
         if Code /= D.No_Diagnostic then
            Status := Malformed;
            return;
         elsif Bits_IO.Overrun (R) then
            Code := D.Generic_Truncated;
            Status := Truncated;
            return;
         end if;
      end loop;
      --  Undo the stereo decorrelation (RFC 9639 §4.2).
      declare
         L : constant Natural := 0;
         S : constant Natural := Work.Room;
      begin
         case Header.Assignment is
            when Independent => null;
            when Left_Side =>
               for N in 0 .. Block - 1 loop
                  Store (S + N) := Store (L + N) - Store (S + N);
               end loop;
            when Side_Right =>
               for N in 0 .. Block - 1 loop
                  Store (L + N) := Store (L + N) + Store (S + N);
               end loop;
            when Mid_Side =>
               for N in 0 .. Block - 1 loop
                  declare
                     Side : constant Integer_64 := Store (S + N);
                     Mid  : constant Integer_64 := Store (L + N) * 2 + (Side mod 2);
                  begin
                     Store (L + N) := Shift_Down (Mid + Side, 1);
                     Store (S + N) := Shift_Down (Mid - Side, 1);
                  end;
               end loop;
         end case;
      end;
      for C in 1 .. Channels loop
         if not (for all N in 0 .. Block - 1 => Fits (Store ((C - 1) * Work.Room + N), Bits)) then
            Code := D.Flac_Sample_Overflow;
            Status := Malformed;
            return;
         end if;
      end loop;
      --  The footer: zero padding to a byte boundary, then the CRC-16 of the whole frame.
      Bits_IO.Align (R);
      declare
         Footer : constant Byte_Offset := Bits_IO.Byte_Position (R);
      begin
         if Footer + 1 > Data'Last then
            Code := D.Generic_Truncated;
            Status := Truncated;
            return;
         end if;
         Next := Footer + 2;
         if Unsigned_16 (Big (Data, Footer, 2)) /= Internal.CRC.CRC_16 (Data (From .. Footer - 1)) then
            Code := D.Flac_Frame_Crc;
            Status := Integrity_Error;
            return;
         end if;
      end;
      Status := Ok;
   end Decode_Frame;

   procedure Copy_Out
     (Work    : Work_Area;
      Channel : FLAC_Channels;
      First   : Natural;
      Target  : out Buffers.Integer_Samples)
   is
      Base : constant Natural := (Channel - 1) * Work.Room + First;
   begin
      for K in Target'Range loop
         Target (K) := Integer_32 (Work.Store (Base + K - Target'First));
      end loop;
   end Copy_Out;

   function Sample (Work : Work_Area; Channel : FLAC_Channels; Index : Natural) return Integer_32 is
     (Integer_32 (Work.Store ((Channel - 1) * Work.Room + Index)));

end Audiolib.Internal.FLAC;
