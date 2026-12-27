with Audiolib_Fixtures.DTS;

--  The DTS offline oracle (docs/TESTING.md): the random frames of Audiolib_Fixtures.DTS, which use the coding tools
--  that encoders rarely choose, decoded by FFmpeg's decoder to little-endian 32-bit float samples in channel mask
--  order. FFmpeg must run without its processor optimisations: version 6.1 has the interpolation filter for the low
--  frequency channel wrong there. No case has a low frequency channel in frames of 8 blocks, whose filter history
--  FFmpeg overwrites. `make_dts_oracle` writes the files under Directory; the tests and `make_dts_oracle --check`
--  verify them by these digests, and FFmpeg is needed only to regenerate them.
package Audiolib_Fixtures.DTS_Oracle is

   --  Where the oracle files are, relative to the repository.
   Directory : constant String := "tests/fixtures/oracle";

   type Text is access constant String;

   --  One case.
   --  @field Name The base name: Name.dts and Name.f32.
   --  @field Shape What the frames look like.
   --  @field Seed The seed of the frames.
   --  @field Frames The number of frames.
   --  @field Channels The channels decoded.
   --  @field Rate The sampling rate.
   --  @field Stream_Size The size of the stream.
   --  @field Stream_Digest Its SHA-256.
   --  @field PCM_Size The size of the float oracle samples.
   --  @field PCM_Digest Their SHA-256.
   type Case_Info is record
      Name          : Text;
      Shape         : DTS.Shape;
      Seed          : Positive;
      Frames        : Positive;
      Channels      : Positive;
      Rate          : Positive;
      Stream_Size   : Natural;
      Stream_Digest : Text;
      PCM_Size      : Natural;
      PCM_Digest    : Text;
   end record;

   type Case_Array is array (Positive range <>) of Case_Info;

   --  Every case.
   function Cases return Case_Array;

   --  The file name of the stream of a case.
   function Stream_Name (Item : Case_Info) return String is (Item.Name.all & ".dts");

   --  The stream of a case, with the Huffman codes of Codes.
   function Stream (Item : Case_Info; Codes : DTS.Coder) return Byte_Array is
     (DTS.Random_Stream (Item.Shape, Item.Seed, Item.Frames, Codes));

end Audiolib_Fixtures.DTS_Oracle;
