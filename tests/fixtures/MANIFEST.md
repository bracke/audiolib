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
| vorbis_floor1_stereo.ogg | 5074 | 290e9bd0f983683c9f0684d2a8c416ff8329c8af6e1494dc50807ceb7ea13cdb | Ogg Vorbis, floor 1, residue 2, coupled stereo | MIT (generated) |
| vorbis_floor0_mono_trimmed.ogg | 3145 | aa5b44297d7a40f0a12ef4398f5982e894daf711d46c8207fe3d2bd9ef40e901 | Ogg Vorbis, floor 0, residue 0, lookup 1, trimmed both ends | MIT (generated) |
| vorbis_res1_51_submaps.ogg | 10585 | e0ea69b4df0e6c0530c278324044def053bd63eef63f7902d375b93444208418 | Ogg Vorbis 5.1, residue 1, two submaps, short blocks, cut packets | MIT (generated) |
| vorbis_chained.ogg | 5389 | a2d3b668a99f23bb4403aed3c1f304a263dfdba7a206dc4130362541c10a158d | Ogg Vorbis, two chained links of one format | MIT (generated) |
| flac_s16_stereo.oga | 97823 | a994e2ba31c30fdc8e46cf1c914769b42f8a6ab2a6511bb90a8df1ae2cd7b938 | Ogg FLAC 16-bit stereo, fixed blocks | MIT (generated) |
| flac_s24_variable.oga | 51526 | ba993864d8d870ebacf113e225293e30a28973ce656a15409938955a7c28cca8 | Ogg FLAC 24-bit mono, variable blocks, LPC, 5-bit Rice parameters | MIT (generated) |

## Vorbis oracle (`tests/fixtures/oracle/`)

The offline oracle approved by the owner on 2026-12-26 (docs/TESTING.md): FFmpeg 6.1.1 with libvorbis 1.3.7
(Ubuntu 24.04 packages), run by hand through `make_vorbis_oracle`, never by the tests. `Encoded` cases are the
project-owned signal of `Audiolib_Fixtures.Oracle.Signal`, written as a 32-bit float WAV and encoded with

    ffmpeg -i input.wav -c:a libvorbis -q:a Q -map_metadata -1 -fflags +bitexact -flags:a +bitexact
           -page_duration 100000 -f ogg NAME.ogg

`Generated` cases are streams of the fixture writer `Audiolib_Fixtures.Vorbis` (rebuilt by the tests, not
committed). Every case is decoded with

    ffmpeg -c:a libvorbis -i NAME.ogg -f s16le -c:a pcm_s16le NAME.s16

