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
| `unsupported_container` | A recognised container that is not supported (none at present). |
| `unsupported_codec` | A codec that is not supported (a compressed WAV format tag, a known identifier that is not decoded, an Ogg link without a Vorbis or FLAC stream). |
| `unsupported_feature` | A supported codec using an unsupported feature (non-interleaved `lpcm`; a FLAC stream whose channels, bit depth or rate change; a Vorbis version other than 0; a chained Ogg link of another format). |
| `malformed` | The input violates its specification. |
| `truncated` | The input ends inside a structure. |
| `integrity_error` | A normative checksum does not match: a FLAC frame header CRC-8 or frame CRC-16 (that read only; decoding continues at the next frame), or the STREAMINFO MD5 at the end of the stream; an Ogg page CRC-32 (that page is skipped). |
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
| `detect_recognised_unsupported` | `unsupported_container` | The container was recognised but is not supported (none at present). |
| `wav_bad_chunk` | `malformed` | A chunk identifier is not printable ASCII, or the RIFF form is not `WAVE`. |
| `wav_chunk_overflow` | warning, `malformed` | A chunk claims more bytes than the RIFF form or the source holds: the `data` chunk is cut there and chunks after `fmt ` and `data` are dropped (warnings); any other chunk is malformed. |
| `wav_missing_format` | `malformed` | No `fmt ` chunk. |
| `wav_missing_data` | `malformed` | No `data` chunk. |
| `wav_duplicate_chunk` | warning | A second `fmt ` or `data` chunk was ignored. |
| `wav_bad_format` | `malformed`, warning | The `fmt ` chunk is inconsistent: size, block align, zero bits, channels or rate, more valid than stored bits, A-law or mu-law of other than 8 bits (errors); a byte rate other than rate times block align (warning). |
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
| `ogg_bad_page` | `malformed`, warning | An Ogg page header with a version other than 0, a segment table leaving the input, or a beginning-of-stream page repeating a serial number (errors at the start of a link); a false capture pattern between pages is skipped (warning). |
| `ogg_page_crc` | `integrity_error` | An Ogg page whose CRC-32 differs: the page and the packets across it are dropped, decoding resumes at the next page. |
| `ogg_lost_sync` | warning | Bytes between pages were skipped to the next capture pattern. |
| `ogg_missing_page` | warning | A gap in the page sequence numbers of the decoded stream: the packet across the gap is dropped and Vorbis restarts its overlap. |
| `ogg_bad_packet` | `malformed`, `truncated`, `over_limit`, warning | A header packet out of place, the link ending inside its headers, a packet over `Max_Packet_Bytes` (skipped), audio sharing the last header page (warning). |
| `ogg_no_audio_stream` | `unsupported_codec` | No logical stream of the link begins with a Vorbis identification header, an OpusHead or an Ogg FLAC first packet. |
| `ogg_stream_ignored` | information, warning | Another logical stream of the link (Theora, a second audio stream) is not decoded; pages of an undeclared serial number are skipped (warning). |
| `ogg_link_change` | `unsupported_feature` | A chained link whose codec, channel count or sample rate differs from the first link; the reader stops at the end of the earlier link. |
| `ogg_bad_granule` | warning, `malformed` | A granule position inconsistent with the decoded samples (the last granule before the first sample: an empty link). For Opus (RFC 7845 section 4) `malformed`: the first audio page's granule is less than its packets' duration (and the page does not end the stream), or the end-of-stream granule is less than the pre-skip. |
| `vorbis_bad_header` | `malformed` | A Vorbis header of the wrong type, order or signature, without its framing bit, cut short, or with a nonzero time domain transform. |
| `vorbis_bad_identification` | `malformed`, `unsupported_feature` | Zero channels or rate, block sizes outside 64 to 8192 or the short one above the long one, no framing bit (malformed); a version other than 0 (feature). |
| `vorbis_bad_codebook` | `malformed` | A codebook without its sync pattern, with no dimensions or entries, over- or underspecified, a reserved lookup type, an ordered codebook beyond 32-bit codewords or with more lengths than entries, a single entry whose codeword is not 1 bit. |
| `vorbis_bad_floor` | `malformed` | A reserved floor type, a floor book beyond the codebooks, a floor 0 of rate or bark map size 0, a floor 1 with a repeated X value or more than 65 values. |
| `vorbis_bad_residue` | `malformed` | A reserved residue type, a residue book beyond the codebooks or without a value mapping, more classification combinations than classbook entries. |
| `vorbis_bad_mapping` | `malformed` | A reserved mapping type or nonzero reserved field, a coupling step with equal or absent channels, a channel multiplexed to an absent submap, a submap floor or residue beyond the configured ones. |
| `vorbis_bad_mode` | `malformed` | A nonzero window or transform type, a mode mapping beyond the configured ones. |
| `vorbis_bad_packet` | `malformed` (that packet) | An empty audio packet, a header among the audio, a packet whose mode is absent or that ends before its window flags: no frames, the decoder state is unchanged and decoding goes on. |
| `opus_bad_header` | `malformed`, `unsupported_feature` | An OpusHead without its signature or shorter than its family requires (`malformed`), of a major version above 0 (version 16 or more: `unsupported_feature`), or a second header packet that is not OpusTags (`malformed`). |
| `opus_bad_mapping` | `malformed` | An OpusHead whose channel mapping breaks its family's rules (RFC 7845 section 5.1.1): no channels, family 0 with more than 2 or family 1 with more than 8, no streams, more coupled streams than streams, more than 255 decoded channels, or a table entry naming a stream that does not exist. More channels than `Max_Channels` or a decoder above `Max_Decoder_Memory` give `generic_limit` and `limit_exceeded`. |
| `opus_bad_packet` | `malformed` (that packet) | An empty packet, a packet that breaks a rule of RFC 6716 section 3.4 (R1 to R7, named in the text), a multistream packet shorter than its self-delimited framing needs or whose streams differ in duration, or a frame whose values leave the range the SILK arithmetic is defined for: no frames and decoding goes on (after a frame out of the SILK range, from a reset decoder); in Ogg the following samples keep their positions. |
| `aac_bad_configuration` | `malformed`, `truncated` | An AudioSpecificConfig, program configuration or first ADTS header that is cut off, uses a reserved value or has no channels (`malformed`); an ADTS stream without one complete frame (`truncated`). |
| `aac_unsupported` | `unsupported_feature` | A valid AAC stream that uses what is left out: a profile other than LC, Main, SSR, LTP, HE-AAC on top of them and extended HE-AAC; the channel configurations 8 to 10, 13 (22.2) and 15; in extended HE-AAC time warping, speech above a core rate of 24 kHz, or a new configuration that changes the output. |
| `aac_bad_block` | `malformed`, `truncated` (that packet); warning in ADTS | A damaged raw data block, with the reason in the text. A packet gives no samples; an ADTS reader delivers silence of the same length. |
| `aac_band_replication` | warning | Band replication (HE-AAC) begins in a stream whose configuration did not announce it, and the decoder was not told by `Examine`: the coded part plays without the upper frequencies; reported once. |
| `adts_lost_sync` | warning | Bytes that are not frames of the stream were skipped. |
| `adts_truncated_frame` | warning | The source ends inside an ADTS frame, which is ignored. |
| `ac3_bad_configuration` | `malformed`, `truncated` | A `dac3` or `dec3` payload, or a first AC-3 frame, that is cut off or uses a reserved value; a raw stream without one complete frame (`truncated`). |
| `ac3_unsupported` | `unsupported_feature` | A valid stream that uses what is left out: another version, a halved sampling rate, more than two dependent substreams, or channels or a rate that change to what the description cannot hold. |
| `ac3_bad_frame` | `malformed`, `truncated`, `integrity_error` (that packet); warning in raw streams | A damaged AC-3 frame, with the reason in the text; `integrity_error` when its checksum is wrong. A packet gives no samples; the raw reader delivers silence of the same length. |
| `ac3_lost_sync` | warning | Bytes that are not AC-3 frames were skipped. |
| `ac3_truncated_frame` | warning | The source ends inside an AC-3 frame, which is ignored. |
| `dts_bad_configuration` | `malformed`, `truncated` | A first DTS frame that is cut off or uses a reserved value, a raw stream without one complete frame (`truncated`), or a DTS-HD file without the chunk `STRMDATA`. |
| `dts_unsupported` | `unsupported_feature` | A stream that uses what is left out: another version, a user-defined channel arrangement, sound of a kind that the specification does not define, several programmes without a core, or channels or a rate that change to what the description does not hold. |
| `dts_bad_frame` | `malformed`, `truncated` (that packet); warning in raw streams | A damaged DTS frame, with the reason in the text. A packet gives no samples; a raw stream delivers silence of the frame's length. As a warning also a frame that plays in part, as when the core stands in for damaged lossless sound. |
| `dts_lost_sync` | warning | Bytes that are not DTS frames were skipped. |
| `dts_truncated_frame` | warning | The source ends inside a DTS frame, which is ignored. |
| `alac_bad_configuration` | `malformed` | A magic cookie shorter than 24 bytes, or one whose frame length, entropy parameter, channel count or sampling rate is 0. |
| `alac_unsupported` | `unsupported_feature` | An ALAC version other than 0, a bit depth other than 16, 20, 24 or 32, or more than 8 channels. |
| `alac_bad_packet` | `malformed`, `truncated` (that packet) | A damaged ALAC packet, with the reason in the text; it gives no samples. |
| `mpeg_bad_configuration` | `invalid_argument`, `truncated` | A rate or channel count that MPEG audio does not have, or a stream without a complete frame. |
| `mpeg_unsupported` | `unsupported_feature` (that packet) | A frame with another sampling rate than its stream. |
| `mpeg_bad_frame` | `malformed`, `truncated` (that packet) | A damaged MPEG audio frame, with the reason in the text; packets give no samples, a stream reader delivers silence and goes on. |
| `mpeg_missing_data` | none | A Layer III frame needs data of frames that were not given (after a cut, a reset or damage); it is silent. |
| `mpeg_lost_sync` | none | Bytes between MPEG audio frames were skipped. |
| `mpeg_truncated_frame` | none | The source ends inside an MPEG audio frame, which is ignored. |
| `adpcm_bad_configuration` | `malformed`, `invalid_argument` | ADPCM without a rate or channels, Microsoft ADPCM of more than two channels, blocks no longer than their headers, or a list of coefficients that is cut short. |
| `adpcm_unsupported` | `unsupported_feature` | ADPCM codes of other than 4 bits. |
| `adpcm_bad_block` | warning | An ADPCM block whose header names a coefficient pair or a step that does not exist; it is silent. |
| `adpcm_partial_block` | `malformed`, warning | An ADPCM packet shorter than the header of a block (malformed), or one that ends inside a block, which is decoded as far as it goes (warning). |
| `flash_bad_configuration` | `invalid_argument` | Flash ADPCM or Nellymoser without a sample rate, or ADPCM of other than one or two channels. |
| `flash_bad_packet` | `malformed`, warning | A packet of Flash sound without a sample (malformed), or a Nellymoser packet that ends inside a block, whose whole blocks are decoded (warning). |
| `wma_bad_configuration` | `malformed` | A WAVEFORMATEX that no stream of Windows Media Audio can have, or one that is cut off. |
| `wma_bad_packet` | `malformed`, `truncated` (that packet) | A packet of Windows Media Audio that is damaged or shorter than the packets of its stream. |
| `wma_missing_packet` | warning | The number of a packet of Windows Media Audio shows that others are missing before it; its own frames are decoded. |
| `wma_unsupported` | `unsupported_feature` | A feature of Windows Media Audio that is not known or not supported: more than 8 channels, frames of 16384 samples, arithmetic coding or the last linear filter in Lossless, music inside Voice. |
| `tta_bad_header` | `malformed`, `integrity_error`; warning | A TTA header with a field out of range, or whose checksum or that of the frame sizes is wrong; as a warning, a file that ends before its frames do, which is read up to its last whole one. |
| `tta_unsupported` | `unsupported_feature` | An encrypted TTA file, or one of more than 24 bits. |
| `tta_bad_frame` | `malformed`, `integrity_error` (that packet) | A TTA frame that is damaged or whose checksum is wrong; it gives no samples. |
| `wavpack_bad_block` | `malformed`, `integrity_error` (that packet); `malformed`, `truncated` | A damaged WavPack block, with the reason in the text; its frame gives no samples. When opening, a file without one whole block with sound. |
| `wavpack_unsupported` | `unsupported_feature` | One-bit sound (DSD). |
| `wavpack_lost_sync` | warning | Bytes that are not WavPack blocks were skipped. |
| `wavpack_truncated` | warning | A WavPack file that ends early, or states another length than its blocks have. |
| `speex_bad_header` | `malformed`, `invalid_argument` | A Speex header that is cut or states a mode, rate, channel count, packet length or number of headers that is not defined; packets with neither a header nor a rate and one or two channels. |
| `speex_unsupported` | `unsupported_feature` | Another version of the Speex bit stream than 4. |
| `speex_bad_packet` | `malformed` (that packet) | A Speex packet that names a mode that does not exist, or ends within a frame; it gives no samples. |
| `amr_bad_header` | `malformed`, `truncated`, `invalid_argument` | An AMR file with another mark, a number of channels that is not defined, or no whole frame; packets with a number of channels outside 1 to 6. |
| `amr_bad_packet` | `malformed` (that packet) | An AMR packet with a frame of a reserved kind, one that is cut, or more than five seconds; it gives no samples. |
| `amr_lost_sync` | warning | Bytes that are not AMR frames were skipped; reading goes on at the next four frames in a row. |
| `amr_truncated_frame` | warning | The file ends within an AMR frame, which is ignored. |
| `mlp_bad_configuration` | `malformed`, `truncated` | The first unit of an MLP or TrueHD stream has no valid major sync (`malformed`), or the stream has no complete unit (`truncated`). |
| `mlp_unsupported` | `unsupported_feature` | An MLP or TrueHD stream with a rate, a kind of samples or channels that are not decoded, or one whose rate, bits or channels change. |
| `mlp_bad_unit` | `malformed`, `truncated` (that packet); warning in raw streams | A damaged MLP or TrueHD unit, with the reason in the text. A packet gives no samples; a raw stream delivers silence up to the next major sync. |
| `mlp_lost_sync` | warning | Bytes that are not MLP or TrueHD units were skipped. |
| `mlp_truncated_unit` | warning | The source ends inside an MLP or TrueHD unit, which is ignored. |
| `mlp_check_failed` | warning | The decoded sound does not have the checksum that the encoder sent. |
| `aiff_bad_chunk` | `malformed`, `truncated` | An AIFF file without `COMM` or `SSND`, or a chunk that is too short. |
| `aiff_chunk_overflow` | warning | An AIFF chunk reaches beyond the file; it is cut there. |
| `aiff_bad_format` | `malformed` | No channels, a sample size out of range, or a sampling rate that is no positive number. |
| `aiff_unsupported_format` | `unsupported_codec` | An AIFF-C compression that is not decoded. |
| `aiff_rate_rounded` | warning | The sampling rate is not a whole number of hertz and was rounded. |
| `au_bad_header` | `malformed` | An AU header that is too short or has no channels or rate. |
| `au_unsupported_format` | `unsupported_codec`, `unsupported_feature` | An AU encoding that is not decoded, or a source of unknown size. |
| `au_truncated` | warning | An AU file ends before its samples do. |
| `caf_bad_chunk` | `malformed` | The file does not start with `caff` and a `desc` chunk, or has no usable `data` chunk. |
| `caf_chunk_overflow` | warning, `malformed` | A chunk claims more bytes than the file holds: the `data` chunk is cut there and a chunk behind it is dropped (warnings); any other is malformed. |
| `caf_bad_format` | `malformed` | A `desc` chunk of fewer than 32 bytes, a sample rate below 1 or from 2^31 on, no channels, PCM packets that are not one frame of whole samples (one byte for each channel in A-law and mu-law), more bits than a sample holds, or ALAC without a `kuki` chunk. |
| `caf_unsupported_format` | `unsupported_codec`, `unsupported_feature` | A codec other than PCM and ALAC (codec); a file version other than 1, a source of unknown size, a sample rate that is not a whole number, a PCM sample size that is not decoded, ALAC packets of varying length (feature). |
| `caf_bad_packet_table` | `malformed`, warning | A packet table that is missing, too short or holds impossible numbers (errors); packets beyond the audio data, more frames than the packets hold, or a packet with fewer frames than stated (warnings; that packet is `malformed`). |
| `caf_partial_frame` | warning | The audio data ends inside a frame; the partial frame is not presented. |
| `seek_out_of_range` | `invalid_argument` | The seek target is past the last frame. |
