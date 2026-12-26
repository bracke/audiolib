with Audiolib_Fixtures.Vorbis;

--  The Vorbis offline oracle (owner decision 2026-12-26, docs/TESTING.md). Two kinds of case:
--  Encoded: a project-owned signal (Signal) written as a float WAV and encoded with FFmpeg's libvorbis
--  encoder into Ogg; Generated: a stream of the fixture writer Audiolib_Fixtures.Vorbis (the features
--  libvorbis never writes: floor 0, residues 0 and 1, lookup type 1). For both, FFmpeg decodes the Ogg file
--  with libvorbis to 16-bit samples: libvorbis' float output v, written by FFmpeg as trunc (v * 32767).
--  `make_vorbis_oracle` writes the files under Directory; the tests and `make_vorbis_oracle --check` verify
--  them by these digests, and FFmpeg is needed only to regenerate them.
package Audiolib_Fixtures.Oracle is

   --  Where the oracle files are, relative to the repository.
   Directory : constant String := "tests/fixtures/oracle";

   --  The source of a case.
   type Source_Kind is (Encoded, Generated);

   type Text is access constant String;

   --  One case.
   --  @field Name The base name: Name.ogg and Name.s16.
   --  @field Kind Encoded or Generated.
   --  @field Channels The channel count.
   --  @field Rate The sample rate.
   --  @field Frames The frames of the signal (Encoded).
   --  @field Quality The libvorbis quality (Encoded).
   --  @field Spec The fixture stream (Generated).
   --  @field Ogg_Size The size of the Ogg file.
   --  @field Ogg_Digest Its SHA-256.
   --  @field PCM_Size The size of the 16-bit oracle samples.
   --  @field PCM_Digest Their SHA-256.
   type Case_Info is record
      Name       : Text;
      Kind       : Source_Kind;
      Channels   : Positive;
      Rate       : Positive;
      Frames     : Natural;
      Quality    : Integer;
      Spec       : Audiolib_Fixtures.Vorbis.Stream_Spec;
      Ogg_Size   : Natural;
      Ogg_Digest : Text;
      PCM_Size   : Natural;
      PCM_Digest : Text;
   end record;

   type Case_Array is array (Positive range <>) of Case_Info;

   --  Every case.
   function Cases return Case_Array;

   --  The Ogg bytes of a Generated case.
   function Generated_Ogg (Item : Case_Info) return Byte_Array
     with Pre => Item.Kind = Generated;

   --  The project-owned test signal of an Encoded case, within -0.7 .. 0.7: two tones and a chirp per channel,
   --  noise bursts that make the encoder switch to short blocks, and a silent stretch.
   function Signal (Channel : Positive; Frame : Natural; Rate : Positive) return Long_Float;

   --  The signal as a 32-bit float WAV file.
   function Signal_WAV (Item : Case_Info) return Byte_Array
     with Pre => Item.Kind = Encoded;

end Audiolib_Fixtures.Oracle;
