with Interfaces;
with Audiolib.Internal.Opus.Ranges;

--  The range encoder of RFC 6716 §5.1, the reverse of Audiolib.Internal.Opus.Ranges: symbols are written from the
--  front of a frame, raw bits from its end.
package Audiolib.Internal.Opus.Range_Encoders
  with Preelaborate
is
   use Interfaces;

   --  An encoder of one frame. Copies are independent, so a way of coding can be tried and dropped.
   type Encoder is private;

   --  Start a frame of Size bytes.
   procedure Start (E : out Encoder; Size : Positive)
     with Pre => Size <= Max_Frame_Bytes;

   --  Write the symbol [Low, High) of Total.
   procedure Encode (E : in out Encoder; Low, High, Total : Unsigned_32)
     with Pre => Low < High and then High <= Total and then Total <= 2 ** 16;

   --  As Encode with a total of 2 ** Bits.
   procedure Encode_Bin (E : in out Encoder; Low, High : Unsigned_32; Bits : Natural)
     with Pre => Bits in 1 .. 16 and then Low < High and then High <= 2 ** Bits;

   --  A bit whose probability of being 1 is 1 / 2 ** Log_P.
   procedure Bit_Log_P (E : in out Encoder; Value : Boolean; Log_P : Natural)
     with Pre => Log_P in 1 .. 31;

   --  A symbol of an inverse cumulative table with 2 ** Bits total.
   procedure ICDF (E : in out Encoder; Symbol : Natural; Table : Ranges.Unsigned_8_Array; Bits : Natural)
     with Pre => Bits in 1 .. 8 and then Symbol < Table'Length;

   --  A uniform integer in 0 .. Total - 1.
   procedure Uniform (E : in out Encoder; Value, Total : Unsigned_32)
     with Pre => Total > 1 and then Value < Total;

   --  Raw bits at the end of the frame.
   procedure Raw_Bits (E : in out Encoder; Value : Unsigned_32; Bits : Natural)
     with Pre => Bits <= 25;

   --  A Laplace-distributed value; one that is out of reach becomes the nearest that is not.
   procedure Laplace (E : in out Encoder; Value : in out Integer; Frequency : Unsigned_32; Decay : Natural)
     with Pre => Frequency < 32_768 and then Decay < 16_384;

   --  The bits used so far, rounded up, and in eighths of a bit, exactly as the decoder counts them.
   function Tell (E : Encoder) return Integer;
   function Tell_Frac (E : Encoder) return Integer;

   --  The range at the end, which the decoder has too.
   function Final_Range (E : Encoder) return Unsigned_32;

   --  The size of the frame in bytes.
   function Storage (E : Encoder) return Natural;

   --  Whether more was written than the frame holds.
   function Failed (E : Encoder) return Boolean;

   --  Finish the frame.
   procedure Finish (E : in out Encoder; Data : out Byte_Array)
     with Pre => Data'Length = Storage (E);

private

   type Encoder is record
      Buffer     : Ranges.Unsigned_8_Array (0 .. Max_Frame_Bytes - 1) := [others => 0];
      Size       : Natural := 0;
      End_Offset : Natural := 0;
      End_Window : Unsigned_32 := 0;
      End_Bits   : Natural := 0;
      Total_Bits : Integer := 0;
      Offset     : Natural := 0;
      Rng        : Unsigned_32 := 0;
      Val        : Unsigned_32 := 0;
      Carried    : Natural := 0;         --  the bytes of 255 that wait for a carry
      Held       : Integer := -1;        --  the byte before them, if there is one
      Wrong      : Boolean := False;
   end record;

   function Final_Range (E : Encoder) return Unsigned_32 is (E.Rng);
   function Storage (E : Encoder) return Natural is (E.Size);
   function Failed (E : Encoder) return Boolean is (E.Wrong);

end Audiolib.Internal.Opus.Range_Encoders;
