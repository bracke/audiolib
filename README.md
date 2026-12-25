# audiolib

A native Ada 2022, read-only audio library: it reads, inspects, decodes and seeks audio without foreign code,
bindings or external decoders. It is the audio counterpart of videolib: a player joins the two through the
packet-level decoder interface, and neither crate depends on the other.

## Status

0.1.0-dev. Verified today (see `docs/FORMAT_SUPPORT.md`, which the gate keeps equal to
`Audiolib.Capabilities`):

- **WAV**: PCM, IEEE float and extensible; unsigned 8-bit, signed up to 32-bit, float 32 and 64-bit; up to 8
  channels by default; LIST/INFO tags; exact seeking.
- **PCM packets** from Matroska, ISO BMFF/QuickTime and WAVEFORMATEX codec identifiers.

Planned: FLAC (M2) and Ogg Vorbis (M3). Not planned without an owner decision: Opus, AAC. Device output is
the caller's: audiolib delivers decoded samples.

## Use

```ada
with Audiolib.Buffers;
with Audiolib.Readers;

Reader.Open_File ("tone.wav", Status);
loop
   Reader.Read (Buffer, 4_096, Status);
   exit when Status /= Audiolib.Ok;
   --  Buffer.Integer_Sample (Channel, Frame), or Buffer.Interleave (Audiolib.Buffers.Signed_16, Bytes)
end loop;
```

See `docs/API.md` and `examples/src/inspect_audio.adb`.

## Build and test

```sh
alr build
alr test
alr --chdir=tools build && alr --chdir=tools exec -- ./bin/check_all
```

## Documentation

`docs/IMPLEMENTATION_PLAN.md` (normative), `docs/SPECIFICATION.md` (decisions), `docs/ARCHITECTURE.md`,
`docs/API.md`, `docs/FORMAT_SUPPORT.md`, `docs/ERRORS.md`, `docs/STANDARDS.md`, `docs/SECURITY.md`,
`docs/TESTING.md`, `docs/DEPENDENCIES.md`, `docs/ROADMAP.md`.

## Licence

MIT; see `LICENSE`.
