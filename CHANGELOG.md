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
