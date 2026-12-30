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

Streams of 960-sample frames: `make_aac_oracle` takes the ISO/IEC 14496-26 stream NAME.mp4 (fetched, not committed), adds
to its configuration that there is no spectral band replication, decodes it with FFmpeg and keeps some blocks.

| Case | Channels | First block | Blocks | f32 size | f32 SHA-256 |
|---|---|---|---|---|---|
| al960_sbr_ps_01 | 1 | 50 | 12 | 46080 | 758b648a8387d185e66b6b121c4d12d44c2a0e804b78d47340147ed44b676db9 |
| al960_sbr_e_48_1 | 1 | 1 | 8 | 30720 | 08604f5605b1e22ec5f37c263e4cd6240ba46891e467de1aec9ba361e4d13d5d |
| al960_sbr_i_32_2 | 2 | 1 | 8 | 61440 | ecfe04206a5822949e733813e2f7ae120d436f655fd8d5cefe6f377d4ea99d10 |
| al960_sbr_s_44_2 | 2 | 8 | 8 | 61440 | 02892c71a2c88fc2712486059175f24d9cd64610fd58c8534bd0acf6db4771c9 |

High Efficiency AAC: `make_aac_oracle` decodes the ISO/IEC 14496-26 stream NAME.mp4 (fetched, not committed) with FFmpeg 9.1,
band replication and parametric stereo included, and keeps some blocks as `NAME.he.f32`:

    ffmpeg -ignore_editlist 1 -c:a aac -i NAME.mp4 -f f32le -c:a pcm_f32le decoded.f32

| Case | Channels | Blocks kept | f32 size | f32 SHA-256 |
|---|---|---|---|---|
| al_sbr_e_48_1 | 2 | 30-32 | 49152 | 19c303d2bb55e1161112b4b5f183d5143a7cf8ad4a98bf1891f6ca33dfef189d |
| al_sbr_s_44_1 | 2 | 30-32 | 49152 | ffe9c48d9311fe469e5735bb3ad815e7508338ca6f3851d84f75a1d5b728eabc |
| al_sbr_i_44_2 | 2 | 30-32 | 49152 | ad1769d2ea3efd4365c699327a41314d084e233604c13520d9880096205dd30c |
| al_sbr_ps_03_new | 2 | 40-42 | 49152 | 36f05fdb74027de302dcc23cae4ad06acca855b24bb378fc2275f4e36afde2c8 |
| al_sbr_ps_06 | 2 | 60-62 | 49152 | bf8498637420db7b7929c638aa00e2326afca681118b55ac65807629e14a5f89 |
| al_sbr_qmf_44_1 | 2 | 100-102 | 49152 | 64d08680039478cd6fde70dc6886e79e9b691ed6cadb8b710b946b508607e15a |
| al_sbr_cm_48_5.1 | 6 | 60-61 | 98304 | 984c36d6861ec539aeb150d72438f550d25857e2a0217c4affb4d06dabd3bca3 |
| al_sbr_gh_48_1 | 2 | 20-22 | 49152 | a086f030526fedac1cfd5e983efc8de93c1a14c847e3cc2d147e9f45b8b69603 |
| al_sbr_sr_24_2_fsaac24 | 2 | 50-52 | 24576 | 108d7a9e2f78c33cfb6c05158f02e90b1c7a01d4426ba38687d3c49c4a46e352 |
| al_sbr_sr_16_2_fsaac08 | 2 | 40-42 | 49152 | 4c585298d2ada43d1aa3d1d8afa2ea48d2897a583ba5f6833235b6fe2191bd48 |
| al_sbr_sig_48_2_sig0 | 2 | 40-42 | 49152 | 3fa3be85b62f88ef7146358242c198b8c09017ee67e8757b58a89e230e8e6e2a |
| al_sbr_sig_48_2_sig1 | 2 | 40-42 | 49152 | 3fa3be85b62f88ef7146358242c198b8c09017ee67e8757b58a89e230e8e6e2a |
| al_sbr_twi_22_1_fsaac22 | 1 | 6-8 | 12288 | c1bcf6cbf60472603ca442c658bfebc259c617731418d28a746be33b1b0512da |
| al960_sbr_ps_03 | 2 | 40-42 | 46080 | 78c718f3714f640a908494277825da286d558923c95b28c4d7fac8c6ddf98872 |
| al960_sbr_ps_01 | 2 | 40-42 | 46080 | 78c718f3714f640a908494277825da286d558923c95b28c4d7fac8c6ddf98872 |
| al960_sbr_e_48_1 | 2 | 30-32 | 46080 | 0fbac1400b3660d9e6bb61d96d82b9dcce094faaf9ee255d7d1000fb236c1355 |
| al960_sbr_s_44_2 | 2 | 30-32 | 46080 | 4ebfb1f7d434d8cf00079b8737631dc625d543d07ccd1b699249c89b6e23ea1b |

## AC-3 oracle (`tests/fixtures/oracle/`)

The streams are random frames of the project's own generator (`Audiolib_Fixtures.AC3`), not encoded sound: they use
every field and tool that FFmpeg reads as the specification says (`docs/TESTING.md`). `make_ac3_oracle`, run by hand
and never by the tests, writes them and has FFmpeg 6.1.1 decode each with

    ffmpeg -i NAME.ac3 -f f32le -c:a pcm_f32le NAME.f32

