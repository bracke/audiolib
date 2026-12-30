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
 ├─ Encoders                  samples in, packets of PCM, FLAC, ALAC, AAC, Vorbis and Opus out
 ├─ Capabilities              the verified capability table
 └─ Internal (private)
     ├─ Text                  UTF-8 sanitising
     ├─ Reads                 exact reads and little/big-endian fields
     ├─ PCM                   PCM sample decoding into buffers
     ├─ CRC                   CRC-8, CRC-16 (FLAC) and CRC-32 (Ogg), table-driven
     ├─ Encoders, Encoders.*  the interface of an encoder; PCM, FLAC, ALAC, AAC, Vorbis, Opus; Hearing: what noise a sound hides
     ├─ Bit_Writers           MSB-first bit writer with CRC access
     ├─ MSB_Bits              MSB-first bit reader with an overrun flag, unary codes
     ├─ FLAC                  STREAMINFO, frame headers, subframes, residuals, decorrelation
     ├─ Vorbis_Comments       Vorbis comment blocks into tags and a channel mask
     ├─ Opus                  range decoder, packets, SILK, CELT, the elementary and multistream decoders
     ├─ AAC, AAC_Tables       configurations, ADTS headers, the block decoder and its constants
     ├─ USAC, USAC_*          extended HE-AAC: units, spectra, speech, band replication, parametric stereo, tables
     ├─ AC3, AC3_Tables       AC-3 and Enhanced AC-3 headers, the frame decoder and its constants
     ├─ DTS, DTS_Tables, .._Vectors  DTS headers, the core decoder with its extensions, and constants
     ├─ DTS_Assets, .._Speakers  extension substreams; speaker layouts and downmix routing
     ├─ DTS_Lossless, .._Fixed   lossless sound, and the core in the integer arithmetic it builds on
     ├─ DTS_Express, .._Tables   DTS Express
     ├─ DTS_Frames            whole frames: which of these is played, and what stands in for it
     ├─ MLP                   units, major syncs and substreams of MLP and TrueHD, the lossless decoder
     ├─ MPEG_Audio, .._Tables frame headers, the decoder of Layers I to III and its constants
     ├─ ADPCM                 the block layouts and decoders of Microsoft and IMA ADPCM
     ├─ Flash_Sound           Flash ADPCM and Nellymoser Asao
     ├─ WMA_Standard, .._Pro, .._Lossless, .._Voice   the four decoders of Windows Media Audio, on WMA_Sound; WMA_Frames,
     │                        the frames that run across packets; WMA_Codes, .._Tables, .._Voice_Tables, their numbers
     ├─ Code_Books, Bit_Stores, Sound_Sinks   prefix codes, bits kept between packets, samples collected
     ├─ WavPack               WavPack blocks: headers, entropy code, predictors, float and wide integers
     ├─ Speex, Speex_Tables   the frame decoder of the three bands, stereo, and its code books
     ├─ End_Tags              APE and ID3 version 1 tags at the end of a file
     ├─ Stretch               time-stretching for Playback's speeds (WSOLA)
     ├─ Containers            abstract container reader; WAV; native FLAC; Ogg; ADTS; AC-3; DTS; MLP; MPEG audio; CAF (AIFF and AU on it);
     │                        MP4; TTA and WavPack (on Packet_Files)
     └─ Codecs                abstract packet decoder; PCM; FLAC; Vorbis; Opus; AAC; AC-3; ALAC;
                              MPEG audio; ADPCM; DTS; MLP; TTA; WavPack; Speex; AMR; Flash; WMA
     ├─ AMR_Narrowband, AMR_Wideband (and _Tables), Speech_Arithmetic   the two AMR decoders and their saturating arithmetic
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

**AAC.** `Internal.AAC` parses configurations and ADTS headers and decodes raw data blocks: every element is
read and checked before any of its channels is written, a channel's spectrum goes through stereo and noise
shaping in place, and the filterbank runs once per channel at the end of the block. Predictors and the last
blocks of output belong to a channel and exist only for the profiles that use them. `Codecs.AAC` is the packet
decoder over it and `Containers.ADTS` the file reader, which indexes the frame headers when it opens.

