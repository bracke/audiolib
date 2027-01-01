# Specification decisions

Decisions taken while implementing `docs/IMPLEMENTATION_PLAN.md`, with the clause they interpret. The plan
stays normative; this file records how its open points were read.

## Owner decisions

- 2026-12-25: audiolib is a separate crate and starts with PCM, FLAC and Vorbis (plan §1.2).
- 2026-12-26: the offline Vorbis oracle of plan §2.3 and §8.2 is confirmed by the owner: FFmpeg with
  libvorbis, run only by `make_vorbis_oracle`, outputs committed and pinned by SHA-256 (the decision taken
  for videolib M11). The cases and their provenance are in `tests/fixtures/MANIFEST.md`.
- 2026-12-26: Opus is implemented in all three modes, with the RFC 6716 reference source read as its
  normative specification (never copied); the RFC 8251 test vectors are fetched at test time. AAC was not
  pursued at that time.
- 2026-12-27: AAC is added. The owner allowed the 3GPP TS 26.410 source to be read as its specification, because
  ISO/IEC 14496-3 is not available to the project (plan §1.1); it is never copied.
- 2026-12-27: the owner asked for the remaining common codecs except HE-AAC. AC-3, Enhanced AC-3 and Opus in ISO BMFF
  follow from public specifications (M7, M8). MP3 and MP2 follow in M10.
- 2026-12-27: the owner allowed Apple's published ALAC source to be read as the specification of ALAC, which has no
  other (plan §1.1); it is never copied (M9).
- 2026-12-27: the owner pointed out that the rule to work only from normative specifications is not theirs. MPEG audio
  is therefore written from minimp3, which its author gave to the public domain (CC0), without copying it (plan §1.1).
- 2026-12-27: the owner asked for ADPCM and DTS, and to leave out TrueHD, WavPack, TTA, Speex, Musepack and RealAudio
  (M12, M13). ETSI TS 102 114 leaves out two tables of numbers, the prediction coefficients and the vectors of the high
  subbands (its clauses D.10.1 and D.10.2); the owner allowed them to be taken from FFmpeg (`docs/STANDARDS.md`).

- 2026-12-28: the owner asked for the formats left out before, HE-AAC included, and allowed open decoders to be read where a
  format has no freely available specification; nothing is copied. TTA and WavPack (M16) and Speex (M17), left out on
  2026-12-27, follow from it, as do AMR (M18), TrueHD (M20), Extended HE-AAC (M21), Nellymoser (M23) and Windows Media Audio (M24).
- 2027-01-01: the formats whose patents are valid or whose state is unclear are behind the build variable `MEDIA_PATENTED_FORMATS`, off by
  default (M27). The owner first asked to remove them, and then for all of them back behind a switch. A codec that is left out is refused
  where a stream is opened (`Audiolib.Internal.Optional_Formats`), before its setup is looked at; eight channels of a `dtsh` track
  without a first frame are described as the six of the core, and the length of a DTS-HD file counts at the core's rate.

## WAV (M1)

- **8-bit is unsigned, wider is signed** (RIFF/WAVE 1.0, PCM format). For format tag 1 the container size is
  the bit count rounded up to whole bytes; the significant bits are the top `wBitsPerSample` bits and the
  padding below them is discarded (`pcm_padding_not_zero` when it is not zero).
- **Extensible**: `wBitsPerSample` is the container size and must be a multiple of 8; `wValidBitsPerSample`
  must be in 1 .. container size (0 is read as the container size). Only the PCM, IEEE float, A-law and
  mu-law subformat GUIDs (the `00000000-0010-8000-00AA00389B71` tail) are decoded as samples.
- **A-law and mu-law** (ITU-T G.711 tables 1 and 2) are PCM with companded samples of 8 bits. The tables give
  13-bit and 14-bit values; the buffer holds them times 8 and times 4, as 16-bit integers.
  `Description.Bits_Per_Sample` is therefore 16. A format that states other than 8 bits is malformed, except in
  `alaw` and `ulaw` sample entries, where the field is ignored: writers put 16 there.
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
  logical stream that begins with a Vorbis identification header, an OpusHead, a Speex header or an Ogg FLAC first packet is
  decoded; the others (Theora, a second audio stream) are reported (`ogg_stream_ignored`). At most 32
  streams per link and 4096 links are accepted (`over_limit`). A link without Vorbis, Opus, Speex or FLAC is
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

## Opus (M5, RFC 6716, RFC 8251, RFC 7845)

- **Source of the specification**: the RFC 6716 prose and its Appendix A reference source, read as the
  normative definition (owner decision 2026-12-26). The decoder is written for audiolib in Ada; the
  reference's fixed-point SILK arithmetic is reproduced exactly (bit-exact final ranges), CELT is decoded in
  floating point, as the reference's float build does, so its output is compared by `opus_compare`.
