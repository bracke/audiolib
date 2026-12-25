# Statuses and diagnostics

Statuses are the outcome of an operation; diagnostics explain it. Both are stable enumerations: consumers
localise from the value, and `Status_Image`/`Code_Image` give lower-case development strings for logs.

Every diagnostic has a severity (`information`, `warning`, `error`), an optional byte offset, an optional
sample-frame position and a bounded UTF-8 detail (160 bytes, cut at a character boundary). A list holds at
most 32 diagnostics and counts the ones it dropped. A reader's list describes its last operation only.
`check_all` verifies that every value below is listed here.

## Statuses

| Status | Meaning |
|---|---|
| `ok` | Success. |
| `end_of_stream` | No more frames; stable on repetition. |
| `unknown_format` | The bytes match no known container. |
| `unsupported_container` | A recognised container that is not supported (RF64, AIFF, MPEG audio; Ogg until M3). |
| `unsupported_codec` | A codec that is not supported (a compressed WAV format tag, a known non-PCM identifier). |
| `unsupported_feature` | A supported codec using an unsupported feature (non-interleaved `lpcm`; a FLAC stream whose channels, bit depth or rate change). |
| `malformed` | The input violates its specification. |
| `truncated` | The input ends inside a structure. |
| `integrity_error` | A normative checksum does not match: a FLAC frame header CRC-8 or frame CRC-16 (that read only; decoding continues at the next frame), or the STREAMINFO MD5 at the end of the stream. |
| `over_limit` | A limit of the limit set was reached; nothing was allocated for it. |
| `out_of_memory` | An allocation failed. |
| `io_error` | The source reported an error, or a file could not be opened. |
| `not_seekable` | The source or stream cannot seek. |
| `invalid_argument` | An argument is out of its documented range (a seek past the end, invalid limits). |
| `invalid_state` | The call is not allowed in the current state (reading a closed reader, decoding unconfigured). |

## Diagnostic codes

