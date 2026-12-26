# Roadmap

| Milestone | Status |
|---|---|
| M0 Repository, rules and foundations | complete |
| M1 PCM and WAV | complete |
| M2 FLAC | complete |
| M3 Ogg and Vorbis | complete |
| M4 Integration and release qualification | complete |
| M5 Opus | complete |

## Known limits

- RF64/BW64 and AIFF are recognised but not decoded (plan §3.1 reports them unsupported).
- AAC is not pursued (owner decision 2026-12-26).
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
