with Audiolib_Fixtures.DTS_Express;

--  The oracle of DTS Express (docs/TESTING.md): random frames of Audiolib_Fixtures.DTS_Express, decoded by FFmpeg's
--  decoder with the window of the filter bank as ETSI TS 102 114 defines it, to little-endian 32-bit float samples in
--  channel mask order. FFmpeg's own window differs from that definition, so its unchanged program cannot write these
--  files: `make_dts_oracle` writes the streams only. The tests and `make_dts_oracle --check` verify all files.
package Audiolib_Fixtures.DTS_Express_Oracle is

   --  Where the oracle files are, relative to the repository.
   Directory : constant String := "tests/fixtures/oracle";

   type Text is access constant String;

   --  One case.
   --  @field Name The base name: Name.dts and Name.f32.
   --  @field Shape What the stream looks like.
   --  @field Seed The seed of the frames.
   --  @field Frames The number of frames.
   --  @field Channels The channels decoded.
   --  @field Rate The sampling rate.
   --  @field Stream_Digest The SHA-256 of the stream.
   --  @field PCM_Digest That of the float oracle samples.
   type Case_Info is record
      Name          : Text;
      Shape         : DTS_Express.Shape;
      Seed          : Positive;
      Frames        : Positive;
      Channels      : Positive;
      Rate          : Positive;
      Stream_Digest : Text;
      PCM_Digest    : Text;
   end record;

   type Case_Array is array (Positive range <>) of Case_Info;

   --  Every case.
   function Cases return Case_Array;

   --  The file name of the stream of a case.
   function Stream_Name (Item : Case_Info) return String is (Item.Name.all & ".dts");

   --  The stream of a case, with the codes of Codes.
   function Stream (Item : Case_Info; Codes : DTS_Express.Coder) return Byte_Array is
     (DTS_Express.Random_Stream (Item.Shape, Item.Seed, Item.Frames, Codes));

   --  The size of both files.
   function Stream_Size (Item : Case_Info) return Natural is (2_048 * Item.Frames);
   function PCM_Size (Item : Case_Info) return Natural is
     (4 * Item.Channels * Item.Frames * DTS_Express.Frame_Length (Item.Shape));

end Audiolib_Fixtures.DTS_Express_Oracle;
