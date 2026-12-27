# Standards

The normative sources of audiolib's behaviour (plan §2.2). Codec and container behaviour is written from
these texts and from mathematics; no implementation's source is read or translated, with two exceptions: the
normative specification of Opus is the reference source code of RFC 6716 Appendix A, which is read as the
specification (owner decision 2026-12-26) and never copied. The other is AAC-LC, whose standard is not
available to the project: the 3GPP source below is read in its place (owner decision 2026-12-27), never copied. Each entry records the edition, where it was
obtained and what it governs.

| Standard | Edition | Obtained | Governs | Status |
|---|---|---|---|---|
| Multimedia Programming Interface and Data Specifications 1.0 (IBM/Microsoft), RIFF and WAVE | 1991-08 | public document | RIFF chunks, padding, `WAVE`, `fmt ` for PCM (1) and IEEE float (3), `LIST`/`INFO` | Used (M1) |
| Multiple channel audio data and WAVE files (Microsoft), WAVEFORMATEXTENSIBLE | 2017 revision | public document | Extensible format, valid bits, channel mask and speaker order, subformat GUIDs | Used (M1) |
| Matroska Media Container Codec Specifications, draft-ietf-cellar-codec-14 | draft 14, December 2024 | IETF datatracker; SHA-256 92034f00263c34f2020b520377e116be4e9537c156006626b6be1e56fbb99636 | `A_PCM/INT/LIT`, `A_PCM/INT/BIG`, `A_PCM/FLOAT/IEEE`, `A_MS/ACM`, `A_FLAC`, `A_VORBIS` configuration bytes | Used (M1: PCM; M2: `A_FLAC`) |
| ISO/IEC 14496-12, ISO base media file format (free edition, as for videolib M7); Apple QuickTime File Format | 2015; 2016 | ISO publicly available standards; Apple developer documentation | `sowt`, `twos`, `raw `, `in24`, `in32`, `fl32`, `fl64`, `enda`, `lpcm`, `ipcm`/`fpcm` with `pcmC`, `fLaC`/`dfLa` | Used (M1: PCM; M2: `fLaC`/`dfLa`) |
| RFC 9639, Free Lossless Audio Codec (FLAC) | December 2024 | rfc-editor.org; SHA-256 8906404937771aba300e1f7810534efbb8ef722a5a9970e11beaee858c966a13 | FLAC stream, metadata, frames, subframes, CRCs, MD5, Ogg mapping | Used (M2: native and packets; M3: Ogg mapping) |
| RFC 3533, The Ogg Encapsulation Format Version 0 | May 2003 | rfc-editor.org; SHA-256 f170265303dd32d026611f7e080338d15d5456643d1d4c22f2c32046860c5476 | Ogg pages, lacing, CRC-32, granule positions | Used (M3) |
| RFC 6716, Definition of the Opus Audio Codec, with its Appendix A reference source (extracted from the RFC text, read and not committed) | September 2012 | rfc-editor.org; SHA-256 41caac5240a4a22661efd0031d5b7aee48f3c0bde3b2cdcee8165932e485f98c | Opus packets (§3), the range decoder, SILK, CELT, hybrid and mode transitions; conformance (§6) | Used (M5) |
| RFC 8251, Updates to the Opus Audio Codec | October 2017 | rfc-editor.org; SHA-256 86abdb8c0fa1b0b6e1b9c1f324163ca152a8d2d9debd10461da3d56438489ecd | the corrections to RFC 6716 (SILK stereo state reset, padding parsing, the resampler buffer, the integer wrap-arounds of inverse gains and LSF decoding, the band-energy cap, hybrid folding), the downmix to mono without phase inversion (§10), the new test vectors (§11) | Used (M5) |
| RFC 7845, Ogg Encapsulation for the Opus Audio Codec | April 2016 | rfc-editor.org; SHA-256 c2e6041543a315c4944a8cdf47be7c701fae70f380868d8d538f35b6edb08edd | OpusHead, OpusTags, channel mapping families, pre-skip, output gain, granule positions, seeking pre-roll; the Matroska `A_OPUS` CodecPrivate | Used (M5) |
| Vorbis I specification (Xiph.Org Foundation) | 2020-07-04 | xiph.org; SHA-256 (PDF) fa28683850e5da9aadd2d4c2f7c746e3eb115387ca1e1c7cbffd7ea429367d7c | Vorbis headers, codebooks, floors, residues, mappings, windows, inverse MDCT, Ogg mapping, comments | Used (M3) |
| 3GPP TS 26.410, enhanced aacPlus general audio codec: floating-point source (read in place of ISO/IEC 14496-3 subparts 1 and 4, not committed) | release 19 | 3gpp.org, 26410-j00.zip; SHA-256 d42f9ec371ecaa5069576cc2c58f6ae6c040fbcb19455e089013fc3baaca24b4 | AudioSpecificConfig, ADTS, raw data blocks, the AAC-LC tools and their constants | Used (M6) |
| ISO/IEC 14496-26, Audio conformance: bitstreams and reference waveforms | 2010 | ISO publicly available standards; each file pinned in `Audiolib_Fixtures.External` | the expected output of AAC-LC decoding | Used (M6: tests) |

The copies are not committed; the digests identify the editions read.

## AAC and patents

audiolib comes with no patent licence. Patents on AAC-LC are widely described as expired, but this project has
not verified that for any country, and the 3GPP source carries its own notice about third-party rights. Whoever
distributes a product with the decoder must check their own countries. This is a note, not legal advice.