- **Output** is 32-bit float at 48 kHz, whatever the OpusHead input rate (which is only informative), with
  the output gain applied as 10^(gain / 5120) (Q7.8 dB, RFC 7845 §5.1). Positions are those of the Vorbis
  order for mapping families 0 and 1 and `Unassigned` for other families.
- **Mono**: a one-channel decoder disables CELT phase inversion. RFC 8251 §10 allows it and recommends it
  for a mono downmix; with it, intensity-stereo frames downmixed to mono cancel. Compliance is tested
  against the `m.dec` references for mono and the `.dec` references for stereo; either set is conformant
  (RFC 8251 §11).
- **Conformance test**: the decoder's float output is scaled by 32768, rounded to the nearest integer (half
  away from zero) and saturated to 16 bits, the form of the `.dec` references, before `opus_compare` (RFC 6716 §6.1, in Ada in
  `Audiolib.Testing.Opus_Compare`); the final range must equal the `.bit` value for every packet after the
  first. A zero-length entry of a `.bit` file is a lost packet and is concealed. Every vector must reach the
  recommended quality of 90, not only 0.
- **OpusHead** (RFC 7845 §5.1): a version of 16 or more is `unsupported_feature` (an incompatible major
  version); versions 0 to 15 are read, ignoring bytes after the fields of version 1. Family 0 needs 1 or 2
  channels, family 1 needs 1 to 8; families 2 to 254 are read like 255 (the table, no positions). The
  mapping must name existing streams or 255 (silence); more than 255 decoded channels is malformed. The
  second header packet must be OpusTags; its body is a Vorbis comment block without a framing bit.
- **Multistream packets** (RFC 6716 Appendix B): the first N − 1 streams are self-delimited. A packet
  shorter than 2 N − 1 bytes, or whose streams decode to different durations, is invalid.
- **Granules** (RFC 7845 §4): the origin of a link is the granule of the first audio page that ends a
  packet less the durations of its packets; the PCM sample at granule g is g − origin − pre-skip. A
  negative origin is malformed unless that first audio page also ends the stream (the origin is then 0); an
  end-of-stream granule smaller than the pre-skip is malformed. The last granule trims the end.
- **Damaged packets** (`opus_bad_packet`) give no samples; in Ogg the following samples keep their
  positions (the skipped packet's duration, or the next granule when its duration cannot be read). A frame
  whose SILK values leave the range the reference's arithmetic is defined for (its non-wrapping operations
  are undefined there, so no valid stream reaches it) raises `Stream_Overflow`, which the elementary decoder
  reports as an invalid packet and answers with a reset; every other check stays a program error.
- **Concealment** of lost packets is internal: the elementary decoder conceals as the reference does (not
  normative, RFC 6716 §4.4) for the zero-length entries of the test vectors, while the public decoders do
  not conceal (plan §3.2): a lost or damaged packet leaves a gap of its duration. Two differences protect it from damaged input and cannot change a finite result: the comb filter is the
  identity when both gains are zero, so its taps are not read (the reference reads samples before its
  history when the period is 0); the pitch search compares its squared correlations in `Long_Float`, where
  the reference's floats overflow for a loud history.
- **Seeking** decodes from the first packet that begins after the last page whose granule is at most the
  target granule less 80 ms and the longest packet (3840 + 5760 samples), placed by the next page that ends
  a packet (never the end-of-stream page; the search then steps back a page), or from the start of the link
  when there is no such page, and discards the samples before the target. RFC 7845 §4.6 requires the 80 ms
  pre-roll; the extra 120 ms cover a packet across the page boundary. CELT state converges to the linear
  decode within that pre-roll on the test streams, bit for bit; SILK does not return exactly to it after a
  reset (gains and predictors are coded against state the reset loses), and libopus differs from the
  linear decode by exactly the same amounts. M5-04 therefore requires seeks to give the samples of a decoder
  started at the pre-roll packet, and the linear decode only for CELT.
- **A_OPUS** returns every decoded sample: pre-skip (Matroska CodecDelay) and DiscardPadding are the
  container's, which knows the timeline. For Opus in ISO BMFF (`Opus`), the `dOps` payload is
  rewritten as an OpusHead (its numbers are big-endian, and it has no signature); only version 0 is accepted.
- **The libopus oracle**: FFmpeg's libopus decoder is asked for float output, because its 16-bit output
  soft-clips (opus_decode, not opus_decode_float); outputs are compared within 2^-14. FFmpeg reorders the
  channels of family 1 streams (and of some family 255 layouts) into its own layout order, so family 1 is
  compared through the channel mask order and the family 255 case uses four channels, which FFmpeg keeps
  in stream order.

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

## AAC (M6, ISO/IEC 14496-3 through 3GPP TS 26.410)

- **What was read**: the 3GPP floating-point source, for the syntax, the constants the standard prescribes and
  the order of the tools. `Audiolib.Internal.AAC_Tables` holds those constants as band boundaries and canonical
  code lengths with their symbols; the windows, the noise-shaping coefficients and the transform are computed
  from their formulas. The tests compare with ISO's reference waveforms, not with that source.
