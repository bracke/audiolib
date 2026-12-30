with Ada.Containers.Indefinite_Vectors;

--  Windows Media Audio for the tests and for `make_wma_oracle`: WMA 1 and 2 that FFmpeg encoded from the project-
--  owned signal of Audiolib_Fixtures.Oracle, and samples of FFmpeg's test collection
--  (Audiolib_Fixtures.External.WMA_Files): one of version 2 whose frames run on into the next packet, and those of
--  the versions that nobody but Microsoft encodes. What FFmpeg decodes from them is pinned by digests where samples
--  are whole numbers, and otherwise by sums (docs/TESTING.md).
package Audiolib_Fixtures.WMA is

   --  Where the encoded streams are, and the samples, relative to the repository.
   Directory        : constant String := "tests/fixtures/oracle";
   Sample_Directory : constant String := "tests/fixtures/external/wma-samples";

   type Text is access constant String;

   --  Where a stream comes from, or how it is compared.
   --  @enum Encoded FFmpeg made it of the project's signal; the file is in Directory.
   --  @enum Sample A file of FFmpeg's test collection.
   --  @enum Unfiltered One of Voice, of which the header is changed so that the filter after the decoder is off.
   type Case_Kind is (Encoded, Sample, Unfiltered);

   --  What the interleaved samples of each quarter of a stream add up to, every one with a sign that looks random. A
   --  difference in any sample changes a sum.
   type Sum_List is array (1 .. 4) of Long_Float;

   --  One stream.
   --  @field Name The name of the file.
   --  @field Kind Where it is from.
   --  @field Rate The sampling rate.
   --  @field Channels The channel count.
   --  @field Bit_Rate Bits per second that an Encoded stream was asked to have.
   --  @field Frames The samples per channel.
   --  @field Digest The SHA-256 of an Encoded file, or of the samples of a Lossless one as 32-bit numbers, of which
   --  the highest bits are the sample.
   --  @field Sums Those of the samples as 32-bit floats; not used for a Lossless stream.
   type Case_Info is record
      Name     : Text;
      Kind     : Case_Kind;
      Rate     : Positive;
      Channels : Positive;
      Bit_Rate : Natural;
      Frames   : Natural;
      Digest   : Text;
      Sums     : Sum_List;
   end record;

   type Case_Array is array (Positive range <>) of Case_Info;

   function Cases return Case_Array;

   --  Whether the samples of a case are whole numbers, whose digest is known.
   function Is_Lossless (Item : Case_Info) return Boolean is (Item.Kind = Sample and then Item.Digest.all /= "");

   --  Adds up Total samples in the order in which they are interleaved.
   type Adder (Total : Natural) is tagged record
      Seed  : Natural := 1;
      Count : Natural := 0;
      Sums  : Sum_List := [others => 0.0];
   end record;

   --  Take the next sample; those beyond the total are ignored.
   procedure Add (Item : in out Adder; Value : Long_Float);

   package Packet_Lists is new Ada.Containers.Indefinite_Vectors (Positive, Byte_Array, Ada.Streams."=");

   --  The WAVEFORMATEX of the first sound stream of an ASF file, or nothing when it has none.
   function Format_Of (File : Byte_Array) return Byte_Array;

   --  The packets of that stream.
   function Packets_In (File : Byte_Array) return Packet_Lists.Vector;

   --  A WAVEFORMATEX of every version.
   function Known_Formats return Packet_Lists.Vector;

   --  The file with the filter after the decoder of Voice switched off.
   function Without_Filter (File : Byte_Array) return Byte_Array;

   --  The signal that an Encoded case is made of, as a 32-bit float WAV file.
   function Signal_WAV (Item : Case_Info) return Byte_Array;

end Audiolib_Fixtures.WMA;
