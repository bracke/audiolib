with Ada.Unchecked_Conversion;
with Interfaces;
with Audiolib_Fixtures.Oracle;

package body Audiolib_Fixtures.Speex_Oracle is

   use Interfaces;

   function Bits_Of is new Ada.Unchecked_Conversion (IEEE_Float_32, Unsigned_32);

   function C (Name : String; Channels, Rate, Frames : Positive; Quality : Natural; Variable, Silence : Boolean;
               Packing : Positive; Stream_Size : Natural; Stream_Digest : String; PCM_Size : Natural;
               PCM_Digest : String) return Case_Info is
     (Name => new String'(Name), Channels => Channels, Rate => Rate, Frames => Frames, Quality => Quality,
      Variable => Variable, Silence => Silence, Packing => Packing, Stream_Size => Stream_Size,
      Stream_Digest => new String'(Stream_Digest), PCM_Size => PCM_Size, PCM_Digest => new String'(PCM_Digest));

   Table : constant Case_Array :=
     [C ("speex_nb_0", 1, 8_000, 6_001, 0, False, False, 1,
         468, "a14f5bb4b99658a2020a85391e80ac4672f7462f71fc76b1687087dd55f648a7",
         12_160, "f454fe15d38094ef762fc04f84ac84775c6114e67b6778eacd552fbb5c6eb25d"),
      C ("speex_nb_1", 1, 8_000, 6_001, 1, False, False, 1,
         620, "fca37fc29cd2a7a0cc36227b1036feadd1c7ed084d7656f3fb2250a4c3ecae1a",
         12_160, "ef5fb690477bee233bd145964da3b56422065df9210cc623e75b5fb3f7ec80c0"),
      C ("speex_nb_2", 1, 8_000, 6_001, 2, False, False, 1,
         810, "811da66e93b5784fc80e65ef9d446a9bb69892bf18fdd48e9a10cb1ba229383e",
         12_160, "5fda433bc709cf3299aff8dad548fc0ae45075fd354a7e38ac48a2246537201d"),
      C ("speex_nb_4", 1, 8_000, 6_001, 4, False, False, 1,
         1_000, "61d67a8ac238abbf23360cbfdb80cef56e82234310d37214a8e9bff59da95061",
         12_160, "17f91ac9cb7710a4d758fdef444c502cc287bbbdeebfc387a12bfa0771990fd3"),
      C ("speex_nb_6", 1, 8_000, 6_001, 6, False, False, 1,
         1_304, "ee555896f3474fe6ad70016cb11535f1c7a3dc417b1c68b0894c417388fa0acb",
         12_160, "5ee71dd27a1e13008019978cf058069fc1df2f85a930f072ba83503616630763"),
      C ("speex_nb_8", 1, 8_000, 6_001, 8, False, False, 2,
         1_646, "4644c07f09655d8302f5a1fe81e959ddc2234d2e93625d6565fc05a3628d976a",
         12_160, "ee94be1f39a0258609ed8deb63c0ef36adc59a8225128913bcc03bf868f7be94"),
      C ("speex_nb_9", 1, 8_000, 6_001, 9, False, False, 1,
         1_988, "7d778da475d8422f8904d513dabe71d3e4deb99118358c5ce215ccc8932f7977",
         12_160, "a0ddb5f0c0e1168e67ae9bd8e77eee5fecb565c6b00645e9f80063882ee86601"),
      C ("speex_nb_10", 1, 8_000, 6_001, 10, False, False, 1,
         2_596, "e5f57a9086731439352ee6eec24cdfa3e6298b6e260278025f0c36f44e6dcbfc",
         12_160, "e1ef63e287f9e33cc4c8db28f54467663a864df8dc5d869bafb6b376a7b01089"),
      C ("speex_nb_vbr", 1, 8_000, 16_001, 5, True, True, 1,
         2_051, "312ccd51f5571c1e809e7c9d6f54fbd853638c240777a2634c28438440a9fd1c",
         32_320, "edc2bbcb917851909c2ceeade88e49f5902ec18f6dd19ad0d0db0d09a0ec7781"),
      C ("speex_wb_1", 1, 16_000, 12_001, 1, False, False, 1,
         810, "dd4dc91a506c60004fa444af7fcc6871a59bb18e37063d653c904c6c1f5732b1",
         24_320, "42a4aa10414bcd0655e62bf901077ca0c18e3fef733c5a9dbeec010714d6a87e"),
      C ("speex_wb_4", 1, 16_000, 12_001, 4, False, False, 1,
         1_456, "fc376b64fb0d5647d813c31a72e423509d15c5c5c3cf341e331f5f8564041485",
         24_320, "2bed062c3f296909ba63eb0684c22f55c533a08a9f52eed6414aad79f88b65c6"),
      C ("speex_wb_7_stereo", 2, 16_000, 12_001, 7, False, False, 3,
         2_559, "41b43884a8e84239209854d9b6a44d64f80832945aea3735fe837b6bba8d5715",
         48_640, "61d754d29c8d95e593d54b88f6d109be5f2aa6b02efc76d52cef134245962a3b"),
      C ("speex_wb_10", 1, 16_000, 12_001, 10, False, False, 1,
         4_268, "d5f781d5156fe2528db6637778602c7e634df1ff4c68781a35d7670ddc2eebf5",
         24_320, "bd88c63c109cc12f985c0d569c25448e143f1397cd6079088a6d22e6e2db97d9"),
      C ("speex_wb_vbr", 1, 16_000, 20_001, 6, True, True, 1,
         1_986, "1528e9dceb21d882dd94b9efc901887ff237d75dcbd00a0e9dcb62df89af3ac7",
         40_320, "ea15ead28abc2e00e3d8a4f5691e6c2f384d91258c78ba5a71901de330c41b87"),
      C ("speex_uwb_3", 1, 32_000, 16_001, 3, False, False, 1,
         982, "1c65f385caebb2531a126e25e8ee5ac5b98bce86cdce8affd264691e69a91a4f",
         33_280, "29adb57ead5c31e1ad923644212ed1af76f21efc23d3659aa3b8aebe0ed2194d"),
      C ("speex_uwb_8_stereo", 2, 32_000, 16_001, 8, False, False, 4,
         2_199, "db3c18e6d1974257bb1fcc9ce2e382b24d9991c6f1afcb7f49b50bc1aa595f2b",
         66_560, "74266e2667c18801042692d617366b08115b12cb9f65c43f3428a97f4c4a5957")];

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

end Audiolib_Fixtures.Speex_Oracle;
