package body Audiolib_Fixtures.DTS_Express_Oracle is

   function C
     (Name : String; Shape : DTS_Express.Shape; Seed, Frames, Channels, Rate : Positive;
      Stream_Digest, PCM_Digest : String) return Case_Info is
     (Name => new String'(Name), Shape => Shape, Seed => Seed, Frames => Frames, Channels => Channels, Rate => Rate,
      Stream_Digest => new String'(Stream_Digest), PCM_Digest => new String'(PCM_Digest));

   Table : constant Case_Array :=
     [C ("express_mono_48000",
         (Centre => True, Front => False, Bit_Rate => 24_000, Own_Rate => 24_000, others => <>),
         1, 2, 1, 48_000, "a4960859ac90450e467ec982be9421139c4f293d024e285a98a62c144654a928",
         "ecb689145fc433da694a824f79e3f56d663e72c3c60e0646e3c37e63c5dd954d"),
      C ("express_low_48000",
         (Low => True, Bit_Rate => 48_000, Own_Rate => 24_000, others => <>),
         2, 2, 3, 48_000, "c5c4def23cd7132d2ff9155c128d9b081d38c90e11a2250d93e18baabeb0585d",
         "0785421c19b02ffa8957a557983002d9e7c05fdcfa3d74693bf44b60b7bae5b0"),
      C ("express_51_48000",
         (Centre => True, Surround => True, Low => True, Fine_Low => True, Bit_Rate => 200_000,
          Own_Rate => 200_000, others => <>),
         3, 2, 6, 48_000, "6dc1b004a0513791f7753b585316ae30a0e3fb96919beb023de7f311094dc1a2",
         "1b1b04693b3cf4ba135cdac81b3f456a8498f7146cd7b5dca91f4c248ffcefb1"),
      C ("express_30_44100",
         (Rate_Code => 6, Centre => True, Limit => 1, Bit_Rate => 100_000, others => <>),
         4, 2, 3, 44_100, "ad96052223f922a0f2f2aaa8ee944551af776d6c9f6d1bfe0572f30b43e18f8b",
         "f9e2a7a0e3211037715c7d679ff05afddbae3862e08c6ccf770f20bd60effd9a"),
      C ("express_stereo_22050",
         (Rate_Code => 5, Bit_Rate => 320_000, Own_Rate => 320_000, others => <>),
         5, 3, 2, 22_050, "a63e881bddfdd0da4b2d99e627646119bf2e3b3116d2d9d6bc9f1fb9790a010a",
         "4692cd7fe2c56512f770204de52c6e6ebef008b1922a249840579433a6c86c23"),
      C ("express_mono_8000",
         (Rate_Code => 0, Centre => True, Front => False, others => <>),
         6, 4, 1, 8_000, "b946f904571a6206d85228d3f31169075c055a8ef54671ac84672eabf9a7808c",
         "5d4da986de547bcbde6e50eb98f2c1afd2a4ec95b4c8a6280d0229e7bc202e42"),
      C ("express_downmix_32000",
         (Rate_Code => 2, Centre => True, Surround => True, Downmix => True, Bit_Rate => 200_000,
          others => <>),
         7, 2, 2, 32_000, "e6d16e34b3a5de8da125898d3ff095f7e00f2d67c90f41a743ca0c980f67f395",
         "3a3127e1b648cd40e23ca0f5381ae386398a6cf375cafaf6e3309f3c43e9c2e9"),
      C ("express_30_24000",
         (Rate_Code => 11, Centre => True, Surround => True, Front => False, Limit => 1, Tones => False, others => <>),
         8, 3, 3, 24_000, "e12fdac5f0549a8adb487cad68f57e1a1c9bf3444f23cd84c2bfb3c0a35eff38",
         "b91708e37ad5c2781c92585b91caab88327ba0755240293cc90a0247c2fa5f70"),
      C ("express_40_12000",
         (Rate_Code => 10, Surround => True, Bit_Rate => 320_000, others => <>),
         9, 3, 4, 12_000, "dfac97ce2c0ba17c9a632d0c92ea9f95691632eda3a3fd4d1421b8e93c1d1d44",
         "f736c9e27a16227397a8c4743c34838d27f468a141ebaaae7eba574c4b7a37b8"),
      C ("express_quarter_48000",
         (Limit => 2, Bit_Rate => 20_000, Own_Rate => 20_000, others => <>),
         10, 2, 2, 48_000, "9049d913497dc501c860747990ba5587001362c7eaabea189c1757ac1ed8798d",
         "435c4048fe79ce6a06c23c43cbb465b8a72f58de2d352c8dcb1ed0945fee452e")];

   function Cases return Case_Array is (Table);

end Audiolib_Fixtures.DTS_Express_Oracle;
