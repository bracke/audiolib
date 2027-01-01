# Roadmap

| Milestone | Status |
|---|---|
| M0 Repository, rules and foundations | complete |
| M1 PCM and WAV | complete |
| M2 FLAC | complete |
| M3 Ogg and Vorbis | complete |
| M4 Integration and release qualification | complete |
| M5 Opus | complete |
| M6 AAC: the LC, Main, SSR and LTP profiles | complete |
| M7 AC-3 and Enhanced AC-3 | complete |
| M8 Opus in ISO BMFF | complete |
| M9 ALAC | complete |
| M10 MPEG audio (MP3, MP2, MP1) | complete |
| M11 Core Audio files with PCM and ALAC | complete |
| M12 ADPCM (Microsoft and IMA) | complete |
| M13 DTS (the core) | complete |
| M14 AAC in MP4 files (`.m4a`) | complete |
| M15 HE-AAC and HE-AAC v2 | complete |
| M16 TTA, WavPack, AIFF, AU, RF64 and Wave64 | complete |
| M17 Speex | complete |
| M18 AMR | complete |
| M19 DTS-HD: extensions, lossless sound and DTS Express | complete |
| M20 Dolby TrueHD and MLP | complete |
| M21 Extended HE-AAC | complete |
| M22 Mixing down | complete |
| M23 The sound of Flash (its ADPCM, Nellymoser) | complete |
| M24 Windows Media Audio | complete |
| M25 Sound encoders (PCM, FLAC, ALAC) | complete |
| M26 Lossy sound encoders (AAC, Vorbis, Opus) | complete |
| M27 The formats that patents may cover, behind a build option | complete |

## Known limits

- The encoders of AAC, Vorbis and Opus were tuned and compared with a model of hearing, not in listening tests. AAC is Low
  Complexity without intensity stereo; there is no band replication (HE-AAC). Opus uses only its music mode (CELT) with packets of
  20 ms: speech at rates below some 24 kbit/s is better served by an encoder that has the speech mode (SILK). `Best` hardly differs from
  `Normal` for them.
- Windows Media Audio: no encoder but Microsoft's makes Pro, Lossless or Voice, so that these are verified only with published
  samples. Version 1 is verified only with streams that FFmpeg made, as no other was found. The filter at the end of Voice is
  not that of Microsoft's decoder: the published references are as far from it as from FFmpeg's. What is refused is
  listed in `docs/FORMAT_SUPPORT.md`; the dynamic range that Pro streams may state is not applied.
- WavPack: one-bit sound (DSD) is refused; correction files (`.wvc`) are not read, so that a hybrid file plays in its lossy
  quality; samples that are not finite numbers are silent. TTA: encrypted files and more than 24 bits are refused.
- AIFF-C with other compressions than those of `docs/FORMAT_SUPPORT.md` (MACE, QDesign and others) and AU with G.721 to G.726
  are refused. An AIFF sampling rate that is no whole number is rounded, with the warning `aiff_rate_rounded`.
- HE-AAC that neither the configuration nor the first block tells of plays without its upper frequencies, with the warning
  `aac_band_replication`. A stream of one channel plays as two unless its configuration or its first block shows that it
  has no parametric stereo. The noise added by band replication is not always that of a linear decode after a seek.
- Extended HE-AAC: the metadata on loudness and dynamic range are passed over, so that the sound plays as it was coded. Time
  warping, which the profile excludes, is refused, as is speech coding at a core rate above 24 kHz. A stream may bring another
  configuration, but one that changes the rate, the channels or the length of a packet stops it, and the change is not
  crossfaded. Noise differs after a seek. Where the harmonic transposer meets the stereo mode with a residual over
  all coded bands, the order of the two differs from ISO's decoder; no published stream shows which is right.
- A decoder of AAC Main or LTP packets that starts in the middle of a stream is exact only after up to 300 or 128
  blocks. The readers of this crate decode them before a seek's target; a caller with its own container does the same.
- AC-3 at halved sampling rates (Enhanced AC-3 `fscod2`, and the `bsid` 9 and 10 variants, which the
  specification does not describe) is refused; no encoder or stream is known to the project that uses it.
- Enhanced coupling in Enhanced AC-3 is decoded, but no encoder or stream is known to the project that uses it: it is
  tested with generated frames only (`docs/TESTING.md`).
- DTS-HD: several programmes in a substream, a core inside a substream, further substreams, the objects of DTS:X (its channels
  play), and DTS Express with other speakers than 5.1 has or with a band limit of 2/3, 1/3 or 1/8 are refused or left out. No
  published DTS Express stream with audible sound was found to test with. WAVE files that
  hold DTS under the format tag of PCM (as DTS audio CDs do) are read as PCM, which is noise.
- Dolby TrueHD: the sound objects of Dolby Atmos are not used (the channels play), nor are the metadata on loudness and dynamic range.
  A file that has AC-3 frames between the TrueHD units (`.thd+ac3`) loses sync at each of them. The box `dmlp` of ISO BMFF
  is not read; a first unit tells the same.
- A DTS stream that keeps its predictors from frame to frame returns after a seek to the samples of the linear decode only
  within about 10^-6 of full scale.
- MPEG audio: checksums are not checked. A stream whose version, layer or sampling rate changes is read only as far
  as its first kind of frame goes; the others are skipped. MPEG-2 multichannel extensions are ignored: the two
  compatible channels are decoded.
- Core Audio files (`.caf`) are read with PCM and ALAC; other codecs in them are refused.
- MP4 files (`.m4a`, `.mp4`, `.mov`): only AAC in the first sound track is read. Movie fragments, compact sample sizes
  (`stz2`), more than one sample description and encrypted sound are refused. Of an edit list only the first edit with
  media is applied; an empty edit (a delay) and later edits are ignored with a warning.
- Opus forward error correction is not
  used (LBRR data is skipped, as the reference decoder does when FEC is off).
- After an Opus seek, SILK frames do not return exactly to the samples of a linear decode: a decoder reset
  loses state that later frames are coded against, in libopus too (measured: libopus and audiolib differ from
  the linear decode by the same amounts). Seeks are exact in position and give exactly the samples of a
  decoder started 80 ms or more before the target, as RFC 7845 §4.6 requires.
- FLAC streams whose channels, bit depth or sample rate change mid-stream are reported unsupported.
- Chained Ogg links whose codec, channel count or sample rate differ stop the reader at the change: one
  description cannot describe both (docs/SPECIFICATION.md).
- `static-pic` and `relocatable` builds are verified by the gate; nothing in the closure restricts them.
