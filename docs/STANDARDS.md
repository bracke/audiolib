# Standards

The normative sources of audiolib's behaviour (plan §2.2). Codec and container behaviour is written from
these texts and from mathematics. No implementation's source is copied or translated. Sources of four codecs are read
as the description of their format, because there is no other or the standard is not available to the project: the
reference source of RFC 6716 for Opus and the 3GPP source for AAC-LC (owner decisions 2026-12-26 and 2026-12-27),
Apple's source for ALAC (owner decision 2026-12-27), and minimp3 for MPEG audio (plan §1.1).
Each entry records the edition, where it was
obtained and what it governs.

| Standard | Edition | Obtained | Governs | Status |
|---|---|---|---|---|
| Multimedia Programming Interface and Data Specifications 1.0 (IBM/Microsoft), RIFF and WAVE | 1991-08 | public document | RIFF chunks, padding, `WAVE`, `fmt ` for PCM (1) and IEEE float (3), `LIST`/`INFO` | Used (M1) |
| ITU-T G.711, Pulse code modulation (PCM) of voice frequencies | 1988-11 | ITU, free of charge; SHA-256 4348b527fbb1488677503d3b0f65094fb8a4b01e159ce01d7adbc29d5efdc556 | tables 1 and 2: the values of A-law and mu-law samples | Used (M1) |
| Recommended Practices for Enhancing Digital Audio Compatibility in Multimedia Systems (IMA Digital Audio Focus and Technical Working Groups) | revision 3.00, October 1992 | public document; SHA-256 7bd6baca247c26fd0389eb1a229c329b5d051efe4edf3bea4e4da4aa5b2eee45 | section 6: the IMA ADPCM decoder, its step and index tables | Used (M12) |
| Microsoft ADPCM and IMA ADPCM in WAVE (Multimedia Data Standards Update; Microsoft Learn); IMA ADPCM in QuickTime (Apple QuickTime File Format) | 1994; 2016 | public documents and descriptions of them | the blocks of format tags 2 and 17 and of `ima4`, the coefficients and step adaptation of Microsoft ADPCM | Used (M12) |
| Multiple channel audio data and WAVE files (Microsoft), WAVEFORMATEXTENSIBLE | 2017 revision | public document | Extensible format, valid bits, channel mask and speaker order, subformat GUIDs | Used (M1) |
| Matroska Media Container Codec Specifications, draft-ietf-cellar-codec-14 | draft 14, December 2024 | IETF datatracker; SHA-256 92034f00263c34f2020b520377e116be4e9537c156006626b6be1e56fbb99636 | `A_PCM/INT/LIT`, `A_PCM/INT/BIG`, `A_PCM/FLOAT/IEEE`, `A_MS/ACM`, `A_FLAC`, `A_VORBIS` configuration bytes | Used (M1: PCM; M2: `A_FLAC`; M7: `A_AC3`, `A_EAC3`) |
| ISO/IEC 14496-12, ISO base media file format (free edition, as for videolib M7); Apple QuickTime File Format | 2015; 2016 | ISO publicly available standards; Apple developer documentation | `sowt`, `twos`, `raw `, `in24`, `in32`, `fl32`, `fl64`, `enda`, `lpcm`, `alaw`, `ulaw`, `ipcm`/`fpcm` with `pcmC`, `fLaC`/`dfLa` | Used (M1: PCM; M2: `fLaC`/`dfLa`) |
| RFC 9639, Free Lossless Audio Codec (FLAC) | December 2024 | rfc-editor.org; SHA-256 8906404937771aba300e1f7810534efbb8ef722a5a9970e11beaee858c966a13 | FLAC stream, metadata, frames, subframes, CRCs, MD5, Ogg mapping | Used (M2: native and packets; M3: Ogg mapping) |
| RFC 3533, The Ogg Encapsulation Format Version 0 | May 2003 | rfc-editor.org; SHA-256 f170265303dd32d026611f7e080338d15d5456643d1d4c22f2c32046860c5476 | Ogg pages, lacing, CRC-32, granule positions | Used (M3) |
| RFC 6716, Definition of the Opus Audio Codec, with its Appendix A reference source (extracted from the RFC text, read and not committed) | September 2012 | rfc-editor.org; SHA-256 41caac5240a4a22661efd0031d5b7aee48f3c0bde3b2cdcee8165932e485f98c | Opus packets (§3), the range decoder, SILK, CELT, hybrid and mode transitions; conformance (§6) | Used (M5) |
| RFC 8251, Updates to the Opus Audio Codec | October 2017 | rfc-editor.org; SHA-256 86abdb8c0fa1b0b6e1b9c1f324163ca152a8d2d9debd10461da3d56438489ecd | the corrections to RFC 6716 (SILK stereo state reset, padding parsing, the resampler buffer, the integer wrap-arounds of inverse gains and LSF decoding, the band-energy cap, hybrid folding), the downmix to mono without phase inversion (§10), the new test vectors (§11) | Used (M5) |
| RFC 7845, Ogg Encapsulation for the Opus Audio Codec | April 2016 | rfc-editor.org; SHA-256 c2e6041543a315c4944a8cdf47be7c701fae70f380868d8d538f35b6edb08edd | OpusHead, OpusTags, channel mapping families, pre-skip, output gain, granule positions, seeking pre-roll; the Matroska `A_OPUS` CodecPrivate | Used (M5) |
| Vorbis I specification (Xiph.Org Foundation) | 2020-07-04 | xiph.org; SHA-256 (PDF) fa28683850e5da9aadd2d4c2f7c746e3eb115387ca1e1c7cbffd7ea429367d7c | Vorbis headers, codebooks, floors, residues, mappings, windows, inverse MDCT, Ogg mapping, comments | Used (M3) |
| 3GPP TS 26.410, enhanced aacPlus general audio codec: floating-point source (read in place of ISO/IEC 14496-3 subparts 1 and 4, not committed) | release 19 | 3gpp.org, 26410-j00.zip; SHA-256 d42f9ec371ecaa5069576cc2c58f6ae6c040fbcb19455e089013fc3baaca24b4 | AudioSpecificConfig, ADTS, raw data blocks, the AAC-LC tools and their constants; band replication and parametric stereo | Used (M6, M15) |
| FFmpeg `libavcodec/aacsbr*.c`, `aacsbrdata.h`, `sbrdsp_template.c`, `aacps*.c` (LGPL), read, not committed (owner decision 2026-12-28) | FFmpeg 9.1 development, 2026-12 | github.com | the numbers of band replication and parametric stereo (codes, the window, the noise, the grouping of bands) and the order of the operations; written anew in Ada | Used (M15) |
| FFmpeg `libavcodec/aactab.c` (LGPL) and FAAD2 `libfaad/specrec.c`, `common.c` (GPL), read for numbers the 3GPP source lacks, not committed (owner decision 2026-12-27) | FFmpeg bce9601c, FAAD2 a3350400 | github.com | the scale factor bands, predictor and noise shaping limits of 64 to 96 kHz, the bands of 960-sample frames; from FAAD2 `ssr*.c`, `syntax.c` also the filterbank, noise shaping limits and gain control syntax of SSR | Used (M6) |
| ETSI TS 102 366, Digital Audio Compression (AC-3, Enhanced AC-3) Standard | V1.4.1, September 2017 | etsi.org; SHA-256 0229e151dfd9f8cec427f234798cac679a66fdec096feecc4d5ce455bbe3cadf | AC-3 and Enhanced AC-3 frames, bit allocation, transforms, dependent substreams, the `dac3` and `dec3` boxes (annex F) | Used (M7) |
| ETSI TS 102 114, DTS Coherent Acoustics; Core and Extensions with Additional Profiles | V1.6.1, August 2019 | etsi.org; SHA-256 29f9e50575e48bfe55222c5f004088af379bc9a6c65274ed975a81dca10647ba | the core: frame headers, side information, code books, quantisation, filters, storage in 14-bit words; the length of extension substreams | Used (M13) |
| FFmpeg `libavcodec/dcadata.c` (LGPL 2.1 or later), for two tables that ETSI TS 102 114 leaves out: the prediction coefficients and the high frequency vectors (owner decision 2026-12-27); `dca_core.c` and `dcahuff.c` were read to check the parser, not copied | commit bce9601c | github.com | the numbers of `Audiolib.Internal.DTS_Vectors` | Used (M13) |
| Apple Lossless Audio Codec: Apple's published source with its description of the magic cookie (read, not committed; Apache License 2.0) | commit c38887c5c5e64a4b31108733bd79ca9b2496d987, May 2016 | github.com/macosforge/alac | the cookie, packet elements, the entropy code, prediction, channel mixing and channel orders | Used (M9) |
| Encapsulation of Opus in ISO Base Media File Format | version 0.8.1 | opus-codec.org | the `dOps` payload | Used (M8) |
| WavPack 4 and 5 Binary File / Block Format | 2020-04 (`WavPack5FileFormat.pdf`) | wavpack.com | block headers, metadata and the packing of the parameters | Used (M16) |
| FFmpeg `libavcodec/wavpack.c`, `wavpack.h`, `tta.c`, `ttadata.c`, `ttadsp.c` (LGPL), read, not committed (owner decision 2026-12-28) | FFmpeg 9.1 development, 2026-12 | github.com | the TTA format, which has no complete published description, and the entropy code and predictors of WavPack, which its format document leaves to its source | Used (M16) |
| Audio Interchange File Format AIFF-C | draft, 1991-08-26 | Apple | chunks and compression types | Used (M16) |
| EBU Tech 3306, RF64: an extended file format for audio | 2009 | tech.ebu.ch | the `ds64` chunk; BW64 (ITU-R BS.2088) has the same | Used (M16) |
| The Speex Codec Manual | 1.2 beta 3, 2007-12-08 | speex.org | the header, the modes and the structure of the decoder | Used (M17) |
| libspeex (BSD licence), read, not committed (owner decision 2026-12-28) | commit `09b569d1` | gitlab.xiph.org | what the manual leaves out: the code books, the order of the bits, the filters of the bands and comfort noise. The code books are tables of numbers of the format | Used (M17) |
| minimp3: a decoder of MPEG-1, MPEG-2 and MPEG-2.5 audio (read in place of ISO/IEC 11172-3 and 13818-3, not committed; CC0 1.0) | commit 43ca0d8b20ff6a03c69de11f355364fc290c0cb7 | github.com/lieff/minimp3 | frame headers, Layers I, II and III, the code tables, band widths and synthesis window of the standard, the `Xing` and LAME headers | Used (M10) |
| ISO/IEC 14496-26, Audio conformance: bitstreams and reference waveforms | 2010 | ISO publicly available standards; each file pinned in `Audiolib_Fixtures.External` | the expected output of AAC-LC decoding | Used (M6: tests) |

The copies are not committed; the digests identify the editions read.

## Patents

audiolib comes with no patent licence. The patents on AC-3 are described as expired by secondary sources, those
on Enhanced AC-3 as expired or about to; sources disagree about AAC-LC. The patents
on MP3 are generally considered expired since 2017, and MP2 is older. This project has not verified any of it
for any country, the patents on DTS have not been looked at beyond the age of the core (1990s), and for AAC the 3GPP source carries its own notice about third-party rights. Whoever
distributes a product with the decoder must check their own countries. The Apache licence of Apple's ALAC source
includes a patent licence for that source; whether it extends to an independent implementation is not established. This is a note, not legal advice.