All files are MIT-licensed project material. `make_ac3_oracle --check` (a check_all lane) and the tests verify these
digests; the tests also check that the generator still writes the same streams.

| Case | Channels | Content | Stream size | Stream SHA-256 | f32 size | f32 SHA-256 |
|---|---|---|---|---|---|---|
| ac3_dual_48000 | 2 | AC-3, acmod 0, 3 frames, seed 1 | 7680 | 4feb505bcb7502264ae5c59216ab38b801d684349bdac0568c9943fa551d0157 | 36864 | bf14a4c9b7d3950d4e3b5c6c6ca917ef841a75d42e7c41f63ff7a30c5b01c392 |
| ac3_mono_lfe_44100 | 2 | AC-3, acmod 1, 3 frames, seed 2 | 8358 | b483454267e9412548c774f084a5ee7d43a4333b03420e8ea7d389e98f3f53e6 | 36864 | 34c9856529cee0ba6724028f1812c7c1f1028cf93e111aa1e9a2ea5a67560523 |
| ac3_stereo_44100 | 2 | AC-3, acmod 2, 4 frames, seed 3 | 11144 | 61efed90458dffe039aee909ad7c18500f735d4e936672508553e38ae9d98153 | 49152 | 0d336971adc1a87adc39e413fb2defb3988d733794900340e02b3e6029699cad |
| ac3_30_32000 | 3 | AC-3, acmod 3, 3 frames, seed 4 | 11520 | 866ef1748c93c1fb59edc42edd0d42adbe1f164468f9514b586871560b129b7d | 55296 | ad402be5cff0cbd8e86c7e92466f2d0863dafbf04535ffdc67a0d3955ea1b963 |
| ac3_21_48000 | 4 | AC-3, acmod 4, 3 frames, seed 5 | 7680 | 4b40240faf7bd2c0a87f8011c29c9833b70388fa43eea09805f81a6bfc773f53 | 73728 | ac8554d8add5addd86f9c78f1b0e93485f123c8547ae1e8d6aca280bf9f12c3f |
| ac3_31_48000 | 4 | AC-3, acmod 5, 3 frames, seed 6 | 7680 | 29ee042755581e1f182ba00e8e6c3349939441563a774c32c3c9e4fabc9c4657 | 73728 | 0664bdeb720a91ff9f8037179d365075600ae314620a899d2e5f36785898fba6 |
| ac3_22_48000 | 5 | AC-3, acmod 6, 3 frames, seed 7 | 7680 | 2df5f1ead6b903aed78cdc871d4fbb4de4fc8dde1340099cce940ef021de09c8 | 92160 | a946c5aa0a51adb7180bb25ec753b5c1ca76f4b9845039bcd14801ccb8daf121 |
| ac3_51_48000 | 6 | AC-3, acmod 7, 4 frames, seed 8 | 10240 | 7b6f750cd3a936be0ca06bc8d827f11a5a820743bc65cd582ee85718643f2976 | 147456 | 9b331698d8aaa009d312950d73175f60801e1c878ff99e5ffec813c8971ce3f2 |
| eac3_mono_48000 | 1 | Enhanced AC-3, one block, acmod 1, 12 frames, seed 9 | 38400 | d9f7c8ae5c1add9f31d299c442bd414febb86def4bf2bd74ee257a2e17500b7d | 12288 | c19bdec93fd1346d7c5514bbc8e0a32034d8dec41d3af879f5a46adfd335df31 |
| eac3_stereo_44100 | 2 | Enhanced AC-3, one block, acmod 2, 12 frames, seed 10 | 38400 | 5bbb21c7041cb9f3b1d61ea5a2a2cbce43a6b50720065455d35cc752fbc2db9a | 24576 | 95e64a8f3ae364ba8a14f92511af299709418f4f124ecdb3168560030a0854b4 |
| eac3_stereo_48000 | 2 | Enhanced AC-3, one block, acmod 2, 12 frames, seed 11 | 38400 | 46b24812266197556b3a5224ed81f7edbedafd50442b9c28fe8b4ee7cd7c27ff | 24576 | 6503715fafdd8ab4285af01b36e7f22afd3c5e61bbcb034052ea24d9316e0ac9 |
| eac3_22_32000 | 4 | Enhanced AC-3, one block, acmod 6, 12 frames, seed 12 | 38400 | b7286df3c7345ac6ceb58d806de9d5d4956436da5b19cadda7935090619d5b68 | 49152 | 4e56f058cb073b9eab31f44f3aac6397b9482dfd1549e0a22b731e76fc7deeac |
| eac3_51_48000 | 6 | Enhanced AC-3, one block, acmod 7, 16 frames, seed 13 | 51200 | 27b9576b837543f055e6a0d5b98b2505d9d4ef303e83e64ffe944ebe4361135b | 98304 | 801b704c9f15316f6ad853fe62d1ce7111f90ed1a21c9cacaed201c2518d22e1 |

## DTS oracle (`tests/fixtures/oracle/`)

