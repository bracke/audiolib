--  @summary
--  ALAC packets for the tests.
--  @description
--  An original encoder for the tests writes a known signal with any choice of the format's options, also those that
--  encoders never make. ALAC is lossless, so the signal is the expected output. For each of Cases, FFmpeg's decoder
--  has given the signal too (`make_alac_oracle`), and Digest pins the packets for which it did. Files are Core Audio
--  files that FFmpeg's encoder wrote from the same signal.
package Audiolib_Fixtures.ALAC is

   --  How packets are written.
   --  @field Bits The bits per sample: 16, 20, 24 or 32.
   --  @field Channels The channel count, 1 to 8.
   --  @field Low_Bytes The bytes of each sample stored without coding: 0 to 2 for 24 bits, 1 or 2 for 32.
   --  @field Order The prediction order of the first channel of an element; the second has half of it. 31 stands for
   --  a running sum.
   --  @field Shift The fractional bits of the prediction coefficients.
   --  @field Twice Whether a running sum comes before the prediction.
   --  @field Factor The adaptation speed of the entropy code in quarters.
   --  @field Weight The weight of the difference in the first channel of a pair, or 0 for separate channels.
   --  @field Weight_Shift Its fractional bits.
   --  @field Raw Whether samples are stored without compression.
   --  @field Extras Whether data and filling elements come between the channels (FFmpeg refuses those).
   --  @field Mean_Factor The stream's adaptation speed.
   --  @field First_Mean The stream's first mean.
   --  @field Max_Parameter The stream's largest entropy parameter.
   --  @field Frame_Length The stream's samples per packet.
   type Shape is record
      Bits          : Positive := 16;
      Channels      : Positive range 1 .. 8 := 2;
      Low_Bytes     : Natural range 0 .. 2 := 0;
      Order         : Natural range 0 .. 31 := 4;
      Shift         : Natural range 0 .. 13 := 9;
      Twice         : Boolean := False;
      Factor        : Natural range 0 .. 7 := 4;
      Weight        : Integer range -128 .. 127 := 0;
      Weight_Shift  : Natural range 0 .. 7 := 2;
      Raw           : Boolean := False;
      Extras        : Boolean := False;
      Mean_Factor   : Natural range 0 .. 255 := 40;
      First_Mean    : Natural range 0 .. 255 := 10;
      Max_Parameter : Positive range 1 .. 255 := 14;
      Frame_Length  : Positive := 1_024;
   end record;

   --  The sample at Frame of Channel, in the order of the elements: smooth, silent, noisy and full-scale stretches.
   function Signal (Channel : Positive; Frame : Natural; Bits : Positive) return Interfaces.Integer_64;

   --  Any valid choice of options; Seed determines it.
   function Random_Shape (Seed : Positive) return Shape;

   --  The magic cookie of a stream.
   function Cookie (Item : Shape; Rate : Positive := 48_000) return Byte_Array;

   --  The packet of Frames samples per channel from First on. A packet shorter than the frame length states it.
   function Packet (Item : Shape; First : Natural; Frames : Positive) return Byte_Array;

   --  A packet of Random_Shape (Seed): Random_Frames (Seed) samples from Random_First (Seed) on. Apple's decoder has
   --  given the signal for the packets of the seeds 1 to Random_Count, whose SHA-256 is Random_Digest.
   function Random_Packet (Seed : Positive) return Byte_Array;

   function Random_Frames (Seed : Positive) return Positive;

   function Random_First (Seed : Positive) return Natural is (37 * Seed);

   Random_Count : constant := 600;

   Random_Digest : constant String := "fa8627002c0c9baea9c455a4474f4d6f1042103b5245d5391bb63a1362d36c18";

   type Text is access constant String;

   --  Packets that FFmpeg's decoder has confirmed: two full ones and one of 37 samples.
   --  @field Name The name.
   --  @field Shape How they are written.
   --  @field Digest The SHA-256 of the packets one after another.
   type Case_Info is record
      Name   : Text;
      Shape  : ALAC.Shape;
      Digest : Text;
   end record;

   type Case_Array is array (Positive range <>) of Case_Info;

   function Cases return Case_Array;

   Case_Packets : constant := 3;

   --  Packet Index (1 .. Case_Packets) of a case.
   function Case_Packet (Item : Case_Info; Index : Positive) return Byte_Array;

   --  The samples per channel of a case.
   function Case_Frames (Item : Case_Info) return Positive is (2 * Item.Shape.Frame_Length + 37);

   --  A Core Audio file of a case, for FFmpeg.
   function Case_File (Item : Case_Info) return Byte_Array;

   --  Where channel Channel of the element order comes in channel mask order.
   function Mask_Order (Channels, Channel : Positive) return Positive;

   --  A file that FFmpeg's encoder wrote from Signal.
   --  @field Name The file name.
   --  @field Bits The bits per sample.
   --  @field Channels The channel count.
   --  @field Rate The sampling rate.
   --  @field Frames The samples per channel.
   --  @field Size The size of the file.
   --  @field Digest Its SHA-256.
   type File_Info is record
      Name     : Text;
      Bits     : Positive;
      Channels : Positive;
      Rate     : Positive;
      Frames   : Positive;
      Size     : Natural;
      Digest   : Text;
   end record;

   type File_Array is array (Positive range <>) of File_Info;

   --  Where the files are, relative to the repository.
   Directory : constant String := "tests/fixtures/oracle";

   function Files return File_Array;

   --  The magic cookie chunk of a Core Audio file.
   function Cookie_Of (File : Byte_Array) return Byte_Array;

   --  The number of packets in a Core Audio file.
   function Packets_Of (File : Byte_Array) return Natural;

   --  Packet Index (from 1) of a Core Audio file.
   function Packet_Of (File : Byte_Array; Index : Positive) return Byte_Array;

end Audiolib_Fixtures.ALAC;
