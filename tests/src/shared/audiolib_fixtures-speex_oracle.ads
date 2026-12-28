--  The Speex offline oracle, made the way the owner approved for Vorbis and Opus (docs/TESTING.md): the
--  project-owned signal of Audiolib_Fixtures.Oracle, written as a float WAV, encoded by libspeex through FFmpeg
--  into Ogg, and decoded by libspeex to little-endian 16-bit samples. `make_speex_oracle` writes the files under
--  Directory; the tests and `make_speex_oracle --check` verify them by these digests, and FFmpeg is needed only to
--  regenerate them.
package Audiolib_Fixtures.Speex_Oracle is

   --  Where the oracle files are, relative to the repository.
   Directory : constant String := "tests/fixtures/oracle";

   type Text is access constant String;

   --  One case.
   --  @field Name The base name: Name.spx and Name.s16.
   --  @field Channels The channel count.
   --  @field Rate The sampling rate.
   --  @field Frames The frames of the signal.
   --  @field Quality The quality given to the encoder, 0 to 10.
   --  @field Variable Whether the bit rate varies.
   --  @field Silence Whether silence is detected and left uncoded.
   --  @field Packing The frames of a packet.
   --  @field Stream_Size The size of the stream.
   --  @field Stream_Digest Its SHA-256.
   --  @field PCM_Size The size of the 16-bit oracle samples.
   --  @field PCM_Digest Their SHA-256.
   type Case_Info is record
      Name          : Text;
      Channels      : Positive;
      Rate          : Positive;
      Frames        : Positive;
      Quality       : Natural;
      Variable      : Boolean;
      Silence       : Boolean;
      Packing       : Positive;
      Stream_Size   : Natural;
      Stream_Digest : Text;
      PCM_Size      : Natural;
      PCM_Digest    : Text;
   end record;

   type Case_Array is array (Positive range <>) of Case_Info;

   --  Every case.
   function Cases return Case_Array;

   --  The file name of the stream of a case.
   function Stream_Name (Item : Case_Info) return String is (Item.Name.all & ".spx");

   --  The signal of a case as a 32-bit float WAV file.
   function Signal_WAV (Item : Case_Info) return Byte_Array;

end Audiolib_Fixtures.Speex_Oracle;