**HE-AAC.** The fill elements of a block carry two more payloads. `Internal.AAC_Band_Replication` reads the levels of the
upper bands, copies the lower ones up and shapes them; `Internal.AAC_Parametric_Stereo` makes two channels of one; both
work on slots of 64 complex bands that `Internal.AAC_Filterbanks` splits and joins. `Internal.AAC_Extension_Bits` reads
their payloads and `Internal.AAC_Extension_Tables` holds their constants. `Internal.AAC` keeps one state for each element
and runs them after the filterbank of the coded part.

**Extended HE-AAC.** It is another codec behind the same configuration, so `Internal.AAC` hands its packets to `Internal.USAC`.
Its bit reader (`USAC_Bits`) can step back, as the arithmetic coder of `USAC_Spectrum` reads ahead. `USAC_Speech` decodes frames in
the linear prediction domain, with the codebooks of `USAC_Lattice`. `USAC_Band_Replication` makes the upper bands with the
band layout it shares with HE-AAC (`AAC_Band_Layouts`), copied or stretched by `USAC_Transposer`; `USAC_Stereo` makes two channels
of one with what `USAC_Stereo_Parameters` read. The packages `USAC_*_Tables` hold constants only.

**AC-3.** `Internal.AC3` parses frame headers and decodes access units: each substream reads its blocks into
spectra (exponents, bit allocation, mantissas, coupling, spectral extension), and the transforms run per channel
once all substreams are known to be right, so a damaged unit changes no output. `Codecs.AC3` is the packet decoder
over it and `Containers.AC3` the raw stream reader, which indexes the access units when it opens.

**TTA and WavPack.** `Codecs.TTA` and `Codecs.WavPack` decode packets. `Containers.Packet_Files` is the common part of their readers: a
table of packets with their first frames, the packet in use, and seeking to any frame, since every packet stands alone.

**AIFF, AU, RF64 and Wave64.** The readers of AIFF and AU parse their headers and use the Core Audio reader for the samples;
RF64 and Wave64 are other chunk headers in the WAVE reader.

**DTS.** `Internal.DTS` parses frame headers, brings 14-bit and swapped words into order and decodes the core: side
information, subband samples, prediction, joined channels, then one synthesis filterbank per channel. `DTS_Assets` finds
the parts of an extension substream, `DTS_Lossless` decodes the lossless ones on top of the core of `DTS_Fixed`, which has the
integer arithmetic of the specification, and `DTS_Express` the low bit rate ones. `DTS_Frames` joins them: it learns from a frame
what the stream gives and decodes each frame to that; where a lossless part is missing or damaged, the core stands in, brought to
the rate and resolution of the stream. `Codecs.DTS` is the
packet decoder over it and `Containers.DTS` the reader of raw streams and DTS-HD files, which indexes the frames when it opens.

**MLP and TrueHD.** `Internal.MLP` measures units, reads major syncs and decodes the substreams: restart headers and parameters, the prefix
codes, the two filters of each channel, then the matrices and the noise that turn the coded channels into those of the loudspeakers.
`Codecs.MLP` is the packet decoder over it and `Containers.MLP` the reader of raw streams, which indexes the major syncs when it opens.

**Opus.** `Internal.Opus.Ranges` is the range decoder of RFC 6716 §4.1 and `Opus.Packets` the TOC, frame
packing and self-delimited framing with rules R1 to R7. `Opus.SILK` decodes SILK frames in the fixed-point
arithmetic of `Opus.SILK_Math` (operations that the reference defines to wrap say so; a value of a damaged
stream that leaves the defined range raises `Stream_Overflow`, which the elementary decoder turns into an
invalid packet and a reset) and resamples to 48 kHz. `Opus.CELT` with `CELT_Bands`, `CELT_Mode` and
`CELT_MDCT` decodes CELT frames in floating point: energy, allocation, PVQ shapes, anti-collapse, the inverse
MDCT, the post-filter and de-emphasis. `Opus.Elementary` joins them per packet (hybrid frames, redundant CELT
frames and cross-fades at mode switches, concealment of lost packets) and `Opus.Multistream` routes the
streams of an OpusHead's channel mapping. `Codecs.Opus` is the packet decoder over it (output gain, limits);
the Ogg reader adds pre-skip, granule trimming and the seek pre-roll.
