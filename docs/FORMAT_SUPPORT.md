# Format support

What audiolib verifies today. The block between the markers is written by
`alr --chdir=tools exec -- ./bin/check_support --write` from `Audiolib.Capabilities`; `check_all` fails when
it differs, so this page cannot claim more than the library reports. `verified` means passing tests name it;
`planned` means a milestone of `docs/IMPLEMENTATION_PLAN.md` covers it and nothing is advertised yet.
The table is that of a build with every format. Those marked `patented` are only there with `MEDIA_PATENTED_FORMATS=enabled`, and so are,
of DTS, DTS-HD beyond its core and DTS Express (README).

<!-- support:begin -->

### Containers

| Container | Support |
|---|---|
| wav | verified |
| flac | verified |
| ogg | verified |
| adts | verified |
| ac3 | verified |
| mpeg-audio | verified |
| caf | verified |
| dts | verified |
| mp4 | verified |
| rf64 | verified |
| w64 | verified |
| aiff | verified |
| au | verified |
| tta | verified |
| wavpack | verified |
| amr | verified |
| mlp | verified |

### Codecs

| Container | Codec | Support | Build | Verified profile |
|---|---|---|---|---|
| packets | pcm | verified | every | Matroska A_PCM and A_MS/ACM, ISO BMFF and QuickTime sowt, twos, raw, in24, in32, fl32, fl64, lpcm, ipcm, fpcm, alaw, ulaw, and WAVEFORMATEX |
| packets | flac | verified | every | Matroska A_FLAC and ISO BMFF fLaC (dfLa): one FLAC frame per packet |
| packets | vorbis | verified | every | Matroska A_VORBIS (Xiph-laced headers): one Vorbis audio packet per packet |
| packets | opus | verified | patented | Matroska A_OPUS (an OpusHead) and ISO BMFF Opus (a dOps payload): one Opus packet per packet, every sample returned |
| packets | aac | verified | patented | ISO BMFF and QuickTime mp4a and Matroska A_AAC (an AudioSpecificConfig): AAC-LC, Main, SSR, LTP, HE-AAC, HE-AAC v2 and xHE-AAC, 7.35 (xHE-AAC: 6) to 96 kHz, 1 to 8 channels, coupling channels, blocks of 1024 or 960 samples, doubled by band replication, and of 768 to 4096 in xHE-AAC |
| packets | ac3 | verified | every | ISO BMFF and QuickTime ac-3 (dac3) and Matroska A_AC3: AC-3 with 1 to 5.1 channels |
| packets | eac3 | verified | every | ISO BMFF and QuickTime ec-3 (dec3) and Matroska A_EAC3: Enhanced AC-3 with up to 16 channels |
| packets | alac | verified | every | ISO BMFF and QuickTime alac and Matroska A_ALAC (a magic cookie): 16, 20, 24 and 32 bits, 1 to 8 channels, lossless |
| packets | mpeg-audio | verified | every | Matroska A_MPEG/L1, A_MPEG/L2 and A_MPEG/L3 and QuickTime .mp3: whole MPEG audio frames |
| packets | adpcm | verified | every | QuickTime ima4 (IMA ADPCM), and Microsoft and IMA ADPCM with a WAVEFORMATEX: Matroska A_MS/ACM and the like; Flash ADPCM with codes of 2 to 5 bits |
| packets | dts | verified | every | Matroska A_DTS and ISO BMFF dtsc, dtsh, dtsl and dtse: DTS and its extensions, DTS-HD Master Audio (lossless) and DTS Express, 1 to 12 channels |
| packets | tta | verified | every | Matroska A_TTA1: 8 to 24 bits, checksums |
| packets | wavpack | verified | every | 8 to 32-bit integers and 32-bit float, mono to multichannel, lossless, and lossy without the correction file; checksums; Matroska A_WAVPACK4; no one-bit sound (DSD) |
| packets | speex | verified | every | narrowband, wideband and ultra-wideband, every bit rate and variable ones, silence, intensity stereo |
| packets | amr-nb | verified | every | 8 kHz, 4.75 to 12.2 kbit/s, comfort noise, concealment of damaged and lost frames, bit-exact with the 3GPP decoder; ISO BMFF samr, and WAVEFORMATEX with tag 0x0057 |
| packets | amr-wb | verified | patented | 16 kHz, 6.6 to 23.85 kbit/s, comfort noise, concealment of damaged and lost frames, bit-exact with the 3GPP decoder; ISO BMFF sawb, and WAVEFORMATEX with tag 0x0058 |
| packets | truehd | verified | patented | lossless, 44.1 to 192 kHz, 24 bits, 1 to 8 channels of the fullest presentation; of Dolby Atmos the channels, not the sound objects; checksums; Matroska A_TRUEHD and ISO BMFF mlpa |
| packets | mlp | verified | every | lossless, 44.1 to 192 kHz, 16, 20 and 24 bits, 1 to 6 channels, two substreams; checksums; Matroska A_MLP |
| packets | nellymoser | verified | every | Nellymoser Asao of Flash video: one channel, any rate |
| packets | wma | verified | every | WAVEFORMATEX with tags 0x0160 and 0x0161: versions 1 and 2, one and two channels, 8 to 48 kHz |
| packets | wma-pro | verified | patented | WAVEFORMATEX with tag 0x0162: 1 to 8 channels, up to 96 kHz; verified with 2, 6 and 8 channels |
| packets | wma-lossless | verified | patented | WAVEFORMATEX with tag 0x0163: 16 and 24 bits, 1 to 8 channels, without arithmetic coding; bit-exact, verified with 2 channels |
| packets | wma-voice | verified | patented | WAVEFORMATEX with tag 0x000A: speech, one channel, 8 to 22.05 kHz; the last filter is close to that of Microsoft's decoder, not equal; verified at 8 and 16 kHz |
| wav | pcm | verified | every | PCM and IEEE float, plain and extensible: unsigned 8-bit, signed 9 to 32-bit, float 32 and 64-bit; A-law and mu-law |
| wav | aac | verified | patented | format tags 0x00FF, 0x1600 and their like: AAC-LC, Main, SSR, LTP and HE-AAC in ADTS frames in the data chunk, exact seeking |
| wav | ac3 | verified | every | format tag 0x2000: AC-3 frames in the data chunk, exact seeking |
| wav | mpeg-audio | verified | every | format tags 0x0050 and 0x0055: MPEG audio frames in the data chunk, exact seeking |
| wav | adpcm | verified | every | format tags 0x0002 (Microsoft, 1 and 2 channels) and 0x0011 (IMA): 4-bit codes, the length of the fact chunk, exact seeking |
| wav | dts | verified | every | format tag 0x2001: DTS frames in the data chunk |
| flac | flac | verified | every | RFC 9639 streamable and non-subset streams: 4 to 32 bits, 1 to 8 channels, fixed and variable blocks, CRC and MD5 checked, seek tables, Vorbis comments, streams without metadata |
| ogg | flac | verified | every | the Ogg FLAC mapping 1.0: one FLAC frame per packet, CRC and MD5 checked, exact seeking |
| ogg | vorbis | verified | every | Vorbis I in Ogg (RFC 3533): every floor, residue, mapping and codebook type, 1 to 8 channels, page CRC checked, granule trimming, multiplexed and chained streams, exact seeking |
| ogg | opus | verified | patented | Opus (RFC 6716, RFC 8251) in Ogg (RFC 7845): SILK, CELT and hybrid, mapping families 0, 1 and 255, 1 to 8 channels by default (at most 255), pre-skip, output gain and end trimming, exact seeking with 80 ms pre-roll |
| ogg | speex | verified | every | narrowband, wideband and ultra-wideband, every bit rate and variable ones, silence, intensity stereo; exact length and seeking, comments |
| adts | aac | verified | patented | AAC-LC, Main, SSR, LTP, HE-AAC and HE-AAC v2 in ADTS frames: 7.35 to 96 kHz, 1 to 8 channels, one to four blocks per frame, exact seeking; checksums are not checked |
| ac3 | ac3 | verified | every | AC-3 (bsid 0 to 8) frames: 32, 44.1 and 48 kHz, 1 to 5.1 channels, every coding tool, the dynamic range words applied, frame checksums checked, exact seeking |
| ac3 | eac3 | verified | every | Enhanced AC-3 (bsid 11 to 16) frames: 32, 44.1 and 48 kHz, up to 16 channels from independent substream 0 and two dependent substreams, the adaptive hybrid transform, spectral extension and enhanced coupling; exact seeking |
| mpeg-audio | mpeg-audio | verified | every | MPEG-1 and MPEG-2 Layers I, II (MP2) and III (MP3) and MPEG-2.5 Layer III: 8 to 48 kHz, 1 and 2 channels, constant, variable and free bit rates, plain ID3v2.3/4 text, APE skipped, encoder delay removed, exact seeking; checksums are not checked |
| caf | pcm | verified | every | linear PCM of either byte order: signed 1 to 32-bit integers, float 32 and 64-bit; A-law and mu-law |
| caf | alac | verified | every | ALAC with its packet table: 16, 20, 24 and 32 bits, 1 to 8 channels, exact length and seeking |
| caf | adpcm | verified | every | ima4: IMA ADPCM in packets of 64 frames; after a seek a sample may differ by up to 127 of 32768 |
| dts | dts | verified | every | DTS, DTS-ES, DTS 96/24, DTS-HD High Resolution, DTS-HD Master Audio (lossless) and DTS Express, also without a core: 8 to 192 kHz, 1 to 12 channels (more than 8 with Max_Channels), words of 16 and 14 bits in either byte order; .dtshd files; exact length and seeking |
| mp4 | aac | verified | patented | the first sound track's mp4a sample entry (ISO BMFF and QuickTime versions 0 to 2): AAC-LC, Main, SSR, LTP, HE-AAC, HE-AAC v2 and xHE-AAC, 7.35 (xHE-AAC: 6) to 96 kHz, 1 to 8 channels, the first edit with media of the edit list applied, exact seeking; not movie fragments |
| mp4 | amr-nb | verified | every | 8 kHz, 4.75 to 12.2 kbit/s, comfort noise, concealment of damaged and lost frames, bit-exact with the 3GPP decoder; samr tracks, one channel |
| mp4 | amr-wb | verified | patented | 16 kHz, 6.6 to 23.85 kbit/s, comfort noise, concealment of damaged and lost frames, bit-exact with the 3GPP decoder; sawb tracks, one channel |
| rf64 | pcm | verified | every | PCM and IEEE float as in WAV, with 64-bit sizes; RF64 and BW64 |
| rf64 | aac | verified | patented | as in WAV |
| rf64 | ac3 | verified | every | as in WAV |
| rf64 | mpeg-audio | verified | every | as in WAV |
| rf64 | adpcm | verified | every | as in WAV |
| rf64 | dts | verified | every | as in WAV |
| w64 | pcm | verified | every | PCM and IEEE float as in WAV, with 64-bit sizes |
| w64 | aac | verified | patented | as in WAV |
| w64 | ac3 | verified | every | as in WAV |
| w64 | mpeg-audio | verified | every | as in WAV |
| w64 | adpcm | verified | every | as in WAV |
| w64 | dts | verified | every | as in WAV |
| aiff | pcm | verified | every | AIFF and AIFF-C: signed 1 to 32-bit integers of either byte order (NONE, twos, sowt, in24, in32), unsigned (raw), float 32 and 64-bit, A-law and mu-law; text chunks |
| aiff | adpcm | verified | every | AIFF-C ima4: IMA ADPCM in packets of 64 frames; after a seek a sample may differ by up to 127 of 32768 |
| au | pcm | verified | every | signed 8, 16, 24 and 32-bit integers, float 32 and 64-bit, A-law and mu-law |
| tta | tta | verified | every | 8 to 24 bits, exact length and seeking, checksums; APE and ID3v1 tags |
| wavpack | wavpack | verified | every | 8 to 32-bit integers and 32-bit float, mono to multichannel, lossless, and lossy without the correction file; checksums; exact seeking; APE and ID3v1 tags; no one-bit sound (DSD) |
| amr | amr-nb | verified | every | 8 kHz, 4.75 to 12.2 kbit/s, comfort noise, concealment of damaged and lost frames, bit-exact with the 3GPP decoder; 1 to 6 channels, exact length and seeking |
| amr | amr-wb | verified | patented | 16 kHz, 6.6 to 23.85 kbit/s, comfort noise, concealment of damaged and lost frames, bit-exact with the 3GPP decoder; 1 to 6 channels, exact length and seeking |
| mlp | truehd | verified | patented | lossless, 44.1 to 192 kHz, 24 bits, 1 to 8 channels of the fullest presentation; of Dolby Atmos the channels, not the sound objects; checksums; exact length and seeking |
| mlp | mlp | verified | every | lossless, 44.1 to 192 kHz, 16, 20 and 24 bits, 1 to 6 channels, two substreams; checksums; exact length and seeking |