The streams are random frames of the project's own generator (`Audiolib_Fixtures.DTS`), not encoded sound. `make_dts_oracle`, run
by hand and never by the tests, writes them and has FFmpeg 6.1.1 decode each with

    ffmpeg -cpuflags 0 -core_only 1 -f dts -i NAME.dts -f f32le -c:a pcm_f32le NAME.f32

All files are MIT-licensed project material. `make_dts_oracle --check` (a check_all lane) and the tests verify these digests; the
tests also check that the generator still writes the same streams.

| Case | Channels | Content | Stream size | Stream SHA-256 | f32 size | f32 SHA-256 |
|---|---|---|---|---|---|---|
| dts_mono_32000 | 2 | arrangement 0, 4 frames, seed 1 | 1748 | 08f24df1856a49d92b118a275c770d12253e4f39156b01deb749893c3c4894b7 | 16384 | 09495771d6292db7e40ffb886b3e91e4cf9d5a0df21734d9e46bd567b51db326 |
| dts_dual_48000 | 3 | arrangement 1, 4 frames, seed 2 | 4440 | 4252ca9c8f7a91fdf5d79a5af19fc4ee463e91210e560b659641b05b7b9788c8 | 24576 | b3a1ec61d3d10151030f6389080429257636da5ddbede320cbbab224bf94aa47 |
| dts_stereo_44100 | 2 | arrangement 2, 4 frames, seed 3 | 2176 | eb0431d8c2e674c8b68927747a5a10a0da2f4fa826d7f5ae64489cd0349589ba | 16384 | 56cd20a37026a329ecec4699f57aadfd8137e17fc9ac52ea86ea8a77f43ec26f |
| dts_sums_48000 | 2 | arrangement 3, 8 frames, seed 4 | 4384 | 3ff1a7c1a85e3526b50b70a943cb90c5da3999e739f6a672f23332b02f4708d6 | 16384 | 7dec3ba3a84bb87a8698cce982095eb799fcd587c1f1fd982a8b3a5f63c77444 |
| dts_total_48000 | 3 | arrangement 4, 2 frames, seed 5 | 2180 | 9d63e3337977fe353c4d2c13ee1a23925ab0272edd6f80b93ba5de00b9740cc2 | 24576 | 895b0c3411500558a4cf7135007becc9ff1eca896264116c7d938d5f5afe88bc |
| dts_30_48000 | 4 | arrangement 5, 4 frames, seed 6 | 3404 | ad836eb18a51ed59ef49bb4d05df0817144aab11dd139f51aee12099036d6a2b | 32768 | 4f8dd721177c0c50f981765de604e373170e25bc0a1c2d729898ace90cca06a8 |
| dts_21_44100 | 3 | arrangement 6, 4 frames, seed 7 | 5352 | ff6b7a33bbd1f550b70fc0d74ab72c8334d9212ba71a2a2b083e636d48498954 | 24576 | c128fd7293b1be196e9e6a9ff189eb760983a745695e972e433090fe8397b51c |
| dts_31_48000 | 5 | arrangement 7, 4 frames, seed 8 | 3740 | 0c3c13e722741d0ed361a74d440639795a8881c792098ea6cba94e937285f511 | 40960 | 285bdc71dfa4b990fe86d53e2a7ccee46f701631e869a8aec0561b881c6ae624 |
| dts_22_32000 | 4 | arrangement 8, 4 frames, seed 9 | 8544 | fa20d06a0c5e1a5d5a049e12fe1e6712aa1dcffee93021f06e8935ed02806ec6 | 32768 | 594670a34936e32a80991ceaf9323ed5ac0273026e95a93622ff0a6e094b7662 |
| dts_51_48000 | 6 | arrangement 9, 4 frames, seed 10 | 5712 | 0ada864bf376b4a3df45b7d98300a04e135a496cebf5a9897475f1fe003508d6 | 49152 | 97fe84264ebf9451c57dee56a4432151ca6a4de66e199500ba50c222aab4eb38 |
| dts_long_48000 | 3 | arrangement 2, 1 frames, seed 11 | 5168 | 1e7f596d68fb37293450657f4b2560aa30a649cf6f8871a593454807ce29a678 | 49152 | 97efedbcc2dbd378e8faeb37ef9ed8c827853976c5ef38a76f02d541ad9e9a69 |
| dts_low_words | 2 | arrangement 2, 4 frames, seed 12 | 4252 | 7820f8fe75cd641c7e3ec29ac5ff4091ee09fcc0b1961b38f9d37ee046d7dfa5 | 16384 | 89b7a036965553fce9c024a023c6d6a7b9ddc26242bb4a14ed4c322767f0980c |
| dts_short_high | 2 | arrangement 2, 4 frames, seed 13 | 2860 | ca012f0c2aa6c5b064c942057b3cfe012b2ac0f17619c4c2d226c138ae5a4c12 | 16384 | 4e93dea60fb4f2bf932374ce854bac3a23ba275c6de7327971f1bd8cde7a0d66 |
| dts_short_low | 2 | arrangement 2, 4 frames, seed 14 | 5160 | 02a9a1659faba8ccde0f253a464a797ba9aa6d6a1fdc87cca47ca252dfde06dc | 16384 | 600a1a820570dfe38f2522d8c315494acac71b9189b1e6cbfb9c7e33fc9017c5 |

