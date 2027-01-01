with Ada.Characters.Handling;
with Audiolib.Internal.Build_Options;
with Audiolib.Internal.Optional_Formats;

package body Audiolib.Capabilities is

   function Patented_Formats return Boolean is (Internal.Build_Options.Patented_Formats);

   function Is_Patented_Format (Codec : Codec_Id) return Boolean is (Internal.Optional_Formats.Is_Optional (Codec));

   function Container_Support (Kind : Container_Kind) return Support_Level is
     (case Kind is
         when ADTS => (if Internal.Optional_Formats.Left_Out (AAC) then Unsupported else Verified),
         when WAV | FLAC_Stream | Ogg | AC3_Stream | MP3_Stream | CAF | DTS_Stream
            | MP4_File | RF64 | Wave64 | AIFF | AU | TTA_File | WavPack_File | AMR_File
            | MLP_Stream => Verified,
         when Unknown_Container           => Unsupported);

   --  The same with the patented formats.
   function Whole_Support (Kind : Container_Kind; Codec : Codec_Id) return Support_Level is
     (case Kind is
         when WAV | RF64 | Wave64 | Unknown_Container =>
           (case Codec is
               when PCM            => Verified,
               when FLAC           => (if Kind = Unknown_Container then Verified else Unsupported),
               when AAC | AC3 | MPEG_Audio | ADPCM | DTS => Verified,
               when Vorbis | Opus | EAC3 | ALAC | TTA | WavPack | Speex | AMR_NB | AMR_WB | TrueHD | MLP
                  | Nellymoser | WMA .. WMA_Voice =>
                 (if Kind = Unknown_Container then Verified else Unsupported),
               when others         => Unsupported),
         when FLAC_Stream => (if Codec = FLAC then Verified else Unsupported),
         when Ogg         => (if Codec in FLAC | Vorbis | Opus | Speex then Verified else Unsupported),
         when ADTS        => (if Codec = AAC then Verified else Unsupported),
         when AC3_Stream  => (if Codec in AC3 | EAC3 then Verified else Unsupported),
         when DTS_Stream  => (if Codec = DTS then Verified else Unsupported),
         when CAF         => (if Codec in PCM | ADPCM | ALAC then Verified else Unsupported),
         when AMR_File    => (if Codec in AMR_NB | AMR_WB then Verified else Unsupported),
         when MP4_File    => (if Codec in AAC | AMR_NB | AMR_WB then Verified else Unsupported),
         when MP3_Stream  => (if Codec = MPEG_Audio then Verified else Unsupported),
         when AU          => (if Codec = PCM then Verified else Unsupported),
         when AIFF        => (if Codec in PCM | ADPCM then Verified else Unsupported),
         when MLP_Stream  => (if Codec in TrueHD | MLP then Verified else Unsupported),
         when TTA_File    => (if Codec = TTA then Verified else Unsupported),
         when WavPack_File => (if Codec = WavPack then Verified else Unsupported));

   function Binding_Support (Kind : Container_Kind; Codec : Codec_Id) return Support_Level is
     (if Internal.Optional_Formats.Left_Out (Codec) then Unsupported else Whole_Support (Kind, Codec));

   function Feature_Support (Item : Feature) return Support_Level is
     (case Item is
         when Exact_Seeking | Packet_Decoding | Tags | Interleaving | Integrity_Checks | Encoding => Verified);

   function Verified_Profile (Kind : Container_Kind; Codec : Codec_Id) return String is
     (if Kind = WAV and then Codec = PCM then
         "PCM and IEEE float, plain and extensible: unsigned 8-bit, signed 9 to 32-bit, float 32 and 64-bit;"
         & " A-law and mu-law"
      elsif Kind in RF64 | Wave64 and then Codec = PCM then
         "PCM and IEEE float as in WAV, with 64-bit sizes" & (if Kind = RF64 then "; RF64 and BW64" else "")
      elsif Kind in RF64 | Wave64 then
         "as in WAV"
      elsif Kind = AIFF and then Codec = PCM then
         "AIFF and AIFF-C: signed 1 to 32-bit integers of either byte order (NONE, twos, sowt, in24, in32), unsigned"
         & " (raw), float 32 and 64-bit, A-law and mu-law; text chunks"
      elsif Kind = AIFF and then Codec = ADPCM then
         "AIFF-C ima4: IMA ADPCM in packets of 64 frames; after a seek a sample may differ by up to 127 of 32768"
      elsif Kind = AU and then Codec = PCM then
         "signed 8, 16, 24 and 32-bit integers, float 32 and 64-bit, A-law and mu-law"
      elsif Codec = TrueHD then
         "lossless, 44.1 to 192 kHz, 24 bits, 1 to 8 channels of the fullest presentation; of Dolby Atmos the channels,"
         & " not the sound objects; checksums"
         & (if Kind = MLP_Stream then "; exact length and seeking" else "; Matroska A_TRUEHD and ISO BMFF mlpa")
      elsif Codec = MLP then
         "lossless, 44.1 to 192 kHz, 16, 20 and 24 bits, 1 to 6 channels, two substreams; checksums"
         & (if Kind = MLP_Stream then "; exact length and seeking" else "; Matroska A_MLP")
      elsif Codec = TTA then
         (if Kind = TTA_File then "8 to 24 bits, exact length and seeking, checksums; APE and ID3v1 tags"
          else "Matroska A_TTA1: 8 to 24 bits, checksums")
      elsif Codec = Speex then
         "narrowband, wideband and ultra-wideband, every bit rate and variable ones, silence, intensity stereo"
         & (if Kind = Ogg then "; exact length and seeking, comments" else "")
      elsif Codec in AMR_NB | AMR_WB then
         (if Codec = AMR_NB then "8 kHz, 4.75 to 12.2 kbit/s" else "16 kHz, 6.6 to 23.85 kbit/s")
         & ", comfort noise, concealment of damaged and lost frames, bit-exact with the 3GPP decoder"
         & (if Kind = AMR_File then "; 1 to 6 channels, exact length and seeking"
            elsif Kind = MP4_File then "; " & (if Codec = AMR_NB then "samr" else "sawb") & " tracks, one channel"
            else "; ISO BMFF " & (if Codec = AMR_NB then "samr" else "sawb") & ", and WAVEFORMATEX with tag "
                 & (if Codec = AMR_NB then "0x0057" else "0x0058"))
      elsif Codec = WavPack then
         "8 to 32-bit integers and 32-bit float, mono to multichannel, lossless, and lossy without the correction"
         & " file; checksums" & (if Kind = WavPack_File then "; exact seeking; APE and ID3v1 tags" else "; Matroska"
                                 & " A_WAVPACK4") & "; no one-bit sound (DSD)"
      elsif Kind = CAF and then Codec = PCM then
         "linear PCM of either byte order: signed 1 to 32-bit integers, float 32 and 64-bit; A-law and mu-law"
      elsif Kind = CAF and then Codec = ALAC then
         "ALAC with its packet table: 16, 20, 24 and 32 bits, 1 to 8 channels, exact length and seeking"
      elsif Kind = WAV and then Codec = ADPCM then
         "format tags 0x0002 (Microsoft, 1 and 2 channels) and 0x0011 (IMA): 4-bit codes, the length of the fact chunk,"
         & " exact seeking"
      elsif Kind = CAF and then Codec = ADPCM then
         "ima4: IMA ADPCM in packets of 64 frames; after a seek a sample may differ by up to 127 of 32768"
      elsif Kind = Unknown_Container and then Codec = ADPCM then
         "QuickTime ima4 (IMA ADPCM), and Microsoft and IMA ADPCM with a WAVEFORMATEX: Matroska A_MS/ACM and the like;"
         & " Flash ADPCM with codes of 2 to 5 bits"
      elsif Codec = Nellymoser then
         "Nellymoser Asao of Flash video: one channel, any rate"
      elsif Codec = WMA then
         "WAVEFORMATEX with tags 0x0160 and 0x0161: versions 1 and 2, one and two channels, 8 to 48 kHz"
      elsif Codec = WMA_Pro then
         "WAVEFORMATEX with tag 0x0162: 1 to 8 channels, up to 96 kHz; verified with 2, 6 and 8 channels"
      elsif Codec = WMA_Lossless then
         "WAVEFORMATEX with tag 0x0163: 16 and 24 bits, 1 to 8 channels, without arithmetic coding; bit-exact,"
         & " verified with 2 channels"
      elsif Codec = WMA_Voice then
         "WAVEFORMATEX with tag 0x000A: speech, one channel, 8 to 22.05 kHz; the last filter is close to that of"
         & " Microsoft's decoder, not equal; verified at 8 and 16 kHz"
      elsif Kind = WAV and then Codec = MPEG_Audio then
         "format tags 0x0050 and 0x0055: MPEG audio frames in the data chunk, exact seeking"
      elsif Kind = WAV and then Codec = AC3 then
         "format tag 0x2000: AC-3 frames in the data chunk, exact seeking"
      elsif Kind = WAV and then Codec = AAC then
         "format tags 0x00FF, 0x1600 and their like: AAC-LC, Main, SSR, LTP and HE-AAC in ADTS frames in the data"
         & " chunk, exact seeking"
      elsif Kind = Unknown_Container and then Codec = PCM then
         "Matroska A_PCM and A_MS/ACM, ISO BMFF and QuickTime sowt, twos, raw, in24, in32, fl32, fl64, lpcm,"
         & " ipcm, fpcm, alaw, ulaw, and WAVEFORMATEX"
      elsif Kind = FLAC_Stream and then Codec = FLAC then
         "RFC 9639 streamable and non-subset streams: 4 to 32 bits, 1 to 8 channels, fixed and variable blocks,"
         & " CRC and MD5 checked, seek tables, Vorbis comments, streams without metadata"
      elsif Kind = Unknown_Container and then Codec = FLAC then
         "Matroska A_FLAC and ISO BMFF fLaC (dfLa): one FLAC frame per packet"
      elsif Kind = Ogg and then Codec = Vorbis then
         "Vorbis I in Ogg (RFC 3533): every floor, residue, mapping and codebook type, 1 to 8 channels,"
         & " page CRC checked, granule trimming, multiplexed and chained streams, exact seeking"
      elsif Kind = Ogg and then Codec = FLAC then
         "the Ogg FLAC mapping 1.0: one FLAC frame per packet, CRC and MD5 checked, exact seeking"
      elsif Kind = Unknown_Container and then Codec = Vorbis then
         "Matroska A_VORBIS (Xiph-laced headers): one Vorbis audio packet per packet"
      elsif Kind = Ogg and then Codec = Opus then
         "Opus (RFC 6716, RFC 8251) in Ogg (RFC 7845): SILK, CELT and hybrid, mapping families 0, 1 and 255,"
         & " 1 to 8 channels by default (at most 255), pre-skip, output gain and end trimming, exact seeking with"
         & " 80 ms pre-roll"
      elsif Kind = Unknown_Container and then Codec = Opus then
         "Matroska A_OPUS (an OpusHead) and ISO BMFF Opus (a dOps payload):"
         & " one Opus packet per packet, every sample returned"
      elsif Kind = ADTS and then Codec = AAC then
         "AAC-LC, Main, SSR, LTP, HE-AAC and HE-AAC v2 in ADTS frames: 7.35 to 96 kHz, 1 to 8 channels,"
         & " one to four blocks per frame, exact seeking; checksums are not checked"
      elsif Kind = MP4_File and then Codec = AAC then
         "the first sound track's mp4a sample entry (ISO BMFF and QuickTime versions 0 to 2): AAC-LC, Main,"
         & " SSR, LTP, HE-AAC, HE-AAC v2 and xHE-AAC, 7.35 (xHE-AAC: 6) to 96 kHz, 1 to 8 channels, the first edit"
         & " with media of the edit list applied, exact seeking; not movie fragments"
      elsif Kind = Unknown_Container and then Codec = AAC then
         "ISO BMFF and QuickTime mp4a and Matroska A_AAC (an AudioSpecificConfig): AAC-LC, Main, SSR, LTP,"
         & " HE-AAC, HE-AAC v2 and xHE-AAC, 7.35 (xHE-AAC: 6) to 96 kHz, 1 to 8 channels, coupling channels,"
         & " blocks of 1024 or 960 samples, doubled by band replication, and of 768 to 4096 in xHE-AAC"
      elsif Kind = AC3_Stream and then Codec = AC3 then
         "AC-3 (bsid 0 to 8) frames: 32, 44.1 and 48 kHz, 1 to 5.1 channels, every coding tool, the dynamic range"
         & " words applied, frame checksums checked, exact seeking"
      elsif Kind = AC3_Stream and then Codec = EAC3 then
         "Enhanced AC-3 (bsid 11 to 16) frames: 32, 44.1 and 48 kHz, up to 16 channels from independent substream 0"
         & " and two dependent substreams, the adaptive hybrid transform, spectral extension and enhanced"
         & " coupling; exact seeking"
      elsif Kind = Unknown_Container and then Codec = AC3 then
         "ISO BMFF and QuickTime ac-3 (dac3) and Matroska A_AC3: AC-3 with 1 to 5.1 channels"
      elsif Kind = Unknown_Container and then Codec = EAC3 then
         "ISO BMFF and QuickTime ec-3 (dec3) and Matroska A_EAC3: Enhanced AC-3 with up to 16 channels"
      elsif Kind = DTS_Stream and then Codec = DTS then
         "DTS, DTS-ES, DTS 96/24, DTS-HD High Resolution, DTS-HD Master Audio (lossless) and DTS Express, also without"
         & " a core: 8 to 192 kHz, 1 to 12 channels (more than 8 with Max_Channels), words of 16 and 14 bits in either"
         & " byte order; .dtshd files; exact length and seeking"
      elsif Kind = WAV and then Codec = DTS then
         "format tag 0x2001: DTS frames in the data chunk"
      elsif Kind = Unknown_Container and then Codec = DTS then
         "Matroska A_DTS and ISO BMFF dtsc, dtsh, dtsl and dtse: DTS and its extensions, DTS-HD Master Audio (lossless)"
         & " and DTS Express, 1 to 12 channels"
      elsif Kind = Unknown_Container and then Codec = ALAC then
         "ISO BMFF and QuickTime alac and Matroska A_ALAC (a magic cookie): 16, 20, 24 and 32 bits, 1 to 8 channels,"
         & " lossless"
      elsif Kind = MP3_Stream and then Codec = MPEG_Audio then
         "MPEG-1 and MPEG-2 Layers I, II (MP2) and III (MP3) and MPEG-2.5 Layer III: 8 to 48 kHz, 1 and 2 channels,"
         & " constant, variable and free bit rates, plain ID3v2.3/4 text, APE skipped,"
         & " encoder delay removed, exact seeking;"
         & " checksums are not checked"
      elsif Kind = Unknown_Container and then Codec = MPEG_Audio then
         "Matroska A_MPEG/L1, A_MPEG/L2 and A_MPEG/L3 and QuickTime .mp3: whole MPEG audio frames"
      else "");

   function Level_Image (Level : Support_Level) return String is
     (Ada.Characters.Handling.To_Lower (Support_Level'Image (Level)));

end Audiolib.Capabilities;