### Features

| Feature | Support |
|---|---|
| exact_seeking | verified |
| packet_decoding | verified |
| tags | verified |
| integrity_checks | verified |
| interleaving | verified |
| encoding | verified |

<!-- support:end -->

## Verified profiles in detail

- **WAV** (M1): RIFF `WAVE` with `fmt `, `data` and `LIST`/`INFO`; format tags 1 (PCM), 3 (IEEE float), 6 (A-law),
  7 (mu-law) and 16#FFFE# (extensible with these subformats); unsigned 8-bit, signed 16, 24 and 32-bit integers
  (extensible: any valid bit count up to the container size), float 32 and 64-bit; 1 to 8 channels by
  default (the hard maximum is 255); odd chunk padding; exact seeking. Other format tags than
  these and those of M10, M12 and M13 are recognised and reported unsupported.
- **PCM packets** (M1): Matroska `A_PCM/INT/LIT`, `A_PCM/INT/BIG`, `A_PCM/FLOAT/IEEE`, `A_MS/ACM`; ISO BMFF
  and QuickTime `sowt`, `twos`, `raw `, `in24`, `in32`, `fl32`, `fl64` (with `enda`), `lpcm` (interleaved),
  `ipcm`, `fpcm` (with `pcmC`), `alaw`, `ulaw`; WAVEFORMATEX tags 1, 3, 6, 7 and 16#FFFE#. A-law and mu-law
  (ITU-T G.711) decode to 16-bit integers.
