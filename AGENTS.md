# Agent instructions — audiolib

Native Ada 2022 audio library: decoding and encoding. The normative specification is `docs/IMPLEMENTATION_PLAN.md`
(§ numbers below refer to it); `docs/SPECIFICATION.md` records the decisions taken while implementing it,
and `docs/FORMAT_SUPPORT.md` what is verified today.

## Rules (§1.1, permanent)

- Ada 2022 only, for the library, tools, test generators and fixtures written as code. No C/C++/Rust/Python/
  shell programs or scripts are committed. Alire, GNAT tools, GPR and CI YAML files are allowed; CI steps
  are single commands that run the Ada tools.
- No third-party codec source, translations of existing implementations, bindings, platform decoders,
  plugins or subprocesses. Codec behaviour comes from the sources listed in `docs/STANDARDS.md`: the normative
  specification, or, where that is not freely available, a published source that may be read (plan §1.1).
  Exception (owner, 2026-12-26): the RFC 6716 reference source is the normative specification of Opus and
  may be read as such; it is never copied or committed (plan §1.1). Exception (owner, 2026-12-27): the 3GPP
  TS 26.410 source may be read as the specification of AAC-LC, under the same terms.
  MPEG audio is written from minimp3 (CC0) and ALAC from Apple's source on the same terms.
- Correctness and security before speed. Never remove assertion, range, validity or overflow checks.
- Public specs carry GNATdoc comments in the leading style (`@summary`, `@description`, `@param`, `@return`,
  `@field`, `@enum`); zero GNATdoc and compiler warnings. Lines at most 120 characters.
- Every failure is an `Audiolib.Status_Code` plus bounded diagnostics. Programming errors may raise; they are
  never converted into apparent success. `docs/ERRORS.md` lists every status and diagnostic code.
- Nothing is advertised in `Audiolib.Capabilities`, `docs/FORMAT_SUPPORT.md` or the README without passing
  tests; `check_support` keeps the documentation equal to the capability table.
- audiolib does not depend on videolib, and videolib's core does not depend on audiolib.

## Layout

| Path | Content |
|---|---|
| `src/` | library: public packages `Audiolib.*`, private implementation `Audiolib.Internal.*`; `src/patented/` (formats that patents may cover) or, by default (`MEDIA_PATENTED_FORMATS=disabled`), `src/patented_off/`, which refuses them |
| `tests/` | crate `audiolib_tests`: AUnit suite; test packages are `Audiolib.Testing.*`. Built with every format into `bin/`, and with `-XMEDIA_PATENTED_FORMATS=disabled` into `bin/plain/` |
| `tests/src/shared/` | fixture generators (`Audiolib_Fixtures`), shared with the tools |
| `tests/fixtures/` | `MANIFEST.md`: size, SHA-256 and licence of every generated fixture |
| `tools/` | crate `audiolib_tools`: `check_all`, `generate_fixtures`, `check_fixtures`, `check_support`, `fuzz_audio`, `check_coverage`, `fetch_vectors`, `make_vorbis_oracle` |
| `public_api_smoke/` | external consumer using only public packages |
| `examples/` | headless examples (`inspect_audio`, `decode_audio`) |
| `docs/` | specification companions; `public_docs.gpr` drives GNATdoc |

## Commands (alr 2.1.0, gnat_native 15.2.1)

```sh
alr build
alr test                                        # builds tests/ and runs the suite; nonzero on failure
alr --chdir=tests exec -- ./bin/audiolib_tests M1-03   # only routines whose name contains M1-03
alr --chdir=public_api_smoke build && public_api_smoke/bin/public_api_smoke
alr --chdir=examples build && examples/bin/inspect_audio --self-test && examples/bin/decode_audio --self-test
alr --chdir=tools build
alr --chdir=tools exec -- ./bin/check_all       # the gate; --release also fails on PENDING lanes
alr --chdir=tools exec -- ./bin/generate_fixtures   # after changing a generator; update MANIFEST.md
alr --chdir=tools exec -- ./bin/check_support --write  # after changing Audiolib.Capabilities
```

## Milestone acceptance

Work milestone by milestone (§9). A milestone is complete only when each of its acceptance IDs (M<n>-<k>)
is named by a passing test or `check_all` lane (`check_all` verifies the names), `docs/FORMAT_SUPPORT.md`
and `docs/ROADMAP.md` state the status truthfully, and `check_all` passes. Add the milestone to `Completed`
in `tools/src/check_all.adb` and remove it from the pending list.

## Ada automation

Use Ada 2022 for automation, including builds, tests, fixture generators,
benchmarks, release checks and CI helpers. Do not create, generate, restore
or run scripts. This includes temporary wrappers and inline interpreter
commands. Use the existing compiled tools and pass arguments directly.
If a tool is missing, implement it in Ada and document how to build and
test it. Keep test inputs as data and use compiled helpers for executable
fixtures.
