# Standards

The normative sources of audiolib's behaviour (plan §2.2). Codec and container behaviour is written from
these texts and from mathematics; no implementation's source is read or translated. Each entry records the
edition, where it was obtained and what it governs.

| Standard | Edition | Obtained | Governs | Status |
|---|---|---|---|---|
| Multimedia Programming Interface and Data Specifications 1.0 (IBM/Microsoft), RIFF and WAVE | 1991-08 | public document | RIFF chunks, padding, `WAVE`, `fmt ` for PCM (1) and IEEE float (3), `LIST`/`INFO` | Used (M1) |
| Multiple channel audio data and WAVE files (Microsoft), WAVEFORMATEXTENSIBLE | 2017 revision | public document | Extensible format, valid bits, channel mask and speaker order, subformat GUIDs | Used (M1) |
| Matroska Media Container Codec Specifications, draft-ietf-cellar-codec-14 | draft 14, December 2024 | IETF datatracker; SHA-256 92034f00263c34f2020b520377e116be4e9537c156006626b6be1e56fbb99636 | `A_PCM/INT/LIT`, `A_PCM/INT/BIG`, `A_PCM/FLOAT/IEEE`, `A_MS/ACM`, `A_FLAC`, `A_VORBIS` configuration bytes | Used (M1: PCM; M2: `A_FLAC`) |
| ISO/IEC 14496-12, ISO base media file format (free edition, as for videolib M7); Apple QuickTime File Format | 2015; 2016 | ISO publicly available standards; Apple developer documentation | `sowt`, `twos`, `raw `, `in24`, `in32`, `fl32`, `fl64`, `enda`, `lpcm`, `ipcm`/`fpcm` with `pcmC`, `fLaC`/`dfLa` | Used (M1: PCM; M2: `fLaC`/`dfLa`) |
| RFC 9639, Free Lossless Audio Codec (FLAC) | December 2024 | rfc-editor.org; SHA-256 8906404937771aba300e1f7810534efbb8ef722a5a9970e11beaee858c966a13 | FLAC stream, metadata, frames, subframes, CRCs, MD5, Ogg mapping | Used (M2: native and packets; Ogg mapping M3) |
| RFC 3533, The Ogg Encapsulation Format Version 0 | May 2003 | rfc-editor.org; SHA-256 f170265303dd32d026611f7e080338d15d5456643d1d4c22f2c32046860c5476 | Ogg pages, lacing, CRC-32, granule positions | Planned (M3) |
| Vorbis I specification (Xiph.Org Foundation) | 2020-07-04 | xiph.org; SHA-256 (PDF) fa28683850e5da9aadd2d4c2f7c746e3eb115387ca1e1c7cbffd7ea429367d7c | Vorbis headers, codebooks, floors, residues, mappings, windows, inverse MDCT, Ogg mapping, comments | Planned (M3) |

The copies are not committed; the digests identify the editions read.