- **Output** is 32-bit float, 1024 samples per block, full scale 1.0, not clipped. Every decoded sample is
  returned: an encoder's delay is the container's to remove (an ISO BMFF edit list), and ADTS states none.
- **Windows** follow the window sequence of each block as coded, also where two neighbours do not fit together
  (conformance streams al03 contain such pairs). FFmpeg and FDK-AAC adapt those blocks and differ from ISO's
  reference waveforms there; audiolib equals them.
- **Channel configuration 7** is read as the standard defines it: a centre pair, a left/right pair and a back
  pair. FFmpeg by default assumes mislabelled 7.1 with side channels instead.
- **Channel configurations 11, 12 and 14** are 6.1, 7.1 with side and back pairs, and 5.1 with a pair above the front. 13 (22.2) has more
  channels than the library handles.
- **Program configurations**: elements are matched by tag. A single element is the centre of its area unless the
  area has several, whose positions are then `Unassigned`.
- **Noise substitution** uses random numbers derived from the block's own bytes, so a seek gives exactly the
  samples of a linear decode.
- **Blocks of 960 samples**: the bands are those of 1024 lines cut off at line 960, and those of a short window at line
  120; the windows are the same functions at these lengths. The transform of size 1920 and 240 needs a Fourier
  transform of 480 or 60 points, made of 15 transforms of a power of two.
- **Prediction in the Main profile**: one second-order backward-adaptive lattice predictor for each of the first lines,
  in single precision with the rounding the standard gives, reset by groups and by short blocks. It runs on every long
  block, whether the block uses it or not.
- **Long term prediction** predicts the spectrum from the last two blocks of output and the aliased half behind them,
  through the block's own window and noise shaping. Elements with a common window share the switch, not the lag.
- **Coupling channels** are decoded like others and mixed in: as spectra before or after noise shaping, or, when
  independent, as samples. One that the program configuration does not declare is damage.
- **Seeking**: LTP is exact after at most 128 blocks on the conformance streams and Main after at most 300, when the
  stream has reset every group of predictors. ADTS and WAVE seeks decode 128 and 360 blocks before the target.
- **SSR**: the source read for AAC-LC leaves this profile out. The filterbank (a transform for each of four bands, the odd
  ones with their lines in descending order, merged by a filter of 96 taps), the layout of the gain control data and the
  limits of noise shaping were read in FAAD2, whose gain curve is a stub. How a curve follows from its data (changes of
  eight samples, geometric; levels counted back from the end of the window; the curve of the block before scaled by the
  first level of this one) was worked out so that the aliasing of neighbouring blocks cancels and the curve has no steps,
  and the reference waveforms of ISO/IEC 14496-26 confirm it to the last bit for short windows. Where short windows
  follow a long one without its short slope, only the first of them meets the block before, as in those waveforms.
- **ADTS**: opening reads every frame header, so the length is exact. Checksums are not checked. A damaged block
  gives silence of its length, and so do the blocks behind it in its frame, whose places are not known. A block
  that needs an unsupported tool stops the stream.

## HE-AAC (M15, ISO/IEC 14496-3 through 3GPP TS 26.410)

- **Announcing**: object types 5 and 29, the compatible extension of an AudioSpecificConfig, the Matroska identifiers ending
  in `/SBR`, a container's rate of twice the coded one, or the first block. What is still unknown when a decoder is
  configured counts as absent, since the output rate cannot change later.
- **One channel** gives two, equal ones until parametric stereo comes, unless it is known that none does: it may begin at
  any block.
- **Delay**: the filters delay the sound by 481 frames of the coded rate (ISO/IEC 14496-3 table 1.34). MP4 files leave them
  out at the start, as the times of a container mean the sound without that delay; ADTS files have no times and keep them.
- **Coded rate**: when the output rate equals the coded one, nothing above half of it is made and every other sample is
  given, which equals synthesis with 32 bands.
- **Missing or damaged parameters**: the last levels are held. Before the first header the upper bands stay empty.
- **Levels coded against an earlier block** are not used right after a start or a reset, as that block is not known.
- **Seeking** decodes at least 32 blocks before the target and starts at a multiple of 16, where the place in the table of
  noise is that of a linear decode if the bands never changed. With 960-sample frames that would take 256 blocks.

## Extended HE-AAC (M21, ISO/IEC 23003-3)

- **Configuration**: the rate, the channels and the length of a packet are those of the configuration behind object type 42; what the
  AudioSpecificConfig says before it, or a container, does not count.
- **Starting**: a decoder starts at a unit that is marked independent and gives silence before one. If that unit carries units
  before it (pre-roll), they are decoded first, only when the decoder starts. A seek in an MP4 file looks back up to 4096 packets
  for a unit to start at, 8 packets before the target, or 32 with band replication.