- **FLAC** (M2, RFC 9639): native streams with `fLaC` and metadata, and streams that start at a frame header
  (after up to 64 KiB of other bytes); STREAMINFO, seek tables, Vorbis comments (with
  `WAVEFORMATEXTENSIBLE_CHANNEL_MASK`), other blocks skipped; every block size and sample rate code, fixed
  and variable block sizes; constant, verbatim, fixed (orders 0 to 4) and LPC (orders 1 to 32) subframes,
  4 and 5-bit Rice parameters, escaped partitions, wasted bits, left/side, side/right and mid/side; 4 to 32
  bits, 1 to 8 channels. Header CRC-8 and frame CRC-16 are checked on every frame and the STREAMINFO MD5
  after a linear decode. Exact seeking uses the seek table when there is one and bisects otherwise. The
  whole IETF CELLAR testbench (subset, uncommon, faulty) runs in the suite. Streams whose channels, bit
  depth or rate change mid-stream are reported unsupported.
- **FLAC packets** (M2): Matroska `A_FLAC` (CodecPrivate) and ISO BMFF `fLaC` (the `dfLa` payload), one
  frame per packet, rate, channels and bits from STREAMINFO.
- **Ogg** (M3, RFC 3533): version 0 pages with CRC-32 checked, 255-byte lacing, packets spanning pages,
  empty and continued pages; damaged pages, garbage and gaps are skipped and reported. Multiplexed links
  decode their first Vorbis, Opus or FLAC stream and report the others; chained links of one format play as one
  stream, a change of format stops with `unsupported_feature`. Totals come from the last granule of each
  link (known sizes); exact seeking bisects on granules.
