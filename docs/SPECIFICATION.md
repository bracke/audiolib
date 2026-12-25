# Specification decisions

Decisions taken while implementing `docs/IMPLEMENTATION_PLAN.md`, with the clause they interpret. The plan
stays normative; this file records how its open points were read.

## Owner decisions

- 2026-12-25: audiolib is a separate crate and starts with PCM, FLAC and Vorbis (plan §1.2).
- **For owner review:** the offline Vorbis oracle of plan §2.3 and §8.2 (FFmpeg with libvorbis, run only by
  `make_vorbis_oracle`, outputs committed and pinned) applies the decision taken for videolib M11 (an offline
  FFmpeg oracle). It is not yet in use; M3 does not start until the owner confirms it applies here.

## WAV (M1)

- **8-bit is unsigned, wider is signed** (RIFF/WAVE 1.0, PCM format). For format tag 1 the container size is
  the bit count rounded up to whole bytes; the significant bits are the top `wBitsPerSample` bits and the
  padding below them is discarded (`pcm_padding_not_zero` when it is not zero).
- **Extensible**: `wBitsPerSample` is the container size and must be a multiple of 8; `wValidBitsPerSample`
  must be in 1 .. container size (0 is read as the container size). Only the PCM and IEEE float subformat
  GUIDs (the `00000000-0010-8000-00AA00389B71` tail) are decoded.
- **Block align must equal channels times container bytes**; a different byte rate is only a warning
  (`wav_bad_format`), since writers get it wrong and it carries no information the layout lacks.
- **A RIFF size beyond the source** is replaced by the source size; **a `data` chunk beyond the RIFF form**
  is cut there (`wav_chunk_overflow`), so files whose writer never patched the sizes still decode. A chunk
  overflowing after both `fmt ` and `data` ends the chunk walk; any other overflowing chunk is malformed. A
  partial final frame is not presented.
- **Duplicate `fmt `/`data`**: the first wins.
- **LIST/INFO tags** are mapped to Vorbis-comment names where one exists (`INAM` TITLE, `IART` ARTIST,
  `IPRD` ALBUM, `ICMT` COMMENT, `ICRD` DATE, `IGNR` GENRE, `ITRK` and `IPRT` TRACKNUMBER, `ISFT` ENCODER,
  `ICOP` COPYRIGHT, `IENG` ENGINEER, `ISBJ` SUBJECT, `IKEY` KEYWORDS); other identifiers keep their four
  characters.
- **Channel positions** come from the extensible mask in WAVE order; without a mask the default positions of
  1 to 8 channels are used; mask bits beyond the channel count are ignored and missing ones are
  `unassigned`.

## PCM floats

- NaN and infinities are replaced by 0.0 with `pcm_non_finite`: a decoder must not hand non-finite values
  to a player, and the validity checks of the build modes require finite values.

## Packet configuration (M1)

- QuickTime `in24`/`in32`/`fl32`/`fl64` are big-endian unless an `enda` atom with value 1 says otherwise.
  `lpcm` flags follow the QuickTime file format (float, big-endian, signed, packed/aligned high); the
  non-interleaved flag is reported `unsupported_feature`.
- `ipcm`/`fpcm` take their bit depth and byte order from the `pcmC` box (ISO/IEC 23003-5 as carried in the
  ISO BMFF sample entry).
- Matroska `A_PCM/INT/LIT` and `A_PCM/INT/BIG` at 8 bits are unsigned (draft-ietf-cellar-codec-14 §A_PCM).
