package body Audiolib.Internal.Opus.Ranges is

   use type Byte_Offset;

   Sym_Bits   : constant := 8;
   Code_Bits  : constant := 32;
   Sym_Max    : constant := 2 ** Sym_Bits - 1;
   Code_Top   : constant Unsigned_32 := 2 ** (Code_Bits - 1);
   Code_Bot   : constant Unsigned_32 := Code_Top / 2 ** Sym_Bits;
   Code_Extra : constant := (Code_Bits - 2) mod Sym_Bits + 1;
   Uint_Bits  : constant := 8;
   Window_Size : constant := 32;

   function Ilog (X : Unsigned_32) return Natural is
      V : Unsigned_32 := X;
      N : Natural := 0;
   begin
      while V /= 0 loop
         N := N + 1;
         V := Shift_Right (V, 1);
      end loop;
      return N;
   end Ilog;

   function Read_Byte (D : in out Decoder) return Natural is
   begin
      if D.Offset < D.Size then
         D.Offset := D.Offset + 1;
         return Natural (D.Buffer (D.Offset - 1));
      end if;
      return 0;
   end Read_Byte;

   function Read_Byte_From_End (D : in out Decoder) return Natural is
   begin
      if D.End_Offset < D.Size then
         D.End_Offset := D.End_Offset + 1;
         return Natural (D.Buffer (D.Size - D.End_Offset));
      end if;
      return 0;
   end Read_Byte_From_End;

   procedure Normalize (D : in out Decoder) is
      Sym : Natural;
   begin
      while D.Rng <= Code_Bot loop
         D.Total_Bits := D.Total_Bits + Sym_Bits;
         D.Rng := Shift_Left (D.Rng, Sym_Bits);
         Sym := D.Remainder;
         D.Remainder := Read_Byte (D);
         Sym := (Sym * 2 ** Sym_Bits + D.Remainder) / 2 ** (Sym_Bits - Code_Extra);
         D.Val := (Shift_Left (D.Val, Sym_Bits) + (Sym_Max and not Unsigned_32 (Sym))) and (Code_Top - 1);
      end loop;
   end Normalize;

   procedure Start (D : out Decoder; Data : Byte_Array) is
   begin
      D := (others => <>);
      for K in 0 .. Data'Length - 1 loop
         D.Buffer (K) := Unsigned_8 (Data (Data'First + Byte_Offset (K)));
      end loop;
      D.Size := Data'Length;
      D.Total_Bits := Code_Bits + 1 - ((Code_Bits - Code_Extra) / Sym_Bits) * Sym_Bits;
      D.Rng := 2 ** Code_Extra;
      D.Remainder := Read_Byte (D);
      D.Val := D.Rng - 1 - Unsigned_32 (D.Remainder / 2 ** (Sym_Bits - Code_Extra));
      Normalize (D);
   end Start;

   function Decode (D : in out Decoder; Total : Unsigned_32) return Unsigned_32 is
      S : Unsigned_32;
   begin
      D.Ext := D.Rng / Total;
      S := D.Val / D.Ext;
      return Total - Unsigned_32'Min (S + 1, Total);
   end Decode;

   function Decode_Bin (D : in out Decoder; Bits : Natural) return Unsigned_32 is
      S : Unsigned_32;
   begin
      D.Ext := Shift_Right (D.Rng, Bits);
      S := D.Val / D.Ext;
      return 2 ** Bits - Unsigned_32'Min (S + 1, 2 ** Bits);
   end Decode_Bin;

   procedure Update (D : in out Decoder; Low, High, Total : Unsigned_32) is
      S : constant Unsigned_32 := D.Ext * (Total - High);
   begin
      D.Val := D.Val - S;
      D.Rng := (if Low > 0 then D.Ext * (High - Low) else D.Rng - S);
      Normalize (D);
   end Update;

   function Bit_Log_P (D : in out Decoder; Log_P : Natural) return Boolean is
      R      : constant Unsigned_32 := D.Rng;
      V      : constant Unsigned_32 := D.Val;
      S      : constant Unsigned_32 := Shift_Right (R, Log_P);
      Result : constant Boolean := V < S;
   begin
      if not Result then
         D.Val := V - S;
      end if;
      D.Rng := (if Result then S else R - S);
      Normalize (D);
      return Result;
   end Bit_Log_P;

   function ICDF (D : in out Decoder; Table : Unsigned_8_Array; Bits : Natural) return Natural is
      S      : Unsigned_32 := D.Rng;
      V      : constant Unsigned_32 := D.Val;
      R      : constant Unsigned_32 := Shift_Right (S, Bits);
      T      : Unsigned_32;
      Result : Natural := 0;
   begin
      loop
         T := S;
         S := R * Unsigned_32 (Table (Table'First + Result));
         exit when V >= S;
         Result := Result + 1;
      end loop;
      D.Val := V - S;
      D.Rng := T - S;
      Normalize (D);
      return Result;
   end ICDF;

   function Raw_Bits (D : in out Decoder; Bits : Natural) return Unsigned_32 is
      Window    : Unsigned_32 := D.End_Window;
      Available : Natural := D.End_Bits;
      Result    : Unsigned_32;
   begin
      if Available < Bits then
         loop
            Window := Window or Shift_Left (Unsigned_32 (Read_Byte_From_End (D)), Available);
            Available := Available + Sym_Bits;
            exit when Available > Window_Size - Sym_Bits;
         end loop;
      end if;
      Result := Window and (Shift_Left (1, Bits) - 1);
      Window := Shift_Right (Window, Bits);
      Available := Available - Bits;
      D.End_Window := Window;
      D.End_Bits := Available;
      D.Total_Bits := D.Total_Bits + Bits;
      return Result;
   end Raw_Bits;

   function Uniform (D : in out Decoder; Total : Unsigned_32) return Unsigned_32 is
      Top  : constant Unsigned_32 := Total - 1;
      Bits : Natural := Ilog (Top);
   begin
      if Bits > Uint_Bits then
         Bits := Bits - Uint_Bits;
         declare
            Ft : constant Unsigned_32 := Shift_Right (Top, Bits) + 1;
            S  : constant Unsigned_32 := Decode (D, Ft);
            T  : Unsigned_32;
         begin
            Update (D, S, S + 1, Ft);
            T := Shift_Left (S, Bits) or Raw_Bits (D, Bits);
            if T <= Top then
               return T;
            end if;
            D.Failed := True;
            return Top;
         end;
      else
         declare
            S : constant Unsigned_32 := Decode (D, Total);
         begin
            Update (D, S, S + 1, Total);
            return S;
         end;
      end if;
   end Uniform;

   function Laplace (D : in out Decoder; Frequency : Unsigned_32; Decay : Natural) return Integer is
      Min_P  : constant := 1;
      N_Min  : constant := 16;
      Value  : Integer := 0;
      Fs     : Unsigned_32 := Frequency;
      Fl     : Unsigned_32 := 0;
      Fm     : constant Unsigned_32 := Decode_Bin (D, 15);
   begin
      if Fm >= Fs then
         Value := 1;
         Fl := Fs;
         Fs := Shift_Right ((32_768 - Min_P * (2 * N_Min) - Fs) * Unsigned_32 (16_384 - Decay), 15) + Min_P;
         while Fs > Min_P and then Fm >= Fl + 2 * Fs loop
            Fs := Fs * 2;
            Fl := Fl + Fs;
            Fs := Shift_Right ((Fs - 2 * Min_P) * Unsigned_32 (Decay), 15) + Min_P;
            Value := Value + 1;
         end loop;
         if Fs <= Min_P then
            declare
               Di : constant Unsigned_32 := Shift_Right (Fm - Fl, 1);
            begin
               Value := Value + Integer (Di);
               Fl := Fl + 2 * Di * Min_P;
            end;
         end if;
         if Fm < Fl + Fs then
            Value := -Value;
         else
            Fl := Fl + Fs;
         end if;
      end if;
      Update (D, Fl, Unsigned_32'Min (Fl + Fs, 32_768), 32_768);
      return Value;
   end Laplace;

   function Tell (D : Decoder) return Integer is (D.Total_Bits - Ilog (D.Rng));

   function Tell_Frac (D : Decoder) return Integer is
      Bits : constant Integer := D.Total_Bits * 8;
      L    : Natural := Ilog (D.Rng);
      R    : Unsigned_32 := Shift_Right (D.Rng, L - 16);
      B    : Natural;
   begin
      for I in reverse 0 .. 2 loop
         pragma Unreferenced (I);
         R := Shift_Right (R * R, 15);
         B := Natural (Shift_Right (R, 16));
         L := L * 2 + B;
         R := Shift_Right (R, B);
      end loop;
      return Bits - L;
   end Tell_Frac;

   procedure Skip_Bits (D : in out Decoder; Bits : Natural) is
   begin
      D.Total_Bits := D.Total_Bits + Bits;
   end Skip_Bits;

   procedure Shrink (D : in out Decoder; Bytes : Natural) is
   begin
      D.Size := D.Size - Bytes;
   end Shrink;

end Audiolib.Internal.Opus.Ranges;