- **Vorbis** (M3, Vorbis I): codebooks of every lookup type (0, 1, 2) and length coding (ordered, sparse,
  plain); floor 0 (LSP) and floor 1; residues 0, 1 and 2; multiple submaps, channel coupling, both block
  sizes from 64 to 8192; 1 to 8 channels by default (`Max_Channels`, at most 255); comments and channel
  positions; start and end trimming by granule. Verified within 2^-14 of libvorbis on 11 libvorbis-encoded
  streams (quality −1 to 10, 8 to 96 kHz, 1 to 8 channels) and 6 fixture streams for the features libvorbis
  does not write (floor 0, residues 0 and 1, lookup type 1); see `tests/fixtures/MANIFEST.md`.
- **Vorbis packets** (M3): Matroska `A_VORBIS`, the three headers Xiph-laced in CodecPrivate, one audio
  packet per packet.
- **Opus** (M5, RFC 6716 with the RFC 8251 updates): SILK (narrowband to wideband, 10 to 60 ms, LBRR
  skipped as the reference does without FEC), CELT (2.5 to 20 ms, every band layout, transients, the
  post-filter, anti-collapse, spreading, intensity and dual stereo) and hybrid frames; mode and bandwidth
  switches with redundant CELT frames; frame packing codes 0 to 3 with padding, and self-delimited framing.
  Every packet is checked against rules R1 to R7. All 12 RFC 8251 test vectors decode with the reference's
  final range on every packet and an `opus_compare` quality of at least 99.2 (stereo, against the `.dec`
  files) and 96.2 (mono, against the `m.dec` files); a mono decoder disables CELT phase inversion
  (RFC 8251 section 10).