## DTS Express oracle (`tests/fixtures/oracle/`)

Random frames of `Audiolib_Fixtures.DTS_Express`, written by `make_dts_oracle`, and their samples from a build of FFmpeg's
decoder with the window and the limit of the specification (docs/TESTING.md):

    ffmpeg -cpuflags 0 -f dts -i NAME.dts -f f32le NAME.f32

All files are MIT-licensed project material. `make_dts_oracle --check` and the tests verify these digests.

| Case | Channels | Content | `.dts` size | `.dts` SHA-256 | `.f32` size | `.f32` SHA-256 |
|---|---|---|---|---|---|---|
| express_mono_48000 | 1 | 2 frames, seed 1 | 4096 | a4960859ac90450e467ec982be9421139c4f293d024e285a98a62c144654a928 | 32768 | ecb689145fc433da694a824f79e3f56d663e72c3c60e0646e3c37e63c5dd954d |
| express_low_48000 | 3 | 2 frames, seed 2 | 4096 | c5c4def23cd7132d2ff9155c128d9b081d38c90e11a2250d93e18baabeb0585d | 98304 | 0785421c19b02ffa8957a557983002d9e7c05fdcfa3d74693bf44b60b7bae5b0 |
| express_51_48000 | 6 | 2 frames, seed 3 | 4096 | 6dc1b004a0513791f7753b585316ae30a0e3fb96919beb023de7f311094dc1a2 | 196608 | 1b1b04693b3cf4ba135cdac81b3f456a8498f7146cd7b5dca91f4c248ffcefb1 |
| express_30_44100 | 3 | 2 frames, seed 4 | 4096 | ad96052223f922a0f2f2aaa8ee944551af776d6c9f6d1bfe0572f30b43e18f8b | 98304 | f9e2a7a0e3211037715c7d679ff05afddbae3862e08c6ccf770f20bd60effd9a |
| express_stereo_22050 | 2 | 3 frames, seed 5 | 6144 | a63e881bddfdd0da4b2d99e627646119bf2e3b3116d2d9d6bc9f1fb9790a010a | 49152 | 4692cd7fe2c56512f770204de52c6e6ebef008b1922a249840579433a6c86c23 |
| express_mono_8000 | 1 | 4 frames, seed 6 | 8192 | b946f904571a6206d85228d3f31169075c055a8ef54671ac84672eabf9a7808c | 16384 | 5d4da986de547bcbde6e50eb98f2c1afd2a4ec95b4c8a6280d0229e7bc202e42 |
| express_downmix_32000 | 2 | 2 frames, seed 7 | 4096 | e6d16e34b3a5de8da125898d3ff095f7e00f2d67c90f41a743ca0c980f67f395 | 65536 | 3a3127e1b648cd40e23ca0f5381ae386398a6cf375cafaf6e3309f3c43e9c2e9 |
| express_30_24000 | 3 | 3 frames, seed 8 | 6144 | e12fdac5f0549a8adb487cad68f57e1a1c9bf3444f23cd84c2bfb3c0a35eff38 | 73728 | b91708e37ad5c2781c92585b91caab88327ba0755240293cc90a0247c2fa5f70 |
| express_40_12000 | 4 | 3 frames, seed 9 | 6144 | dfac97ce2c0ba17c9a632d0c92ea9f95691632eda3a3fd4d1421b8e93c1d1d44 | 49152 | f736c9e27a16227397a8c4743c34838d27f468a141ebaaae7eba574c4b7a37b8 |
| express_quarter_48000 | 2 | 2 frames, seed 10 | 4096 | 9049d913497dc501c860747990ba5587001362c7eaabea189c1757ac1ed8798d | 65536 | 435c4048fe79ce6a06c23c43cbb465b8a72f58de2d352c8dcb1ed0945fee452e |

## ALAC files (`tests/fixtures/oracle/`)

The signal of `Audiolib_Fixtures.ALAC` as FFmpeg 6.1.1's `alac` encoder writes it into Core Audio files. `make_alac_oracle`,
run by hand, writes them; `make_alac_oracle --check` (a check_all lane) and the tests verify these digests. All files are
MIT-licensed project material. The digests of the packets that FFmpeg's decoder confirmed are in that package.

| File | Channels | Bits | Rate | Samples | Size | SHA-256 |
|---|---|---|---|---|---|---|
| alac_mono_16 | 1 | 16 | 44100 | 9000 | 9178 | 71bca097d3b38ea88eebf1027306dd599bfbf4e5408747344c06fcde9269e37a |
| alac_stereo_16 | 2 | 16 | 48000 | 9000 | 17825 | d184b8c5e9382615bf7fc188a45c1761d0c59aa555f165aa406b673ae0b9105b |
| alac_stereo_24 | 2 | 24 | 96000 | 9000 | 35695 | 5ad72861151bfa3253972f2238ae6896eee5d1f1cb89c7a84b8fe3134064809c |
| alac_surround_16 | 6 | 16 | 48000 | 5000 | 28427 | 85146a7ef46e1def96176b4be45420c750b00e9b33a09105bdf242ba1bb40e91 |

