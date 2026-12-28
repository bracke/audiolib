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

   --  A stream of 960-sample frames of ISO/IEC 14496-26 (Audiolib_Fixtures.External). There is no reference waveform of
   --  its AAC-LC part, so blocks of FFmpeg's decoder output are kept: Name.f32, 32-bit float samples.
   --  @field Name The base name of the stream and of the samples.
   --  @field Channels The channel count.
   --  @field First The first block kept, counted from 0.
   --  @field Blocks How many are kept.
   --  @field PCM_Digest The SHA-256 of the samples.
   type Compact_Case is record
      Name       : Text;
      Channels   : Positive;
      First      : Natural;
      Blocks     : Positive;
      PCM_Digest : Text;
   end record;

   type Compact_Array is array (Positive range <>) of Compact_Case;

   --  Every such stream. The first has a block of short windows among those kept.
   function Compact_Cases return Compact_Array;

   --  A High Efficiency AAC stream of ISO/IEC 14496-26 with blocks of FFmpeg's output, which has the upper frequencies
   --  and both channels of parametric stereo: Name.he.f32, 32-bit float samples in channel mask order.
   --  @field Name The base name of the stream.
   --  @field Channels The channel count of the samples. FFmpeg makes two channels of every one; of a stream announced
   --  without parametric stereo only the first is kept.
   --  @field Length The sample frames of one block.
   --  @field First The first block kept, counted from 0.
   --  @field Blocks How many are kept.
   --  @field PCM_Digest The SHA-256 of the samples.
   type Extended_Case is record
      Name       : Text;
      Channels   : Positive;
      Length     : Positive;
      First      : Natural;
      Blocks     : Positive;
      PCM_Digest : Text;
   end record;

   type Extended_Array is array (Positive range <>) of Extended_Case;

   --  Every such stream.
   function Extended_Cases return Extended_Array;

   --  The signal of a case as a 32-bit float WAV file.
   function Signal_WAV (Item : Case_Info) return Byte_Array;

end Audiolib_Fixtures.AAC_Oracle;