- **Ogg Opus** (M5, RFC 7845): OpusHead versions 0 to 15, mapping family 0 (1 or 2 channels), 1 (1 to 8,
  Vorbis order and positions) and 2 to 255 (unassigned positions; channels routed, duplicated or silent as
  the table says), coupled and uncoupled streams, OpusTags; pre-skip, output gain (Q7.8 dB) and end trimming
  by the last granule; an initial granule other than zero. Output is 48 kHz float. Damaged packets are
  skipped and reported and keep the following samples in place. Seeks are sample-exact in position and
  decode from at least 80 ms before the target (RFC 7845 section 4.6); CELT converges to the linear decode
  within that pre-roll on the test streams, SILK does not resynchronise exactly (libopus behaves the same).
  Verified within 2^-14 of libopus on 9 libopus-encoded streams (SILK, hybrid and CELT, 2.5 to 60 ms,
  families 0, 1 and 255, 1 to 8 channels); see `tests/fixtures/MANIFEST.md`.
- **Opus packets** (M5): Matroska `A_OPUS` with an OpusHead as CodecPrivate, one packet per packet, every
  decoded sample returned (CodecDelay and DiscardPadding are the container's).
- **AAC-LC** (M6): blocks of 1024 samples, 7.35 to 96 kHz, channel configurations 1 to 7, 11, 12 and 14 and program
  configurations, 1 to 8 channels by default; long, start, short and stop windows, sine and Kaiser-Bessel;
  pulses, mid/side and intensity stereo, noise substitution, temporal noise shaping. Equal to the reference
  waveforms of 20 ISO/IEC 14496-26 streams (8 to 48 kHz) within 2^-22, and to FFmpeg on 4 ADTS streams of 1, 2,
  6 and 8 channels within 2^-15.
- **ADTS** (M6): one to four blocks per frame, with or without checksums (not checked), after an ID3 tag; exact
  length and seeking; damaged stretches are skipped or become silence, and are reported.
- **AAC Main and LTP** (M6): the backward-adaptive predictors of Main with their resets, long term prediction, noise
  shaping up to order 20, and in every profile dependent and independent coupling channels. The ISO/IEC 14496-26 streams
  of LTP equal the reference waveforms within 2^-22. Those of Main are within ISO's limits (2^-14, and 2^-15/sqrt 12
  root mean square): the predictors feed rounding back, and FFmpeg differs from the waveforms by the same amounts.
- **AAC at 64, 88.2 and 96 kHz** (M6): against 24 further reference waveforms of ISO/IEC 14496-26, LC and Main, up to
  5.1. The limits are those above, but for three blocks of `am01_88` (Main), which differ by 2^-13: FFmpeg and FAAD2 give
  the samples decoded here. Decoded samples are not clipped at full scale; the integers of the references are.
- **AAC with 960-sample frames** (M6): packets only, since ADTS has no way to say so. ISO's streams of them carry band
  replication and have no reference of the AAC-LC part; all 34 equal FFmpeg's decoder within 2^-23, and blocks of four
  of them are in the tests.