## MPEG audio oracle (`tests/fixtures/oracle/`)

Made like the AAC oracle with FFmpeg 6.1.1, run by hand through `make_mpeg_oracle`, never by the tests. The project-owned
signal, written as a 32-bit float WAV, is encoded with

    ffmpeg -i input.wav -map_metadata -1 -fflags +bitexact -flags:a +bitexact -c:a libmp3lame|mp2 -b:a RATEk|-q:a 2
           -id3v2_version 0 -f mp3|mp2 NAME.mp3|NAME.mp2

and decoded with

    ffmpeg -i NAME.mp3 -f f32le -c:a pcm_f32le NAME.f32

FFmpeg leaves out the delay and padding that LAME states. All files are MIT-licensed project material. `make_mpeg_oracle
--check` (a check_all lane) and the tests verify these digests.

| Case | Channels | Encoding | Stream size | Stream SHA-256 | f32 size | f32 SHA-256 |
|---|---|---|---|---|---|---|
| mp3_stereo_44100 | 2 | Layer III, 44100 Hz, 128 kbit/s | 9612 | 738a6b2df685bcda41292c8547946f0604afdb05bd0e59e9bc7bc5305a33e1c4 | 192008 | 801f0de975c81cfd1b86b4621b32afdd53c113d4e1f6e915e58c305b6f20a86a |
| mp3_stereo_vbr_48000 | 2 | Layer III, 48000 Hz, variable bit rate (quality 2) | 10800 | 54c85bfdbddba3726b4beae780839e8103175a8995891328cc1281328936d2a5 | 192008 | 1e8f9fbf210b87b81e2b0fea62257d88f016b9f442f4580e2bd5ba7a18aa1fd5 |
| mp3_mono_32000 | 1 | Layer III, 32000 Hz, 64 kbit/s | 5760 | eb5e3b055b38b3bb24e397ca71dc3ed615472c193b5534d2c3e59623324245fd | 80044 | f0e8240c8eba008ff3891d7a8a5976900f8bf172d0d2d1f4358769cfdcef4fc6 |
| mp3_mono_22050 | 1 | Layer III, 22050 Hz, 32 kbit/s | 4048 | 968c25fc9b8d74f69f55a9c234310d8beaf7892de4e465540a38e0ca21a65455 | 80012 | 36da8cedb80169bc6b8a53a95d6efd317aa5c6173f108c8bf3127179674d6f68 |
| mp3_stereo_8000 | 2 | Layer III, 8000 Hz, 24 kbit/s | 4104 | bbb6ebf9648c8d8b2b93e4add7ba82b34bdee59e850ee7281e3c88908421e175 | 72008 | 812018f034068614e46c052bfde4a633588f3adca86ea55152f49b79d92ced59 |
| mp2_stereo_48000 | 2 | Layer II, 48000 Hz, 192 kbit/s | 10368 | 6666a3aa14fc4ab4c1fccd151eb051cd4a2e5a4819ce370afdc93257b99a69ee | 165888 | a2f43168f7304d4778d40f5a0849993be1fbe4f0348357bf04b0ccc143f84f4c |
| mp2_mono_24000 | 1 | Layer II, 24000 Hz, 64 kbit/s | 6144 | 3f7f36159a020f965e730d77e54f85a038aed359056224648f33063b2c1f383c | 73728 | 1efafcb00f0abaca2f407c427c54cebae82909f0f58f6d44b8eded637b695dcd |

## Speex oracle (`tests/fixtures/oracle/`)

Made like the Opus oracle with FFmpeg 6.1.1 and libspeex, run by hand through `make_speex_oracle`, never by the tests. The
project-owned signal, written as a 32-bit float WAV, is encoded with

    ffmpeg -i input.wav -map_metadata -1 -fflags +bitexact -flags:a +bitexact -c:a libspeex -cbr_quality|-q:a QUALITY
           -frames_per_packet N [-vad 1 -dtx 1] -f ogg NAME.spx

and decoded with

    ffmpeg -c:a libspeex -i NAME.spx -f s16le -c:a pcm_s16le NAME.s16

FFmpeg leaves the delay of the decoder in: 80, 223 or 509 samples by band. All files are MIT-licensed project material.
`make_speex_oracle --check` (a check_all lane) and the tests verify these digests.

