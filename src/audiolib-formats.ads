with Audiolib.Sources;

package Audiolib.Formats is

   --  @summary
   --  Container detection from leading bytes.
   --  @description
   --  Detection looks only at signatures: RIFF/WAVE, RF64/BW64, "fLaC", "OggS", FORM/AIFF or AIFC, an ID3v2
   --  tag, an MPEG audio frame header, or a FLAC frame header that passes its CRC-8 (a stream without
   --  metadata). An ID3v2 tag in front of "fLaC" (which RFC 9639 does not allow but writers produce) is skipped
   --  by Detect_Source, which also finds three MPEG audio frames in a row, or a FLAC frame header, after other
   --  bytes within the first 64 KiB. A
   --  recognised container is not necessarily a supported one: see Audiolib.Supported_Container.

   --  The bytes Detect needs to decide.
   Signature_Bytes : constant := 20;

   --  The container a prefix of a stream starts.
   --  @param Prefix The first bytes of the stream (at least Signature_Bytes to recognise every format).
   --  @return The container, or Unknown_Container.
   function Detect (Prefix : Byte_Array) return Container_Kind;

   --  The container a source holds, skipping an ID3v2 tag before "fLaC" or bytes before a FLAC frame header.
   --  Start is the offset of the container (0 without such a prefix).
   --  @param Source The source.
   --  @param Kind The container.
   --  @param Start The offset of the container.
   --  @param Status Ok (also for Unknown_Container) or Io_Error.
   procedure Detect_Source
     (Source : in out Sources.Source'Class;
      Kind   : out Container_Kind;
      Start  : out Byte_Count;
      Status : out Status_Code);

end Audiolib.Formats;
