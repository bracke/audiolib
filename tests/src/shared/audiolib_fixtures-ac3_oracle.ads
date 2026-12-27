with Audiolib_Fixtures.AC3;

--  The AC-3 offline oracle (docs/TESTING.md): the random frames of Audiolib_Fixtures.AC3, which use the coding
--  tools that encoders rarely choose, decoded by FFmpeg's decoder to little-endian 32-bit float samples in channel
--  mask order. No frame asks for noise, so that the samples are determined. `make_ac3_oracle` writes the files
--  under Directory; the tests and `make_ac3_oracle --check` verify them by these digests, and FFmpeg is needed only
--  to regenerate them.
package Audiolib_Fixtures.AC3_Oracle is

   --  Where the oracle files are, relative to the repository.
   Directory : constant String := "tests/fixtures/oracle";

   type Text is access constant String;

   --  One case.
   --  @field Name The base name: Name.ac3 or Name.eac3, and Name.f32.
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
      Shape         : AC3.Shape;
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
   function Stream_Name (Item : Case_Info) return String is
     (Item.Name.all & (if Item.Shape.Enhanced then ".eac3" else ".ac3"));

   --  The stream of a case.
   function Stream (Item : Case_Info) return Byte_Array is
     (AC3.Random_Stream (Item.Shape, Item.Seed, Item.Frames));

end Audiolib_Fixtures.AC3_Oracle;