to libvorbis' float output v written as trunc (v * 32767). The committed files are the `.ogg` files of the
Encoded cases and every `.s16`; all are MIT-licensed project material (the signal and the fixture streams are
the project's own; the encoder's and decoder's output carries no licence of its own). `make_vorbis_oracle
--check` (a check_all lane) and the tests verify these digests.

| Case | Kind | Ogg size | Ogg SHA-256 | s16 size | s16 SHA-256 |
|---|---|---|---|---|---|
| vorbis_qm1_mono_8000 | Encoded | 4995 | 8e605d7e73496a3c2609a2301ed47e5e59590cf9e10ce74878dc661ccddb6dfd | 16000 | ddf11a7a81b877bcbb90f7699da4ad77d2fb22d8818aed24411f3e40f1fac6a5 |
| vorbis_q0_mono_11025 | Encoded | 4519 | 586882d89b24b01cead7627268b7cc95a3e5bc7f81b4088060aad06c955349a3 | 17640 | 083f475f2e324de680954573f974d02c552d6a8dc5b8f0030c1e21cd92974d96 |
| vorbis_q2_stereo_22050 | Encoded | 7396 | 6d633abfe0f0e3e40de47cdb9abbbf58895ba7819c72e93bfb7ab2db89ceb53e | 52920 | 92287660cf600f0fca5556b82c106c2b1e52ca0895b71432f13a2c70bcb60716 |
| vorbis_q5_stereo_44100 | Encoded | 10667 | 0d16241d108570e055b8e430efb74cb2e1ced347b3771f1fff1a7d7cc6039bd7 | 88200 | e7b996b4629449e0a88a07293d567c2c9040063e1b043916a11d8ccbc19ca6f4 |
| vorbis_q10_stereo_48000 | Encoded | 14521 | 95b9ef293e87d50c31b57c298212238b8392ec14ff9854f186ff32aa56223707 | 76800 | a2b301d63a3a46d1f76d5e75fa18def4d366f6b7603c1fb0955c563057dd1e0f |
| vorbis_q4_3ch_32000 | Encoded | 9874 | ddc66e838b17e6c60060f02de278ebb9e293732c1e2b4c297ed69e1cab3c88e0 | 76800 | a22a5972c72ffc83bc1bf0e8e0abbb158f3799e70f6f0c0471eec4b6c13de07d |
| vorbis_q3_quad_44100 | Encoded | 10359 | 335d68f699b64412e8a7563470af78f2fd2ac6dede7bd8cefbf9c8fffcc86df9 | 105840 | 0bd522c488e6bb61329c5d2bbebd6972afd3ec8a2af76dcb86276fb12a679cc6 |
| vorbis_q6_51_48000 | Encoded | 24834 | 5db40afaf68aef2ba8744acab05362f1ab27b515f204b22a8ea71f3d0dad3d07 | 172800 | c4ff8f056049725199bb9c223771ce64049b74b6e12dff90d1155e27e8e1b7d1 |
| vorbis_q4_61_44100 | Encoded | 16041 | 4b992c0b838aa04265bc75a0a932cd924018d999d1af35a5ae2727ada60f4bb7 | 154350 | e8124a0289892dc2e64aca57e49ebd4cee6060b1c9ec641f7f235c665242bd1b |
| vorbis_q4_71_48000 | Encoded | 20228 | c1150fcf01419514229b28388ad2d9d18ef6f56a89558b0f8908d21f24eb6803 | 192000 | 6283a25cf73722c554997ab22c6a5ddbde8f7797fc2fcb300412dcefb490fbed |
| vorbis_q8_stereo_96000 | Encoded | 11476 | dda11a3fef7fb288d9875d3653acbd5c67c8453fda547d3bbe3417d071f68717 | 96000 | 91f430689b4658b8c16fb201e7c88862fbe41e56f3c3c723bea7694cdefdf65b |
| gen_floor0_res0_lookup1 | Generated | 3370 | e957d8f048a6a31e98f6df984ffdec3e18131a8953a6f5f7750e28c0b097518e | 63744 | e1d3ea09e8ba5c22503b52bbfdfe386c0c126d99ca3a40a9f0a8f85f2731f83b |
| gen_floor0_res1_lookup2_odd | Generated | 5399 | fa1310211f20dd4a3ecab6c7c6ef5fbf8291d2677475dd89194df36906cf3d65 | 91648 | 7a5f84a9996bb31f65b64e23009f059f7866c379d657bdb1824490ab7eb654a5 |
| gen_floor0_res2_small_blocks | Generated | 2528 | dd7d8a7ca7da1915e7692cb55c79f8f82ed3e0138581ee1e0c506dcc3c82119e | 40704 | c7a450bbefef9b9018619a9cfe36c8cc9b957ef65d662c21123e57181d653503 |
| gen_floor1_res0_sparse | Generated | 3289 | dc99b70906d8a274002667839bf3362a61a99d7b2a6d08531c69964e28b14543 | 52992 | d739336d9fefa414d8092696a35498d3937773a63e97cd24aa33d6d3d8e77632 |
| gen_floor1_res1_ordered_submaps | Generated | 9789 | 21c56b78e005d414d7021d2f500f4d034137a0505dc474293ee02b9c727d199e | 161664 | e6e9729aa4ebe48b14fd05e0109202a689619347aa96041d8ebe796b14f9ae3c |
| gen_floor1_res2_51 | Generated | 15724 | 53b63c58f20b9b0d8664fe7563205437f7111d31fe636669fff5c3deaf230764 | 339072 | 252ad96d833a05f5eb0fdc6b208afd71a0eea38456bb51a62097df77ee0fd4eb |

## Opus oracle (`tests/fixtures/oracle/`)

The offline oracle approach approved by the owner for Vorbis, extended to Opus on 2026-12-26 (docs/TESTING.md):
FFmpeg 6.1.1 with libopus 1.4 (Ubuntu 24.04 packages), run by hand through `make_opus_oracle`, never by the
tests. The input is the project-owned signal of `Audiolib_Fixtures.Oracle.Signal` at 48 kHz, written as a
32-bit float WAV and encoded with

    ffmpeg -i input.wav -c:a libopus -application APP -b:a RATEk -frame_duration MS [-mapping_family F]
           -map_metadata -1 -fflags +bitexact -flags:a +bitexact -f ogg NAME.opus

and decoded with

    ffmpeg -request_sample_fmt flt -c:a libopus -i NAME.opus -f f32le -c:a pcm_f32le NAME.f32

to libopus' float output (its 16-bit output soft-clips). Both files of every case are committed; all are
MIT-licensed project material (the signal is the project's own; the encoder's and decoder's output carries no
licence of its own). The modes in each name are checked by the tests from the packets' TOC bytes.
`make_opus_oracle --check` (a check_all lane) and the tests verify these digests.

| Case | Channels | Encoding | Opus size | Opus SHA-256 | f32 size | f32 SHA-256 |
|---|---|---|---|---|---|---|
| opus_silk_mono_voip | 1 | voip, 12 kbit/s, 20 ms, family 0 | 1888 | 4e504611a5e73a320779d435a6f54708c57bd6caa421896e5270f4646f7db70f | 173244 | a03d44b88bbd73abfeef6d75b7932cb5395e1a3716c8b1b12d55e2203d24ef6d |
| opus_silk_stereo_60ms | 2 | voip, 12 kbit/s, 60 ms, family 0 | 1697 | 6de3ff984b20b427c7c7cbf53cac0f4425c3cf7861d4d95ada8921c078525fde | 307336 | a00368ea3a24c4b43115142936bd65a55a3dd6bb4ec37f026677b2b86ba499c6 |
| opus_hybrid_stereo | 2 | audio, 32 kbit/s, 20 ms, family 0 | 6906 | d9f6cffeeb9a51dc21918c6dee5c9882bfc05778dcc0f5f5e57080d6e7c8c6ef | 320056 | 799c641e5fd2a0d41acc097c8b3207fc8d85ed904c69360be20edf90f7e4c3c0 |
| opus_celt_mono_2_5ms | 1 | lowdelay, 64 kbit/s, 2.5 ms, family 0 | 6389 | 4e4a738416463949f5c4e0e771979d86d686428bd31b497b4b42d8a58274d7a7 | 96004 | b39cc383ac9291b6c356009708c6101b6cbb65254eb11021fc5e011511f6a825 |
| opus_celt_stereo_10ms | 2 | audio, 160 kbit/s, 10 ms, family 0 | 26042 | c9094752050f21ce11d7026195f30327457715db00226cd87cef4659346ff8ae | 288984 | 2877cef07981df1ebd4044b346c336c873d7e75e1297b714f1a2e5523a4ba98c |
| opus_celt_stereo_40ms | 2 | audio, 96 kbit/s, 40 ms, family 0 | 16572 | ffe20ad18961a105212a7629a5d973a55bf399529253058034c881d0af0124e3 | 266664 | 10afe8a55652f3b7533be80dfb79df1c7b37af5e54477c3073aba31ba3c903c5 |
| opus_51_family1 | 6 | audio, 256 kbit/s, 20 ms, family 1 | 35954 | 540ce292cec6158ab08201e3d1a9ec385e0dbcf90c773ae4ff411b13d043cd41 | 691464 | 08e879726d7780385624544bc3512e60367006808aca944ad4fd2e07c6ff4013 |
| opus_71_family1 | 8 | audio, 320 kbit/s, 20 ms, family 1 | 37199 | 08f3caa8409aadc1940fd141c534a527e71a2c907c5e59d3fbb9b68d29a20334 | 768416 | f5c8d7f374bde5eeb58c8ceabb6d3ee269dc0368436055dd7ff6faeb3a448fe4 |
| opus_quad_family255 | 4 | audio, 160 kbit/s, 20 ms, family 255 | 12573 | 124aceef0fd31657e5bba84c32d19693891fb47ea8e06f7b6e99b5a736a6d968 | 422512 | 2b6c6d861935e70b29a64e572fa7f3bb5f682d2c74ae20edafeff7944d30019f |

## AAC oracle (`tests/fixtures/oracle/`)

Made like the Opus oracle, with FFmpeg 6.1.1's own AAC encoder and decoder, run by hand through
`make_aac_oracle`, never by the tests. The project-owned signal, written as a 32-bit float WAV, is encoded with

    ffmpeg -i input.wav -c:a aac -aac_pns 0 -b:a RATEk -map_metadata -1 -fflags +bitexact -flags:a +bitexact
           -f adts NAME.aac

and decoded with

    ffmpeg -strict 1 -c:a aac -i NAME.aac -f f32le -c:a pcm_f32le NAME.f32

Noise substitution is off because its samples are random; `-strict 1` makes FFmpeg read channel configuration 7
as the standard defines it. All files are MIT-licensed project material. `make_aac_oracle --check` (a check_all
lane) and the tests verify these digests.

| Case | Channels | Encoding | AAC size | AAC SHA-256 | f32 size | f32 SHA-256 |
|---|---|---|---|---|---|---|
| aac_mono_22050 | 1 | 22050 Hz, 32 kbit/s | 5921 | 835aab1353d9882da153e57b92652510aaf34751675436ed5735693db26a183d | 110592 | 8f2d05a7e2b696994094def072a178ade435ca343f977231dfeeaa9c6c875da6 |
| aac_stereo_44100 | 2 | 44100 Hz, 96 kbit/s | 15528 | 68614b52ff1bbafa2414b85b8d2d1b65ac8b20ac3afe0ae29c2197df4e8d218c | 393216 | 15dadc1b3ffb45396621a98c25e46fe3c2369dffa85277e2152e22f413697f93 |
| aac_51_48000 | 6 | 48000 Hz, 256 kbit/s | 19254 | d240bf923dd074f2f626762f71382eb17d7ea899764c2b2525e8cdfdb05dfad1 | 614400 | 4a38e64d2030d809426be749407cadca2fa2d4b611605b19dfc91842c054ae0a |
| aac_71_48000 | 8 | 48000 Hz, 320 kbit/s | 16620 | 02d7d08c559ac440fb4baa8f1ece1e915fe2b40f69425c58e3a11f3e6423ff2d | 622592 | 263e32e2f535f52ef81bd8d96ee432a791c647de6abe8e87acdd0ef61dfc9b82 |
