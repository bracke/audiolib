# audiolib

A native Ada 2022 audio library: it reads, inspects, decodes, seeks and encodes audio without foreign code,
bindings or external decoders. It is the audio counterpart of videolib: a player joins the two through the
packet-level decoder interface, and neither crate depends on the other.

## Status

0.1.0-dev. Verified today (see `docs/FORMAT_SUPPORT.md`, which the gate keeps equal to
`Audiolib.Capabilities`):

- **WAV**: PCM, IEEE float and extensible; unsigned 8-bit, signed up to 32-bit, float 32 and 64-bit; A-law and mu-law; up to 8
  channels by default; LIST/INFO tags; exact seeking. MP3, MP2, AC-3, DTS and AAC (ADTS) in WAV as well.
- **Core Audio files** (`.caf`) with linear PCM, A-law, mu-law and ALAC, exact seeking.
- **ADPCM** (Microsoft and IMA, 4-bit) in WAV, `.caf` (`ima4`) and as packets of Matroska, AVI and QuickTime.
- **AIFF**, **AIFF-C** and **AU** files, and **RF64**, **BW64** and Sony **Wave64** files with all that WAV files hold, exact seeking.
- **WavPack** (`.wv`) and **TTA** (`.tta`) files and Matroska `A_WAVPACK4` and `A_TTA1` packets: 8 to 32-bit integers (TTA to 24)
  and, in WavPack, 32-bit float; checksums, exact seeking, tags; WavPack is verified bit for bit on public files. One-bit
  sound (DSD) and correction files are not supported.
- **Speex** in Ogg (`.spx`) and as packets: 8, 16 and 32 kHz bands, every quality, variable rate, silence, stereo; exact seeking.
- **AMR** and **AMR-WB** (`.amr`, `.awb`), in 3GP files and as packets: speech of phones at 8 and 16 kHz, every bit rate, comfort noise;
  bit-exact with the 3GPP decoder.
- **Flash** sound as packets: Flash ADPCM (2 to 5-bit codes) and Nellymoser Asao.
- **Windows Media Audio** as packets, for readers of `.wma` and `.wmv` files: versions 1 and 2, Pro (up to 8 channels and 96 kHz),
  Lossless (bit-exact) and Voice.
- **PCM packets** from Matroska, ISO BMFF/QuickTime and WAVEFORMATEX codec identifiers.
- **FLAC** (RFC 9639): every coding tool, 4 to 32 bits, 1 to 8 channels, CRC and MD5 checks, seek tables and
  exact seeking, Vorbis comments, streams without metadata; verified against the IETF CELLAR testbench.
- **FLAC packets** from Matroska `A_FLAC` and ISO BMFF `fLaC`/`dfLa`.
- **Ogg** (RFC 3533): page CRCs, lacing, multiplexed and chained streams, granule trimming, exact seeking.
- **Vorbis I** in Ogg and as Matroska `A_VORBIS` packets: every floor, residue, mapping and codebook type,
  1 to 8 channels; verified against libvorbis through a committed offline oracle.
- **Ogg FLAC** (mapping 1.0), with CRC and MD5 checks and exact seeking.
- **Opus** (RFC 6716, RFC 8251) in Ogg (RFC 7845) and as Matroska `A_OPUS` and ISO BMFF `Opus` packets: SILK, CELT and hybrid,
  mapping families 0, 1 and 255, pre-skip, output gain, trimming and exact seeking; every RFC 8251 test
  vector matches the reference's final range, and libopus-encoded streams match libopus through a committed
  offline oracle.
- **AAC** (the LC, Main, SSR and LTP profiles, HE-AAC, HE-AAC v2 and, but for ADTS, xHE-AAC) in ADTS (`.aac`), in MP4 files (`.m4a`; the first sound track) and as
  ISO BMFF/QuickTime `mp4a` and Matroska `A_AAC` packets: 7.35 to 96 kHz,
  1 to 8 channels, exact seeking; ISO/IEC 14496-26 streams equal the reference waveforms. Band
  replication and parametric stereo are decoded however a stream announces them, or not. No patent licence comes with the
  decoder; see `docs/STANDARDS.md`.
