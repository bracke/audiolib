with Interfaces;
with Audiolib_Fixtures.Ogg;

--  A Vorbis I bitstream writer for test streams, written from the Vorbis I specification as the inverse of its
--  decode process. It does not encode audio: it writes a chosen setup (codebooks with every length coding
--  and both lookup types, floor 0 or floor 1, residue 0, 1 or 2, channel coupling and submaps) and audio
--  packets whose block sizes, floor values and residue codewords come from a seeded generator. Decoding such a
--  stream exercises every part of the decoder; its expected output comes from the offline oracle.
package Audiolib_Fixtures.Vorbis is

   --  The floor type of the setup.
   type Floor_Choice is (Floor_Zero, Floor_One);

   --  How codeword lengths are coded: one per entry, sparse with unused entries, or ordered runs.
   type Length_Coding is (Plain, Sparse, Ordered);

   --  A deliberate fault in the headers, for the tests of malformed setups.
   type Setup_Fault is
     (No_Fault, Bad_Version, Zero_Channels, Swapped_Blocks, No_Identification_Framing, Bad_Sync, Over_Specified,
      Under_Specified, Reserved_Lookup, Nonzero_Time, Reserved_Floor, Repeated_X, Absent_Floor_Book,
      Reserved_Residue, Wide_Classbook, Valueless_Residue_Book, Same_Coupling, Reserved_Mapping, Absent_Submap,
      Mapping_Reserved_Bits, Absent_Mapping, Nonzero_Window, No_Setup_Framing,
      Reversed_Residue, Empty_Book);

   --  A stream to write.
   --  @field Channels The channel count.
   --  @field Rate The sample rate.
   --  @field Short_Exponent Blocksize_0 is 2 ** Short_Exponent.
   --  @field Long_Exponent Blocksize_1 is 2 ** Long_Exponent.
   --  @field Floor The floor type.
   --  @field Floor_Order The LSP order of floor 0 (odd and even orders take different curve formulas).
   --  @field Residue The residue type.
   --  @field Lookup The lookup type of the residue and floor 0 books.
   --  @field Coding The codeword length coding of the residue books.
   --  @field Coupling Whether channel pairs are coupled.
   --  @field Submaps One or two submaps (two multiplex the channels alternately).
   --  @field Packets The number of audio packets.
   --  @field Seed The generator seed.
   --  @field Level The floor level: floor 1 Y values (0 .. 127) or the floor 0 amplitude (1 .. 63).
   --  @field Density Per mille of residue partitions that carry values.
   --  @field Unused_Every Every this many packets a channel's floor is unused (0: never).
   --  @field Cut_Every Every this many packets the packet ends early (0: never), an end of packet that the
   --  decoder takes as zero residue (Vorbis I §4.3.4, §8.6.2).
   --  @field Start_Discard Samples to discard at the start (a first granule smaller than the samples).
   --  @field End_Trim Samples cut from the end by the last granule.
   --  @field Max_Body The Ogg page body size.
   --  @field Fault A fault in the headers.
   type Stream_Spec is record
      Channels       : Positive := 2;
      Rate           : Positive := 44_100;
      Short_Exponent : Natural range 6 .. 13 := 8;
      Long_Exponent  : Natural range 6 .. 13 := 11;
      Floor          : Floor_Choice := Floor_One;
      Floor_Order    : Positive range 2 .. 24 := 12;
      Residue        : Natural range 0 .. 2 := 2;
      Lookup         : Positive range 1 .. 2 := 1;
      Coding         : Length_Coding := Plain;
      Coupling       : Boolean := False;
      Submaps        : Positive range 1 .. 2 := 1;
      Packets        : Positive := 40;
      Seed           : Interfaces.Unsigned_32 := 1;
      Level          : Natural := 100;
      Density        : Natural range 0 .. 1_000 := 300;
      Unused_Every   : Natural := 0;
      Cut_Every      : Natural := 0;
      Start_Discard  : Natural := 0;
      End_Trim       : Natural := 0;
      Max_Body       : Positive := 4_096;
      Fault          : Setup_Fault := No_Fault;
   end record;

   --  The identification, comment and setup header packets.
   function Identification (Spec : Stream_Spec) return Byte_Array;
   function Comment (Spec : Stream_Spec) return Byte_Array;
   function Setup (Spec : Stream_Spec) return Byte_Array;

   --  The three headers in Xiph lacing: the Matroska A_VORBIS CodecPrivate.
   function Codec_Private (Spec : Stream_Spec) return Byte_Array;

   --  Whether audio packet Index (from 1) is a long block.
   function Long_Block (Spec : Stream_Spec; Index : Positive) return Boolean;

   --  Audio packet Index (from 1).
   function Audio_Packet (Spec : Stream_Spec; Index : Positive) return Byte_Array;

   --  The samples the decoder returns after packet Index, before any trimming: the sum over the packets up to
   --  Index of the overlap of each with the one before it.
   function Decoded_Frames (Spec : Stream_Spec; Index : Natural) return Natural;

   --  The presented frames: the decoded samples less Start_Discard and End_Trim.
   function Total_Frames (Spec : Stream_Spec) return Natural;

   --  The stream in Ogg pages: the identification header on its own page, the comment and setup headers on
   --  the next, each audio page with the granule of its last packet (less Start_Discard; the last less
   --  End_Trim).
   function Ogg_Pages (Spec : Stream_Spec; Serial : Interfaces.Unsigned_32 := 16#B0B5#)
                       return Audiolib_Fixtures.Ogg.Page_Vectors.Vector;

   --  The stream as an Ogg file.
   function Ogg_File (Spec : Stream_Spec; Serial : Interfaces.Unsigned_32 := 16#B0B5#) return Byte_Array;

   --  An LSB-first bit packer (Vorbis I §2.1).
   type Bit_Writer is tagged private;

   --  Append the low Count bits of Value, least significant first.
   procedure Put_Bits (W : in out Bit_Writer; Value : Interfaces.Unsigned_64; Count : Natural);

   --  The packed bytes, the last one zero-padded.
   function Bytes (W : Bit_Writer) return Byte_Array;

private

   type Bit_Writer is tagged record
      Data  : Byte_Vectors.Vector;
      Accum : Interfaces.Unsigned_32 := 0;
      Fill  : Natural := 0;
   end record;

end Audiolib_Fixtures.Vorbis;
