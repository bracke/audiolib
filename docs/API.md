# API

The public packages and their contracts (plan §5). Every operation returns an `Audiolib.Status_Code`;
diagnostics explain failures and warnings (`docs/ERRORS.md`). GNATdoc of the specs is the reference.

## Reading a file

```ada
Reader : Audiolib.Readers.Reader;
Buffer : Audiolib.Buffers.Buffer;
Status : Audiolib.Status_Code;

Reader.Open_File ("tone.wav", Status);            --  or Open_Memory, or Open with a caller source
if Status = Audiolib.Ok then
   Info := Reader.Description;                    --  container, codec, rate, channels, positions, tags
   loop
      Reader.Read (Buffer, 4_096, Status);        --  up to 4096 frames
      exit when Status /= Audiolib.Ok;            --  End_Of_Stream at the end
      Buffer.Interleave (Signed_16, Bytes (1 .. Buffer.Interleaved_Bytes (Signed_16)));  --  use Audiolib.Buffers
   end loop;
end if;
Reader.Seek (48_000, Status);                     --  exact: the next Read starts at frame 48000
```

`Open` takes `Audiolib.Limits.Default` unless limits are given. Vorbis, Opus, AAC, AC-3 and DTS (but for its lossless streams) are decoded to float
samples (`Kind = Float_Samples`, `Bits_Per_Sample = 0`; Opus always at 48 kHz, the OpusHead input rate is
only informative), PCM, FLAC, ALAC, ADPCM, TTA and WavPack to integers
(floating-point WavPack to float); `Positions` gives each channel's speaker in the codec's own
order (Vorbis I §4.3.9 for Vorbis and for Opus mapping families 0 and 1; family 255 channels are
`Unassigned`). `examples/src/decode_audio.adb` turns a
reader into a WAV file, reordering channels into channel-mask order. `Audiolib.Mixing` mixes a buffer
down to stereo or mono (`Mix_Down`, `Gains`) and puts channels in channel-mask order (`Order`, `Arrange`). `Description` is valid while the reader is
open; `Position` is the next frame. `Diagnostics` describes the last operation only.

## Sources

`Sources.Source` is an interface: `Size_Known`, `Size` and `Read_At (Offset, Into, Last, Status)`. A read
that returns fewer bytes than asked marks the end of data; `Io_Error` reports a failure. `Memory_Source`
copies its data; `File_Source` reads a file through `Ada.Streams.Stream_IO`. The reader does not own a
caller's source, which must outlive it.

## Buffers and conversions

A buffer holds planar samples of 1 to `Max_Channels` channels, either integers with `Bits` significant bits
or IEEE doubles nominally in -1.0 .. 1.0. `Normalised_Sample` divides an integer exactly by 2**(Bits - 1).
`Interleave` writes little-endian frames in one of the output layouts:

| Layout | From integers | From floats |
|---|---|---|
| `Signed_16`, `Signed_24`, `Signed_32` | widening shifts left (exact); narrowing rounds to nearest, ties up, and clamps | scaled by 2**(n - 1), rounded with floor (x + 0.5), clamped to the range |
| `Float_32` | exact division by 2**(Bits - 1), rounded to binary32 | rounded to binary32; only values beyond the binary32 range are clamped |

## Encoding

```ada
procedure Keep (Packet : Audiolib.Byte_Array; Frames : Natural);    --  yours: store the packet

Encoder.Configure ((Codec => Audiolib.FLAC, Sample_Rate => 48_000, Channels => 2, Bits => 16, others => <>), Status);
Encoder.Encode (Buffer, Keep'Access, Status);     --  buffers of any length; whole packets come at once
Encoder.Finish (Keep'Access, Status);             --  the last packet
Encoder.Setup                                     --  what the container stores; complete after Finish
```

`Positions` names the loudspeaker of each channel, so that they are put into the codec's order; without it they are taken to be in it.
`Effort` trades time for size; PCM, FLAC and ALAC never change the sound. For AAC, Vorbis and Opus (`Lossy`) `Bit_Rate` sets the average
size. Their decoders give `Lead_In` frames before the sound, which the container must tell to leave out, and the last packet may go beyond its end.
`examples/src/encode_audio.adb` writes FLAC and AAC files.

## Packet decoding