- **HE-AAC and HE-AAC v2** (M15): all 105 of ISO's band replication and parametric stereo streams decode, 16 to 96 kHz, up
  to 5.1, with 1024 and 960-sample frames. ISO publishes no waveforms of them; FFmpeg 9.1 gives the same samples within
  about 10^-5 of full scale but for the six `gh` streams, which stop sending parameters half way: there the difference
  reaches 2 * 10^-4. Blocks of 17 streams are in the tests. After a seek the noise that band replication adds may differ
  from that of a linear decode, where a stream changes its bands or has 960-sample frames.
- **Extended HE-AAC** (M21): packets and MP4 files. All 906 of ISO/IEC 23003-3's conformance streams decode, one and two channels, 6 to
  96 kHz; those with waveforms equal them within 10^-5 of full scale (one within 2.1 * 10^-5), with two exceptions. Where speech is
  coded, single stretches differ by up to 5.4 * 10^-2 and the mean by up to 7 * 10^-4, since ISO's decoder converts its filters in single
  precision; Fraunhofer's decoder differs from ISO's by more. The six streams with loudness data have only waveforms with that data
  applied; the ones where that is a constant gain are equal but for the gain. 25 streams that use every tool are in the
  tests. No stream of more than two channels was found; they are decoded by the same rules.
- **AAC SSR** (M6): the four-band filterbank and gain control. All 18 of ISO's streams at 48 kHz and three at each of the
  other eleven rates equal the reference waveforms within 2^-23, up to 7.1; 33 of those waveforms are in the tests.
  The streams change the gain in short windows only: changes in long windows are read and applied by the same rule, but
  no reference shows them.
- **AAC packets** (M6): ISO BMFF and QuickTime `mp4a` and Matroska `A_AAC` with an AudioSpecificConfig;
  `A_AAC/MPEG2/LC`, `A_AAC/MPEG4/LC` and their like for `MAIN` and `LTP` also without one. One raw data block per packet.
- **AC-3** (M7, ETSI TS 102 366, `bsid` 0 to 8): 32, 44.1 and 48 kHz, every coding mode with or without the LFE
  channel, dual mono; coupling with phase flags, rematrixing, delta bit allocation, block switching. The dynamic
  range words are applied, dialogue normalisation is not. Verified within 2^-10 of FFmpeg on random frames of every
  coding mode, and against published streams.
- **Enhanced AC-3** (M7, annex E, `bsid` 11 to 16): the same with 1, 2, 3 or 6 blocks per frame, the adaptive hybrid
  transform, spectral extension, and up to two dependent substreams (7.1 and more). Other programmes (independent
  substreams 1 to 7) are passed over. Transient pre-noise processing is ignored. Verified against FFmpeg on random
  frames of one block, and on published streams for the other tools.
- **Raw AC-3 streams** (M7, `.ac3`, `.eac3`): exact length and seeking, resynchronisation, silence for damaged
  frames.
- **AC-3 packets** (M7): `ac-3` with `dac3`, `ec-3` with `dec3`, `A_AC3` and `A_EAC3` with one of these, a first frame
  or nothing; one or more access units per packet.
- **Opus in ISO BMFF** (M8): `Opus` with a `dOps` payload of version 0, decoded as `A_OPUS`.
- **Compressed WAV** (M10): format tags 16#50# and 16#55# (MPEG audio), 16#2000# (AC-3) and 16#FF#, 16#1600# and their
  like (AAC in ADTS frames): the data chunk is read as the raw stream it holds, with that stream's length and seeking.
  WAVEFORMATEX packets of these codecs may cut frames anywhere, as AVI files do; raw AAC blocks come one per packet.
- **Core Audio files** (M11): linear PCM of either byte order (signed 8 to 32-bit containers, float 32 and 64-bit), A-law, mu-law and
  ALAC with its packet table; priming and remainder frames left out, `info` strings as tags, channel masks.
- **ADPCM** (M12): Microsoft ADPCM (format tag 2, 1 and 2 channels, standard and own coefficients) and IMA ADPCM (tag 17) in
  WAVE files and WAVEFORMATEX packets, `ima4` in Core Audio files and as QuickTime packets. 4-bit codes; one or more
  blocks per packet; the length of the `fact` chunk; exact seeking but for the lowest bits of `ima4`. FFmpeg confirms the
  samples.
