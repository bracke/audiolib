# Dependencies

Reviewed on 2026-12-25 for the 0.1.0-dev foundation. During development the owner's crates are pinned by
path to sibling checkouts; the revisions below are the reviewed ones. Publication needs released versions
or pinned Git revisions in place of the path pins.

## Runtime closure (from `alr show --tree`)

| Crate | Version | Reviewed revision | Licence | Used for | Review |
|---|---|---|---|---|---|
| `gnat_native` | =15.2.1 | Alire toolchain | GPL-3.0 with GCC runtime exception | compiler, Ada runtime, `GNAT.SHA256` in the tools, `GNAT.MD5` in the library (the FLAC MD5) and the FLAC fixture encoder | toolchain |

The library has no other dependency. It contains no foreign source and imports no foreign symbol.

## Development only

| Crate | Version | Reviewed revision | Licence | Used for |
|---|---|---|---|---|
| `aunit` | ^26.0.0 | Alire index | GPL-3.0 with GCC runtime exception | test framework (`tests/`) |
| `project_tools` | 0.1.0 | e10adc26e2ef1ece624a9341f837e29567a21b72 | MIT | gate helpers: processes, files, gcov parsing (`tools/`) |

`gnatdoc` and `gcov` come with the toolchain. FFmpeg (6.1.1, with libvorbis 1.3.7 and libopus 1.4) is used
only by the offline oracle tools (`make_vorbis_oracle`, `make_opus_oracle`, `make_aac_oracle`, `make_ac3_oracle`, `make_dts_oracle`,
`make_alac_oracle`, `make_mpeg_oracle`), run by hand
(plan §8.2); the gate only checks their committed outputs, and neither the library nor the tests run it.
`fetch_vectors` runs `git` (the FLAC testbench) and `curl` and `tar` (the Opus vectors, the AAC, AC-3, DTS and MPEG audio streams); nothing else runs
them.