| Code | Status it accompanies | Meaning |
|---|---|---|
| `no_diagnostic` | — | No condition (the default value of a record). |
| `generic_malformed` | `malformed` | Reserved for violations no specific code describes; not emitted by the PCM paths. |
| `generic_truncated` | `truncated` | Reserved for structures cut short that no specific code describes. |
| `generic_unsupported` | `unsupported_codec`, `unsupported_feature` | A feature outside the supported subset (a codec that is recognised but not decoded, non-interleaved `lpcm`). |
| `generic_limit` | `over_limit` | A bound of the limit set: channels, sample rate, packet bytes, block frames, decoder memory. |
| `out_of_memory_condition` | `out_of_memory` | Reserved for allocation failures that carry diagnostics. |
| `invalid_utf8_replaced` | warning | Invalid UTF-8 in a tag was replaced by U+FFFD. |
| `field_truncated` | warning | A tag value was cut at `Max_Tag_Bytes` on a character boundary. |
| `tag_limit` | warning | More tags than `Max_Tags`, or tag bytes over `Max_Metadata_Bytes`; the rest were skipped. |
| `source_open_failed` | `io_error` | The file could not be opened. |
| `source_read_failed` | `io_error` | The source reported a read error. |
| `source_short_read` | `truncated` | The source ended before a structure did. |
| `source_too_large` | `over_limit` | The source is larger than `Max_Input_Bytes`. |
| `detect_need_more` | `unknown_format` | Too few bytes to recognise a container. |
| `detect_recognised_unsupported` | `unsupported_container` | The container was recognised (RF64, AIFF, MPEG audio, ...) but is not supported. |
| `wav_bad_chunk` | `malformed` | A chunk identifier is not printable ASCII, or the RIFF form is not `WAVE`. |
| `wav_chunk_overflow` | warning, `malformed` | A chunk claims more bytes than the RIFF form or the source holds: the `data` chunk is cut there and chunks after `fmt ` and `data` are dropped (warnings); any other chunk is malformed. |
| `wav_missing_format` | `malformed` | No `fmt ` chunk. |
| `wav_missing_data` | `malformed` | No `data` chunk. |
| `wav_duplicate_chunk` | warning | A second `fmt ` or `data` chunk was ignored. |
| `wav_bad_format` | `malformed`, warning | The `fmt ` chunk is inconsistent: size, block align, zero bits, channels or rate, more valid than stored bits (errors); a byte rate other than rate times block align (warning). |
| `wav_unsupported_format` | `unsupported_codec`, `unsupported_feature` | A compressed format tag or subformat (codec); float samples other than 32 or 64 bits, integer containers over 32 bits (feature). |
| `wav_partial_frame` | warning | The `data` chunk ends inside a frame; the partial frame is not presented. |
| `wav_size_mismatch` | warning | The RIFF size exceeds the source; the source size is used. |
| `pcm_bad_layout` | `malformed` | A PCM layout outside section 3.1 (bits, container size, encoding). |
| `pcm_partial_frame` | `malformed` | A packet does not hold whole frames. |
| `pcm_padding_not_zero` | warning | The padding bits below the valid bits are not zero; they were discarded. |
| `pcm_non_finite` | warning | A float sample was NaN or infinite; it was replaced by 0.0. |
| `config_unknown_identifier` | `unsupported_codec` | The container codec identifier is not known. |
| `config_bad_private` | `malformed` | The configuration bytes of an identifier are malformed (`enda`, `pcmC`, WAVEFORMATEX; an `A_FLAC` CodecPrivate without `fLaC`, a `dfLa` payload other than version 0). |
| `config_mismatch` | warning | Configuration bytes (a WAVEFORMATEX, a FLAC STREAMINFO) disagree with the container's channels, rate or bits; the bytes win. |
| `comment_malformed` | `malformed`, warning | A Vorbis comment block whose vendor, field count or field lengths leave the block (error); a field without a valid `NAME=` or an unreadable `WAVEFORMATEXTENSIBLE_CHANNEL_MASK` is skipped (warning). |
| `flac_missing_streaminfo` | `malformed`, warning | The first metadata block is not STREAMINFO, or there is none (error); a stream that starts at a frame header has no STREAMINFO and no MD5 (warning), and is malformed when its frames do not state bit depth and rate. |
| `flac_bad_streaminfo` | `malformed` | STREAMINFO is not 34 bytes, a second STREAMINFO, block sizes outside 16 to 65535 or minimum over maximum, minimum frame size over maximum, zero rate, bits outside 4 to 32. |
| `flac_bad_metadata` | `malformed`, warning | A metadata block leaves the file or the configuration bytes, or has the forbidden type 127 (errors); a further Vorbis comment block is ignored (warning). |
| `flac_bad_frame_header` | `malformed`, warning | A frame header with a reserved bit, block size, rate, channel or bit depth code, or an invalid coded number; neither `fLaC` nor a frame header at the start (errors); bytes after the frame in a packet (warning). |
| `flac_header_crc` | `integrity_error` | The frame header CRC-8 differs; decoding continues at the next frame. |
| `flac_frame_crc` | `integrity_error` | The frame CRC-16 differs; decoding continues at the next frame. |
| `flac_bad_subframe` | `malformed` | A nonzero padding bit, a reserved subframe type, a predictor order above the block size, the reserved LPC precision code (16 bits) or a negative shift, wasted bits not below the sample size. |
| `flac_bad_residual` | `malformed` | A reserved residual coding method, a partition order the block size does not allow, a Rice value over 2^32 − 2. |
| `flac_sample_overflow` | `malformed` | A predicted, decorrelated or shifted sample outside the range of its bit depth. |
| `flac_property_change` | `unsupported_feature` | The channels, bit depth or sample rate of a frame differ from STREAMINFO (or from the first frame); the reader stops. |
| `flac_block_size` | `malformed` | A block larger than the STREAMINFO maximum or of 65536 samples, or smaller than the minimum before the last frame; the reader stops. |
| `flac_frame_size` | `malformed`, `over_limit` | A frame larger than the STREAMINFO maximum frame size (malformed, the reader stops) or than `Max_Packet_Bytes` (limit). |
| `flac_total_mismatch` | `malformed`, `truncated` | The frames hold more samples than STREAMINFO states (malformed, the reader stops); the stream ends before the STREAMINFO total (truncated). |
| `flac_md5_mismatch` | `integrity_error` | The decoded audio does not match the STREAMINFO MD5. |
| `flac_md5_unchecked` | information | The stream has no MD5, or it was not decoded linearly from its first frame (after a seek). |
| `flac_lost_sync` | warning, `malformed` | Bytes between frames, or before the first frame of a stream without metadata, were skipped to the next frame header (warning); no frame header where one must start (error). |
| `flac_bad_seek_table` | warning | A seek table whose length is not a multiple of 18, a second one, or one that is not ascending, is ignored; seeking bisects instead. |
| `seek_out_of_range` | `invalid_argument` | The seek target is past the last frame. |