| Case | Channels | Encoding | Stream size | Stream SHA-256 | s16 size | s16 SHA-256 |
|---|---|---|---|---|---|---|
| speex_nb_0 | 1 | 8000 Hz, quality 0, 1 frame per packet | 468 | a14f5bb4b99658a2020a85391e80ac4672f7462f71fc76b1687087dd55f648a7 | 12160 | f454fe15d38094ef762fc04f84ac84775c6114e67b6778eacd552fbb5c6eb25d |
| speex_nb_1 | 1 | 8000 Hz, quality 1, 1 frame per packet | 620 | fca37fc29cd2a7a0cc36227b1036feadd1c7ed084d7656f3fb2250a4c3ecae1a | 12160 | ef5fb690477bee233bd145964da3b56422065df9210cc623e75b5fb3f7ec80c0 |
| speex_nb_2 | 1 | 8000 Hz, quality 2, 1 frame per packet | 810 | 811da66e93b5784fc80e65ef9d446a9bb69892bf18fdd48e9a10cb1ba229383e | 12160 | 5fda433bc709cf3299aff8dad548fc0ae45075fd354a7e38ac48a2246537201d |
| speex_nb_4 | 1 | 8000 Hz, quality 4, 1 frame per packet | 1000 | 61d67a8ac238abbf23360cbfdb80cef56e82234310d37214a8e9bff59da95061 | 12160 | 17f91ac9cb7710a4d758fdef444c502cc287bbbdeebfc387a12bfa0771990fd3 |
| speex_nb_6 | 1 | 8000 Hz, quality 6, 1 frame per packet | 1304 | ee555896f3474fe6ad70016cb11535f1c7a3dc417b1c68b0894c417388fa0acb | 12160 | 5ee71dd27a1e13008019978cf058069fc1df2f85a930f072ba83503616630763 |
| speex_nb_8 | 1 | 8000 Hz, quality 8, 2 frames per packet | 1646 | 4644c07f09655d8302f5a1fe81e959ddc2234d2e93625d6565fc05a3628d976a | 12160 | ee94be1f39a0258609ed8deb63c0ef36adc59a8225128913bcc03bf868f7be94 |
| speex_nb_9 | 1 | 8000 Hz, quality 9, 1 frame per packet | 1988 | 7d778da475d8422f8904d513dabe71d3e4deb99118358c5ce215ccc8932f7977 | 12160 | a0ddb5f0c0e1168e67ae9bd8e77eee5fecb565c6b00645e9f80063882ee86601 |
| speex_nb_10 | 1 | 8000 Hz, quality 10, 1 frame per packet | 2596 | e5f57a9086731439352ee6eec24cdfa3e6298b6e260278025f0c36f44e6dcbfc | 12160 | e1ef63e287f9e33cc4c8db28f54467663a864df8dc5d869bafb6b376a7b01089 |
| speex_nb_vbr | 1 | 8000 Hz, quality 5, variable rate, silence left out, 1 frame per packet | 2051 | 312ccd51f5571c1e809e7c9d6f54fbd853638c240777a2634c28438440a9fd1c | 32320 | edc2bbcb917851909c2ceeade88e49f5902ec18f6dd19ad0d0db0d09a0ec7781 |
| speex_wb_1 | 1 | 16000 Hz, quality 1, 1 frame per packet | 810 | dd4dc91a506c60004fa444af7fcc6871a59bb18e37063d653c904c6c1f5732b1 | 24320 | 42a4aa10414bcd0655e62bf901077ca0c18e3fef733c5a9dbeec010714d6a87e |
| speex_wb_4 | 1 | 16000 Hz, quality 4, 1 frame per packet | 1456 | fc376b64fb0d5647d813c31a72e423509d15c5c5c3cf341e331f5f8564041485 | 24320 | 2bed062c3f296909ba63eb0684c22f55c533a08a9f52eed6414aad79f88b65c6 |
| speex_wb_7_stereo | 2 | 16000 Hz, quality 7, 3 frames per packet | 2559 | 41b43884a8e84239209854d9b6a44d64f80832945aea3735fe837b6bba8d5715 | 48640 | 61d754d29c8d95e593d54b88f6d109be5f2aa6b02efc76d52cef134245962a3b |
| speex_wb_10 | 1 | 16000 Hz, quality 10, 1 frame per packet | 4268 | d5f781d5156fe2528db6637778602c7e634df1ff4c68781a35d7670ddc2eebf5 | 24320 | bd88c63c109cc12f985c0d569c25448e143f1397cd6079088a6d22e6e2db97d9 |
| speex_wb_vbr | 1 | 16000 Hz, quality 6, variable rate, silence left out, 1 frame per packet | 1986 | 1528e9dceb21d882dd94b9efc901887ff237d75dcbd00a0e9dcb62df89af3ac7 | 40320 | ea15ead28abc2e00e3d8a4f5691e6c2f384d91258c78ba5a71901de330c41b87 |
| speex_uwb_3 | 1 | 32000 Hz, quality 3, 1 frame per packet | 982 | 1c65f385caebb2531a126e25e8ee5ac5b98bce86cdce8affd264691e69a91a4f | 33280 | 29adb57ead5c31e1ad923644212ed1af76f21efc23d3659aa3b8aebe0ed2194d |
| speex_uwb_8_stereo | 2 | 32000 Hz, quality 8, 4 frames per packet | 2199 | db3c18e6d1974257bb1fcc9ce2e382b24d9991c6f1afcb7f49b50bc1aa595f2b | 66560 | 74266e2667c18801042692d617366b08115b12cb9f65c43f3428a97f4c4a5957 |

## AMR oracle (`tests/fixtures/oracle/`)

Made like the Opus oracle with FFmpeg 6.1.1, OpenCORE and VisualOn, run by hand through `make_amr_oracle`, never by the tests. The
project-owned signal, written as a 32-bit float WAV (in the dtx cases a thousandth of it for three fifths of the time), is encoded with

    ffmpeg -i input.wav -map_metadata -1 -fflags +bitexact -flags:a +bitexact -c:a libopencore_amrnb|libvo_amrwbenc -b:a RATE
           [-dtx 1] -f amr NAME.amr|NAME.awb

