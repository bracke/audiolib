with Ada.Unchecked_Conversion;
with Interfaces;
with Audiolib_Fixtures.Oracle;

package body Audiolib_Fixtures.Opus_Oracle is

   use Interfaces;

   function Bits_Of is new Ada.Unchecked_Conversion (IEEE_Float_32, Unsigned_32);

   function C (Name : String; Channels, Frames : Positive; Application : String; Bitrate : Positive;
               Frame_Duration : String; Family : Integer; Opus_Size : Natural; Opus_Digest : String;
               PCM_Size : Natural; PCM_Digest : String) return Case_Info is
     (Name => new String'(Name), Channels => Channels, Frames => Frames, Application => new String'(Application),
      Bitrate => Bitrate, Frame_Duration => new String'(Frame_Duration), Family => Family,
      Opus_Size => Opus_Size, Opus_Digest => new String'(Opus_Digest), PCM_Size => PCM_Size,
      PCM_Digest => new String'(PCM_Digest));

   Table : constant Case_Array :=
     [C ("opus_silk_mono_voip", 1, 43_311, "voip", 12, "20", -1,
         1_888, "4e504611a5e73a320779d435a6f54708c57bd6caa421896e5270f4646f7db70f",
         173_244, "a03d44b88bbd73abfeef6d75b7932cb5395e1a3716c8b1b12d55e2203d24ef6d"),
      C ("opus_silk_stereo_60ms", 2, 38_417, "voip", 12, "60", -1,
         1_697, "6de3ff984b20b427c7c7cbf53cac0f4425c3cf7861d4d95ada8921c078525fde",
         307_336, "a00368ea3a24c4b43115142936bd65a55a3dd6bb4ec37f026677b2b86ba499c6"),
      C ("opus_hybrid_stereo", 2, 40_007, "audio", 32, "20", -1,
         6_906, "d9f6cffeeb9a51dc21918c6dee5c9882bfc05778dcc0f5f5e57080d6e7c8c6ef",
         320_056, "799c641e5fd2a0d41acc097c8b3207fc8d85ed904c69360be20edf90f7e4c3c0"),
      C ("opus_celt_mono_2_5ms", 1, 24_001, "lowdelay", 64, "2.5", -1,
         6_389, "4e4a738416463949f5c4e0e771979d86d686428bd31b497b4b42d8a58274d7a7",
         96_004, "b39cc383ac9291b6c356009708c6101b6cbb65254eb11021fc5e011511f6a825"),
      C ("opus_celt_stereo_10ms", 2, 36_123, "audio", 160, "10", -1,
         26_042, "c9094752050f21ce11d7026195f30327457715db00226cd87cef4659346ff8ae",
         288_984, "2877cef07981df1ebd4044b346c336c873d7e75e1297b714f1a2e5523a4ba98c"),
      C ("opus_celt_stereo_40ms", 2, 33_333, "audio", 96, "40", -1,
         16_572, "ffe20ad18961a105212a7629a5d973a55bf399529253058034c881d0af0124e3",
         266_664, "10afe8a55652f3b7533be80dfb79df1c7b37af5e54477c3073aba31ba3c903c5"),
      C ("opus_51_family1", 6, 28_811, "audio", 256, "20", 1,
         35_954, "540ce292cec6158ab08201e3d1a9ec385e0dbcf90c773ae4ff411b13d043cd41",
         691_464, "08e879726d7780385624544bc3512e60367006808aca944ad4fd2e07c6ff4013"),
      C ("opus_71_family1", 8, 24_013, "audio", 320, "20", 1,
         37_199, "08f3caa8409aadc1940fd141c534a527e71a2c907c5e59d3fbb9b68d29a20334",
         768_416, "f5c8d7f374bde5eeb58c8ceabb6d3ee269dc0368436055dd7ff6faeb3a448fe4"),
      C ("opus_quad_family255", 4, 26_407, "audio", 160, "20", 255,
         12_573, "124aceef0fd31657e5bba84c32d19693891fb47ea8e06f7b6e99b5a736a6d968",
         422_512, "2b6c6d861935e70b29a64e572fa7f3bb5f682d2c74ae20edafeff7944d30019f")];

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
      B.U32_LE (48_000);
      B.U32_LE (Unsigned_32 (48_000 * Item.Channels * 4));
      B.U16_LE (Item.Channels * 4);
      B.U16_LE (32);
      B.Text ("data");
      B.U32_LE (Unsigned_32 (Bytes));
      for N in 0 .. Item.Frames - 1 loop
         for Channel in 1 .. Item.Channels loop
            B.U32_LE (Bits_Of (IEEE_Float_32 (Oracle.Signal (Channel, N, 48_000))));
         end loop;
      end loop;
      return B.To_Array;
   end Signal_WAV;

end Audiolib_Fixtures.Opus_Oracle;
