--  The AMR offline oracle, made the way the owner approved for Vorbis and Opus (docs/TESTING.md): the project-owned
--  signal of Audiolib_Fixtures.Oracle, written as a float WAV and encoded through FFmpeg by OpenCORE (narrowband) or
--  VisualOn (wideband) into an AMR file, which OpenCORE decodes to little-endian 16-bit samples. `make_amr_oracle`
--  writes the files under Directory; the tests and `make_amr_oracle --check` verify them by these digests, and FFmpeg
--  is needed only to regenerate them.
package Audiolib_Fixtures.AMR_Oracle is

   --  Where the oracle files are, relative to the repository.
   Directory : constant String := "tests/fixtures/oracle";

   type Text is access constant String;

   --  One case.
   --  @field Name The base name: Name.amr or Name.awb, and Name.s16.
   --  @field Wide Whether it is AMR-WB at 16 kHz rather than AMR at 8 kHz.
   --  @field Frames The frames of the signal.
   --  @field Bit_Rate The bit rate given to the encoder.
   --  @field Silence Whether silence is sent as comfort noise (discontinuous transmission).
   --  @field Stream_Size The size of the stream.
   --  @field Stream_Digest Its SHA-256.
   --  @field PCM_Size The size of the 16-bit oracle samples.
   --  @field PCM_Digest Their SHA-256.
   type Case_Info is record
      Name          : Text;
      Wide          : Boolean;
      Frames        : Positive;
      Bit_Rate      : Positive;
      Silence       : Boolean;
      Stream_Size   : Natural;
      Stream_Digest : Text;
      PCM_Size      : Natural;
      PCM_Digest    : Text;
   end record;

   type Case_Array is array (Positive range <>) of Case_Info;

   --  Every case.
   function Cases return Case_Array;

   --  The sampling rate of a case.
   function Rate (Item : Case_Info) return Positive is (if Item.Wide then 16_000 else 8_000);

   --  The file name of the stream of a case.
   function Stream_Name (Item : Case_Info) return String is (Item.Name.all & (if Item.Wide then ".awb" else ".amr"));

   --  The signal of a case as a 32-bit float WAV file.
   function Signal_WAV (Item : Case_Info) return Byte_Array;

end Audiolib_Fixtures.AMR_Oracle;
