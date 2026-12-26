# Specification decisions

Decisions taken while implementing `docs/IMPLEMENTATION_PLAN.md`, with the clause they interpret. The plan
stays normative; this file records how its open points were read.

## Owner decisions

- 2026-12-25: audiolib is a separate crate and starts with PCM, FLAC and Vorbis (plan §1.2).
- 2026-12-26: the offline Vorbis oracle of plan §2.3 and §8.2 is confirmed by the owner: FFmpeg with
  libvorbis, run only by `make_vorbis_oracle`, outputs committed and pinned by SHA-256 (the decision taken
  for videolib M11). The cases and their provenance are in `tests/fixtures/MANIFEST.md`.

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

## FLAC (M2)

- **Properties are fixed per stream.** A frame whose channel count, bit depth or sample rate differs from
  STREAMINFO (or, without STREAMINFO, from the first frame) is `unsupported_feature`
  (`flac_property_change`), and the reader stops: RFC 9639 §8.2 allows such changes only outside the
  streamable subset, and one description cannot describe them (testbench uncommon 01 to 04).
- **Violations of STREAMINFO stop the reader**: a block larger than its maximum or smaller than its minimum
  before the last frame (`flac_block_size`), a frame larger than its maximum frame size (`flac_frame_size`),
  more samples than its total (`flac_total_mismatch`). They are `malformed` and sticky: later reads repeat
  the status. A total of 0 means unknown (RFC 9639 §8.2).
- **Damaged frames are skipped, not stopped at.** A header CRC-8 or frame CRC-16 mismatch, or a frame whose
  coding is invalid, is reported by that read (`integrity_error` or `malformed`); the next read continues at
  the next frame header found by its sync code and a valid CRC-8 (`flac_lost_sync`). The end of the stream
  then reports `truncated` when samples are missing against the STREAMINFO total.
- **MD5 policy**: the MD5 (RFC 9639 §8.2, over the interleaved little-endian samples in whole bytes) is
  checked when the stream was decoded linearly from its first frame to its end; a mismatch is
  `integrity_error` at the end of the stream. After a seek away from the start it is not checked
  (`flac_md5_unchecked`, information); a seek back to frame 0 starts it again. An all-zero MD5 means none.
- **Streams without metadata** (RFC 9639 §9, e.g. multicast) are read when their frame headers state bit
  depth and sample rate; up to 64 KiB of other bytes before the first frame are skipped. Without a
  STREAMINFO there is no total and no MD5.
- **One read delivers frames of at most one FLAC block**, so a read never decodes more than one frame and
  the decoding room is bounded by the STREAMINFO maximum block size.
- **Seeking**: the seek table point at or before the target (placeholders and points past the end skipped;
  a table that is not ascending is ignored, `flac_bad_seek_table`), else bisection over the file on the
  coded frame or sample numbers, then decoding forward to the exact sample. When a coded position disagrees
  with the samples decoded the seek restarts from the first frame, which is always correct.
- **Coded positions**: a frame's first sample is its coded number when the blocking strategy bit is set, or
  when the minimum and maximum block sizes of STREAMINFO differ (old variable-block encoders, testbench
  subset 27); otherwise it is the frame number times the block size.
- **Packets** (`A_FLAC`, `dfLa`): each packet is one frame; a frame whose properties differ from STREAMINFO
  is `unsupported_feature`, bytes after the frame are a warning, a packet cut inside the frame `malformed`.
  The container's rate, channels and bits are only compared with STREAMINFO (`config_mismatch`).

## Ogg (M3, RFC 3533)

- **Pages** are accepted only with version 0, a valid segment table and a matching CRC-32 (polynomial
  04C11DB7, initial value 0, computed with the CRC field zeroed). A page with a wrong CRC is skipped with the
  packets across it (`ogg_page_crc`, `integrity_error` for that read); bytes that are not a page are skipped
  to the next capture pattern whose page parses (`ogg_lost_sync`); a gap in the sequence numbers of the
  decoded stream drops the packet across it (`ogg_missing_page`). After any such loss Vorbis restarts its
  overlap, so the next packet primes the decoder again, as after a seek.