and decoded with

    ffmpeg -c:a libopencore_amrnb|libopencore_amrwb -i NAME.amr|NAME.awb -f s16le -c:a pcm_s16le NAME.s16

All files are MIT-licensed project material. `make_amr_oracle --check` (a check_all lane) and the tests verify these digests.

| Case | Encoding | Stream size | Stream SHA-256 | s16 size | s16 SHA-256 |
|---|---|---|---|---|---|
| amr_nb_0 | AMR, 4750 bit/s | 500 | 3c631be42ade6662ef4f1fa47bdd9a6dac35158f10b1639ae16ba5ffed35a31b | 12160 | 007c8cf043ddf1ddec83e280aa8f2410ac6d8e7927f8cf4ed42279e23f4cbe06 |
| amr_nb_1 | AMR, 5150 bit/s | 538 | e8e51623d097991f829dec5a43e365f57d7acce9383cae62363ad6180d03bc39 | 12160 | 2fc76abe720d04a0cdc3dfa80a1d8e61a085d9fe4d4481b71554d150252d0dd8 |
| amr_nb_2 | AMR, 5900 bit/s | 614 | 547a4b94364f21085c55a98cd82b75c114f36e65a0c4673e765268a04f67a841 | 12160 | cf4fa25c6a0ee2a5fe25dc04143a0a533650e99843fcd1b83519405f0f535ba9 |
| amr_nb_3 | AMR, 6700 bit/s | 690 | a75b3aaca69016071db68895618be5e17bde3f24968b253569bb6b21bfec2c41 | 12160 | 0d7206904563fa280e02ee3b7cf3fe2b31137d5e0b5eb6e73f6911e3c3dc2490 |
| amr_nb_4 | AMR, 7400 bit/s | 766 | 84e489a1ba2441d44e07a3aad12867a01b2c2296ed428f0245fb0bb9d18d17fb | 12160 | 930d8318bb2fe39a4bb1b419c0b42c5e67a5c9fe94926b742c6481f2da80bb35 |
| amr_nb_5 | AMR, 7950 bit/s | 804 | ae83a034e42217af8c9850600b93b0a50fabede6def22ae93e73ae5cf0c131fe | 12160 | 67e5834c7750ec72baaf899520542e3201cf4e7aac4a759c65838f6ed9c77b4f |
| amr_nb_6 | AMR, 10200 bit/s | 1032 | 2aa2809692e78693bed21f662e66ff217863e1f3cb65f88c28896bd6bb334e96 | 12160 | d814672453ae95adf27f0fd639b1f4c235893ca99a08212062bc17b9d1aeca15 |
| amr_nb_7 | AMR, 12200 bit/s | 1222 | e4a5af2c8212863e83067dfafaca0a55ae0508b7428c2d7c3c6adcfc503d1a90 | 12160 | d4d59a8751d10d4941b0634e3a9e6bc0c3504e5c7f3b5f6c56a5237f4fe24b31 |
| amr_nb_dtx | AMR, 7950 bit/s, silence as comfort noise | 1112 | b620def09bb294fa8916f0e7691205e4c4b5fa864792a9d57b12f98e13fc3403 | 32320 | 8acc70ecd6efa1e4455e7cf18d4065a6d179ef15ff3dd5b2dc45ff8d097dfac1 |
| amr_wb_0 | AMR-WB, 6600 bit/s | 477 | 84c00d998bc6e31d6bab5ba3de65884b39a8318f354ade855e08dd200a64dae7 | 16640 | 001de8f62e4d55ee36e99b3e55eba64139b72f5f1bb9242212de706c96d8acdf |
| amr_wb_1 | AMR-WB, 8850 bit/s | 633 | 959b5c8897cb5e24216f8a32eb63de780985250f1abe8cdec4cfeaf0d2c5e696 | 16640 | 53774387a56241e0702397bd2e3acf582cc311ca0fa2b942fc88830a0e448b18 |
| amr_wb_2 | AMR-WB, 12650 bit/s | 867 | 08e9cbd1e214db8704bddf27a59734260527bf87d0a61ea44507d07e763de559 | 16640 | 57ecd780541f4fa121629debb03b7bfadb6122118267e60693b32e5e2c180b44 |
| amr_wb_3 | AMR-WB, 14250 bit/s | 971 | dc6b2471fe726fba200b97ea8c3d269e8ed0c66c54c7b050e38e9cad2402b03d | 16640 | 0ebf0948e346d61489e0a34ced8b5427a1c42f6590460966d4f3e3dd1dc73468 |
| amr_wb_4 | AMR-WB, 15850 bit/s | 1075 | d4331f96c18f74885f49fec5e0cc1d5ebac321e5259d472db9d83e52f05a7ea9 | 16640 | b3b89067ac698f87ccccde08e0f7637541d6695f001b662e3082902dbaade81a |
| amr_wb_5 | AMR-WB, 18250 bit/s | 1231 | 630b52facb12137ffa8bcc3ce726c4fc8ed922bad68acf1d4569e4d107270d89 | 16640 | 4a307c756c1646f46dab05a351a59fe0bd865a1a0c8b6f7515c19990cb8e4879 |
| amr_wb_6 | AMR-WB, 19850 bit/s | 1335 | fa538c400fff8975050e47014d0f4b345a67a32a8e38100fb37b6d2db2399cd7 | 16640 | afee8abd51ff66b4a5a10563d6e18eb85cfc2540aabe4bc532e6d6a6edead774 |
| amr_wb_7 | AMR-WB, 23050 bit/s | 1543 | 871f14108bd48296f48e8d2502498e31968a37affd92bdccbeba9dfbb3bb818d | 16640 | 93ea604ae0a5da4fa9f8882089f6328c47ef7a728d54930d1b10dccbd733cb9c |
| amr_wb_8 | AMR-WB, 23850 bit/s | 1595 | 5d6c32abe705300638041032dd4d78de24d72296154e1e8c211ca030778350ef | 16640 | b39e2a724e77c8bbc1cb7894a8699c4b4762a687aec2ecfbe1c67c5fa12a4d73 |
| amr_wb_dtx | AMR-WB, 12650 bit/s, silence as comfort noise | 1777 | c5df3105dd6b28920c70e892ee9aa29910be094e3ff20a84debc3e3cf57e9595 | 64640 | 30419bfb591d72b3f8bfbbd91b07ec36361ddb15b5528c333d0896236b1541bf |

