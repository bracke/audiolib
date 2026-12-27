# Roadmap

| Milestone | Status |
|---|---|
| M0 Repository, rules and foundations | complete |
| M1 PCM and WAV | complete |
| M2 FLAC | complete |
| M3 Ogg and Vorbis | complete |
| M4 Integration and release qualification | complete |
| M5 Opus | complete |
| M6 AAC-LC | complete |

## Known limits

- RF64/BW64 and AIFF are recognised but not decoded (plan §3.1 reports them unsupported).
- HE-AAC (spectral band replication, parametric stereo) is not supported: streams that announce it explicitly
  are refused; of streams that announce it compatibly, or not at all, only the AAC-LC part is decoded, with the
  warning `aac_band_replication`.
- AAC above 48 kHz is refused (the source read as the specification has no tables for 64 to 96 kHz), and so are
  coupling channel elements, 960-sample frames and the Main, SSR and LTP profiles.
- Opus in ISO BMFF (`Opus`/`dOps`) is recognised and reported unsupported; Opus forward error correction is not
  used (LBRR data is skipped, as the reference decoder does when FEC is off).
- After an Opus seek, SILK frames do not return exactly to the samples of a linear decode: a decoder reset
  loses state that later frames are coded against, in libopus too (measured: libopus and audiolib differ from
  the linear decode by the same amounts). Seeks are exact in position and give exactly the samples of a
  decoder started 80 ms or more before the target, as RFC 7845 §4.6 requires.
- FLAC streams whose channels, bit depth or sample rate change mid-stream are reported unsupported.
- Chained Ogg links whose codec, channel count or sample rate differ stop the reader at the change: one
  description cannot describe both (docs/SPECIFICATION.md).
- `static-pic` and `relocatable` builds are verified by the gate; nothing in the closure restricts them.
