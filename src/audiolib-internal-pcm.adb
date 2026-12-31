with Ada.Unchecked_Conversion;
with Interfaces;

package body Audiolib.Internal.PCM is

   use type Byte_Offset;

   use Interfaces;
   use type Audiolib.PCM_Layouts.Encoding;
   use type Audiolib.PCM_Layouts.Byte_Order;

   function To_Float is new Ada.Unchecked_Conversion (Unsigned_32, Float);
   function To_Long_Float is new Ada.Unchecked_Conversion (Unsigned_64, Long_Float);

   --  The 16-bit value of an A-law sample (ITU-T G.711, tables 1a and 1b: 13-bit values, here times 8). Bit 1 of
   --  the table, the most significant, is set for positive values; three bits give the segment, four the step.
   function A_Law_Value (Code : Unsigned_8) return Integer_64 is
      Plain   : constant Unsigned_8 := Code xor 16#55#;
      Segment : constant Natural := Natural (Shift_Right (Plain, 4) and 7);
      Step    : constant Integer_64 := Integer_64 (Plain and 15);
      Size    : constant Integer_64 :=
        (if Segment = 0 then 2 * Step + 1 else (2 * Step + 33) * 2 ** (Segment - 1));
   begin
      return (if (Plain and 16#80#) /= 0 then 8 * Size else (-8) * Size);
   end A_Law_Value;

   --  The 16-bit value of a mu-law sample (ITU-T G.711, tables 2a and 2b: 14-bit values, here times 4). Every bit is
   --  inverted; the most significant is then set for negative values.
   function Mu_Law_Value (Code : Unsigned_8) return Integer_64 is
      Plain   : constant Unsigned_8 := not Code;
      Segment : constant Natural := Natural (Shift_Right (Plain, 4) and 7);
      Step    : constant Integer_64 := Integer_64 (Plain and 15);
      Size    : constant Integer_64 := (2 * Step + 33) * 2 ** Segment - 33;
   begin
      return (if (Plain and 16#80#) /= 0 then (-4) * Size else 4 * Size);
   end Mu_Law_Value;

   procedure Decode
     (Layout   : Audiolib.PCM_Layouts.Layout;
      Channels : Channel_Count;
      Data     : Byte_Array;
      Into     : in out Buffers.Buffer;
      At_Frame : Natural;
      Diags    : in out Diagnostics.Diagnostic_List)
   is
      Width   : constant Positive := Audiolib.PCM_Layouts.Sample_Bytes (Layout);
      Frames  : constant Natural := Data'Length / (Width * Channels);
      Padding : constant Natural := Layout.Container_Bits - Layout.Valid_Bits;
      Portion : constant := 1_024;   --  frames converted at a time, so that long blocks need no room on the stack
      Pad_Bad : Boolean := False;
      Non_Finite : Boolean := False;

      --  The unsigned value of the sample starting at At_Byte.
      function Word (At_Byte : Byte_Offset) return Unsigned_64 is
         Result : Unsigned_64 := 0;
      begin
         for K in 0 .. Width - 1 loop
            declare
               B : constant Unsigned_64 := Unsigned_64 (Data (At_Byte + Byte_Offset (K)));
            begin
               if Layout.Order = Audiolib.PCM_Layouts.Little_Endian then
                  Result := Result or Shift_Left (B, 8 * K);
               else
                  Result := Shift_Left (Result, 8) or B;
               end if;
            end;
         end loop;
         return Result;
      end Word;
   begin
      for Channel in 1 .. Channels loop
         if Layout.Kind = Audiolib.PCM_Layouts.IEEE_Float then
            declare
               Samples : Buffers.Float_Samples (0 .. Portion - 1) := [others => 0.0];
            begin
               for F in 0 .. Frames - 1 loop
                  declare
                     At_Byte : constant Byte_Offset :=
                       Data'First + Byte_Offset ((F * Channels + Channel - 1) * Width);
                     W       : constant Unsigned_64 := Word (At_Byte);
                     V       : Long_Float;
                  begin
                     --  An exponent of all ones is an infinity or a NaN: such a bit pattern is never converted
                     --  (it is not a valid value), it is reported and replaced.
                     if Width = 4 then
                        if (W and 16#7F80_0000#) = 16#7F80_0000# then
                           V := 0.0;
                           Non_Finite := True;
                        else
                           V := Long_Float (To_Float (Unsigned_32 (W)));
                        end if;
                     elsif (W and 16#7FF0_0000_0000_0000#) = 16#7FF0_0000_0000_0000# then
                        V := 0.0;
                        Non_Finite := True;
                     else
                        V := To_Long_Float (W);
                     end if;
                     Samples (F mod Portion) := V;
                  end;
                  if F mod Portion = Portion - 1 or else F = Frames - 1 then
                     Into.Put (Channel, At_Frame + F - F mod Portion, Samples (0 .. F mod Portion));
                  end if;
               end loop;
            end;
         else
            declare
               Samples : Buffers.Integer_Samples (0 .. Portion - 1) := [others => 0];
               Bits    : constant Positive := Layout.Container_Bits;
               Valid   : constant Positive := Layout.Valid_Bits;
            begin
               for F in 0 .. Frames - 1 loop
                  declare
                     At_Byte : constant Byte_Offset :=
                       Data'First + Byte_Offset ((F * Channels + Channel - 1) * Width);
                     W       : Unsigned_64 := Word (At_Byte);
                     Signed  : Integer_64;
                  begin
                     if Layout.Kind = Audiolib.PCM_Layouts.Unsigned_Integer then
                        W := W xor Shift_Left (1, Bits - 1);
                     end if;
                     if Padding > 0 then
                        Pad_Bad := Pad_Bad or else (W and (Shift_Left (Unsigned_64'(1), Padding) - 1)) /= 0;
                        W := Shift_Right (W, Padding);
                     end if;
                     --  Sign-extend the valid bits.
                     Signed := (if Layout.Kind = Audiolib.PCM_Layouts.A_Law then A_Law_Value (Unsigned_8 (W))
                                elsif Layout.Kind = Audiolib.PCM_Layouts.Mu_Law then Mu_Law_Value (Unsigned_8 (W))
                                elsif (W and Shift_Left (1, Valid - 1)) /= 0
                                then Integer_64 (W) - Integer_64 (Shift_Left (Unsigned_64'(1), Valid))
                                else Integer_64 (W));
                     Samples (F mod Portion) := Buffers.Sample_32 (Signed);
                  end;
                  if F mod Portion = Portion - 1 or else F = Frames - 1 then
                     Into.Put (Channel, At_Frame + F - F mod Portion, Samples (0 .. F mod Portion));
                  end if;
               end loop;
            end;
         end if;
      end loop;
      if Pad_Bad then
         Diagnostics.Add (Diags, Diagnostics.Pcm_Padding_Not_Zero, Diagnostics.Warning,
                          "the low padding bits of a sample are not zero; they were dropped");
      end if;
      if Non_Finite then
         Diagnostics.Add (Diags, Diagnostics.Pcm_Non_Finite, Diagnostics.Warning,
                          "a float sample is not finite; it was replaced by 0.0");
      end if;
   end Decode;

end Audiolib.Internal.PCM;
