# Changelog

## 0.1.0-dev

- M0: crate, tests, tools, public API smoke crate and examples; common types, statuses, limits, bounded
  diagnostics, memory and file sources, container detection; the quality gate.
- M1: WAV (PCM, IEEE float and extensible, 8 to 32-bit integer, 32 and 64-bit float, LIST/INFO tags),
  exact seeking, planar buffers with conversion and interleaving, packet-level PCM decoding from Matroska,
  ISO BMFF/QuickTime and WAVEFORMATEX identifiers; fuzzing of the WAV and packet paths.
- M2: FLAC (RFC 9639): native streams and streams without metadata, every subframe and coding tool, 4 to 32
  bits, CRC-8, CRC-16 and MD5 checks, seek tables and exact seeking, Vorbis comments and channel masks;
  packet-level FLAC from `A_FLAC` and `dfLa`; the IETF CELLAR testbench (`fetch_vectors`) and a FLAC fixture
  encoder in the suite; FLAC fuzzing.
- M3: Ogg (RFC 3533): pages, CRC-32, lacing, spanning packets, multiplexed and chained streams, damage
  recovery, granule trimming, exact seeking by bisection; Vorbis I: every codebook, floor (0 and 1),
  residue (0, 1, 2), mapping and coupling, window and inverse MDCT, in Ogg and as `A_VORBIS` packets; Ogg
  FLAC with CRC and MD5 checks; a Vorbis fixture writer and an Ogg page writer in the suite; the offline
  libvorbis oracle (`make_vorbis_oracle`, 17 committed cases); Ogg and Vorbis fuzzing.
- M4: the `decode_audio` example (any supported input to WAV, extensible with the channel mask); both
  examples self-test on generated files and the Vorbis oracle streams; the release gate passes with no
  pending lane.
- M5: Opus (RFC 6716 with RFC 8251): the range decoder, packets and self-delimited framing with rules R1 to
  R7, SILK, CELT, hybrid and mode transitions; Ogg Opus (RFC 7845) with mapping families 0, 1 and 255,
  OpusTags, pre-skip, output gain, trimming and seeking with pre-roll; packet-level Opus from `A_OPUS`; the
  RFC 8251 vectors (fetched by `fetch_vectors`) with final ranges and `opus_compare` in Ada; the offline
  libopus oracle (`make_opus_oracle`, 9 committed cases); Opus fuzzing.
- M6: AAC-LC: AudioSpecificConfig and program configurations, every tool of the profile, 7.35 to 48 kHz; ADTS
  files with exact length and seeking; packet-level AAC from `mp4a` and `A_AAC`; ISO/IEC 14496-26 streams (fetched
  by `fetch_vectors`) against the reference waveforms; the offline AAC oracle (`make_aac_oracle`, 4 committed
  cases); AAC fuzzing. `Audiolib.ADTS` and the diagnostics `aac_*` and `adts_*` are new enumeration values.
- AAC: the Main and Long Term Prediction profiles and coupling channels (M6 extended), in ADTS, WAVE and packets, against
  the ISO/IEC 14496-26 streams of these profiles. A seek decodes 128 (LTP) or 360 (Main) blocks before its target, so
  that it stays exact.
- AAC at 64, 88.2 and 96 kHz, and packets with 960-sample frames.
- AAC: the channel configurations 11, 12 (7.1) and 14 are read.
- The Scalable Sampling Rate (SSR) profile of AAC.
- A-law and mu-law (ITU-T G.711) in WAVE and Core Audio files and as packets of `alaw`, `ulaw` and WAVEFORMATEX, decoded
  to 16-bit integers. `PCM_Layouts.A_Law` and `Mu_Law` are new enumeration values.
- Vorbis: a setup header whose residue ends before it begins no longer raises `Constraint_Error`; it holds nothing. Faulty
  setup headers are refused without raising an exception internally, and large codebooks no longer need stack.
