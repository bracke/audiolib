with Ada.Unchecked_Conversion;
with Interfaces;
with Audiolib_Fixtures.Oracle;

package body Audiolib_Fixtures.MPEG_Oracle is

   use Interfaces;

   function Bits_Of is new Ada.Unchecked_Conversion (IEEE_Float_32, Unsigned_32);

   function C (Name : String; Channels, Rate, Frames, Layer : Positive; Bitrate : Natural; Stream_Size : Natural;
               Stream_Digest : String; PCM_Size : Natural; PCM_Digest : String) return Case_Info is
     (Name => new String'(Name), Channels => Channels, Rate => Rate, Frames => Frames, Layer => Layer,
      Bitrate => Bitrate, Stream_Size => Stream_Size, Stream_Digest => new String'(Stream_Digest),
      PCM_Size => PCM_Size, PCM_Digest => new String'(PCM_Digest));

   Table : constant Case_Array :=
     [C ("mp3_stereo_44100", 2, 44_100, 24_001, 3, 128,
         9_612, "738a6b2df685bcda41292c8547946f0604afdb05bd0e59e9bc7bc5305a33e1c4",
         192_008, "801f0de975c81cfd1b86b4621b32afdd53c113d4e1f6e915e58c305b6f20a86a"),
      C ("mp3_stereo_vbr_48000", 2, 48_000, 24_001, 3, 0,
         10_800, "54c85bfdbddba3726b4beae780839e8103175a8995891328cc1281328936d2a5",
         192_008, "1e8f9fbf210b87b81e2b0fea62257d88f016b9f442f4580e2bd5ba7a18aa1fd5"),
      C ("mp3_mono_32000", 1, 32_000, 20_011, 3, 64,
         5_760, "eb5e3b055b38b3bb24e397ca71dc3ed615472c193b5534d2c3e59623324245fd",
         80_044, "f0e8240c8eba008ff3891d7a8a5976900f8bf172d0d2d1f4358769cfdcef4fc6"),
      C ("mp3_mono_22050", 1, 22_050, 20_003, 3, 32,
         4_048, "968c25fc9b8d74f69f55a9c234310d8beaf7892de4e465540a38e0ca21a65455",
         80_012, "36da8cedb80169bc6b8a53a95d6efd317aa5c6173f108c8bf3127179674d6f68"),
      C ("mp3_stereo_8000", 2, 8_000, 9_001, 3, 24,
         4_104, "bbb6ebf9648c8d8b2b93e4add7ba82b34bdee59e850ee7281e3c88908421e175",
         72_008, "812018f034068614e46c052bfde4a633588f3adca86ea55152f49b79d92ced59"),
      C ("mp2_stereo_48000", 2, 48_000, 20_736, 2, 192,
         10_368, "6666a3aa14fc4ab4c1fccd151eb051cd4a2e5a4819ce370afdc93257b99a69ee",
         165_888, "a2f43168f7304d4778d40f5a0849993be1fbe4f0348357bf04b0ccc143f84f4c"),
      C ("mp2_mono_24000", 1, 24_000, 18_432, 2, 64,
         6_144, "3f7f36159a020f965e730d77e54f85a038aed359056224648f33063b2c1f383c",
         73_728, "1efafcb00f0abaca2f407c427c54cebae82909f0f58f6d44b8eded637b695dcd")];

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

end Audiolib_Fixtures.MPEG_Oracle;
