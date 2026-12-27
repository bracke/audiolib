# Format support

What audiolib verifies today. The block between the markers is written by
`alr --chdir=tools exec -- ./bin/check_support --write` from `Audiolib.Capabilities`; `check_all` fails when
it differs, so this page cannot claim more than the library reports. `verified` means passing tests name it;
`planned` means a milestone of `docs/IMPLEMENTATION_PLAN.md` covers it and nothing is advertised yet.

<!-- support:begin -->

### Containers

| Container | Support |
|---|---|
| wav | verified |
| flac | verified |
| ogg | verified |
| adts | verified |
| rf64 | unsupported |
| aiff | unsupported |
| mpeg-audio | unsupported |

### Codecs

| Container | Codec | Support | Verified profile |
|---|---|---|---|
| packets | pcm | verified | Matroska A_PCM and A_MS/ACM, ISO BMFF and QuickTime sowt, twos, raw, in24, in32, fl32, fl64, lpcm, ipcm, fpcm, and WAVEFORMATEX |
| packets | flac | verified | Matroska A_FLAC and ISO BMFF fLaC (dfLa): one FLAC frame per packet |
| packets | vorbis | verified | Matroska A_VORBIS (Xiph-laced headers): one Vorbis audio packet per packet |
| packets | opus | verified | Matroska A_OPUS (an OpusHead as codec private data): one Opus packet per packet, every sample returned |
| packets | aac | verified | ISO BMFF and QuickTime mp4a and Matroska A_AAC (an AudioSpecificConfig): AAC-LC, 7.35 to 48 kHz, 1 to 8 channels, 1024-sample blocks; of compatibly signalled HE-AAC only the AAC-LC part |
| wav | pcm | verified | PCM and IEEE float, plain and extensible: unsigned 8-bit, signed 9 to 32-bit, float 32 and 64-bit |
| flac | flac | verified | RFC 9639 streamable and non-subset streams: 4 to 32 bits, 1 to 8 channels, fixed and variable blocks, CRC and MD5 checked, seek tables, Vorbis comments, streams without metadata |
| ogg | flac | verified | the Ogg FLAC mapping 1.0: one FLAC frame per packet, CRC and MD5 checked, exact seeking |
| ogg | vorbis | verified | Vorbis I in Ogg (RFC 3533): every floor, residue, mapping and codebook type, 1 to 8 channels, page CRC checked, granule trimming, multiplexed and chained streams, exact seeking |
| ogg | opus | verified | Opus (RFC 6716, RFC 8251) in Ogg (RFC 7845): SILK, CELT and hybrid, mapping families 0, 1 and 255, 1 to 8 channels by default (at most 255), pre-skip, output gain and end trimming, exact seeking with 80 ms pre-roll |
| adts | aac | verified | AAC-LC in ADTS frames: 7.35 to 48 kHz, 1 to 8 channels, one to four blocks per frame, exact seeking; checksums are not checked; of HE-AAC streams only the AAC-LC part |

### Features

| Feature | Support |
|---|---|
| exact_seeking | verified |
| packet_decoding | verified |
| tags | verified |
| integrity_checks | verified |
| interleaving | verified |

<!-- support:end -->

## Verified profiles in detail

- **WAV** (M1): RIFF `WAVE` with `fmt `, `data` and `LIST`/`INFO`; format tags 1 (PCM), 3 (IEEE float) and
  16#FFFE# (extensible, PCM and IEEE float subformats); unsigned 8-bit, signed 16, 24 and 32-bit integers
  (extensible: any valid bit count up to the container size), float 32 and 64-bit; 1 to 8 channels by
  default (the hard maximum is 255); odd chunk padding; exact seeking. RF64, AIFF and compressed format tags
  are recognised and reported unsupported.
- **PCM packets** (M1): Matroska `A_PCM/INT/LIT`, `A_PCM/INT/BIG`, `A_PCM/FLOAT/IEEE`, `A_MS/ACM`; ISO BMFF
  and QuickTime `sowt`, `twos`, `raw `, `in24`, `in32`, `fl32`, `fl64` (with `enda`), `lpcm` (interleaved),
  `ipcm`, `fpcm` (with `pcmC`); WAVEFORMATEX tags 1, 3 and 16#FFFE#.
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
- **AAC-LC** (M6): blocks of 1024 samples, 7.35 to 48 kHz, channel configurations 1 to 7 and program
  configurations, 1 to 8 channels by default; long, start, short and stop windows, sine and Kaiser-Bessel;
  pulses, mid/side and intensity stereo, noise substitution, temporal noise shaping. Equal to the reference
  waveforms of 20 ISO/IEC 14496-26 streams (8 to 48 kHz) within 2^-22, and to FFmpeg on 4 ADTS streams of 1, 2,
  6 and 8 channels within 2^-15.
- **ADTS** (M6): one to four blocks per frame, with or without checksums (not checked), after an ID3 tag; exact
  length and seeking; damaged stretches are skipped or become silence, and are reported.
- **AAC packets** (M6): ISO BMFF and QuickTime `mp4a` and Matroska `A_AAC` with an AudioSpecificConfig;
  `A_AAC/MPEG2/LC` and `A_AAC/MPEG4/LC` also without one. One raw data block per packet.
- **Ogg FLAC** (M3, mapping 1.0): the FLAC frames of M2 in Ogg, with or without a header count; exact
  seeking from the frame headers; the STREAMINFO MD5 after a linear decode.

## Not supported

Encoding, resampling, device output, embedded pictures, HE-AAC and AAC above 48 kHz, MP3 and other lossy codecs;
Opus in ISO BMFF (`Opus`, recognised and reported unsupported), Opus forward error correction (LBRR data is
skipped, as the reference does when FEC is off); FLAC streams whose properties change mid-stream; chained Ogg
links whose codec, channels or rate change; Speex and Theora streams in Ogg (reported and ignored). See
`docs/ROADMAP.md`.
