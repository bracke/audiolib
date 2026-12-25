with Ada.Unchecked_Conversion;

package body Audiolib_Fixtures is

   use Interfaces;
   use type Ada.Streams.Stream_Element_Offset;

   procedure U8 (B : in out Builder; Value : Natural) is
   begin
      B.Data.Append (Byte (Value mod 256));
   end U8;

   procedure U16_LE (B : in out Builder; Value : Natural) is
   begin
      U8 (B, Value mod 256);
      U8 (B, (Value / 256) mod 256);
   end U16_LE;

   procedure U32_LE (B : in out Builder; Value : Unsigned_32) is
   begin
      Word (B, Unsigned_64 (Value), 4, False);
   end U32_LE;

   procedure U16_BE (B : in out Builder; Value : Natural) is
   begin
      U8 (B, (Value / 256) mod 256);
      U8 (B, Value mod 256);
   end U16_BE;

   procedure U32_BE (B : in out Builder; Value : Unsigned_32) is
   begin
      Word (B, Unsigned_64 (Value), 4, True);
   end U32_BE;

   procedure Text (B : in out Builder; Value : String) is
   begin
      for C of Value loop
         U8 (B, Character'Pos (C));
      end loop;
   end Text;

   procedure Bytes (B : in out Builder; Value : Byte_Array) is
   begin
      for X of Value loop
         B.Data.Append (X);
      end loop;
   end Bytes;

   procedure Word (B : in out Builder; Value : Unsigned_64; Width : Positive; Big_Endian : Boolean) is
   begin
      for K in 0 .. Width - 1 loop
         declare
            Shift : constant Natural := 8 * (if Big_Endian then Width - 1 - K else K);
         begin
            B.Data.Append (Byte (Shift_Right (Value, Shift) and 16#FF#));
         end;
      end loop;
   end Word;

   procedure Patch_U32_LE (B : in out Builder; Position : Natural; Value : Unsigned_32) is
   begin
      for I in 0 .. 3 loop
         B.Data (Position + I) := Byte (Shift_Right (Value, 8 * I) and 16#FF#);
      end loop;
   end Patch_U32_LE;

   function To_Array (B : Builder) return Byte_Array is
      Result : Byte_Array (0 .. Ada.Streams.Stream_Element_Offset (B.Length) - 1);
   begin
      for I in Result'Range loop
         Result (I) := B.Data (Natural (I));
      end loop;
      return Result;
   end To_Array;

   --  A 64-bit mix of Channel and Frame (splitmix64 finaliser).
   function Mix (Channel : Positive; Frame : Natural) return Unsigned_64 is
      Z : Unsigned_64 := Unsigned_64 (Channel) * 16#9E37_79B9_7F4A_7C15# + Unsigned_64 (Frame);
   begin
      Z := (Z xor Shift_Right (Z, 30)) * 16#BF58_476D_1CE4_E5B9#;
      Z := (Z xor Shift_Right (Z, 27)) * 16#94D0_49BB_1331_11EB#;
      return Z xor Shift_Right (Z, 31);
   end Mix;

   function Integer_Signal (Channel : Positive; Frame : Natural; Bits : Positive) return Integer_64 is
      Half : constant Integer_64 := 2 ** (Bits - 1);
   begin
      if Frame mod 97 = 13 then
         return -Half;
      elsif Frame mod 89 = 7 then
         return Half - 1;
      elsif Frame mod 3 = 0 then
         --  A slow ramp through the whole range.
         return Integer_64 ((Unsigned_64 (Frame) * 7919 + Unsigned_64 (Channel) * 104_729) mod Unsigned_64 (2 * Half))
           - Half;
      else
         return Integer_64 (Mix (Channel, Frame) mod Unsigned_64 (2 * Half)) - Half;
      end if;
   end Integer_Signal;

   function Float_Signal (Channel : Positive; Frame : Natural; Single : Boolean) return Long_Float is
      Bits : constant Positive := (if Single then 24 else 53);
      Half : constant Unsigned_64 := 2 ** (Bits - 1);
   begin
      if Frame mod 97 = 13 then
         return -1.0;
      elsif Frame mod 89 = 7 then
         return 1.0;
      else
         return Long_Float (Mix (Channel, Frame) mod (2 * Half)) / Long_Float (Half) - 1.0;
      end if;
   end Float_Signal;

   function Float_Bits is new Ada.Unchecked_Conversion (Float, Unsigned_32);
   function Double_Bits is new Ada.Unchecked_Conversion (Long_Float, Unsigned_64);
   function To_Unsigned is new Ada.Unchecked_Conversion (Integer_64, Unsigned_64);

   procedure Put_Sample (B : in out Builder; Shape : WAV_Shape; Channel : Positive; Frame : Natural) is
   begin
      if Shape.Float_Samples then
         if Shape.Container = 32 then
            Word (B, Unsigned_64 (Float_Bits (Float (Float_Signal (Channel, Frame, True)))), 4, False);
         else
            Word (B, Double_Bits (Float_Signal (Channel, Frame, False)), 8, False);
         end if;
      else
         declare
            V      : constant Integer_64 := Integer_Signal (Channel, Frame, Shape.Valid);
            Stored : Unsigned_64 := To_Unsigned (V * 2 ** (Shape.Container - Shape.Valid));
         begin
            if Shape.Container = 8 then
               Stored := (Stored + 128) and 16#FF#;
            end if;
            Word (B, Stored and (Shift_Left (Unsigned_64'(1), Shape.Container) - 1), Shape.Container / 8, False);
         end;
      end if;
   end Put_Sample;

   procedure Put_Packet_Sample (B : in out Builder; Shape : Packet_Shape; Channel : Positive; Frame : Natural) is
   begin
      if Shape.Float_Samples then
         if Shape.Container = 32 then
            Word (B, Unsigned_64 (Float_Bits (Float (Float_Signal (Channel, Frame, True)))), 4, Shape.Big_Endian);
         else
            Word (B, Double_Bits (Float_Signal (Channel, Frame, False)), 8, Shape.Big_Endian);
         end if;
      else
         declare
            V      : constant Integer_64 := Integer_Signal (Channel, Frame, Shape.Valid);
            Stored : Unsigned_64 := To_Unsigned (V * 2 ** (Shape.Container - Shape.Valid));
         begin
            if Shape.Unsigned_Samples then
               Stored := Stored + Shift_Left (Unsigned_64'(1), Shape.Container - 1);
            end if;
            Word (B, Stored and (Shift_Left (Unsigned_64'(1), Shape.Container) - 1), Shape.Container / 8,
                  Shape.Big_Endian);
         end;
      end if;
   end Put_Packet_Sample;

   function PCM_Packet
     (Channels : Positive;
      Frames   : Natural;
      Shape    : Packet_Shape;
      First    : Natural := 0) return Byte_Array
   is
      B : Builder;
   begin
      for F in First .. First + Frames - 1 loop
         for C in 1 .. Channels loop
            Put_Packet_Sample (B, Shape, C, F);
         end loop;
      end loop;
      return B.To_Array;
   end PCM_Packet;

   function WAV_File
     (Channels  : Positive;
      Rate      : Positive;
      Frames    : Natural;
      Shape     : WAV_Shape;
      Tags      : Boolean := False;
      Odd_Chunk : Boolean := False) return Byte_Array
   is
      B     : Builder;
      Align : constant Positive := Channels * Shape.Container / 8;
   begin
      B.Text ("RIFF");
      B.U32_LE (0);
      B.Text ("WAVE");
      B.Text ("fmt ");
      if Shape.Extensible then
         B.U32_LE (40);
         B.U16_LE (16#FFFE#);
      else
         B.U32_LE (16);
         B.U16_LE ((if Shape.Float_Samples then 3 else 1));
      end if;
      B.U16_LE (Channels);
      B.U32_LE (Unsigned_32 (Rate));
      B.U32_LE (Unsigned_32 (Rate * Align));
      B.U16_LE (Align);
      B.U16_LE ((if Shape.Extensible then Shape.Container else Shape.Valid));
      if Shape.Extensible then
         B.U16_LE (22);
         B.U16_LE (Shape.Valid);
         B.U32_LE (Shape.Mask);
         B.U32_LE ((if Shape.Float_Samples then 3 else 1));
         B.Bytes ([16#00#, 16#00#, 16#10#, 16#00#, 16#80#, 16#00#, 16#00#, 16#AA#, 16#00#, 16#38#, 16#9B#,
                   16#71#]);
      end if;
      if Tags then
         B.Text ("LIST");
         B.U32_LE (4 + 8 + 10 + 8 + 6);
         B.Text ("INFO");
         B.Text ("INAM");
         B.U32_LE (9);
         B.Text ("Test tone");
         B.U8 (0);
         B.Text ("IART");
         B.U32_LE (6);
         B.Text ("Ada");
         B.U8 (16#C3#);
         B.U8 (16#A6#);
         B.U8 (0);
      end if;
      if Odd_Chunk then
         B.Text ("junk");
         B.U32_LE (3);
         B.Text ("abc");
         B.U8 (0);
      end if;
      B.Text ("data");
      B.U32_LE (Unsigned_32 (Frames * Align));
      for F in 0 .. Frames - 1 loop
         for C in 1 .. Channels loop
            Put_Sample (B, Shape, C, F);
         end loop;
      end loop;
      if (Frames * Align) mod 2 = 1 then
         B.U8 (0);
      end if;
      B.Patch_U32_LE (4, Unsigned_32 (B.Length - 8));
      return B.To_Array;
   end WAV_File;

   function FNV (Data : Byte_Array) return Unsigned_64 is
      H : Unsigned_64 := 16#CBF2_9CE4_8422_2325#;
   begin
      for X of Data loop
         H := (H xor Unsigned_64 (X)) * 16#0000_0100_0000_01B3#;
      end loop;
      return H;
   end FNV;

end Audiolib_Fixtures;
