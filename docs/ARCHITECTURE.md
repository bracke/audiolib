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
     ├─ CRC                   CRC-8, CRC-16 (FLAC) and CRC-32 (Ogg), table-driven
     ├─ MSB_Bits              MSB-first bit reader with an overrun flag, unary codes
     ├─ FLAC                  STREAMINFO, frame headers, subframes, residuals, decorrelation
     ├─ Vorbis_Comments       Vorbis comment blocks into tags and a channel mask
     ├─ Containers            abstract container reader; WAV; native FLAC
     └─ Codecs                abstract packet decoder; PCM; FLAC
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

**FLAC.** `Internal.FLAC` decodes one frame from bytes into a work area of 64-bit samples, checking every
range; the native reader (`Containers.FLAC`) keeps a bounded read cache, finds frames by sync code and
CRC-8, delivers at most one block per read, folds the samples into the MD5 while decoding linearly and seeks
by seek table or bisection. The packet decoder (`Codecs.FLAC`) decodes one frame per packet against the
STREAMINFO of the configuration bytes.

**Ogg and Vorbis.** `Internal.Ogg` parses and checks one page; the reader (`Containers.Ogg`) keeps the same
bounded read cache, assembles the packets of the chosen stream across pages, finds every link and its
last granule at open, trims by granule and seeks by bisection on granules. `Internal.LSB_Bits` is the
LSB-first bit reader of Vorbis; `Internal.Vorbis` parses the headers into codebooks (with their Huffman
trees and value tables), floors, residues, mappings and modes, and decodes one audio packet: floors,
residues, inverse coupling, the inverse MDCT of `Internal.MDCT` (a DCT-IV through a complex FFT), the
window and the overlap with the previous packet. `Codecs.Vorbis` is the packet decoder over it, configured
by the Xiph-laced headers; Ogg FLAC reuses `Codecs.FLAC`.