```ada
Audiolib.Decoders.From_Container ("A_PCM/INT/LIT", Codec_Private, Rate, Channels, Bits, Config, Diags, Status);
Decoder.Configure (Config, Status);
Decoder.Decode (Packet, Buffer, Status);          --  one packet to one buffer
Decoder.Reset;                                    --  after a seek
```

`From_Container` knows the Matroska, ISO BMFF/QuickTime and WAVEFORMATEX identifiers of
`docs/FORMAT_SUPPORT.md`. For FLAC, `A_FLAC` takes the Matroska CodecPrivate (`fLaC` and the metadata
blocks) and `fLaC` the `dfLa` box payload; each packet is then one FLAC frame. `A_VORBIS` takes the
Matroska CodecPrivate (the identification, comment and setup headers, Xiph-laced); each packet is then one
Vorbis audio packet, and the first packet after `Configure` or `Reset` yields no frames (it primes the
overlap). `A_OPUS` takes the Matroska CodecPrivate (an OpusHead, RFC 7845 §5.1); each packet is then one
Opus packet (a multistream packet for more than one stream), and every decoded sample is returned: the
pre-skip (Matroska CodecDelay) and DiscardPadding are the container's to apply. `mp4a` and `A_AAC` take an AudioSpecificConfig (from the `esds` box or the
CodecPrivate); each packet is one raw data block of 1024 frames, or 2048 with band replication (HE-AAC), and the encoder's delay is the
container's to remove. Many HE-AAC files do not announce it: call `Examine` with one of the first packets before `Configure`,
and `Sample_Rate` and `Channels` of the configuration become those of the decoded sound. `Latency` tells how many sample frames that
sound lags behind the times of its packets: take them off. `Packet_Frames` tells how many sample frames a packet of FLAC, Opus,
Speex or Vorbis stands for without decoding it, for containers that do not store the lengths of packets. Extended HE-AAC (object type 42)
states everything itself and gives 768 to 4096 frames per packet, but decoding cannot start at every one: until a packet that
`Can_Start` accepts, the decoder gives silence, so go back to such a packet when seeking. `Opus` takes the `dOps` payload. `A_MPEG/L1`, `A_MPEG/L2`, `A_MPEG/L3` and `.mp3` take no configuration, only
the rate and 1 or 2 channels; a packet holds one or more whole frames, and after `Reset` some packets are silent until
their data is complete. `alac` and `A_ALAC` take the magic cookie, with or without its boxes. `ima4` takes the rate and the channels; ADPCM with a
WAVEFORMATEX (`A_MS/ACM`) the whole structure, and a packet of either one or more blocks. `ac-3` takes a `dac3` and `ec-3` a `dec3` payload; they, `A_AC3` and `A_EAC3`
also take a first frame, or nothing when the rate and channel count are given; a packet holds one or more access
units. `A_DTS`, `dtsc`, `dtsh`, `dtsl` and `dtse` take a first frame, which is best since only it tells whether a stream is
lossless and which channels it has, or nothing, when the rate and channel count are given; a `ddts` payload is not read. `A_TRUEHD`, `A_MLP` and `mlpa` take
a first unit, or nothing when the rate and channel count are given; a packet holds one or more units, and after `Reset` those before the next
major sync are silent: start at least 128 units before a target. `A_TTA1` takes the rate, the channels and the bits; a packet is one
frame, the last of which may come out up to seven sample frames too long. `A_WAVPACK4` takes the rate and the channels, with or without the
CodecPrivate; call `Examine` with one of the first packets, which knows the kind and the bits of the samples. `samr` and `sawb` (AMR) need nothing. `adpcm_swf` (Flash ADPCM) takes the rate and one or two
channels, `nellymoser` the rate; a packet is what follows the first byte of a sound tag of Flash video. `speex` takes the header packet of an Ogg stream, or a
rate and one or two channels. Windows Media Audio takes the whole WAVEFORMATEX (`A_MS/ACM`); a packet is one or more blocks of `nBlockAlign` bytes. Its frames run
across packets: `Placement` tells how the sound a packet gave lies to the time of that packet, and after the last packet `Drain` gives what the decoder still holds. Configuration bytes win over
the container's numbers when they disagree
(`config_mismatch` warning).

## Capabilities

`Capabilities.Container_Support`, `Binding_Support` and `Feature_Support` report `verified`, `planned` or
`unsupported`; `docs/FORMAT_SUPPORT.md` is generated from them.
