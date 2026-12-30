with Ada.Streams;

package Audiolib
  with Preelaborate
is

   --  @summary
   --  Common types of the audio library: bytes, counts, status codes, containers and codecs.
   --  @description
   --  audiolib reads, inspects, decodes and seeks audio: uncompressed PCM (WAV and packets), FLAC, Vorbis, Opus, AAC
   --  (LC, Main, SSR, LTP and HE-AAC), AC-3, Enhanced AC-3, ALAC, MPEG audio (MP3) and ADPCM. It is read-only, native
   --  Ada and binds no foreign codec. Every operation reports a Status_Code; a failure carries bounded diagnostics
   --  (Audiolib.Diagnostics). Damaged input never raises an exception: an exception is a programming error and is
   --  never turned into apparent success.

   --  One byte of input.
   subtype Byte is Ada.Streams.Stream_Element;

   --  A sequence of bytes.
   subtype Byte_Array is Ada.Streams.Stream_Element_Array;

   --  An index into a Byte_Array.
   subtype Byte_Offset is Ada.Streams.Stream_Element_Offset;

   --  A size or a position in a source, in bytes.
   type Byte_Count is range 0 .. 2 ** 63 - 1;

   --  A number of sample frames (one sample of every channel), or a frame position.
   type Frame_Count is range 0 .. 2 ** 63 - 1;

   --  The outcome of an operation.
   --  @enum Ok The operation succeeded.
   --  @enum End_Of_Stream No more audio: the stream ended normally.
   --  @enum Unknown_Format The input is not a recognised container.
   --  @enum Unsupported_Container The container was recognised but is not supported.
   --  @enum Unsupported_Codec The codec was recognised but is not supported.
   --  @enum Unsupported_Feature A feature of a supported format outside the supported subset.
   --  @enum Malformed The input violates its format.
   --  @enum Truncated The input ends inside a structure.
   --  @enum Integrity_Error A checksum or signature of the input does not match its content.
   --  @enum Over_Limit The input exceeds a limit of the limit set.
   --  @enum Out_Of_Memory An allocation failed.
   --  @enum Io_Error The source could not be opened or read.
   --  @enum Not_Seekable The stream cannot be positioned as requested.
   --  @enum Invalid_Argument An argument is outside its documented range.
   --  @enum Invalid_State The object is not in a state that allows the operation.
   type Status_Code is
     (Ok,
      End_Of_Stream,
      Unknown_Format,
      Unsupported_Container,
      Unsupported_Codec,
      Unsupported_Feature,
      Malformed,
      Truncated,
      Integrity_Error,
      Over_Limit,
      Out_Of_Memory,
      Io_Error,
      Not_Seekable,
      Invalid_Argument,
      Invalid_State);

   --  The statuses that say the input uses something outside the supported subset.
   subtype Unsupported_Status is Status_Code range Unsupported_Container .. Unsupported_Feature;

   --  The statuses that say the input is damaged.
   subtype Damage_Status is Status_Code range Malformed .. Integrity_Error;

   --  The lower-case name of a status, as docs/ERRORS.md lists it.
   --  @param Status The status.
   --  @return Its name, such as "malformed".
   function Status_Image (Status : Status_Code) return String;

   --  The containers audiolib recognises.
   --  @enum Unknown_Container Not recognised.
   --  @enum WAV RIFF WAVE.
   --  @enum FLAC_Stream A native FLAC stream ("fLaC").
   --  @enum Ogg An Ogg bitstream.
   --  @enum ADTS AAC in ADTS frames (an .aac file).
   --  @enum AC3_Stream AC-3 or Enhanced AC-3 frames (an .ac3 or .eac3 file).
   --  @enum CAF Core Audio files (.caf).
   --  @enum DTS_Stream DTS frames (a .dts file), or a DTS-HD file (.dtshd).
   --  @enum MP4_File ISO BMFF and QuickTime files (.m4a, .mp4, .mov): their first sound track.
   --  @enum MP3_Stream MPEG audio frames (an .mp3, .mp2 or .mp1 file), or an ID3-tagged file of an unknown kind.
   --  @enum RF64 RF64 and BW64 files: WAV with 64-bit sizes (EBU Tech 3306, ITU-R BS.2088).
   --  @enum Wave64 Sony Wave64 files (.w64).
   --  @enum AIFF AIFF and AIFF-C files.
   --  @enum AU AU files (.au, .snd).
   --  @enum TTA_File TTA files (.tta).
   --  @enum WavPack_File WavPack files (.wv).
   --  @enum AMR_File AMR and AMR-WB files (.amr, .awb).
   --  @enum MLP_Stream MLP and Dolby TrueHD access units (.mlp, .thd).
   type Container_Kind is (Unknown_Container, WAV, FLAC_Stream, Ogg, ADTS, AC3_Stream, MP3_Stream, CAF, DTS_Stream,
                           MP4_File, RF64, Wave64, AIFF, AU, TTA_File, WavPack_File, AMR_File,
                           MLP_Stream);

   --  The containers audiolib reads.
   subtype Supported_Container is Container_Kind range WAV .. MLP_Stream;

   --  The codecs audiolib recognises.
   --  @enum Unknown_Codec Not recognised.
   --  @enum PCM Uncompressed linear PCM, integer or float.
   --  @enum FLAC Free Lossless Audio Codec.
   --  @enum Vorbis Vorbis I.
   --  @enum Opus Opus (RFC 6716): SILK, CELT and hybrid.
   --  @enum AAC Advanced Audio Coding (ISO/IEC 14496-3): the Low Complexity, Main, Scalable Sampling Rate and
   --  Long Term Prediction profiles, High Efficiency AAC, and Extended High Efficiency AAC, which is Unified Speech and
   --  Audio Coding (ISO/IEC 23003-3).
   --  @enum AC3 AC-3, Dolby Digital (ETSI TS 102 366).
   --  @enum EAC3 Enhanced AC-3, Dolby Digital Plus (ETSI TS 102 366 annex E).
   --  @enum ALAC Apple Lossless.
   --  @enum MPEG_Audio MPEG-1 and MPEG-2 audio, Layers I, II (MP2) and III (MP3).
   --  @enum ADPCM Microsoft and IMA ADPCM with 4-bit codes, and that of Flash with 2 to 5-bit codes.
   --  @enum DTS DTS Coherent Acoustics (ETSI TS 102 114) with DTS-HD, lossless, and DTS Express.
   --  @enum TTA TTA (True Audio), lossless.
   --  @enum WavPack WavPack: lossless, and lossy without its correction file.
   --  @enum Speex Speex: speech at 8, 16 and 32 kHz.
   --  @enum AMR_NB AMR narrowband: speech at 8 kHz (3GPP TS 26.090).
   --  @enum AMR_WB AMR wideband: speech at 16 kHz (3GPP TS 26.190, ITU-T G.722.2).
   --  @enum TrueHD Dolby TrueHD, lossless.
   --  @enum MLP Meridian Lossless Packing, the lossless sound of DVD-Audio.
   --  @enum Nellymoser Nellymoser Asao, the speech format of Flash.
   --  @enum WMA Windows Media Audio 1 and 2.
   --  @enum WMA_Pro Windows Media Audio Pro.
   --  @enum WMA_Lossless Windows Media Audio Lossless.
   --  @enum WMA_Voice Windows Media Audio Voice, for speech.
   --  @enum Other_Codec Another identified format (such as a compressed WAVE format tag).
   type Codec_Id is (Unknown_Codec, PCM, FLAC, Vorbis, Opus, AAC, AC3, EAC3, ALAC, MPEG_Audio, ADPCM, DTS, TTA,
                     WavPack, Speex, AMR_NB, AMR_WB, TrueHD, MLP, Nellymoser, WMA, WMA_Pro,
                     WMA_Lossless, WMA_Voice, Other_Codec);

   --  The codecs audiolib decodes.
   subtype Supported_Codec is Codec_Id range PCM .. WMA_Voice;

   --  The lower-case name of a container.
   --  @param Kind The container.
   --  @return Its name, such as "wav".
   function Container_Image (Kind : Container_Kind) return String;

   --  The lower-case name of a codec.
   --  @param Codec The codec.
   --  @return Its name, such as "flac".
   function Codec_Image (Codec : Codec_Id) return String;

   --  The largest channel count any supported format can describe (Vorbis allows 255).
   Max_Format_Channels : constant := 255;

   --  A channel count.
   subtype Channel_Count is Natural range 0 .. Max_Format_Channels;

   --  A channel number, from 1.
   subtype Channel_Index is Positive range 1 .. Max_Format_Channels;

end Audiolib;