- **DTS** (M13, ETSI TS 102 114): the core with every channel arrangement of table 5-4 up to 3/2, with or without the low
  frequency channel; 8 to 48 kHz; every code book, block codes, transients, prediction, vector quantised and joined
  subbands, sums and differences, both filters; 16-bit and 14-bit words of either byte order. Raw streams and `.dtshd` files with
  exact length and seeking; WAVE files with format tag 16#2001#; packets of `A_DTS`, `dtsc`, `dtsh`, `dtsl` and of a WAVEFORMATEX.
  The extensions are described under DTS-HD. Verified against FFmpeg
  on random frames (within 2^-14) and against published streams.
- **DTS-HD** (M19, ETSI TS 102 114): the channel extensions XCh and XXCh, the frequency extension X96 and the resolution
  extension XBR; lossless sound (XLL) of 16 and 24 bits, 44.1 to 192 kHz, with and without a core; DTS Express (LBR) of 8 to
  48 kHz with a centre channel, a front and a surround pair and a low frequency channel. Ten published files with extensions
  equal their references within 5 x 10^-7, eleven lossless ones, of 6 to 12 channels, FFmpeg's output bit for bit. Ten random
  DTS Express streams equal a decoder built from FFmpeg's with the window of the specification within 10^-6 of their peak
  (2 x 10^-3 in the low frequency channel, whose filter FFmpeg has in single precision); no published stream of DTS Express
  with audible sound was found. Seeks give the samples of the linear decode, but for the noise of DTS Express. With
  more channels than `Max_Channels` the height channels stay mixed into the others, or the core alone is played.
  Not supported: several programmes in a substream, a core inside a substream, sound for other listeners in further
  substreams, DTS Express with other speakers or a band limit of 2/3, 1/3 or 1/8, and the objects of DTS:X.
- **RF64, BW64 and Wave64** (M16): WAVE files with 64-bit sizes; everything that WAVE files hold.
- **AIFF, AIFF-C and AU** (M16): signed integers of 1 to 32 bits (AU: 8, 16, 24 and 32), float 32 and 64-bit, A-law and mu-law; in
  AIFF-C also little-endian (`sowt`), unsigned (`raw `) and `ima4`. Exact seeking; the text chunks `NAME`, `AUTH`, `(c) ` and `ANNO` and the
  comment of AU as tags.
- **TTA** (M16): files (`.tta`) and packets of `A_TTA1`; 8, 16 and 24 bits; checksums; exact length and seeking. Files of the project's
  encoder confirmed by FFmpeg.
- **WavPack** (M16): files (`.wv`) and packets of `A_WAVPACK4`; 8, 12, 16, 20, 24 and 32-bit integers and 32-bit float, mono to 7.1, every
  mode, lossless and lossy; checksums; exact length and seeking. 27 public files give FFmpeg's samples bit for bit.
- **Flash sound** (M23): packets of Flash ADPCM (2 to 5-bit codes, one and two channels) and of Nellymoser Asao, for readers of Flash video.
- **Windows Media Audio** (M24): packets with the WAVEFORMATEX of the stream, for readers of ASF (`.wma`, `.wmv`), Matroska and AVI.
  Versions 1 and 2, one and two channels; Pro with 1 to 8 channels up to 96 kHz (verified with 2, 6 and 8); Lossless with 16 and
  24 bits (bit-exact; verified with two channels); Voice, one channel. The first three equal FFmpeg to the
  rounding of its single precision. Voice does so up to its last filter, which only comes close to Microsoft's. Not supported: more
  than 8 channels, frames of 16384 samples, arithmetic coding and the last linear filter in Lossless streams, music inside Voice
  streams, and Windows Media Audio in WAVE files.
- **Speex** (M17): Ogg files (`.spx`) and packets with or without the header; narrow, wide and ultra-wide band at every quality, constant
  and variable rate, detected silence, stereo, several frames in a packet; exact length and seeking. 16 streams of libspeex
  equal its decoder within 4 of 32768, the rounding of its single precision and of its 16-bit output.
