with Interfaces;
with Audiolib.Internal.MDCT;

--  The two sound formats that only Flash has: its ADPCM with codes of 2 to 5 bits (SWF File Format Specification
--  version 19, "ADPCM compression"), and Nellymoser Asao, which has no published specification.
package Audiolib.Internal.Flash_Sound is

   --  The frames after which a packet of ADPCM states its samples anew.
   ADPCM_Block : constant := 4_096;

   --  The frames in a packet of ADPCM.
   function ADPCM_Frames (Bytes : Natural; Code_Bits : Positive; Channels : Positive) return Natural
     with Pre => Code_Bits in 2 .. 5 and then Channels in 1 .. 2;

   --  The bits of a code in a packet of ADPCM.
   function Code_Bits (Packet : Byte_Array) return Positive is
     (Natural (Packet (Packet'First)) / 64 + 2)
     with Pre => Packet'Length > 0;

   --  Samples, one channel after the other.
   type Sample_Array is array (Natural range <>) of Integer;

   --  Decode a packet of ADPCM into samples of 16 bits.
   procedure Decode_ADPCM (Packet : Byte_Array; Channels : Positive; Into : out Sample_Array)
     with Pre => Packet'Length > 0 and then Channels in 1 .. 2
                 and then Into'Length = Channels * ADPCM_Frames (Packet'Length, Code_Bits (Packet), Channels);

   --  A block of Nellymoser: 64 bytes for two times 128 samples.
   Nellymoser_Bytes  : constant := 64;
   Nellymoser_Frames : constant := 256;

   --  What a block leaves for the next one.
   type Nellymoser_State is limited private;

   subtype Nellymoser_Block is Byte_Array (1 .. Nellymoser_Bytes);
   subtype Nellymoser_Samples is MDCT.Real_Array (0 .. Nellymoser_Frames - 1);

   --  Forget the block before.
   procedure Reset (Item : in out Nellymoser_State);

   --  Decode a block; full scale is 1.
   procedure Decode (Item : in out Nellymoser_State; Data : Nellymoser_Block; Into : out Nellymoser_Samples);

private

   type Nellymoser_State is limited record
      Plan  : MDCT.Plan;
      --  The second half of the transform before.
      Tail  : MDCT.Real_Array (0 .. 127) := [others => 0.0];
      --  What gives the signs of lines without a code.
      Noise : Interfaces.Unsigned_32 := 1;
   end record;

end Audiolib.Internal.Flash_Sound;