- **Links and streams**: each link is a group of beginning-of-stream pages and their streams. The first
  logical stream that begins with a Vorbis identification header or an Ogg FLAC first packet is decoded;
  the others (Opus, Speex, Theora, a second audio stream) are reported (`ogg_stream_ignored`). At most 32
  streams per link and 4096 links are accepted (`over_limit`). A link without Vorbis or FLAC is
  `unsupported_codec` (`ogg_no_audio_stream`).
- **Chained links** of the same codec, channel count and sample rate play as one stream; a link that
  differs stops the reader at the end of the earlier link with `unsupported_feature` (`ogg_link_change`),
  because one description cannot describe both. With a known size, every link is found at open (by
  bisection on the serial numbers of each link, then the last granule of its end), which gives the total
  and the description; with an unknown size, links are opened as they come and there is no total.
- **Header placement** follows the mappings: the Vorbis identification header and the Ogg FLAC first packet
  must each be alone on, and end on, the first page; a stream whose first packet spans pages is refused.
  Audio sharing the last header page is accepted with a warning.
- **Granule positions of Vorbis** (Vorbis I §A.2): the samples of a link start at the granule of the
  first page that completes an audio packet, less the samples its packets produce; a first granule smaller
  than those samples discards samples at the start, and the granule of the last page trims the end. When
  the first audio page is also the last (libvorbis' rule for this corner case, which the specification
  leaves open) the start is 0 and only the end is trimmed.
- **Granule positions of Ogg FLAC** are sample counts (the mapping 1.0 uses the number of samples, as
  FFmpeg writes them); frame positions come from the frame headers, which are exact.
- **Seeking** bisects on page granules in the current link, decodes from one page before the target page
  (Vorbis needs the previous packet for its overlap: a margin of three long blocks; FLAC two maximum
  blocks), and decodes forward to the exact sample. The last page of a link is never used as an anchor,
  because its granule is a trim, not a packet end; the search steps back a page instead. When the anchor
  cannot be found the seek decodes from the start of the link, which is always correct.

## Vorbis (M3, Vorbis I specification)

- **Output** is 32-bit float samples (`Float_Samples`, bits 0), in the channel order of Vorbis I §4.3.9;
  positions come from that order, or from a `WAVEFORMATEXTENSIBLE_CHANNEL_MASK` comment.
- **Versions**: a version other than 0 is `unsupported_feature`. Identification, codebook, floor, residue,
  mapping and mode values outside the specification are `malformed`, with the codes of `docs/ERRORS.md`;
  overspecified and underspecified Huffman trees are malformed, except a single entry of length 1.
- **Damaged packets** (an empty packet, a header among the audio, an absent mode, a packet ending before
  its window flags) produce no samples and leave the decoder unchanged (`vorbis_bad_packet`); a packet that
  ends inside its floors or residues decodes the rest as zero (Vorbis I §4.3.1, end-of-packet).
- **Inverse MDCT**: computed through a DCT-IV of size N/2 with a complex FFT of size N/4 (pre- and post-
  twiddles exp(−iπ(k + 1/8)/M)); the test suite checks it against the O(N²) definition of Vorbis I §4.3.7
  at every block size, and its scaling equals libvorbis'.
- **Bounded values**: codebook values, floor 0 coefficients and curves, and floor-times-residue products
  are bounded at ±10^30, so that a hostile stream can neither overflow nor produce non-finite samples (the
  validity checks of every build mode stay on). Real streams never reach the bound.
- **Residue type 2** interleaves by the specification: the vector of all channels is decoded as one, and
  sample i goes to channel i mod channels. libvorbis deinterleaves partitions that do not start at a
  multiple of the channel count from channel 0; the fixture writer therefore uses frame-aligned
  partitions, where both agree, and the difference is not exercised by any encoder we know.
- **Oracle comparison**: FFmpeg's libvorbis decoder outputs 16-bit samples, trunc (v × 32767) of libvorbis'
  single-precision output v. A decode within 2^-14 of s16 / 32767 is equal to the oracle within its own
  quantisation; frame counts must be equal.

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
