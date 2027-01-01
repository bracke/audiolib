with Interfaces;

--  The range decoder of RFC 6716 §4.1 (reference: celt/entdec.c, celt/entcode.c, celt/laplace.c): symbols
--  decoded from the front of a frame, raw bits from its end, and the bit counts that drive allocation.
package Audiolib.Internal.Opus.Ranges
  with Preelaborate
is
   use Interfaces;

   type Unsigned_8_Array is array (Natural range <>) of Unsigned_8;

   --  A decoder over one frame. The frame bytes are copied into the decoder.
   type Decoder is private;

   --  Start decoding Data (§4.1.1).
   procedure Start (D : out Decoder; Data : Byte_Array)
     with Pre => Data'Length <= Max_Frame_Bytes;

   --  The frequency count of the next symbol under a total of Total (§4.1.2, ec_decode); Update must follow.
   function Decode (D : in out Decoder; Total : Unsigned_32) return Unsigned_32
     with Pre => Total > 0 and then Total <= 2 ** 16;

   --  As Decode with a total of 2 ** Bits (ec_decode_bin).
   function Decode_Bin (D : in out Decoder; Bits : Natural) return Unsigned_32
     with Pre => Bits in 1 .. 16;

   --  Consume the symbol [Low, High) of Total (ec_dec_update).
   procedure Update (D : in out Decoder; Low, High, Total : Unsigned_32)
     with Pre => Low < High and then High <= Total;

   --  A bit whose probability of being 1 is 1 / 2 ** Log_P (§4.1.3.2, ec_dec_bit_logp).
   function Bit_Log_P (D : in out Decoder; Log_P : Natural) return Boolean
     with Pre => Log_P in 1 .. 31;

   --  A symbol of an inverse cumulative table with 2 ** Bits total (§4.1.3.3, ec_dec_icdf); the table ends
   --  with 0.
   function ICDF (D : in out Decoder; Table : Unsigned_8_Array; Bits : Natural) return Natural
     with Pre => Bits in 1 .. 8 and then Table'Length > 0 and then Table (Table'Last) = 0;

   --  A uniform integer in 0 .. Total - 1 (§4.1.5, ec_dec_uint); out of range sets the error flag.
   function Uniform (D : in out Decoder; Total : Unsigned_32) return Unsigned_32
     with Pre => Total > 1;

   --  Raw bits from the end of the frame (§4.1.4, ec_dec_bits).
   function Raw_Bits (D : in out Decoder; Bits : Natural) return Unsigned_32
     with Pre => Bits <= 25;

   --  A Laplace-distributed value (CELT §4.3.2.1, ec_laplace_decode).
   function Laplace (D : in out Decoder; Frequency : Unsigned_32; Decay : Natural) return Integer
     with Pre => Frequency < 32_768 and then Decay < 16_384;

   --  The bits used so far, rounded up (§4.1.6.1, ec_tell).
   function Tell (D : Decoder) return Integer;

   --  The bits used so far in eighths of a bit (§4.1.6.2, ec_tell_frac).
   function Tell_Frac (D : Decoder) return Integer;

   --  The final range, compared with the encoder's for conformance (§6).
   function Final_Range (D : Decoder) return Unsigned_32;

   --  Whether a uniform integer was out of range.
   function Error (D : Decoder) return Boolean;

   --  The size of the frame in bytes.
   function Storage (D : Decoder) return Natural;

   --  Shrink the frame by Bytes at its end (CELT redundancy in hybrid frames, §4.5.1.3); Bytes must not
   --  reach the part already read.
   procedure Shrink (D : in out Decoder; Bytes : Natural);

   --  Count Bits more as read, as CELT does for a silent frame.
   procedure Skip_Bits (D : in out Decoder; Bits : Natural);

   --  The integer base-2 logarithm plus one, 0 for 0 (EC_ILOG).
   function Ilog (X : Unsigned_32) return Natural;

private

   type Decoder is record
      Buffer      : Unsigned_8_Array (0 .. Max_Frame_Bytes - 1) := [others => 0];
      Size        : Natural := 0;
      End_Offset  : Natural := 0;
      End_Window  : Unsigned_32 := 0;
      End_Bits    : Natural := 0;
      Total_Bits  : Integer := 0;
      Offset      : Natural := 0;
      Rng         : Unsigned_32 := 0;
      Val         : Unsigned_32 := 0;
      Ext         : Unsigned_32 := 0;
      Remainder   : Natural := 0;
      Failed      : Boolean := False;
   end record;

   function Final_Range (D : Decoder) return Unsigned_32 is (D.Rng);
   function Error (D : Decoder) return Boolean is (D.Failed);
   function Storage (D : Decoder) return Natural is (D.Size);

end Audiolib.Internal.Opus.Ranges;
