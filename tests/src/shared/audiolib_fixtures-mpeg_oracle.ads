--  The MPEG audio offline oracle, made the way the owner approved for Vorbis and Opus (docs/TESTING.md): the
--  project-owned signal of Audiolib_Fixtures.Oracle, written as a float WAV, encoded with LAME or FFmpeg's MP2
--  encoder, and decoded by FFmpeg's decoders to little-endian 32-bit float samples. FFmpeg leaves out the samples
--  that LAME says it added at both ends. `make_mpeg_oracle` writes the files under Directory; the tests and
--  `make_mpeg_oracle --check` verify them by these digests, and FFmpeg is needed only to regenerate them.
package Audiolib_Fixtures.MPEG_Oracle is

   --  Where the oracle files are, relative to the repository.
   Directory : constant String := "tests/fixtures/oracle";

   type Text is access constant String;

   --  One case.
   --  @field Name The base name: Name.mp3 or Name.mp2, and Name.f32.
   --  @field Channels The channel count.
   --  @field Rate The sampling rate.
   --  @field Frames The frames of the signal.
   --  @field Layer 2 or 3.
   --  @field Bitrate The bit rate in kbit/s, or 0 for a variable one.
   --  @field Stream_Size The size of the stream.
   --  @field Stream_Digest Its SHA-256.
   --  @field PCM_Size The size of the float oracle samples.
   --  @field PCM_Digest Their SHA-256.
   type Case_Info is record
      Name          : Text;
      Channels      : Positive;
      Rate          : Positive;
      Frames        : Positive;
      Layer         : Positive;
      Bitrate       : Natural;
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
     (Item.Name.all & (if Item.Layer = 3 then ".mp3" else ".mp2"));

   --  The signal of a case as a 32-bit float WAV file.
   function Signal_WAV (Item : Case_Info) return Byte_Array;

end Audiolib_Fixtures.MPEG_Oracle;
