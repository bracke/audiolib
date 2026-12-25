# Architecture

```
Audiolib                      common types, status codes, containers and codecs
 ├─ Limits                    resource limits and their validation
 ├─ Diagnostics               bounded diagnostic lists
 ├─ Sources                   random-access byte sources: memory, file, caller-implemented
 ├─ Formats                   container detection from a prefix or a source
 ├─ Descriptions              stream description, speaker positions, tags
 ├─ PCM_Layouts               PCM sample layouts (encoding, container and valid bits, byte order)
 ├─ Buffers                   planar decoded samples, conversion and interleaving
 ├─ Readers                   file-level open, describe, read, seek
 ├─ Decoders                  packet-level decoding from container codec identifiers
 ├─ Capabilities              the verified capability table
 └─ Internal (private)
     ├─ Text                  UTF-8 sanitising
     ├─ Reads                 exact reads and little/big-endian fields
     ├─ PCM                   PCM sample decoding into buffers
     ├─ Containers            abstract container reader; WAV
     └─ Codecs                abstract packet decoder; PCM
```

**Readers.** `Readers.Open` validates the limits, checks the source size against `Max_Input_Bytes`, detects
the container (skipping an ID3v2 tag before `fLaC`) and dispatches to an internal container reader, which
parses the headers within limits and fills the description. `Read` and `Seek` delegate to it; every
operation replaces the reader's diagnostic list.

**Decoders.** `Decoders.From_Container` turns a container's codec identifier and configuration bytes into a
`Configuration`; `Decoder.Configure` selects an internal packet decoder. This is how a demuxer such as
videolib joins audiolib without either crate depending on the other.

**Buffers.** Samples are planar, integers of 1 to 32 significant bits or IEEE doubles, in one allocation
reused across calls. Conversions to the output layouts are exact where the target is wider and rounded and
clamped where it is narrower (`docs/API.md`).

Planned (M2, M3): an MSB-first bit reader, CRC-8/16, the native FLAC container and FLAC decoder; an LSB-first
bit reader, CRC-32, the Ogg container, and the Vorbis decoder (codebooks, floors, residues, inverse MDCT).