- **Delay**: samples are given as the units come; the edit list of the file takes the delay away.
- **Loudness and dynamic range**: the extension is passed over and nothing is changed, as with AC-3's compression, DTS and TrueHD.
- **Precision**: spectra, filters and speech in double precision; the phases of parametric stereo in single precision and in the order
  of ISO's decoder, since which way half a circle is turned depends on the rounding.
- **Speech**: the filters of the last frame are kept as corrigendum 1 asks. ISO's waveforms predate it.

## AC-3 and Enhanced AC-3 (M7, ETSI TS 102 366)

- **Output** is 32-bit float, 256 samples per block, full scale 1.0, not clipped. Coefficients go through the
  dynamic range words (`dynrng`), as the text prescribes for a decoder's default; compression (`compr`) and dialogue
  normalisation are left to the caller, who does not see them, and nothing is mixed down.
- **Channels** are ordered left, right, centre, LFE, then the others in channel-mask order. The surround channels
  are `Side_Left` and `Side_Right`; a single one is `Back_Center`. Dual mono is two `Unassigned` channels.
- **Noise** for coefficients without bits comes from a generator that is seeded anew in every frame, so a seek gives
  exactly the samples of a linear decode. No other state but the transform's overlap passes between frames.
- **Access units** are the independent substream 0 with the dependent substreams behind it; their channels replace or
  extend its channels by the channel map. The dynamic range words of the last substream apply to all.
- **Without a configuration** (`A_AC3` in Matroska has none), the layout is the usual one of the channel count; the
  first frame that has others of the same number gives a `config_mismatch` warning and its order is used. A
  frame with fewer channels leaves the others silent; one with channels outside the description is unsupported.
- **Checksums** are verified: `integrity_error` for a packet, silence with a warning in a raw stream.
- **Transient pre-noise processing** is read and ignored: it only shapes the noise ahead of a transient, and the
  text leaves it to the decoder. **Enhanced coupling** is decoded by the amplitudes that ETSI TS 102 366
  V1.4.1 defines; the fields it calls reserved are skipped. A change between the two kinds of coupling must send new
  amplitudes or coordinates.

## ALAC (M9, Apple's published source)

- **Cookies** are accepted alone, behind the version and flags of an `alac` box, in the box, and behind a `frma` box, as
  the source accepts them. A cookie starts with its frame length, never 0, which tells it from version and flags.
- **Channels** keep the order of the elements: centre, left, right, surrounds, LFE; with 8 channels, the pair beside the
  centre comes second. The positions follow from the channel count, as in Apple's encoder; a layout behind the cookie
  is not read.
- **Samples** are integers of the stated depth. A damaged packet that decodes to larger numbers is reduced to it.
- **Stricter than the source**: a packet with fewer channels than stated is refused instead of filled with silence, and
  so are elements of different lengths, uncoded low bits at 16 or 20 bits (the source ignores them) or in raw
  elements, and a 32-bit pair without them (its difference needs 33 bits). No encoder known to the project writes these.
- **Undefined in the source**: prediction with 0 fractional bits is not rounded.
- **Packets** are independent, so a decoder has no state to reset.

## Core Audio files (M11, structures as in Apple's ALAC source)

- **Chunks** may come in any order behind `desc`; the first of each kind counts, unknown ones are skipped. A `data` size
  of -1 runs to the end of the file. The source must know its size.
- **Length**: the packet table's valid frames behind its priming frames. FFmpeg counts a short last ALAC packet as a full
  one, so that packet is decoded once at opening and its own length limits the total.
- **Channel layouts**: a channel mask, and 5.1 in WAVE order. Another layout tag above stereo leaves the positions of PCM
  unassigned; ALAC has its own order.
- **A damaged packet** costs its own frames; the position moves behind it.

## ADPCM (M12)

- **IMA arithmetic**: the difference is the sum of the shifted steps, as the IMA document computes it. FFmpeg multiplies
  once for the blocks of WAVE, so that its samples differ slightly within a block; for `ima4` it adds like audiolib.
- **Block length**: the `wSamplesPerBlock` of the format counts when it is at most what the block's bytes hold.
- **Coefficients**: those in the format count (at most 256 pairs), and without a list the seven standard ones.
- **A short last block** gives its whole frames; of IMA ADPCM in WAVE, whole groups of eight.
- **The end**: a `fact` chunk states the length of a WAVE file. One that is 0 or exceeds the blocks is ignored.
- **`ima4` headers** leave out the lowest 7 bits of the sample. A decoder that has the block before knows them and goes on
  with its own value when the header agrees with it, as QuickTime and FFmpeg do. After a seek or a reset they are not
  known: the samples may differ by up to 127 of 32768 from the linear decode, until a header disagrees.
- **`ima4` packets** in Core Audio files have 34 bytes for each channel; another size in the `desc` chunk is reported and
  not used, since FFmpeg writes 0 or 1 there.
