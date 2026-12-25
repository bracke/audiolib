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
| `unsupported_container` | A recognised container that is not supported (RF64, AIFF, MPEG audio; FLAC and Ogg until M2 and M3). |
| `unsupported_codec` | A codec that is not supported (a compressed WAV format tag, a known non-PCM identifier). |
| `unsupported_feature` | A supported codec using an unsupported feature (non-interleaved `lpcm`). |
| `malformed` | The input violates its specification. |
| `truncated` | The input ends inside a structure. |
| `integrity_error` | A normative checksum does not match (from M2). |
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
| `config_bad_private` | `malformed` | The configuration bytes of an identifier are malformed (`enda`, `pcmC`, WAVEFORMATEX). |
| `config_mismatch` | warning | Configuration bytes disagree with the container's channels, rate or bits; the bytes win. |
| `seek_out_of_range` | `invalid_argument` | The seek target is past the last frame. |