- M7: AC-3 and Enhanced AC-3 (ETSI TS 102 366): every coding mode and tool at 32, 44.1 and 48 kHz, enhanced
  coupling included, dependent substreams, raw streams with exact length and seeking; packets of `ac-3`, `ec-3`,
  `A_AC3` and `A_EAC3`; published streams (fetched by `fetch_vectors`); the offline oracle of random frames
  (`make_ac3_oracle`, 13 committed cases); fuzzing. `Audiolib.AC3_Stream` and the diagnostics `ac3_*` are new
  enumeration values.
- M8: Opus packets of ISO BMFF (`Opus` with a `dOps` payload).
- M9: ALAC packets of ISO BMFF, QuickTime and Matroska: 16, 20, 24 and 32 bits, 1 to 8 channels. `Audiolib.ALAC` and
  the diagnostics `alac_*` are new enumeration values; `make_alac_oracle` has FFmpeg confirm the test packets.
- M10: MPEG audio: MPEG-1 and MPEG-2 Layers I, II (MP2) and III (MP3) and MPEG-2.5; raw streams with exact length and
  seeking, tags skipped and the encoder's delay removed; packets of `A_MPEG/L1` to `A_MPEG/L3` and `.mp3`; the vectors of
  minimp3 (fetched by `fetch_vectors`); the offline oracle (`make_mpeg_oracle`, 7 committed cases); fuzzing.
  `Supported_Container` and `Supported_Codec` now end with `MP3_Stream` and `MPEG_Audio`, which moved before the
  unsupported values; the diagnostics `mpeg_*` are new enumeration values.
- MP3, MP2, AC-3 and AAC (ADTS) in WAVE files, and their WAVEFORMATEX packets, which may cut frames anywhere:
  `Decoders.Configuration.Byte_Stream` and `Setup_Given`, `Decoders.Last_Placement`.
- M11: Core Audio files (`.caf`) with linear PCM and ALAC, exact seeking. `Audiolib.CAF` and the diagnostics `caf_*`
  are new enumeration values; `Supported_Container` now ends with `CAF`.
- Playing sound: `Audiolib.Playback.Player` plays a file or bytes in memory on its own task (pause, resume, seek,
  the position heard, the end), and `Audiolib.Playback.Output` queues decoded buffers on the system's default
  sound output and says how many frames have been heard. Output goes through hostkit's `Audio_Output`, a new
  dependency; it is tested with PipeWire on Linux, and only compile-checked on Windows and macOS.
- M12: Microsoft and IMA ADPCM with 4-bit codes: WAVE files (format tags 2 and 17), `ima4` in Core Audio files, packets of
  `ima4` and of `A_MS/ACM`; `make_adpcm_oracle` has FFmpeg confirm the test blocks. `Audiolib.ADPCM` and the diagnostics
  `adpcm_*` are new enumeration values; `Supported_Codec` now ends with `ADPCM`.
- M13: the DTS core (ETSI TS 102 114): raw streams in 16-bit and 14-bit words of either byte order, DTS-HD files
  (`.dtshd`), WAVE files (format tag 0x2001), packets of `A_DTS`, `dtsc`, `dtsh`, `dtsl` and of `A_MS/ACM`; published streams;
  the offline oracle of random frames (`make_dts_oracle`, 14 committed cases); fuzzing. `Audiolib.DTS_Stream`, `Audiolib.DTS`
  and the diagnostics `dts_*` are new enumeration values; `Supported_Container` and `Supported_Codec` now end with `DTS_Stream`
  and `DTS`. `Formats.Signature_Bytes` is 20.
- Playing sound faster or slower: `Player.Set_Speed` (0.5 to 2.0, at the sound's own pitch, by waveform-similarity
  overlap-add) and `Player.Set_Volume`; at speed 1 and full volume every sample is heard as decoded.
- M14: AAC in ISO BMFF and QuickTime files (`.m4a`, `.mp4`, `.mov`): the first sound track, sound descriptions of
  versions 0 to 2, 32 and 64-bit chunk offsets, the first edit of the edit list, exact length and seeking.
  `Audiolib.MP4_File` is a new enumeration value; `Supported_Container` now ends with `MP4_File`.
