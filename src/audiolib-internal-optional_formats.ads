with Audiolib.Diagnostics;
with Audiolib.Internal.Build_Options;

--  The codecs that are part of audiolib only when it is built with MEDIA_PATENTED_FORMATS=enabled, because valid
--  patents may cover them (docs/STANDARDS.md). Their decoders and encoders are in src/patented. Without them,
--  src/patented_off has packages of the same names that recognise such sound and refuse it, so that the rest of
--  audiolib is the same in both builds.
package Audiolib.Internal.Optional_Formats
  with Preelaborate
is
   --  Whether a codec belongs to them. DTS does not, but DTS-HD and DTS Express do.
   function Is_Optional (Codec : Codec_Id) return Boolean is
     (Codec in AAC | Opus | TrueHD | AMR_WB | WMA_Pro | WMA_Lossless | WMA_Voice);

   --  Whether this build is without it.
   function Left_Out (Codec : Codec_Id) return Boolean is
     (not Build_Options.Patented_Formats and then Is_Optional (Codec));

   --  Refuse sound of a codec that is left out.
   procedure Refuse (Codec : Codec_Id; Diags : in out Diagnostics.Diagnostic_List; Status : out Status_Code);

end Audiolib.Internal.Optional_Formats;