- **A damaged header** makes its block silent, so that the length stays.

## Pieces of a stream (AVI and WAVE, M10)

- **Frames** are found by their headers. A frame is decoded in the piece it ends in, and `Last_Placement` tells where in
  that piece the first one starts (negative when it started earlier).
- **After a reset** the samples that lack the frames before them are returned and counted as `Unsettled`.
- **AAC** in a WAVEFORMATEX with an AudioSpecificConfig behind it may be raw blocks, one in each piece; without one the
  frames are ADTS.

## MPEG audio (M10, read from minimp3)

- **Samples** are floating point with full scale 1.0 and are not clipped: loud streams go beyond it.
- **A frame counts** where it is expected, unless a frame that another one confirms starts within it. Elsewhere it
  needs the confirmation of a following header, a tag or the end of the source. Without a signature at the start, three
  headers in a row within 64 KiB identify the format.
- **The encoder's frame**: a first frame of Layer III with a `Xing` or `Info` header is not decoded. With the
  extension of LAME, the samples it states and the 529 of the decoder's own delay are left out at the start, and the
  padding less 529 at the end, as FFmpeg does. The frame count in the header is not used: the frames are counted.
- **Layer III data** may start up to 511 bytes (MPEG-2: 255) before its frame. A frame whose data was not given is
  silent, with the warning `mpeg_missing_data`; its own data still serves the next ones.
- **Seeks** decode three frames and as many more as the data can come from, so that the samples equal the linear decode.
- **Damaged frames** clear the overlap and the filter history. A stream reader delivers silence of their length.
- **Intensity stereo, last band**: the highest band has no position of its own and takes that of the band below. When
  that band has sound of its own on the right, the middle is used (MPEG-1) or position 0 (MPEG-2). Decoders differ here
  and in other corners of intensity stereo: for two vectors, `l3-test45` and `l3-test46`, FFmpeg 6.1.1, mpg123 and the
  references all disagree with each other. audiolib gives the samples of the references.
- **Channels** may change from frame to frame. The description keeps those of the first frame: one channel serves both
  of two, and two are averaged for one.
- **MPEG-2.5** (8, 11.025 and 12 kHz) is defined by its encoders for Layer III only; other layers are refused.

## DTS (M13, ETSI TS 102 114)

- **Output** is 32-bit float with full scale 1.0, not clipped: the samples of FFmpeg's decoder. The dynamic range gain and
  the dialogue normalisation of the stream are read and not applied, and nothing is mixed down.
- **Channels** are ordered left, right, centre, LFE, then the others in channel-mask order, as for AC-3. Sum and difference
  (arrangement 3) become left and right only when the frame asks for it by its front sum flag; arrangement 4 (Lt/Rt) is left and right.
- **Two misprints** in the tables of V1.6.1 are corrected: in code book D129 the second entry for 37 is the one for -37, and in
  D65 the entries for 31, -31, 32 and -32 have the codes that make the book complete and prefix-free. With them all 62 books
  are complete; FFmpeg decodes the random frames that use them to the same samples.
- **Subbands above the active ones** whose number is below the first vector quantised one are in the stream; they are read and
  silent, as the loops of clause 5.4.1 say.
- **Extensions** (XCH, XXCH, X96, XBR, XLL, LBR), in the core frame or behind it, are passed over by their length.
- **Rates above 48 kHz** and channel counts that a container states are taken as those of the whole stream.
- **Without a first frame** the layout is the usual one of the channel count, 5.1 for seven and eight channels, whose stream has
  such a core; the first packet corrects the order of the same number of channels with a `config_mismatch` warning.
- **Synchronisation**: frames have no usable checksum. Away from the place where a frame is expected, one counts only with the
  rate, arrangement and storage form of the first and another frame, or the end, behind it.
- **Seeking** decodes 16384 samples before the target for the filters and the predictors. A stream may keep its predictors from
  frame to frame; what a wrong start leaves in them fades: in tonal sound to 1 percent of full scale after 4096 samples, and to
  less than 10^-6 after 12288.
- **Damage**: a frame that cannot be decoded gives no samples as a packet and silence in a file.

## DTS-HD (M19, ETSI TS 102 114)

- **What is played**: the lossless sound of a frame, else the core with its extensions, else DTS Express; always the first
  asset of the first extension substream.
- **Description**: a reader looks at up to 32 frames until it finds lossless sound. Lossless streams give integers of 16 or 24
  bits, all others float samples. A packet decoder knows the first frame only, or the container's rate and channel count.
- **Stand-in**: where a lossless stream has no usable lossless part, the core plays with straight lines between its samples up
  to the stream's rate; its surround channels are the side ones of a larger layout. A warning says so.
- **Limits**: a stream of more channels than `Max_Channels` is decoded without its height channels, which then stay mixed into
  the others, or as its core; one beyond `Max_Sample_Rate` as its core.