- **AC-3** and **Enhanced AC-3** (ETSI TS 102 366) in raw streams (`.ac3`, `.eac3`) and as ISO BMFF/QuickTime
  `ac-3`, `ec-3` and Matroska `A_AC3`, `A_EAC3` packets: 32 to 48 kHz, up to 5.1 (AC-3) and 7.1 channels and
  more (Enhanced AC-3), exact seeking. No patent licence comes with these decoders either.
- **DTS** (ETSI TS 102 114): the core, 8 to 48 kHz and up to 5.1 channels, in raw streams (`.dts`), DTS-HD files
  (`.dtshd`) and as Matroska `A_DTS` and ISO BMFF `dtsc`, `dtsh`, `dtsl` and `dtse` packets, exact seeking. DTS-ES, DTS
  96/24, DTS-HD High Resolution, DTS-HD Master Audio (bit-exact) and DTS Express play in full. No patent licence comes with it.
- **Dolby TrueHD** and **MLP** (Meridian Lossless Packing) in raw streams (`.thd`, `.mlp`) and as Matroska `A_TRUEHD`, `A_MLP` and
  ISO BMFF `mlpa` packets: 16, 20 and 24 bits, 44.1 to 192 kHz, up to 7.1 channels, bit-exact, exact seeking. The sound objects
  of Dolby Atmos are not used; its channels play. No patent licence comes with it.
- **MP3, MP2 and MP1** (MPEG-1 and MPEG-2 audio Layers I to III, MPEG-2.5 Layer III) in raw streams (`.mp3`, `.mp2`)
  and as Matroska `A_MPEG/L1` to `A_MPEG/L3` and QuickTime `.mp3` packets: 8 to 48 kHz, constant, variable and free
  bit rates, plain ID3v2.3/4 text, APE skipped, the encoder's delay removed, exact length and seeking.
- **ALAC** (Apple Lossless) as ISO BMFF/QuickTime `alac` and Matroska `A_ALAC` packets: 16 to 32 bits, 1 to 8
  channels, exact.

## Formats that patents may cover

AAC in every form, Opus, DTS-HD and DTS Express, Dolby TrueHD, AMR-WB and Windows Media Audio Pro, Lossless and Voice are **left out of
the default build**, because patents on them are valid in some countries or may be (`docs/STANDARDS.md`). Such files are then recognised and
refused (`unsupported_codec`); of DTS-HD the core plays. Everything else is the same. To build with them, set the variable
`MEDIA_PATENTED_FORMATS` in the `alire.toml` of your program (not of audiolib):

```toml
[gpr-set-externals]
MEDIA_PATENTED_FORMATS = "enabled"
```

or for one build: `alr build -- -XMEDIA_PATENTED_FORMATS=enabled`.
An environment variable of that name does the same for everything that is built on a computer. videolib reads the same variable, so that the two agree.
`Audiolib.Capabilities.Patented_Formats` tells a program which build it has. audiolib comes with no patent licence in either case: who
switches the formats on, or distributes a program that has them, must see to the licences in their countries.

