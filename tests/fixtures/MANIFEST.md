# Fixture manifest

Every fixture the Ada generators in `tests/src/shared` write (`Audiolib_Fixtures.Catalogue`), with its size
in bytes and SHA-256. `generate_fixtures` writes them to `tests/fixtures/generated/` (not committed) and
prints these rows; `check_fixtures` requires this table to equal the generators. Fetched third-party
material (the FLAC testbench, from M2) is never committed and is listed in `docs/TESTING.md`.

| Fixture | Size | SHA-256 | Description | Licence |
|---|---|---|---|---|
| pcm_u8_mono.wav | 844 | cd0a5fcf73087d907f46aaa8a7305227a12947a1cec7159a79d53922ba91735a | unsigned 8-bit mono | MIT (generated) |
| pcm_s16_stereo.wav | 17728 | 5edda09df24c7a633258911a2fe954642a5a8793ce720c5eeac16491c1ec8392 | signed 16-bit stereo with INFO tags | MIT (generated) |
| pcm_s24_stereo.wav | 28856 | 5ab94363aeffba47c0b92206d7c64fb799507362b7bb9a755c89d09c37741d3b | signed 24-bit stereo, odd junk chunk | MIT (generated) |
| pcm_s32_mono.wav | 38444 | 23085ffb95ad029f3f1afe22600e611fd51e3333dd7890915313de556f20b81a | signed 32-bit mono | MIT (generated) |
| pcm_f32_stereo.wav | 38488 | 755f7aa5709ea6c91f60886912ae66cf2a7a7c64d41d8c3b812e4af96a50e0b6 | IEEE float 32-bit stereo | MIT (generated) |
| pcm_f64_mono.wav | 17684 | e221d6c0ee3a26bb8fe4ee945babd737ad518ab6ef0a3d4d61f67358167c51f8 | IEEE float 64-bit mono | MIT (generated) |
| ext_s20_stereo.wav | 28868 | 2a48206f163ec094cfd6ea2337412ff24300beb7076e07bd4309c97c836d500b | extensible, 20 valid bits of 24, stereo | MIT (generated) |
| ext_s24in32_51.wav | 57712 | fd0d1d1e2c8b84428e0f01fc620b0d95b728e6c124087999a55a7f0de625a575 | extensible, 24 valid bits of 32, 5.1 | MIT (generated) |
| ext_s16_71.wav | 35360 | a61ba4bfb2ba8f3402c374cb6cefad20d3ab7818c1d3c3b3222afc02ee4bf642 | extensible 16-bit 7.1 | MIT (generated) |
| ext_f32_quad.wav | 25712 | 03b018d15720c096def667f9995b15cf6a71fa8dbedec9d2586ec9a2a5bb4850 | extensible IEEE float 32-bit quadraphonic | MIT (generated) |
| flac_s16_stereo.flac | 58219 | ddebc74a6adba9a6830ffd8bc9d5c9218ba55406b20f30f64ca16ca551e7c778 | FLAC 16-bit stereo, fixed predictors, seek table and comments | MIT (generated) |
| flac_s24_51_lpc.flac | 121277 | aa5c1c37fe934a8dabb6491839274421dd572afa1edd01bf8fddcaca960f5ce7 | FLAC 24-bit 5.1, order-12 LPC, 5-bit Rice parameters, channel mask | MIT (generated) |
| flac_mid_side_variable.flac | 56824 | 1ad0bfc4c31bd47ce48c7213168ae6c923ddd7d8b36d4eaa8a3c766840c89d17 | FLAC mid-side stereo, variable blocks, escaped partitions | MIT (generated) |
| flac_s8_mono_wasted.flac | 3576 | 9da2834ec1531207866d8034ec2b994792efdf6480c557fb866a0d1f801619ec | FLAC 8-bit mono, wasted bits, constant and silent blocks | MIT (generated) |
| flac_s32_side_verbatim.flac | 24449 | cdfa94a1de9eb41293390c89a298777e13eaef722074c969b6e573ad7806410d | FLAC 32-bit left-side stereo, verbatim subframes | MIT (generated) |
