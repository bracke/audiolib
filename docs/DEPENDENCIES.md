# Dependencies

Reviewed on 2026-12-25 for the 0.1.0-dev foundation. During development the owner's crates are pinned by
path to sibling checkouts; the revisions below are the reviewed ones. Publication needs released versions
or pinned Git revisions in place of the path pins.

## Runtime closure (from `alr show --tree`)

| Crate | Version | Reviewed revision | Licence | Used for | Review |
|---|---|---|---|---|---|
| `gnat_native` | =15.2.1 | Alire toolchain | GPL-3.0 with GCC runtime exception | compiler, Ada runtime, `GNAT.SHA256` in the tools, `GNAT.MD5` in the library (the FLAC MD5) and the FLAC fixture encoder | toolchain |
| `hostkit` | 0.2.0-dev | c1306acb35021afdda19cbb5caba4d105bd0ca93 | MIT | the system's sound output for `Audiolib.Playback` (`Audio_Output`) | Ada only; loads the platform's sound library by name at run time (libpulse-simple on Linux, AudioToolbox on macOS) and imports winmm's waveOut calls on Windows; links none at build time |

The library has no other dependency. It contains no foreign source and imports no foreign symbol; sound output
is hostkit's (reviewed 2026-12-27). A static-pic or relocatable build needs hostkit of the same kind:
`HOSTKIT_LIBRARY_TYPE` (or `LIBRARY_TYPE`), as `check_all` sets.

## Development only

| Crate | Version | Reviewed revision | Licence | Used for |
|---|---|---|---|---|
| `aunit` | ^26.0.0 | Alire index | GPL-3.0 with GCC runtime exception | test framework (`tests/`) |
| `project_tools` | 0.1.0 | e2e873676fca4be4dcd9b847a91af4e15c6ab2e7 | MIT | gate helpers: processes, files, gcov parsing (`tools/`) |

`gnatdoc` and `gcov` come with the toolchain. FFmpeg (6.1.1, with libvorbis 1.3.7 and libopus 1.4) is used
only by the offline oracle tools (`make_vorbis_oracle`, `make_opus_oracle`, `make_aac_oracle`, `make_ac3_oracle`, `make_dts_oracle`,
`make_alac_oracle`, `make_mpeg_oracle`, `make_speex_oracle`, `make_amr_oracle`, `make_wma_oracle`), run by hand
(plan §8.2); the gate only checks their committed outputs, and neither the library nor the tests run it.
`fetch_vectors` runs `git` (the FLAC testbench) and `curl` and `tar` (the Opus vectors, the AAC, AC-3, DTS and MPEG audio streams); nothing else runs
them.