- **Pieces of a stream** (AVI) are joined into frames with all their substreams, at the rate and in the numbers of the
  stream. Substreams count as frames of their own only in a stream without a core. `Examine` learns the stream from a
  piece that starts with a frame.
- **DTS-HD files**: the chunk `AUPR-HDR` gives the delay of the encoder, which is left out at the start, and the length.
- **DTS Express**: the specification lists the window of the filter bank for 128 lines; for 64 and 32 it is calculated from the
  same formula, since only then do the squares of its halves add up to one. The value of the low frequency channel is limited to
  1.3 as the specification says. An embedded stereo downmix is played instead of the full layout. The noise in empty bands
  starts anew after a seek.

## TTA, WavPack, AIFF, AU, RF64 and Wave64 (M16)

- **TTA**: a packet is one frame of `rate * 256 / 245` samples; its checksum must fit. In a file the header says how long the last
  one is. A packet alone does not: it is decoded to its end, and the bits that fill up its last byte may give up to seven
  frames more, which the container's times cut off.
- **TTA and WavPack in damaged files**: a frame that cannot be decoded, or whose checksum is wrong, gives an error once and is
  passed over; the position goes on by its length.
- **WavPack** exponents and logarithms come from the formulas that the tables of the format round; every value equals them.
  Blocks of one frame are joined by the flags of its first and last block. A block may state another number of samples than
  the file's header; the blocks count. The bits below the coded ones come in two kinds; the newer says how wide the widest number
  is, or how many low bits are zeros, and leaves those bits out.
- **WavPack lossy** blocks give what they hold: the correction file is not looked for. 32-bit float samples are returned as
  they are, but numbers that are not finite become 0.
- **WavPack in Matroska** has no block headers, only the sample count, flags, checksum and, with several blocks, their size.
  `Decoders.Examine` tells the sample format from the first packet, since a container often states 16 bits for all.
- **Tags**: an APE tag at the end goes before an ID3 version 1 tag. Items of binary data and links are left out.
- **AIFF**: `COMM` may follow `SSND`. Sample sizes that are no multiple of 8 stand in the upper bits of their bytes. The sampling
  rate, an 80-bit number, is rounded to whole hertz with a warning. `sowt` is little-endian at every width. The frames of `ima4` are
  packets of 64 samples.
- **AU**: a size of 16#FFFF_FFFF# means up to the end; the bytes between header and samples are a comment.
- **RF64 and BW64**: sizes of 16#FFFF_FFFF# are taken from the `ds64` chunk, which must come first. **Wave64** chunks have GUIDs, sizes that
  include their header, and an alignment of 8. Both hold everything WAVE files do.
- **Files are opened unshared** (`shared=no`): GNAT's shared files have one position in common, so that two readers of a file
  would read each other's places.

## Speex (M17)

- **What is decoded**: bit stream version 4 in narrow, wide and ultra-wide band at every bit rate, variable rate, detected silence
  and its comfort noise, intensity stereo, and in-band requests, which are passed over. Samples are not clipped.
- **Exactness**: libspeex takes the cosines of its spectral pairs from a polynomial and measures the loudness of comfort noise over
  samples that its buffer still blanks. Both are part of what encoders expect, so they are done the same way. The enhancement
  filter is on, as in libspeex.
