# Roadmap

| Milestone | Status |
|---|---|
| M0 Repository, rules and foundations | complete |
| M1 PCM and WAV | complete |
| M2 FLAC | pending: the next milestone |
| M3 Ogg and Vorbis | pending; the offline oracle awaits owner confirmation (docs/SPECIFICATION.md) |
| M4 Integration and release qualification | pending |

## Known limits

- RF64/BW64 and AIFF are recognised but not decoded (plan §3.1 reports them unsupported).
- Opus and AAC need separate owner decisions (plan §1.2).
- `static-pic` and `relocatable` builds are verified by the gate; nothing in the closure restricts them.
