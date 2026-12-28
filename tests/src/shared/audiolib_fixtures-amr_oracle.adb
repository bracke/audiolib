with Ada.Unchecked_Conversion;
with Interfaces;
with Audiolib_Fixtures.Oracle;

package body Audiolib_Fixtures.AMR_Oracle is

   use Interfaces;

   function Bits_Of is new Ada.Unchecked_Conversion (IEEE_Float_32, Unsigned_32);

   function C (Name : String; Wide : Boolean; Frames, Bit_Rate : Positive; Silence : Boolean; Stream_Size : Natural;
               Stream_Digest : String; PCM_Size : Natural; PCM_Digest : String) return Case_Info is
     (Name => new String'(Name), Wide => Wide, Frames => Frames, Bit_Rate => Bit_Rate, Silence => Silence,
      Stream_Size => Stream_Size, Stream_Digest => new String'(Stream_Digest), PCM_Size => PCM_Size,
      PCM_Digest => new String'(PCM_Digest));

   Table : constant Case_Array :=
     [C ("amr_nb_0", False, 6_001, 4_750, False,
         500, "3c631be42ade6662ef4f1fa47bdd9a6dac35158f10b1639ae16ba5ffed35a31b",
         12_160, "007c8cf043ddf1ddec83e280aa8f2410ac6d8e7927f8cf4ed42279e23f4cbe06"),
      C ("amr_nb_1", False, 6_001, 5_150, False,
         538, "e8e51623d097991f829dec5a43e365f57d7acce9383cae62363ad6180d03bc39",
         12_160, "2fc76abe720d04a0cdc3dfa80a1d8e61a085d9fe4d4481b71554d150252d0dd8"),
      C ("amr_nb_2", False, 6_001, 5_900, False,
         614, "547a4b94364f21085c55a98cd82b75c114f36e65a0c4673e765268a04f67a841",
         12_160, "cf4fa25c6a0ee2a5fe25dc04143a0a533650e99843fcd1b83519405f0f535ba9"),
      C ("amr_nb_3", False, 6_001, 6_700, False,
         690, "a75b3aaca69016071db68895618be5e17bde3f24968b253569bb6b21bfec2c41",
         12_160, "0d7206904563fa280e02ee3b7cf3fe2b31137d5e0b5eb6e73f6911e3c3dc2490"),
      C ("amr_nb_4", False, 6_001, 7_400, False,
         766, "84e489a1ba2441d44e07a3aad12867a01b2c2296ed428f0245fb0bb9d18d17fb",
         12_160, "930d8318bb2fe39a4bb1b419c0b42c5e67a5c9fe94926b742c6481f2da80bb35"),
      C ("amr_nb_5", False, 6_001, 7_950, False,
         804, "ae83a034e42217af8c9850600b93b0a50fabede6def22ae93e73ae5cf0c131fe",
         12_160, "67e5834c7750ec72baaf899520542e3201cf4e7aac4a759c65838f6ed9c77b4f"),
      C ("amr_nb_6", False, 6_001, 10_200, False,
         1_032, "2aa2809692e78693bed21f662e66ff217863e1f3cb65f88c28896bd6bb334e96",
         12_160, "d814672453ae95adf27f0fd639b1f4c235893ca99a08212062bc17b9d1aeca15"),
      C ("amr_nb_7", False, 6_001, 12_200, False,
         1_222, "e4a5af2c8212863e83067dfafaca0a55ae0508b7428c2d7c3c6adcfc503d1a90",
         12_160, "d4d59a8751d10d4941b0634e3a9e6bc0c3504e5c7f3b5f6c56a5237f4fe24b31"),
      C ("amr_nb_dtx", False, 16_001, 7_950, True,
         1_112, "b620def09bb294fa8916f0e7691205e4c4b5fa864792a9d57b12f98e13fc3403",
         32_320, "8acc70ecd6efa1e4455e7cf18d4065a6d179ef15ff3dd5b2dc45ff8d097dfac1"),
      C ("amr_wb_0", True, 8_001, 6_600, False,
         477, "84c00d998bc6e31d6bab5ba3de65884b39a8318f354ade855e08dd200a64dae7",
         16_640, "001de8f62e4d55ee36e99b3e55eba64139b72f5f1bb9242212de706c96d8acdf"),
      C ("amr_wb_1", True, 8_001, 8_850, False,
         633, "959b5c8897cb5e24216f8a32eb63de780985250f1abe8cdec4cfeaf0d2c5e696",
         16_640, "53774387a56241e0702397bd2e3acf582cc311ca0fa2b942fc88830a0e448b18"),
      C ("amr_wb_2", True, 8_001, 12_650, False,
         867, "08e9cbd1e214db8704bddf27a59734260527bf87d0a61ea44507d07e763de559",
         16_640, "57ecd780541f4fa121629debb03b7bfadb6122118267e60693b32e5e2c180b44"),
      C ("amr_wb_3", True, 8_001, 14_250, False,
         971, "dc6b2471fe726fba200b97ea8c3d269e8ed0c66c54c7b050e38e9cad2402b03d",
         16_640, "0ebf0948e346d61489e0a34ced8b5427a1c42f6590460966d4f3e3dd1dc73468"),
      C ("amr_wb_4", True, 8_001, 15_850, False,
         1_075, "d4331f96c18f74885f49fec5e0cc1d5ebac321e5259d472db9d83e52f05a7ea9",
         16_640, "b3b89067ac698f87ccccde08e0f7637541d6695f001b662e3082902dbaade81a"),
      C ("amr_wb_5", True, 8_001, 18_250, False,
         1_231, "630b52facb12137ffa8bcc3ce726c4fc8ed922bad68acf1d4569e4d107270d89",
         16_640, "4a307c756c1646f46dab05a351a59fe0bd865a1a0c8b6f7515c19990cb8e4879"),
      C ("amr_wb_6", True, 8_001, 19_850, False,
         1_335, "fa538c400fff8975050e47014d0f4b345a67a32a8e38100fb37b6d2db2399cd7",
         16_640, "afee8abd51ff66b4a5a10563d6e18eb85cfc2540aabe4bc532e6d6a6edead774"),
      C ("amr_wb_7", True, 8_001, 23_050, False,
         1_543, "871f14108bd48296f48e8d2502498e31968a37affd92bdccbeba9dfbb3bb818d",
         16_640, "93ea604ae0a5da4fa9f8882089f6328c47ef7a728d54930d1b10dccbd733cb9c"),
      C ("amr_wb_8", True, 8_001, 23_850, False,
         1_595, "5d6c32abe705300638041032dd4d78de24d72296154e1e8c211ca030778350ef",
         16_640, "b39e2a724e77c8bbc1cb7894a8699c4b4762a687aec2ecfbe1c67c5fa12a4d73"),
      C ("amr_wb_dtx", True, 32_001, 12_650, True,
         1_777, "c5df3105dd6b28920c70e892ee9aa29910be094e3ff20a84debc3e3cf57e9595",
         64_640, "30419bfb591d72b3f8bfbbd91b07ec36361ddb15b5528c333d0896236b1541bf")];

   function Cases return Case_Array is (Table);

   function Signal_WAV (Item : Case_Info) return Byte_Array is
      B     : Builder;
      Bytes : constant Natural := Item.Frames * 4;

      --  Most of a stream with silence is a thousandth of the signal.
      function Level (Frame : Natural) return Long_Float is
        (if Item.Silence and then Frame in Item.Frames / 5 .. 4 * (Item.Frames / 5) then 0.001 else 1.0);
   begin
      B.Text ("RIFF");
      B.U32_LE (Unsigned_32 (36 + Bytes));
      B.Text ("WAVE");
      B.Text ("fmt ");
      B.U32_LE (16);
      B.U16_LE (3);
      B.U16_LE (1);
      B.U32_LE (Unsigned_32 (Rate (Item)));
      B.U32_LE (Unsigned_32 (Rate (Item) * 4));
      B.U16_LE (4);
      B.U16_LE (32);
      B.Text ("data");
      B.U32_LE (Unsigned_32 (Bytes));
      for N in 0 .. Item.Frames - 1 loop
         B.U32_LE (Bits_Of (IEEE_Float_32 (Level (N) * Oracle.Signal (1, N, Rate (Item)))));
      end loop;
      return B.To_Array;
   end Signal_WAV;

end Audiolib_Fixtures.AMR_Oracle;