- **Length in Ogg**: a granule counts what the encoder was given. The decoder returns that later by the delay of its filters (40,
  80 or 160 samples; with the encoder's 80, 223 or 509), which is left out at the start. When the encoder did not code the last of
  the sound, the filters are run on with silence for up to that delay.
- **Seeking** decodes half a second and two packets before the target. Comfort noise is random and starts anew, so that it differs
  after a seek, by less than 0.005 of full scale in the tests.
- **Packets**: the header may stand anywhere in the private data. Without one the band follows the rate, as every encoder
  picks it (up to 12.5 kHz narrow, up to 25 kHz wide), and a packet is decoded to its end. The delay of the filters is not taken
  off packets; `Decoders.Latency` tells it.
- **Damage**: a packet that names a mode that does not exist, or ends within a frame, gives an error and no samples; the position
  goes on by its length.
- **Not read**: Speex in WAVE files; the packets of `A_MS/ACM` and WAVEFORMATEX with format tag 16#A109# are decoded.

## AMR (M18, 3GPP TS 26.071 and TS 26.171 series)

- **Exactness**: the standard defines the decoders by their fixed-point arithmetic, so they are done in the same saturating integer
  operations and give the same samples to the last bit. OpenCORE, whose samples the tests hold, differs from the 3GPP source by one step
  (8 of 32768) in narrowband comfort noise; the 3GPP source is followed.
- **Samples** are `Integer_Samples` of 16 bits. The narrow band has 13 significant bits in them.
- **Files** (RFC 4867 section 5): the length is the number of frames times 20 ms. The padding of the header bytes is passed over when it
  is the same throughout. After bytes that are not frames, reading goes on at the next four frames in a row (`amr_lost_sync`); the time
  of what was lost is not known and not filled in.
- **Channels** have the speakers of RFC 3551 section 4.1.
- **3GP**: a track has one channel, whatever its sample entry says (TS 26.244 prescribes two there). The first packet tells how many
  frames each holds; a shorter one ends in silence.
- **Damaged frames**: a frame marked as damaged (Q = 0) or lost is concealed as TS 26.091 and TS 26.191 describe. A packet that cannot be
  taken apart gives an error and no samples; in 3GP files, silence of its length.
- **Seeking** decodes two seconds before the target. The upper band of AMR-WB is noise of a generator that moves on by 320 numbers a
  frame; a seek winds it on, so that this noise is the same. Comfort noise is random and starts anew: it differs, and the speech right
  behind it a little, by up to 0.03 of full scale in the tests.
- **Wave formats**: tag 16#0057# is the narrow and 16#0058# the wide band. FFmpeg writes the unregistered 16#0038# for the narrow band,
  so that is read as well.
- **Not read**: AMR in WAVE files, and AMR-WB+ (`sawp`), which is another codec.

## Dolby TrueHD and MLP (M20)

There is no freely available description of the whole format: it was learnt from FFmpeg's decoder, by the owner's permission of
2026-12-28 (`docs/STANDARDS.md`). Nothing of it is copied but the numbers of the format: the table of noise and the orders of channels.

- **What is played**: the last substream that is sound, which has all channels; those before it only where it builds on them. A
  fourth substream holds the objects of Dolby Atmos and is not read. Substreams that are not needed are not decoded at all, so that
  damage in them does no harm.
- **Samples** are `Integer_Samples` of the depth that the stream states: 24 bits for TrueHD, 16, 20 or 24 for MLP. A 20-bit stream has
  zeros below its 20 bits, which are left out.
- **Channels** come in the order of the `Speaker_Position` values, as in all of this crate.
- **Major syncs**: decoding can only start at one. A packet decoder gives silence for the units before the first after `Reset`, so that
  the times of the packets stay right; there are at most 128 units between two, 107 ms.
- **Without a first unit** as the setup the rate and the number of channels are the container's, with the usual positions of that number.
  A stream with other positions gives a `config_mismatch` warning, one with other channels or rate `unsupported_feature`. When neither
  16 nor 20 bits are stated, 24 are described, and a stream with fewer gives the upper ones of them.
- **Raw streams** are walked through when they open, which gives the length and an index of the major syncs. The mark at the end of a stream
  can shorten its last unit. The parity of a unit's header and the header behind it decide whether something is a unit; elsewhere only a
  major sync, with its checksum, is trusted.
- **Damaged units** have a parity byte and a checksum for each substream. They and those behind them up to the next major sync become silence of
  their length (`mlp_bad_unit`). A checksum over the sound itself, which the encoder sends with each restart, is compared; when it differs
  there is a warning (`mlp_check_failed`), and the sound is given as it is.
- **A stream that changes** its rate, bits or channels ends there with `unsupported_feature`.

## Mixing down (M22, ITU-R BS.775-4)

- **Gains** for left, right, centre and two surround channels are those of Annex 4, Table 2: centre and surround times 0.7071, low
  frequencies left out. A mix to mono adds both sides times 0.7071. The recommendation covers no other channels; `Audiolib.Mixing`
  lists what this crate does with them: on their side in full in front and times 0.7071 elsewhere, those in the middle of the
  back and above times 0.5 on both sides.
- **Loudness**: by default the gains are divided by the largest sum of a side, so that a mix never leaves the nominal range; a
  5.1 mix is then 7.7 dB quieter than with the published gains (`Published`), which can clip.
- **Streams' own instructions** (the mix levels in AC-3, DTS, AAC and TrueHD streams) are not used.
- **Positions**: 28 loudspeakers have a name; the first 18 values are the bits of a WAVE channel mask.

## The sound of Flash (M23)

- **Names**: `adpcm_swf` and `nellymoser` are names of this project (FFmpeg's), since Flash video has only numbers.
- **ADPCM**: a packet is one record ADPCMSOUNDDATA. After 4096 frames the samples are stated anew. Bits at the end that do not
  make a frame are left.
- **Nellymoser** has one channel, also when a file says two. A packet holds whole blocks of 64 bytes, each two transforms of
  128 lines, of which 124 are coded; what remains after the last block is reported. Samples are 32-bit floats and, for damaged
  energies, limited to 16 times full scale. The first 128 frames fade in, since there is no block before; they are kept.

## Windows Media Audio (M24)

Microsoft has published no description: the format was learnt from FFmpeg's decoders, by the owner's permission of 2026-12-28
(`docs/STANDARDS.md`). Nothing is copied but the numbers of the format.

- **Setup**: the whole WAVEFORMATEX, whose tag tells the version: 0x0160 and 0x0161 for 1 and 2, 0x0162 Pro, 0x0163 Lossless,
  0x000A Voice. The block alignment is the size of a packet; a longer packet is taken as several.
- **Samples** are 32-bit floats; those of Lossless are `Integer_Samples` of 16 or 24 bits.
- **Frames across packets**: a frame can begin in one packet and end in the next, or in a later one. A packet then gives the sound of the
  frames that end in it. The time of a packet belongs to the first frame that begins in it; `Placement` tells the difference.
  FFmpeg does the same. `Drain` gives the second half of the last window.
- **Start**: the first packet gives no sound that only fades in where FFmpeg leaves it out as well. Lossless is silent until the first
  part of a frame that sets its filters up, which can be some packets later.
- **Missing packets** are noticed by the number in the packet's header, where the stream has one. What was kept of a frame is dropped.
- **Noise**: at low rates, versions 1 and 2 put noise in place of quiet lines. It goes on from a table, so that it is another after a seek.
- **Pro**: streams of 7 and 8 channels must state how their channels are coded together, as all known ones do.
- **Lossless** without the lengths of frames cannot pass over a frame that it cannot decode yet; decoding then goes on at the next packet.
- **Voice**: its last filter (Wiener) is done with the magnitudes alone. FFmpeg gives it a phase whose computation is inconsistent, and the
  published references are nearest without one. Which filter Microsoft's decoder has is not known.

## Encoded artwork

`Audiolib.Pictures.Embedded` accepts a random-access source and a callback. The callback
borrows the original encoded image bytes for the duration of its call. It can copy or decode
them and set Accepted to stop the search. The scanner uses a bounded 4 MiB scratch buffer
and skips MP4 media payloads. Application code owns image decoding and image dimension limits.
The foundation suite checks an APIC frame at every truncation boundary.

## Sound encoders (M25)

- **FLAC**: a block is encoded with every fixed predictor and, above `Fast`, with linear prediction (Levinson-Durbin on a windowed
  autocorrelation, coefficients of 14 bits), and the smallest is kept; a block that none makes smaller is stored as it is. Bits that are zero in
  every sample are left out. The predictors are searched in floating point, which may choose differently on another
  processor; the samples given back are the same. STREAMINFO has the MD5, sizes and length after `Finish`; before, they are zero, which
  the format defines as unknown.
- **ALAC**: the coefficients adapt as the decoder's do and are carried from packet to packet, starting anew where a packet is stored as it
  is. Its cookie is the 24 bytes without a layout; the channels are put into Apple's order for their number, and another set of
  loudspeakers is refused (`unsupported_feature`).
- **PCM** in floating point takes integers as well, divided by the full scale. A-law and mu-law give the nearest code.
- **A mistake of the FLAC decoder, found by this milestone**: a residual with the longest unary part the format allows (its quotient equal to the limit) was
  refused as damaged. It occurs only with samples of about 31 bits at full scale.

## Lossy sound encoders (M26)

- **Hearing**: one model serves all three. The spectrum is summed over the codec's own bands; each hides noise below its own energy (more
  below noise than below tones, by the flatness of the band) and spreads to its neighbours; the threshold in quiet is the least.
  Steps are chosen so that the noise in every band is about the same number of decibels away from what is hidden.
- **Bit rate**: an average. A stream may borrow from and lend to its later packets (about a packet's room for AAC, some seconds for Vorbis
  and Opus). In its first second the Vorbis encoder repeats a packet until it is near its share, as no earlier one tells the right step.
- **AAC**: Low Complexity. Scale factors and code books are chosen together, by the price of noise in bits. Lines are predicted from
  those below them (temporal noise shaping) only where the sound itself is uneven in time and the gain is not beyond that: pure tones can be
  predicted as well, but the noise would then drown them. Noise substitution is used up to 56 kbit/s for each channel. 7.1 with side and back
  channels is stated by channel configuration 12, layouts that have no number by a program configuration element in the configuration. Configuration 7
  itself is written as the standard means it, with a pair beside the centre, which FFmpeg by default takes for side channels.
- **Vorbis**: blocks of 2048 and 256 samples (smaller at low rates). The floor (type 1) is the curve of steps, so that the residue is small
  integers. The code books were trained by the project on its own output for recordings of `flac-test-files` (CC0-1.0)
  (`Audiolib.Internal.Encoders.Vorbis_Books`). A value that would be too large for them raises the steps of its packet.
- **Opus**: CELT frames of 20 ms; surround sound follows RFC 7845 with one step for all streams. Sound at another rate than 48 kHz is
  converted with a windowed sinc (Kaiser), whose delay is taken out. The first 120 frames are the pre-skip.
- **Other machines**: these encoders compute in floating point, so that another processor may choose differently. On one machine the same
  settings and sound give the same stream, whatever the sizes of the buffers.
