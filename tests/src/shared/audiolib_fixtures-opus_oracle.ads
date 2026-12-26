--  The Opus offline oracle (owner decision 2026-12-26, docs/TESTING.md): the project-owned signal of
--  Audiolib_Fixtures.Oracle at 48 kHz, written as a float WAV and encoded with FFmpeg's libopus encoder into Ogg
--  Opus, then decoded by FFmpeg with the libopus decoder to little-endian 32-bit float samples: libopus' float
--  output, without the soft clipping of its 16-bit output (pre-skip and end trimming applied, mapping family 1
--  reordered to the channel mask order). `make_opus_oracle` writes the files under Directory;
--  the tests and `make_opus_oracle --check` verify them by these digests, and FFmpeg is needed only to
--  regenerate them.
package Audiolib_Fixtures.Opus_Oracle is

   --  Where the oracle files are, relative to the repository.
   Directory : constant String := "tests/fixtures/oracle";

   type Text is access constant String;

   --  One case.
   --  @field Name The base name: Name.opus and Name.f32.
   --  @field Channels The channel count.
   --  @field Frames The frames of the signal at 48 kHz.
   --  @field Application The libopus application: voip, audio or lowdelay.
   --  @field Bitrate The bit rate in kbit/s.
   --  @field Frame_Duration The frame duration in milliseconds, as libopus spells it.
   --  @field Family The channel mapping family to request, or -1 for libopus' default.
   --  @field Opus_Size The size of the Ogg Opus file.
   --  @field Opus_Digest Its SHA-256.
   --  @field PCM_Size The size of the float oracle samples.
   --  @field PCM_Digest Their SHA-256.
   type Case_Info is record
      Name           : Text;
      Channels       : Positive;
      Frames         : Positive;
      Application    : Text;
      Bitrate        : Positive;
      Frame_Duration : Text;
      Family         : Integer;
      Opus_Size      : Natural;
      Opus_Digest    : Text;
      PCM_Size       : Natural;
      PCM_Digest     : Text;
   end record;

   type Case_Array is array (Positive range <>) of Case_Info;

   --  Every case.
   function Cases return Case_Array;

   --  The signal of a case as a 32-bit float WAV file at 48 kHz.
   function Signal_WAV (Item : Case_Info) return Byte_Array;

end Audiolib_Fixtures.Opus_Oracle;
