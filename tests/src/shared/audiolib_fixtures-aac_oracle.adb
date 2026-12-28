with Ada.Unchecked_Conversion;
with Interfaces;
with Audiolib_Fixtures.Oracle;

package body Audiolib_Fixtures.AAC_Oracle is

   use Interfaces;

   function Bits_Of is new Ada.Unchecked_Conversion (IEEE_Float_32, Unsigned_32);

   function C (Name : String; Channels, Rate, Frames, Bitrate : Positive; AAC_Size : Natural; AAC_Digest : String;
               PCM_Size : Natural; PCM_Digest : String) return Case_Info is
     (Name => new String'(Name), Channels => Channels, Rate => Rate, Frames => Frames, Bitrate => Bitrate,
      AAC_Size => AAC_Size, AAC_Digest => new String'(AAC_Digest), PCM_Size => PCM_Size,
      PCM_Digest => new String'(PCM_Digest));

   Table : constant Case_Array :=
     [C ("aac_mono_22050", 1, 22_050, 26_111, 32,
         5_921, "835aab1353d9882da153e57b92652510aaf34751675436ed5735693db26a183d",
         110_592, "8f2d05a7e2b696994094def072a178ade435ca343f977231dfeeaa9c6c875da6"),
      C ("aac_stereo_44100", 2, 44_100, 48_005, 96,
         15_528, "68614b52ff1bbafa2414b85b8d2d1b65ac8b20ac3afe0ae29c2197df4e8d218c",
         393_216, "15dadc1b3ffb45396621a98c25e46fe3c2369dffa85277e2152e22f413697f93"),
      C ("aac_51_48000", 6, 48_000, 24_017, 256,
         19_254, "d240bf923dd074f2f626762f71382eb17d7ea899764c2b2525e8cdfdb05dfad1",
         614_400, "4a38e64d2030d809426be749407cadca2fa2d4b611605b19dfc91842c054ae0a"),
      C ("aac_71_48000", 8, 48_000, 18_003, 320,
         16_620, "02d7d08c559ac440fb4baa8f1ece1e915fe2b40f69425c58e3a11f3e6423ff2d",
         622_592, "263e32e2f535f52ef81bd8d96ee432a791c647de6abe8e87acdd0ef61dfc9b82")];

   function Cases return Case_Array is (Table);

   function Signal_WAV (Item : Case_Info) return Byte_Array is
      B     : Builder;
      Bytes : constant Natural := Item.Frames * Item.Channels * 4;
   begin
      B.Text ("RIFF");
      B.U32_LE (Unsigned_32 (36 + Bytes));
      B.Text ("WAVE");
      B.Text ("fmt ");
      B.U32_LE (16);
      B.U16_LE (3);
      B.U16_LE (Item.Channels);
      B.U32_LE (Unsigned_32 (Item.Rate));
      B.U32_LE (Unsigned_32 (Item.Rate * Item.Channels * 4));
      B.U16_LE (Item.Channels * 4);
      B.U16_LE (32);
      B.Text ("data");
      B.U32_LE (Unsigned_32 (Bytes));
      for N in 0 .. Item.Frames - 1 loop
         for Channel in 1 .. Item.Channels loop
            B.U32_LE (Bits_Of (IEEE_Float_32 (Oracle.Signal (Channel, N, Item.Rate))));
         end loop;
      end loop;
      return B.To_Array;
   end Signal_WAV;

   function Compact_Cases return Compact_Array is
     ([(new String'("al960_sbr_ps_01"), 1, 50, 12,
        new String'("758b648a8387d185e66b6b121c4d12d44c2a0e804b78d47340147ed44b676db9")),
       (new String'("al960_sbr_e_48_1"), 1, 1, 8,
        new String'("08604f5605b1e22ec5f37c263e4cd6240ba46891e467de1aec9ba361e4d13d5d")),
       (new String'("al960_sbr_i_32_2"), 2, 1, 8,
        new String'("ecfe04206a5822949e733813e2f7ae120d436f655fd8d5cefe6f377d4ea99d10")),
       (new String'("al960_sbr_s_44_2"), 2, 8, 8,
        new String'("02892c71a2c88fc2712486059175f24d9cd64610fd58c8534bd0acf6db4771c9"))]);

   function Extended_Cases return Extended_Array is
     ([(new String'("al_sbr_e_48_1"), 2, 2_048, 30, 3,
        new String'("19c303d2bb55e1161112b4b5f183d5143a7cf8ad4a98bf1891f6ca33dfef189d")),
       (new String'("al_sbr_s_44_1"), 2, 2_048, 30, 3,
        new String'("ffe9c48d9311fe469e5735bb3ad815e7508338ca6f3851d84f75a1d5b728eabc")),
       (new String'("al_sbr_i_44_2"), 2, 2_048, 30, 3,
        new String'("ad1769d2ea3efd4365c699327a41314d084e233604c13520d9880096205dd30c")),
       (new String'("al_sbr_ps_03_new"), 2, 2_048, 40, 3,
        new String'("36f05fdb74027de302dcc23cae4ad06acca855b24bb378fc2275f4e36afde2c8")),
       (new String'("al_sbr_ps_06"), 2, 2_048, 60, 3,
        new String'("bf8498637420db7b7929c638aa00e2326afca681118b55ac65807629e14a5f89")),
       (new String'("al_sbr_qmf_44_1"), 2, 2_048, 100, 3,
        new String'("64d08680039478cd6fde70dc6886e79e9b691ed6cadb8b710b946b508607e15a")),
       (new String'("al_sbr_cm_48_5.1"), 6, 2_048, 60, 2,
        new String'("984c36d6861ec539aeb150d72438f550d25857e2a0217c4affb4d06dabd3bca3")),
       (new String'("al_sbr_gh_48_1"), 2, 2_048, 20, 3,
        new String'("a086f030526fedac1cfd5e983efc8de93c1a14c847e3cc2d147e9f45b8b69603")),
       (new String'("al_sbr_sr_24_2_fsaac24"), 2, 1_024, 50, 3,
        new String'("108d7a9e2f78c33cfb6c05158f02e90b1c7a01d4426ba38687d3c49c4a46e352")),
       (new String'("al_sbr_sr_16_2_fsaac08"), 2, 2_048, 40, 3,
        new String'("4c585298d2ada43d1aa3d1d8afa2ea48d2897a583ba5f6833235b6fe2191bd48")),
       (new String'("al_sbr_sig_48_2_sig0"), 2, 2_048, 40, 3,
        new String'("3fa3be85b62f88ef7146358242c198b8c09017ee67e8757b58a89e230e8e6e2a")),
       (new String'("al_sbr_sig_48_2_sig1"), 2, 2_048, 40, 3,
        new String'("3fa3be85b62f88ef7146358242c198b8c09017ee67e8757b58a89e230e8e6e2a")),
       (new String'("al_sbr_twi_22_1_fsaac22"), 1, 1_024, 6, 3,
        new String'("c1bcf6cbf60472603ca442c658bfebc259c617731418d28a746be33b1b0512da")),
       (new String'("al960_sbr_ps_03"), 2, 1_920, 40, 3,
        new String'("78c718f3714f640a908494277825da286d558923c95b28c4d7fac8c6ddf98872")),
       (new String'("al960_sbr_ps_01"), 2, 1_920, 40, 3,
        new String'("78c718f3714f640a908494277825da286d558923c95b28c4d7fac8c6ddf98872")),
       (new String'("al960_sbr_e_48_1"), 2, 1_920, 30, 3,
        new String'("0fbac1400b3660d9e6bb61d96d82b9dcce094faaf9ee255d7d1000fb236c1355")),
       (new String'("al960_sbr_s_44_2"), 2, 1_920, 30, 3,
        new String'("4ebfb1f7d434d8cf00079b8737631dc625d543d07ccd1b699249c89b6e23ea1b"))]);

end Audiolib_Fixtures.AAC_Oracle;
