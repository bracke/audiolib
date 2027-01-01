package Audiolib.Capabilities
  with Preelaborate
is

   --  @summary
   --  The verified capability table: what audiolib decodes and encodes, as passing tests show.
   --  @description
   --  A container, codec or feature is Verified only when tests and gate lanes evidence it; Planned items
   --  are part of the implementation plan but not yet available; Unsupported items are recognised and
   --  refused. docs/FORMAT_SUPPORT.md is generated from this table (check_support keeps the two equal).

   --  How far an item is supported.
   --  @enum Planned In the implementation plan; not available yet.
   --  @enum Verified Implemented and evidenced by passing tests.
   --  @enum Unsupported Recognised and refused.
   type Support_Level is (Planned, Verified, Unsupported);

   --  Features beyond containers and codecs.
   --  @enum Exact_Seeking Seeking to an exact frame.
   --  @enum Packet_Decoding Decoding packets from other containers (Audiolib.Decoders).
   --  @enum Tags Reading text tags (LIST INFO, Vorbis comments).
   --  @enum Integrity_Checks Verifying the checksums and signatures a format carries.
   --  @enum Interleaving Interleaved 16, 24 and 32-bit integer and 32-bit float output.
   --  @enum Encoding Encoding PCM, FLAC and Apple Lossless (Audiolib.Encoders.Can_Encode tells which).
   type Feature is (Exact_Seeking, Packet_Decoding, Tags, Integrity_Checks, Interleaving, Encoding);

   --  Whether this audiolib was built with the formats that valid patents may cover: MEDIA_PATENTED_FORMATS=enabled.
   --  Without them their support is Unsupported, and of DTS-HD only the DTS core is decoded.
   --  @return True with these formats.
   function Patented_Formats return Boolean;

   --  Whether a codec is one of these formats: AAC, Opus, Dolby TrueHD, AMR wideband and Windows Media Audio Pro,
   --  Lossless and Voice.
   --  @param Codec The codec.
   --  @return True when it is decoded and encoded only in a build with them.
   function Is_Patented_Format (Codec : Codec_Id) return Boolean;

   --  The support of a container by Audiolib.Readers.
   --  @param Kind The container.
   --  @return Its level.
   function Container_Support (Kind : Container_Kind) return Support_Level;

   --  The support of a codec in a container (Unknown_Container: by Audiolib.Decoders).
   --  @param Kind The container.
   --  @param Codec The codec.
   --  @return Its level.
   function Binding_Support (Kind : Container_Kind; Codec : Codec_Id) return Support_Level;

   --  The support of a feature.
   --  @param Item The feature.
   --  @return Its level.
   function Feature_Support (Item : Feature) return Support_Level;

   --  What is verified of a binding, in words.
   --  @param Kind The container.
   --  @param Codec The codec.
   --  @return The verified subset, or empty.
   function Verified_Profile (Kind : Container_Kind; Codec : Codec_Id) return String;

   --  The lower-case name of a level.
   --  @param Level The level.
   --  @return Its name, such as "verified".
   function Level_Image (Level : Support_Level) return String;

end Audiolib.Capabilities;
