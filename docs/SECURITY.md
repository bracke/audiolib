# Security model

Inputs are untrusted, inert data (plan §6). audiolib never touches the network, never executes anything from
an input, never extracts attachments and never decodes embedded pictures.

- **Bounded resources.** `Audiolib.Limits` bounds the input size, channels, sample rate, frames per block,
  packet bytes, metadata bytes, tag count and size, setup bytes and decoder memory. `Limits.Valid` rejects
  values outside the hard maxima (255 channels, 2**31 - 1 Hz, 2**20 frames). Every size is computed with
  checked arithmetic before allocation; an input that would exceed a limit fails with `over_limit` before
  anything is allocated for it.
- **No exceptions from data.** Damaged input yields a status and diagnostics. Assertion, range, validity
  and overflow checks stay enabled in every build mode (`check_all` rejects a project or source that weakens
  them); a check failure is a defect, never a converted success.
- **Bounded diagnostics.** At most 32 per list (the rest counted), details at most 160 bytes of valid UTF-8.
  Tag text is sanitised: invalid UTF-8 becomes U+FFFD and values are cut at character boundaries.
- **Sources.** Reads are bounded by the request; a short read is reported as the end of data and never
  zero-filled.
- **Fuzzing.** `fuzz_audio` mutates every generated fixture (bit flips, boundary bytes, truncation,
  insertion, deletion, duplication, size-field corruption) through the reader and the packet decoder under
  small limits; the gate runs it and fails on any exception or slow input.

Report vulnerabilities to the maintainer listed in `alire.toml`.
