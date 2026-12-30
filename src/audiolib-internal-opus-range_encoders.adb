package body Audiolib.Internal.Opus.Range_Encoders is

   use type Byte_Offset;

   Code_Top : constant Unsigned_32 := 2 ** 31;
   Code_Bot : constant Unsigned_32 := 2 ** 23;
   Low_31   : constant Unsigned_32 := Code_Top - 1;

   procedure Write_Byte (E : in out Encoder; Value : Natural) is
   begin
      if E.Offset + E.End_Offset >= E.Size then
         E.Wrong := True;
      else
         E.Buffer (E.Offset) := Unsigned_8 (Value);
         E.Offset := E.Offset + 1;
      end if;
   end Write_Byte;

   procedure Write_Byte_At_End (E : in out Encoder; Value : Unsigned_32) is
   begin
      if E.Offset + E.End_Offset >= E.Size then
         E.Wrong := True;
      else
         E.End_Offset := E.End_Offset + 1;
         E.Buffer (E.Size - E.End_Offset) := Unsigned_8 (Value and 255);
      end if;
   end Write_Byte_At_End;

   --  Nine bits, of which the first is a carry into what came before.
   procedure Carry_Out (E : in out Encoder; Value : Unsigned_32) is
      Carry : constant Natural := Natural (Shift_Right (Value, 8));
   begin
      if Value = 255 then
         E.Carried := E.Carried + 1;
      else
         if E.Held >= 0 then
            Write_Byte (E, (E.Held + Carry) mod 256);
         end if;
         for K in 1 .. E.Carried loop
            Write_Byte (E, (255 + Carry) mod 256);
         end loop;
         E.Carried := 0;
         E.Held := Integer (Value and 255);
      end if;
   end Carry_Out;

   procedure Normalize (E : in out Encoder) is
   begin
      while E.Rng <= Code_Bot loop
         Carry_Out (E, Shift_Right (E.Val, 23));
         E.Val := Shift_Left (E.Val, 8) and Low_31;
         E.Rng := Shift_Left (E.Rng, 8);
         E.Total_Bits := E.Total_Bits + 8;
      end loop;
   end Normalize;

   procedure Start (E : out Encoder; Size : Positive) is
   begin
      E := (Size => Size, Rng => Code_Top, Total_Bits => 33, others => <>);
   end Start;

   --  Narrow the range, of which one part of the total is R.
   procedure Narrow (E : in out Encoder; Low, High, Total, R : Unsigned_32) is
   begin
      if Low > 0 then
         E.Val := E.Val + (E.Rng - R * (Total - Low));
         E.Rng := R * (High - Low);
      else
         E.Rng := E.Rng - R * (Total - High);
      end if;
      Normalize (E);
   end Narrow;

   procedure Encode (E : in out Encoder; Low, High, Total : Unsigned_32) is
   begin
      Narrow (E, Low, High, Total, E.Rng / Total);
   end Encode;

   procedure Encode_Bin (E : in out Encoder; Low, High : Unsigned_32; Bits : Natural) is
   begin
      Narrow (E, Low, High, 2 ** Bits, Shift_Right (E.Rng, Bits));
   end Encode_Bin;

   procedure Bit_Log_P (E : in out Encoder; Value : Boolean; Log_P : Natural) is
      S : constant Unsigned_32 := Shift_Right (E.Rng, Log_P);
   begin
      if Value then
         E.Val := E.Val + (E.Rng - S);
         E.Rng := S;
      else
         E.Rng := E.Rng - S;
      end if;
      Normalize (E);
   end Bit_Log_P;

   procedure ICDF (E : in out Encoder; Symbol : Natural; Table : Ranges.Unsigned_8_Array; Bits : Natural) is
      Total : constant Unsigned_32 := 2 ** Bits;
   begin
      Narrow
        (E, (if Symbol = 0 then 0 else Total - Unsigned_32 (Table (Table'First + Symbol - 1))),
         Total - Unsigned_32 (Table (Table'First + Symbol)), Total, Shift_Right (E.Rng, Bits));
   end ICDF;

   procedure Raw_Bits (E : in out Encoder; Value : Unsigned_32; Bits : Natural) is
   begin
      if E.End_Bits + Bits > 32 then
         while E.End_Bits >= 8 loop
            Write_Byte_At_End (E, E.End_Window);
            E.End_Window := Shift_Right (E.End_Window, 8);
            E.End_Bits := E.End_Bits - 8;
         end loop;
      end if;
      E.End_Window := E.End_Window or Shift_Left (Value and (Shift_Left (1, Bits) - 1), E.End_Bits);
      E.End_Bits := E.End_Bits + Bits;
      E.Total_Bits := E.Total_Bits + Bits;
   end Raw_Bits;

   procedure Uniform (E : in out Encoder; Value, Total : Unsigned_32) is
      Top  : constant Unsigned_32 := Total - 1;
      Bits : constant Natural := Ranges.Ilog (Top);
   begin
      if Bits > 8 then
         declare
            High : constant Unsigned_32 := Shift_Right (Value, Bits - 8);
         begin
            Encode (E, High, High + 1, Shift_Right (Top, Bits - 8) + 1);
            Raw_Bits (E, Value, Bits - 8);
         end;
      else
         Encode (E, Value, Value + 1, Total);
      end if;
   end Uniform;

   procedure Laplace (E : in out Encoder; Value : in out Integer; Frequency : Unsigned_32; Decay : Natural) is
      Least    : constant := 1;       --  the smallest frequency of a value
      Room     : constant := 16;      --  that many values at least have it on each side
      Low      : Unsigned_32 := 0;
      Size     : Unsigned_32 := Frequency;
      Negative : constant Boolean := Value < 0;
      Far      : constant Natural := abs Value;
      Reached  : Natural := 1;
   begin
      if Value /= 0 then
         --  The frequencies of -1 and 1, then of -2 and 2 and so on, until they are down to the smallest.
         Low := Frequency;
         Size := Shift_Right ((32_768 - Least * (2 * Room) - Frequency) * Unsigned_32 (16_384 - Decay), 15);
         while Size > 0 and then Reached < Far loop
            Low := Low + 2 * Size + 2 * Least;
            Size := Shift_Right (2 * Size * Unsigned_32 (Decay), 15);
            Reached := Reached + 1;
         end loop;
         if Size > 0 then
            Size := Size + Least;
            if not Negative then
               Low := Low + Size;
            end if;
         else
            declare
               Sides : constant Natural := Natural (32_768 - Low + Least - 1);
               Most  : constant Natural := (if Negative then (Sides + 1) / 2 else Sides / 2);
               More  : constant Natural := Natural'Min (Far - Reached, Most - 1);
            begin
               Low := Low + Unsigned_32 (2 * More + (if Negative then 0 else 1)) * Least;
               Size := Unsigned_32'Min (Least, 32_768 - Low);
               Value := (if Negative then -(Reached + More) else Reached + More);
            end;
         end if;
      end if;
      Encode_Bin (E, Low, Low + Size, 15);
   end Laplace;

   function Tell (E : Encoder) return Integer is (E.Total_Bits - Ranges.Ilog (E.Rng));

   function Tell_Frac (E : Encoder) return Integer is
      L : Natural := Ranges.Ilog (E.Rng);
      R : Unsigned_32 := Shift_Right (E.Rng, L - 16);
      B : Natural;
   begin
      for I in 1 .. 3 loop
         R := Shift_Right (R * R, 15);
         B := Natural (Shift_Right (R, 16));
         L := L * 2 + B;
         R := Shift_Right (R, B);
      end loop;
      return E.Total_Bits * 8 - L;
   end Tell_Frac;

   procedure Finish (E : in out Encoder; Data : out Byte_Array) is
      Spare : Integer := 32 - Ranges.Ilog (E.Rng);     --  the bits that settle the last symbol
      Mask  : Unsigned_32 := Shift_Right (Low_31, Spare);
      Last  : Unsigned_32 := (E.Val + Mask) and not Mask;
   begin
      if (Last or Mask) >= E.Val + E.Rng then
         Spare := Spare + 1;
         Mask := Shift_Right (Mask, 1);
         Last := (E.Val + Mask) and not Mask;
      end if;
      while Spare > 0 loop
         Carry_Out (E, Shift_Right (Last, 23));
         Last := Shift_Left (Last, 8) and Low_31;
         Spare := Spare - 8;
      end loop;
      if E.Held >= 0 or else E.Carried > 0 then
         Carry_Out (E, 0);
      end if;
      while E.End_Bits >= 8 loop
         Write_Byte_At_End (E, E.End_Window);
         E.End_Window := Shift_Right (E.End_Window, 8);
         E.End_Bits := E.End_Bits - 8;
      end loop;
      if E.End_Bits > 0 then
         --  The last raw bits may share a byte with the last bits of the symbols.
         if E.End_Offset >= E.Size then
            E.Wrong := True;
         else
            if E.Offset + E.End_Offset >= E.Size and then -Spare < E.End_Bits then
               E.End_Window := E.End_Window and (Shift_Left (1, -Spare) - 1);
               E.Wrong := True;
            end if;
            E.Buffer (E.Size - E.End_Offset - 1) :=
              E.Buffer (E.Size - E.End_Offset - 1) or Unsigned_8 (E.End_Window and 255);
         end if;
      end if;
      for K in 0 .. E.Size - 1 loop
         Data (Data'First + Byte_Offset (K)) := Byte (E.Buffer (K));
      end loop;
   end Finish;

end Audiolib.Internal.Opus.Range_Encoders;
