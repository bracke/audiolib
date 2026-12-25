# Format support

What audiolib verifies today. The block between the markers is written by
`alr --chdir=tools exec -- ./bin/check_support --write` from `Audiolib.Capabilities`; `check_all` fails when
it differs, so this page cannot claim more than the library reports. `verified` means passing tests name it;
`planned` means a milestone of `docs/IMPLEMENTATION_PLAN.md` covers it and nothing is advertised yet.

<!-- support:begin -->

### Containers

| Container | Support |
|---|---|
| wav | verified |
| flac | verified |
| ogg | planned |
| rf64 | unsupported |
| aiff | unsupported |
| mpeg-audio | unsupported |

### Codecs

| Container | Codec | Support | Verified profile |
|---|---|---|---|
| packets | pcm | verified | Matroska A_PCM and A_MS/ACM, ISO BMFF and QuickTime sowt, twos, raw, in24, in32, fl32, fl64, lpcm, ipcm, fpcm, and WAVEFORMATEX |
| packets | flac | verified | Matroska A_FLAC and ISO BMFF fLaC (dfLa): one FLAC frame per packet |
| packets | vorbis | planned |  |
| wav | pcm | verified | PCM and IEEE float, plain and extensible: unsigned 8-bit, signed 9 to 32-bit, float 32 and 64-bit |
| flac | flac | verified | RFC 9639 streamable and non-subset streams: 4 to 32 bits, 1 to 8 channels, fixed and variable blocks, CRC and MD5 checked, seek tables, Vorbis comments, streams without metadata |
| ogg | flac | planned |  |
| ogg | vorbis | planned |  |

### Features

| Feature | Support |
|---|---|
| exact_seeking | verified |
| packet_decoding | verified |
| tags | verified |
| integrity_checks | verified |
| interleaving | verified |

<!-- support:end -->

## Verified profiles in detail

- **WAV** (M1): RIFF `WAVE` with `fmt `, `data` and `LIST`/`INFO`; format tags 1 (PCM), 3 (IEEE float) and
  16#FFFE# (extensible, PCM and IEEE float subformats); unsigned 8-bit, signed 16, 24 and 32-bit integers
  (extensible: any valid bit count up to the container size), float 32 and 64-bit; 1 to 8 channels by
  default (the hard maximum is 255); odd chunk padding; exact seeking. RF64, AIFF and compressed format tags
  are recognised and reported unsupported.
- **PCM packets** (M1): Matroska `A_PCM/INT/LIT`, `A_PCM/INT/BIG`, `A_PCM/FLOAT/IEEE`, `A_MS/ACM`; ISO BMFF
  and QuickTime `sowt`, `twos`, `raw `, `in24`, `in32`, `fl32`, `fl64` (with `enda`), `lpcm` (interleaved),
  `ipcm`, `fpcm` (with `pcmC`); WAVEFORMATEX tags 1, 3 and 16#FFFE#.
- **FLAC** (M2, RFC 9639): native streams with `fLaC` and metadata, and streams that start at a frame header
  (after up to 64 KiB of other bytes); STREAMINFO, seek tables, Vorbis comments (with
  `WAVEFORMATEXTENSIBLE_CHANNEL_MASK`), other blocks skipped; every block size and sample rate code, fixed
  and variable block sizes; constant, verbatim, fixed (orders 0 to 4) and LPC (orders 1 to 32) subframes,
  4 and 5-bit Rice parameters, escaped partitions, wasted bits, left/side, side/right and mid/side; 4 to 32
  bits, 1 to 8 channels. Header CRC-8 and frame CRC-16 are checked on every frame and the STREAMINFO MD5
  after a linear decode. Exact seeking uses the seek table when there is one and bisects otherwise. The
  whole IETF CELLAR testbench (subset, uncommon, faulty) runs in the suite. Streams whose channels, bit
  depth or rate change mid-stream are reported unsupported.
- **FLAC packets** (M2): Matroska `A_FLAC` (CodecPrivate) and ISO BMFF `fLaC` (the `dfLa` payload), one
  frame per packet, rate, channels and bits from STREAMINFO.

## Not supported

Encoding, resampling, device output, embedded pictures, Opus and AAC (separate owner decisions), MP3 and
other lossy codecs; FLAC streams whose properties change mid-stream. Ogg (with FLAC and Vorbis, M3) is
planned; see `docs/ROADMAP.md`.
