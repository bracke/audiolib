with Ada.Containers.Indefinite_Vectors;
with Ada.Streams;

--  @summary
--  AAC streams for the tests: packets out of MP4 files, ADTS frames, and raw data blocks from bit strings.
--  @description
--  The MP4 reader takes what the ISO/IEC 14496-26 files need: one track with one sample description, its
--  AudioSpecificConfig, and the sample sizes and chunk offsets.
package Audiolib_Fixtures.AAC is

   package Packet_Vectors is new Ada.Containers.Indefinite_Vectors (Natural, Byte_Array, Ada.Streams."=");

   --  The AudioSpecificConfig (element 0) and the samples (from element 1) of the first track of an MP4 file.
   function Packets_Of_MP4 (Data : Byte_Array) return Packet_Vectors.Vector;

   --  The raw data blocks of an ADTS stream of one block per frame without checksums.
   function Blocks_Of_ADTS (Data : Byte_Array) return Packet_Vectors.Vector;

   --  The rate index of a sampling rate (ISO/IEC 14496-3 table 1.18).
   function Rate_Index (Rate : Positive) return Natural;

   --  An ADTS frame of the blocks First .. Last (at most four) of Blocks.
   --  @param Channels The channel configuration, 0 when the first block starts with a program configuration.
   --  @param Checked Whether the header has checksums (written as zeros: the decoder does not check them).
   --  @param Profile The profile field: 0 Main, 1 Low Complexity, 3 Long Term Prediction.
   function ADTS_Frame
     (Blocks      : Packet_Vectors.Vector;
      First, Last : Natural;
      Rate        : Natural;
      Channels    : Natural;
      Checked     : Boolean := False;
      Profile     : Natural := 1) return Byte_Array;

   --  The blocks First .. Last_Index of Blocks as ADTS frames of Per_Frame blocks.
   function ADTS_Stream
     (Blocks    : Packet_Vectors.Vector;
      First     : Natural;
      Rate      : Natural;
      Channels  : Natural;
      Per_Frame : Positive := 1;
      Checked   : Boolean := False;
      Profile   : Natural := 1) return Byte_Array;

   --  The bytes of a string of 0 and 1 (other characters are ignored), filled up with zero bits.
   function From_Bits (Text : String) return Byte_Array;

   --  Value as Width binary digits.
   function Bits (Value : Natural; Width : Positive) return String;

end Audiolib_Fixtures.AAC;