- **Dolby TrueHD and MLP** (M20): raw streams (`.thd`, `.mlp`) and packets of `A_TRUEHD`, `A_MLP` and `mlpa`, one or more units in each; one
  to three substreams, every filter, matrix and code of the format, 1 to 8 channels, 16, 20 and 24 bits, 44.1 to 192 kHz; exact length and
  seeking. 31 random streams and 5 published ones give FFmpeg's samples bit for bit. The objects of Dolby Atmos are ignored.
- **AMR** (M18): files (`.amr`, `.awb`) with one to six channels, `samr` and `sawb` tracks of 3GP files, and packets of them and of wave
  formats; the eight rates of AMR and the nine of AMR-WB, comfort noise, concealment of frames marked as damaged; exact length. The
  573 narrowband and 231 wideband test sequences of 3GPP that have reference samples were decoded bit for bit while the decoder was
  written; the tests hold 19 streams against OpenCORE. After a seek speech is within 8 of 32768; comfort noise is random.
- **ALAC packets** (M9): `alac` and `A_ALAC` with a magic cookie, alone or in the boxes of ISO BMFF and older files;
  16, 20, 24 and 32 bits, 1 to 8 channels, every option of the format. Exactly the encoded samples, for packets
  confirmed by FFmpeg and by Apple's decoder and for files written by FFmpeg.
- **MPEG audio** (M10): raw streams (`.mp3`, `.mp2`, `.mp1`) and packets of `A_MPEG/L1`, `A_MPEG/L2`, `A_MPEG/L3` and
  `.mp3` with one or more whole frames. MPEG-1 and MPEG-2 Layers I, II and III, MPEG-2.5 Layer III; 8 to 48 kHz, 1 and
  2 channels; constant, variable and free bit rates; mid/side and intensity stereo. Exact length and seeking; the delay
  that LAME states is left out. Verified against the references of 66 test vectors and, within 2^-14, against FFmpeg on
  7 streams of LAME and FFmpeg's MP2 encoder. Checksums are not checked.
- **Ogg FLAC** (M3, mapping 1.0): the FLAC frames of M2 in Ogg, with or without a header count; exact
  seeking from the frame headers; the STREAMINFO MD5 after a linear decode.

## Encoding

`Audiolib.Encoders` (M25) gives packets and the configuration a container stores for them; audiolib writes no containers, but
`Setup` and the packets of FLAC are a FLAC file. PCM, FLAC and
ALAC give back exactly the samples that went in, in audiolib and in FFmpeg; AAC, Vorbis and Opus (M26) change them.

| Codec | What is encoded |
|---|---|
| PCM | every layout that is decoded: 8 to 32-bit integers, 32 and 64-bit floating point, A-law and mu-law (which round) |
| FLAC | 4 to 32 bits, 1 to 8 channels, blocks of 16 to 65535 frames; fixed and linear prediction up to order 12, stereo decorrelation, MD5 |
| ALAC | 16, 20, 24 and 32 bits, 1 to 8 channels in Apple's layouts; adaptive prediction of order 4 or 8 |
| AAC | Low Complexity; 8 to 96 kHz, 1 to 6 or 8 channels, and other layouts of up to 8 channels whose loudspeakers are named; 8 to 288 kbit/s for each channel at 48 kHz; long and short windows, temporal noise shaping, middle/side stereo, noise substitution |
| Vorbis | 8 to 192 kHz, 1 to 8 channels in the layouts of Vorbis; 12 to 288 kbit/s for each channel at 48 kHz; long and short blocks, square polar coupling |
| Opus | 1 to 8 channels in the layouts of Vorbis, 8 to 250 kbit/s for each; sound of 8 to 192 kHz, converted to 48 kHz; CELT with packets of 20 ms, no speech mode (SILK) |

## Not supported

Resampling (but for the Opus encoder), AC-3 at halved sampling
rates, WavPack with one-bit sound (DSD) and its
correction files, encrypted TTA, and other codecs; Opus forward error correction (LBRR data is
skipped, as the reference does when FEC is off); FLAC streams whose properties change mid-stream; chained Ogg
links whose codec, channels or rate change; Theora streams in Ogg (reported and ignored); Speex and AMR in WAVE files; the
extended AMR-WB+ (`sawp`). See
`docs/ROADMAP.md`.
