--  @summary
--  TTA streams, AIFF and AU files, RF64 and Wave64 files for the tests.
--  @description
--  The TTA encoder codes Audiolib_Fixtures.Integer_Signal; the digests of Cases are those of files that FFmpeg decodes
--  to the same samples. AIFF, AU, RF64 and Wave64 files are built around samples or a WAVE file given.
package Audiolib_Fixtures.Lossless is

   --  A TTA stream.
   --  @field Channels The channel count.
   --  @field Bits The bits per sample, 8 to 24.
   --  @field Rate The sampling rate.
   --  @field Frames The sample frames.
   type TTA_Shape is record
      Channels : Positive := 2;
      Bits     : Positive := 16;
      Rate     : Positive := 8_000;
      Frames   : Positive := 20_000;
   end record;

   --  The sample frames of every packet but the last.
   function TTA_Block (Item : TTA_Shape) return Positive is (Item.Rate * 256 / 245);

   --  Packet Index (from 0) of a stream, with its checksum.
   function TTA_Packet (Item : TTA_Shape; Index : Natural) return Byte_Array;

   --  The whole file.
   function TTA_File (Item : TTA_Shape) return Byte_Array;

   --  The sample a stream holds: Integer_Signal, softer in every other thousand frames so that the code adapts.
   function TTA_Sample (Item : TTA_Shape; Channel : Positive; Frame : Natural) return Interfaces.Integer_64;

   --  A name or a digest.
   type Text is access constant String;

   --  A stream whose decoding was compared with FFmpeg's.
   --  @field Name Its name.
   --  @field Shape The stream.
   --  @field Digest The SHA-256 of its file.
   type Case_Info is record
      Name   : Text;
      Shape  : TTA_Shape;
      Digest : Text;
   end record;

   --  A list of cases.
   type Case_Array is array (Positive range <>) of Case_Info;

   --  The cases.
   function Cases return Case_Array;

   --  An AIFF-C file, or an AIFF file when Kind is empty.
   --  @param Kind The compression type.
   --  @param Bits The bits per sample stated.
   --  @param Data The samples.
   --  @param Frames The frames stated.
   --  @param Rate The ten bytes of the sampling rate; 44100 Hz by default.
   function AIFF_File
     (Kind     : String;
      Channels : Positive;
      Bits     : Natural;
      Frames   : Natural;
      Data     : Byte_Array;
      Rate     : Byte_Array := [16#40#, 16#0E#, 16#AC#, 16#44#, 0, 0, 0, 0, 0, 0]) return Byte_Array;

   --  An AU file.
   --  @param Encoding The number of the encoding.
   --  @param Size_Known Whether the header states the size of the samples.
   function AU_File
     (Encoding   : Natural;
      Channels   : Positive;
      Data       : Byte_Array;
      Size_Known : Boolean := True;
      Note       : String := "") return Byte_Array;

   --  A WAVE file as RF64 (or, with Signature, BW64): the sizes are in a ds64 chunk.
   function To_RF64 (Wave : Byte_Array; Signature : String := "RF64") return Byte_Array;

   --  The fmt, fact and data chunks of a WAVE file as a Wave64 file.
   function To_Wave64 (Wave : Byte_Array) return Byte_Array;

   --  WavPack blocks as Matroska stores them: packet Index (from 0) of a WavPack file, or nothing behind the last.
   function Matroska_WavPack (File : Byte_Array; Index : Natural) return Byte_Array;

   --  A public sample and the digest of what FFmpeg decodes it to: integers as left-justified 32-bit words
   --  (-f s32le), floating-point samples as 32-bit words (-f f32le). An empty digest: the sample is refused.
   --  @field Name Its path in the collection.
   --  @field Channels The channel count.
   --  @field Bits The bits per sample.
   --  @field Is_Float Whether the samples are floating-point numbers.
   --  @field Frames The sample frames.
   --  @field Digest The SHA-256 of the decoded samples.
   type Sample_Info is record
      Name     : Text;
      Channels : Natural;
      Bits     : Natural;
      Is_Float : Boolean;
      Frames   : Natural;
      Digest   : Text;
   end record;

   --  A list of samples.
   type Sample_List is array (Positive range <>) of Sample_Info;

   --  The samples of Audiolib_Fixtures.External.Lossless_Files.
   function Samples return Sample_List;

end Audiolib_Fixtures.Lossless;
