# Changelog

## 0.1.0-dev

- M0: crate, tests, tools, public API smoke crate and examples; common types, statuses, limits, bounded
  diagnostics, memory and file sources, container detection; the quality gate.
- M1: WAV (PCM, IEEE float and extensible, 8 to 32-bit integer, 32 and 64-bit float, LIST/INFO tags),
  exact seeking, planar buffers with conversion and interleaving, packet-level PCM decoding from Matroska,
  ISO BMFF/QuickTime and WAVEFORMATEX identifiers; fuzzing of the WAV and packet paths.
