--  The AAC offline oracle, made the way the owner approved for Vorbis and Opus (docs/TESTING.md): the
--  project-owned signal of Audiolib_Fixtures.Oracle, written as a float WAV, encoded with FFmpeg's AAC encoder
--  into ADTS, and decoded by FFmpeg's AAC decoder to little-endian 32-bit float samples in channel mask order.
--  Noise substitution is off, because its samples are random. `make_aac_oracle` writes the files under
--  Directory; the tests and `make_aac_oracle --check` verify them by these digests, and FFmpeg is needed only to
--  regenerate them.
package Audiolib_Fixtures.AAC_Oracle is

   --  Where the oracle files are, relative to the repository.
   Directory : constant String := "tests/fixtures/oracle";

   type Text is access constant String;

   --  One case.
   --  @field Name The base name: Name.aac and Name.f32.
   --  @field Channels The channel count.
   --  @field Rate The sampling rate.
   --  @field Frames The frames of the signal.
   --  @field Bitrate The bit rate in kbit/s.
   --  @field AAC_Size The size of the ADTS file.
   --  @field AAC_Digest Its SHA-256.
   --  @field PCM_Size The size of the float oracle samples.
   --  @field PCM_Digest Their SHA-256.
   type Case_Info is record
      Name       : Text;
      Channels   : Positive;
      Rate       : Positive;
      Frames     : Positive;
      Bitrate    : Positive;
      AAC_Size   : Natural;
      AAC_Digest : Text;
      PCM_Size   : Natural;
      PCM_Digest : Text;
   end record;

   type Case_Array is array (Positive range <>) of Case_Info;

   --  Every case.
   function Cases return Case_Array;

   --  The signal of a case as a 32-bit float WAV file.
   function Signal_WAV (Item : Case_Info) return Byte_Array;

end Audiolib_Fixtures.AAC_Oracle;