Sound is also played (`Audiolib.Playback`): a `Player` plays a file or bytes in memory on a task of its own,
with pause, resume, seek, the position heard, and speed (half to twice, at the sound's own pitch) and volume, and an
`Output` takes decoded buffers for a consumer that
decodes by itself (videolib's player) and says how many frames the listener has heard, which is the clock a
picture follows. Both go to the system's default output through [hostkit](https://github.com/bracke/hostkit)
(PulseAudio or PipeWire on Linux, waveOut on Windows, Core Audio on macOS); audiolib binds nothing itself.
Where the system has no sound output, opening answers `unsupported_feature`.

`Audiolib.Stretch` exposes the same streaming converter without a device. Configure
the sample rate, channel count and speed, then push decoded blocks and pull until
the output buffer has zero frames. Call Finish and pull again at end of stream.
The default preserves pitch. Set Preserve_Pitch to False for variable-rate resampling.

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

See `docs/API.md`. Two headless examples show the whole path:

```sh
alr --chdir=examples build
examples/bin/inspect_audio song.ogg            # description, tags, and a decode to the end
examples/bin/decode_audio song.ogg song.wav    # any supported input to a WAV file
examples/bin/encode_audio song.wav song.flac   # any input with integer samples to a FLAC file, any to .aac
```

`decode_audio` writes integer samples at 16, 24 or 32 bits and float samples as 32-bit float, with
WAVE_FORMAT_EXTENSIBLE and the channel mask when the channels have speaker positions (Vorbis 5.1 is
reordered into mask order).

## Build and test

```sh
alr build
alr test
alr --chdir=tools build && alr --chdir=tools exec -- ./bin/check_all
```

`check_all --only M0-03 fuzz` runs only the lanes whose label contains one of the words. The test suite,
fuzz and GNATdoc lanes are skipped while their inputs are those they last passed with (`--fresh` and
`--release` run them anyway), and independent lanes run side by side.

## Documentation

`docs/IMPLEMENTATION_PLAN.md` (normative), `docs/SPECIFICATION.md` (decisions), `docs/ARCHITECTURE.md`,
`docs/API.md`, `docs/FORMAT_SUPPORT.md`, `docs/ERRORS.md`, `docs/STANDARDS.md`, `docs/SECURITY.md`,
`docs/TESTING.md`, `docs/DEPENDENCIES.md`, `docs/ROADMAP.md`.

## Licence

MIT; see `LICENSE`.

## Native FLAC metadata

`Audiolib.Ogg_Tags.Rewrite` replaces a UTF-8 field or PNG front cover in single-stream Vorbis or Opus files.
It checks page CRCs and retains setup packets, audio payloads and granules. Text edits keep the original
page count. Cover edits may renumber subsequent pages, in which case the replacement spans the entire file.
The caller validates the PNG before editing. The resulting cover prefix must fit the 4 MiB picture reader.

`Audiolib.Flac_Tags.Rewrite` transforms a caller-supplied native FLAC prefix in memory.
It replaces or removes one UTF-8 Vorbis comment field or front-cover picture, preserves
other fields and metadata blocks, and returns the offset at which to copy all remaining
bytes unchanged. The caller validates the stream and PNG, stages and verifies any file
replacement, and controls permission and rollback. Limits are 16 MiB of metadata,
4096 bytes per edited text field and 8 MiB per 8-bit RGB or RGBA PNG (8192 pixels per
axis). The implementation uses the FLAC metadata layout in RFC 9639 and the existing
Vorbis comment conventions. It has no additional runtime dependencies.

## RIFF/WAVE metadata

`Audiolib.Wav_Tags.Rewrite` replaces or removes title, artist, album, date, genre
or comment in LIST/INFO. The caller supplies one complete ordinary RIFF WAVE
stream and joins the returned header, original sample span and trailer. The
writer preserves unrelated chunks and pad bytes on both sides of the samples.
It accepts 128 MiB of input, 16 MiB of output metadata, at most 65,536 chunks
including INFO entries and up to 4096 UTF-8 bytes per replacement. It refuses
ambiguous data layouts, RF64, Wave64 and cover art. See the RIFF reference in
`docs/STANDARDS.md`. This in-memory operation adds no external dependencies.

## MPEG audio metadata

The MPEG stream reader exposes title, artist, album, genre, date and unnamed
English comments from plain ID3v2.3 and ID3v2.4 tags. `Audiolib.ID3_Tags.Rewrite`
replaces one of these fields or a front-cover APIC with a caller-validated PNG.
New tags use version 2.4. Existing versions are preserved. Copy the unchanged
MPEG bytes and any trailing tags from the returned offset. Other frames are
retained verbatim. This profile rejects flagged headers and frames, signatures,
chapter indexes and seek offsets. The tag is limited to 4 MiB and 4096 frames,
with replacement text up to 4096 UTF-8 bytes.
