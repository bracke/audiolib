with Ada.Containers.Indefinite_Vectors;

--  Packets of the two sound formats that only Flash has, for the tests and for `make_flash_oracle`: Flash's ADPCM with
--  random codes, and Nellymoser Asao, either random or encoded by FFmpeg from the project-owned signal of
--  Audiolib_Fixtures.Oracle. FFmpeg's samples are pinned by digests (ADPCM) or committed (docs/TESTING.md).
package Audiolib_Fixtures.Flash is

   --  Where the oracle files are, relative to the repository.
   Directory : constant String := "tests/fixtures/oracle";

   type Text is access constant String;

   --  @enum ADPCM Random codes of Code_Bits bits.
   --  @enum Coded Random blocks of Nellymoser in which every line has a code.
   --  @enum Noisy Random blocks of Nellymoser with lines that are noise.
   --  @enum Encoded Nellymoser that FFmpeg made of the project's signal; the file Name.flv holds it.
   type Case_Kind is (ADPCM, Coded, Noisy, Encoded);

   --  One case.
   --  @field Name The base name of the files.
   --  @field Kind What the packets are.
   --  @field Code_Bits The bits of an ADPCM code.
   --  @field Channels The channel count.
   --  @field Rate The sampling rate.
   --  @field Stream_Digest The SHA-256 of the stream in a Flash video file.
   --  @field PCM_Digest The SHA-256 of FFmpeg's samples: 16-bit integers of ADPCM, 32-bit floats of Nellymoser.
   type Case_Info is record
      Name          : Text;
      Kind          : Case_Kind;
      Code_Bits     : Positive;
      Channels      : Positive;
      Rate          : Positive;
      Stream_Digest : Text;
      PCM_Digest    : Text;
   end record;

   type Case_Array is array (Positive range <>) of Case_Info;

   --  Every case.
   function Cases return Case_Array;

   package Packet_Lists is new Ada.Containers.Indefinite_Vectors (Positive, Byte_Array, Ada.Streams."=");

   --  The packets of a case that is not Encoded.
   function Packets (Item : Case_Info) return Packet_Lists.Vector
     with Pre => Item.Kind /= Encoded;

   --  A Flash video file with these packets.
   function File_Of (Item : Case_Info; List : Packet_Lists.Vector) return Byte_Array;

   --  The sound packets of a Flash video file.
   function Packets_In (File : Byte_Array) return Packet_Lists.Vector;

   --  The signal that an Encoded case is made of, as a 32-bit float WAV file.
   function Signal_WAV (Item : Case_Info) return Byte_Array;

end Audiolib_Fixtures.Flash;