## Flash sound oracle (`tests/fixtures/oracle/`)

Nellymoser blocks of `Audiolib_Fixtures.Flash`, or the project signal encoded by FFmpeg 9.1 (development), decoded by FFmpeg with the
noise generator of audiolib (docs/TESTING.md), run by hand through `make_flash_oracle`:

    ffmpeg -i input.wav -map_metadata -1 -fflags +bitexact -c:a nellymoser NAME.flv
    ffmpeg -i NAME.flv -f f32le NAME.f32

All files are MIT-licensed project material. `make_flash_oracle --check` and the tests verify these digests.

| Case | Content | `.flv` size | `.flv` SHA-256 | `.f32` size | `.f32` SHA-256 |
|---|---|---|---|---|---|
| nellymoser_coded | 24 random blocks, every line coded | generated | (in the case table) | 24576 | 8e7b284076277a2e6b73d77ca1c3bb22850903a7c3d41786826bc62c4e78b605 |
| nellymoser_noisy | 32 random blocks with noise | generated | (in the case table) | 32768 | 1552487f810d1e98c1b2bbe626620d5dfe7bc94c24b4aad8aa65caae4ff1e343 |
| nellymoser_8000 | the signal at 8000 Hz | 2196 | 19e0ef37a872c8d89d47c50859a9a5221335ba6e2587bb0711dd142e4327d652 | 25600 | cf98b6282fd89321728530edacb52582443dcbfa3700718a94f0cad86996c28f |
| nellymoser_22050 | the signal at 22050 Hz | 2196 | 0459fbf05002ede0ace4b7c9ec786752c654f7e0f0a35883ded38ba55741ba33 | 25600 | d6747080af1fb068c88eb409d1739df21b3decc211284b91d4f6ca98af0da965 |

## Windows Media Audio oracle

Written by FFmpeg 9.1 (`wmav1`, `wmav2`) from the project-owned signal of `Audiolib_Fixtures.Oracle` (24000 frames), run by hand through
`make_wma_oracle`. What FFmpeg decodes from them is compared through the sums in `Audiolib_Fixtures.WMA`:

| Case (a WMA file) | Signal | Size | SHA-256 | Frames |
|---|---|---|---|---|
| wma1_mono_16000 | 16000 Hz, one channel, 24 kbit/s | 6804 | 36ee48ae6023332fbbb2c8ae2bcbd9734fb64db8397e7c788af03f0c81d1d8e3 | 24064 |
| wma1_stereo_44100 | 44100 Hz, two channels, 64 kbit/s | 6804 | 1bb7ad5dcf5c5fa2770cb248fb650401a9044dad66c6963f163240c6e724c144 | 24576 |
| wma1_stereo_22050 | 22050 Hz, two channels, 48 kbit/s | 10004 | 9cf7f896acfa280aa60330b34d521aa3f0939c1c9d7f932a5d665e05bab159f5 | 24576 |
| wma2_mono_22050 | 22050 Hz, one channel, 24 kbit/s | 6844 | 25abd517406c3c1bfae14724225a3e3b2b22891b55c9b3602f7c428e794b307c | 24576 |
| wma2_stereo_32000 | 32000 Hz, two channels, 48 kbit/s | 6844 | fc378de676e610df709938bb06bcc7c68388ee2a70c32ebafed403aebc38206c | 24576 |
| wma2_stereo_44100 | 44100 Hz, two channels, 96 kbit/s | 10044 | baddaa94ce261892d82f6217c465d89c607d7fde57d791d6a79895483342efbb | 24576 |
| wma2_stereo_48000 | 48000 Hz, two channels, 192 kbit/s | 16444 | c9da906d646072c5dd1c719aa23127aeaf3d3dcc450bc414654c79a5fa6e56c8 | 24576 |

All files are MIT-licensed project material. `make_wma_oracle --check` and the tests verify these digests.