- AC-3 with two programmes and a low frequency channel delivers that channel too, instead of leaving it out.
- M16: TTA and WavPack files and packets (`A_TTA1`, `A_WAVPACK4`), AIFF and AIFF-C, AU, RF64, BW64 and Sony Wave64 files; APE
  and ID3 version 1 tags at the end of TTA and WavPack files. `Audiolib.Container_Kind`, `Codec_Id` and the diagnostics have
  new enumeration values, and `Decoders.Examine` reads WavPack packets. `Sources.File_Source` opens files unshared, so
  that several readers can read one file.
- M17: Speex in Ogg files and packets (`speex`, and format tag 16#A109# of wave formats): every mode in three bands, variable
  rate, comfort noise, stereo, exact length and seeking; the offline oracle (`make_speex_oracle`, 16 committed cases); fuzzing.
  `Audiolib.Speex` and the diagnostics `speex_*` are new enumeration values.
- M18: AMR and AMR-WB: `.amr` and `.awb` files of one to six channels, `samr` and `sawb` tracks of 3GP files, and packets (also format
  tags 16#0057#, 16#0038# and 16#0058# of wave formats); every rate, comfort noise, concealment; the samples of the 3GPP decoders bit for bit;
  exact length and seeking; the offline oracle (`make_amr_oracle`, 19 committed cases); fuzzing. `Audiolib.AMR_NB`, `AMR_WB`,
  `AMR_File` and the diagnostics `amr_*` are new enumeration values.
- M19: DTS-HD: the extensions of the core (DTS-ES, DTS 96/24, High Resolution), lossless sound (Master Audio) with 16 or 24
  bits up to 192 kHz and 12 channels, DTS Express, and streams without a core, in raw streams, `.dtshd` files, WAVE files and
  packets (now also `dtse`). Streams that played as their core now give all their channels, their full rate and, when lossless,
  integer samples. `.dtshd` files start without the delay of their encoder. 21 published files, 10 random DTS Express
  streams (`make_dts_oracle`) and fuzzing.
- M20: Dolby TrueHD and MLP: raw streams (`.thd`, `.mlp`) with exact length and seeking, and packets of `A_TRUEHD`, `A_MLP` and
  `mlpa`; 1 to 8 channels of 16, 20 or 24 bits up to 192 kHz; every sample equal to FFmpeg's on 31 random streams that use every
  coding tool and on 5 published ones; the encoder's checksums; fuzzing. `Audiolib.TrueHD`, `Audiolib.MLP`, `MLP_Stream` and the
  diagnostics `mlp_*` are new enumeration values.
- DTS Express in a byte stream (AVI) that only its container describes: a damaged first frame no longer raises `Assertion_Error`; it
  is passed over with a warning.
- M15: HE-AAC and HE-AAC v2: spectral band replication and parametric stereo in ADTS, WAVE and MP4 files and in packets,
  announced in any of the ways of the standard or found in the first block; output at twice the coded rate or at the coded
  one; 1024 and 960-sample frames. `Decoders.Examine` learns from a packet what a configuration leaves unsaid.
  `A_AAC/MPEG2/LC/SBR` and `A_AAC/MPEG4/LC/SBR` are supported identifiers. A block can now have 2048 sample frames, and a
  stream of one coded channel can give two. The warning `aac_band_replication` now means that band replication begins in a
  stream whose decoder was not told of it. `Decoders.Latency` tells how far decoded sound lags behind its packets, which MP4 files
  now take into account.
- M21: Extended HE-AAC (Unified Speech and Audio Coding) in MP4 files and in packets of `mp4a` and `A_AAC`: speech and spectral coding,
  enhanced band replication up to four times the coded rate, parametric stereo, units with pre-roll; 25 of ISO's streams
  against their waveforms; fuzzing. A packet can now give 4096 sample frames. `Decoders.Can_Start` tells whether decoding can start
  at a packet, which in this format most do not allow. `fetch_vectors` takes the streams out of ISO's archive.
- HE-AAC: where the last copied piece of the spectrum is too small and left out, the limiter of band replication now takes the
  top of the range as a border, as the standard does; the level of single bands was wrong there.
- M22: mixing down to stereo and mono with the gains of ITU-R BS.775 and channels in channel-mask order (`Audiolib.Mixing`);
  names for the direct surround, wide, upper side, lower front and second low-frequency channels; the channel mask of
  an extensible WAVEFORMATEX for PCM packets.
- `Decoders.Packet_Frames` tells how many sample frames a packet of FLAC, Opus, Speex or Vorbis stands for without decoding it.
- Vorbis: streams with a codebook that has no used entry, which some encoders write, are decoded instead of refused.
- M23: packets of Flash ADPCM (`adpcm_swf`, 2 to 5-bit codes) and Nellymoser Asao (`nellymoser`), for readers of Flash video.
  `Nellymoser`, `flash_bad_configuration` and `flash_bad_packet` are new enumeration values, and
  `Decoders.Configuration` has a field `Flash`.
- M24: packets of Windows Media Audio 1, 2, Pro, Lossless and Voice with their WAVEFORMATEX, for readers of ASF files. `WMA`, `WMA_Pro`,
  `WMA_Lossless`, `WMA_Voice` and the diagnostics `wma_*` are new enumeration values. `Decoders.Drain` gives what a decoder still
  holds after the last packet, and `Decoders.Placement` how the sound of a packet lies to the packet's time. The default of
  `Limits.Max_Block_Frames` is 262144 instead of 65536, since one packet of Lossless can hold that much. `fuzz_audio`
  times a slow input three times before it counts it as a failure.
- M25: sound encoders (`Audiolib.Encoders`): PCM, FLAC and Apple Lossless to packets, confirmed by FFmpeg; the example `encode_audio`; the
  FLAC decoder no longer refuses the longest unary code.
- M26: encoders of AAC (Low Complexity), Vorbis and Opus with an average bit rate (`Settings.Bit_Rate`), confirmed by FFmpeg
  (`confirm_lossy_encoders`). `Encoders.Lossy` and `Lead_In` are new; the callback of `Encode` and `Finish` gets `Frames : Natural`
  instead of `Positive`, as a packet may stand for no frames of its own. `encode_audio` also writes AAC files.
- Corrections after a review:
  - Damaged files and packets no longer raise an exception or take far too much time or memory: headers of MP4 without contents,
    HE-AAC at unusual rates, xHE-AAC speech, DTS, Speex, Flash sound, Windows Media Audio, WavPack, TTA, CAF, WAV, Ogg and
    tags at the end of files. The limits are checked before an MP4 or ADTS file is examined.
  - WavPack: files with the newer kind of extra bits are decoded; their samples were wrong. Windows Media Audio: packets in which
    no frame ends no longer lose the frame.
  - Playback at another speed keeps the end of the sound and plays sounds shorter than the pieces that are moved; it starts at
    full level and takes less time at high sample rates.
  - Encoders take any float samples; `Buffers.Is_Number` tells which are none.
  - A new front cover of a FLAC file goes before its other pictures. `Pictures.Embedded` goes on to the next picture when one is not
    accepted, and reads pictures of up to 8 MiB.
- M27: AAC in every form, Opus, DTS-HD and DTS Express, Dolby TrueHD, AMR-WB and Windows Media Audio Pro, Lossless and Voice are part of the
  library only with the new build variable `MEDIA_PATENTED_FORMATS=enabled`; the default is `disabled`, because patents on them may be
  valid. **This changes what the default build plays**: such files and packets are refused with `unsupported_codec`, and DTS-HD plays with
  its core. New: `Capabilities.Patented_Formats` and `Capabilities.Is_Patented_Format`.
- MLP packets of 16 and 20 bits whose depth the container does not state are decoded, as the upper bits of 24.
