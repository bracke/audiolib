--  @summary
--  AC-3 and Enhanced AC-3 frames for the tests.
--  @description
--  Random frames use every coding tool that an encoder rarely chooses: dual mono, coupling with phase flags,
--  reused exponents, rematrixing, delta bit allocation, skipped fields, metadata, spectral extension. A frame
--  carries audio in its last block only: the blocks before it have the lowest signal-to-noise offset and therefore
--  no mantissas, so that a frame can be written without a bit allocation. Its mantissas are alternating bits,
--  which are valid for every quantiser. No frame asks for noise.
package Audiolib_Fixtures.AC3 is

   --  How the coupling channel of a random frame is described.
   --  @enum Standard Coupling as in AC-3, or none.
   --  @enum Standard_Twin Coupling as in AC-3, limited to what enhanced coupling can say too.
   --  @enum Enhanced_Twin The frame of Standard_Twin for the same seed, said with enhanced coupling: both have the
   --  same samples.
   --  @enum Any Enhanced coupling of any range and band structure, and changes between the two kinds.
   type Coupling_Kind is (Standard, Standard_Twin, Enhanced_Twin, Any);

   --  What a random frame looks like.
   --  @field Enhanced Whether it is Enhanced AC-3.
   --  @field Mode The audio coding mode, 0 to 7.
   --  @field Low_Frequency Whether it has an LFE channel.
   --  @field Rate_Code The sampling rate: 48, 44.1 or 32 kHz.
   --  @field Blocks Its audio blocks: 1, 2, 3 or 6; 6 for AC-3.
   --  @field Switched Whether channels may switch to the short transforms.
   --  @field Extended Whether spectral extension is used (Enhanced AC-3).
   --  @field Steady Whether it has no dynamic range words.
   --  @field Dependent Whether it is dependent substream 0 (Enhanced AC-3).
   --  @field Map The channel map of a dependent substream, or 0 for none.
   --  @field Coupling The kind of coupling; others than Standard need Enhanced AC-3 with at least two channels, and
   --  the frame then starts with coupling.
   --  @field Amplitude The amplitude code of every band of enhanced coupling, or 32 for random ones. With a code,
   --  Any starts at the lowest frequency and does not change to standard coupling.
   --  @field Common Whether to leave out what FFmpeg's decoder does not read as ETSI TS 102 366 defines it: the
   --  offsets of an Enhanced AC-3 block 0 (it expects a flag before them) and delta bit allocation of the coupling
   --  channel (it counts the bands from the coupling channel's first).
   type Shape is record
      Enhanced      : Boolean := False;
      Mode          : Natural range 0 .. 7 := 2;
      Low_Frequency : Boolean := False;
      Rate_Code     : Natural range 0 .. 2 := 0;
      Blocks        : Positive range 1 .. 6 := 6;
      Switched      : Boolean := False;
      Extended      : Boolean := False;
      Steady        : Boolean := False;
      Dependent     : Boolean := False;
      Map           : Natural range 0 .. 65_535 := 0;
      Coupling      : Coupling_Kind := Standard;
      Amplitude     : Natural range 0 .. 32 := 32;
      Common        : Boolean := False;
   end record;

   --  A random frame; Seed determines it.
   function Random_Frame (Item : Shape; Seed : Positive) return Byte_Array;

   --  Count random frames one after another.
   function Random_Stream (Item : Shape; Seed : Positive; Count : Positive) return Byte_Array;

   --  Set the checksum at the end of the frame Data.
   procedure Seal (Data : in out Byte_Array);

end Audiolib_Fixtures.AC3;
