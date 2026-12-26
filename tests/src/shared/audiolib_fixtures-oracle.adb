with Ada.Numerics.Long_Elementary_Functions;
with Ada.Unchecked_Conversion;
with Interfaces;

package body Audiolib_Fixtures.Oracle is

   use Ada.Numerics.Long_Elementary_Functions;
   use Interfaces;

   package V renames Audiolib_Fixtures.Vorbis;

   Pi : constant := Ada.Numerics.Pi;

   function Bits_Of is new Ada.Unchecked_Conversion (IEEE_Float_32, Unsigned_32);

   function E (Name : String; Channels, Rate, Frames : Positive; Quality : Integer) return Case_Info is
     (Name => new String'(Name), Kind => Encoded, Channels => Channels, Rate => Rate, Frames => Frames,
      Quality => Quality, Spec => <>, Ogg_Size => 0, Ogg_Digest => new String'(""), PCM_Size => 0,
      PCM_Digest => new String'(""));

   function G (Name : String; Spec : V.Stream_Spec) return Case_Info is
     (Name => new String'(Name), Kind => Generated, Channels => Spec.Channels, Rate => Spec.Rate,
      Frames => V.Total_Frames (Spec), Quality => 0, Spec => Spec, Ogg_Size => 0, Ogg_Digest => new String'(""),
      PCM_Size => 0, PCM_Digest => new String'(""));

   function Pinned (Item : Case_Info; Ogg_Size : Natural; Ogg_Digest : String; PCM_Size : Natural;
                    PCM_Digest : String) return Case_Info is
     ((Item with delta Ogg_Size => Ogg_Size, Ogg_Digest => new String'(Ogg_Digest), PCM_Size => PCM_Size,
       PCM_Digest => new String'(PCM_Digest)));

   Table : constant Case_Array :=
     [Pinned (E ("vorbis_qm1_mono_8000", 1, 8_000, 8_000, -1),
              4995, "8e605d7e73496a3c2609a2301ed47e5e59590cf9e10ce74878dc661ccddb6dfd",
              16000, "ddf11a7a81b877bcbb90f7699da4ad77d2fb22d8818aed24411f3e40f1fac6a5"),
      Pinned (E ("vorbis_q0_mono_11025", 1, 11_025, 8_820, 0),
              4519, "586882d89b24b01cead7627268b7cc95a3e5bc7f81b4088060aad06c955349a3",
              17640, "083f475f2e324de680954573f974d02c552d6a8dc5b8f0030c1e21cd92974d96"),
      Pinned (E ("vorbis_q2_stereo_22050", 2, 22_050, 13_230, 2),
              7396, "6d633abfe0f0e3e40de47cdb9abbbf58895ba7819c72e93bfb7ab2db89ceb53e",
              52920, "92287660cf600f0fca5556b82c106c2b1e52ca0895b71432f13a2c70bcb60716"),
      Pinned (E ("vorbis_q5_stereo_44100", 2, 44_100, 22_050, 5),
              10667, "0d16241d108570e055b8e430efb74cb2e1ced347b3771f1fff1a7d7cc6039bd7",
              88200, "e7b996b4629449e0a88a07293d567c2c9040063e1b043916a11d8ccbc19ca6f4"),
      Pinned (E ("vorbis_q10_stereo_48000", 2, 48_000, 19_200, 10),
              14521, "95b9ef293e87d50c31b57c298212238b8392ec14ff9854f186ff32aa56223707",
              76800, "a2b301d63a3a46d1f76d5e75fa18def4d366f6b7603c1fb0955c563057dd1e0f"),
      Pinned (E ("vorbis_q4_3ch_32000", 3, 32_000, 12_800, 4),
              9874, "ddc66e838b17e6c60060f02de278ebb9e293732c1e2b4c297ed69e1cab3c88e0",
              76800, "a22a5972c72ffc83bc1bf0e8e0abbb158f3799e70f6f0c0471eec4b6c13de07d"),
      Pinned (E ("vorbis_q3_quad_44100", 4, 44_100, 13_230, 3),
              10359, "335d68f699b64412e8a7563470af78f2fd2ac6dede7bd8cefbf9c8fffcc86df9",
              105840, "0bd522c488e6bb61329c5d2bbebd6972afd3ec8a2af76dcb86276fb12a679cc6"),
      Pinned (E ("vorbis_q6_51_48000", 6, 48_000, 14_400, 6),
              24834, "5db40afaf68aef2ba8744acab05362f1ab27b515f204b22a8ea71f3d0dad3d07",
              172800, "c4ff8f056049725199bb9c223771ce64049b74b6e12dff90d1155e27e8e1b7d1"),
      Pinned (E ("vorbis_q4_61_44100", 7, 44_100, 11_025, 4),
              16041, "4b992c0b838aa04265bc75a0a932cd924018d999d1af35a5ae2727ada60f4bb7",
              154350, "e8124a0289892dc2e64aca57e49ebd4cee6060b1c9ec641f7f235c665242bd1b"),
      Pinned (E ("vorbis_q4_71_48000", 8, 48_000, 12_000, 4),
              20228, "c1150fcf01419514229b28388ad2d9d18ef6f56a89558b0f8908d21f24eb6803",
              192000, "6283a25cf73722c554997ab22c6a5ddbde8f7797fc2fcb300412dcefb490fbed"),
      Pinned (E ("vorbis_q8_stereo_96000", 2, 96_000, 24_000, 8),
              11476, "dda11a3fef7fb288d9875d3653acbd5c67c8453fda547d3bbe3417d071f68717",
              96000, "91f430689b4658b8c16fb201e7c88862fbe41e56f3c3c723bea7694cdefdf65b"),
      Pinned (G ("gen_floor0_res0_lookup1",
                 (Channels => 1, Floor => V.Floor_Zero, Floor_Order => 12, Residue => 0, Lookup => 1,
                  Level => 10, Packets => 40, Seed => 11, Max_Body => 600, others => <>)),
              3370, "e957d8f048a6a31e98f6df984ffdec3e18131a8953a6f5f7750e28c0b097518e",
              63744, "e1d3ea09e8ba5c22503b52bbfdfe386c0c126d99ca3a40a9f0a8f85f2731f83b"),
      Pinned (G ("gen_floor0_res1_lookup2_odd",
                 (Channels => 2, Floor => V.Floor_Zero, Floor_Order => 11, Residue => 1, Lookup => 2,
                  Coupling => True, Level => 8, Unused_Every => 5, Packets => 40, Seed => 12, Max_Body => 600,
                  others => <>)),
              5399, "fa1310211f20dd4a3ecab6c7c6ef5fbf8291d2677475dd89194df36906cf3d65",
              91648, "7a5f84a9996bb31f65b64e23009f059f7866c379d657bdb1824490ab7eb654a5"),
      Pinned (G ("gen_floor0_res2_small_blocks",
                 (Channels => 2, Floor => V.Floor_Zero, Floor_Order => 13, Residue => 2, Lookup => 1,
                  Short_Exponent => 6, Long_Exponent => 9, Level => 9, Packets => 60, Seed => 13,
                  Max_Body => 600, others => <>)),
              2528, "dd7d8a7ca7da1915e7692cb55c79f8f82ed3e0138581ee1e0c506dcc3c82119e",
              40704, "c7a450bbefef9b9018619a9cfe36c8cc9b957ef65d662c21123e57181d653503"),
      Pinned (G ("gen_floor1_res0_sparse",
                 (Channels => 1, Floor => V.Floor_One, Residue => 0, Lookup => 2, Coding => V.Sparse, Level => 62,
                  Packets => 40, Seed => 14, Max_Body => 600, others => <>)),
              3289, "dc99b70906d8a274002667839bf3362a61a99d7b2a6d08531c69964e28b14543",
              52992, "d739336d9fefa414d8092696a35498d3937773a63e97cd24aa33d6d3d8e77632"),
      Pinned (G ("gen_floor1_res1_ordered_submaps",
                 (Channels => 3, Floor => V.Floor_One, Residue => 1, Lookup => 1, Coding => V.Ordered,
                  Coupling => True, Submaps => 2, Level => 62, Density => 400, Cut_Every => 5, Packets => 40,
                  Seed => 15, Max_Body => 600, others => <>)),
              9789, "21c56b78e005d414d7021d2f500f4d034137a0505dc474293ee02b9c727d199e",
              161664, "e6e9729aa4ebe48b14fd05e0109202a689619347aa96041d8ebe796b14f9ae3c"),
      Pinned (G ("gen_floor1_res2_51",
                 (Channels => 6, Floor => V.Floor_One, Residue => 2, Lookup => 1, Coding => V.Sparse,
                  Coupling => True, Level => 60, Unused_Every => 5, Cut_Every => 4, Short_Exponent => 7,
                  Long_Exponent => 12, Packets => 24, Seed => 16, Max_Body => 600, others => <>)),
              15724, "53b63c58f20b9b0d8664fe7563205437f7111d31fe636669fff5c3deaf230764",
              339072, "252ad96d833a05f5eb0fdc6b208afd71a0eea38456bb51a62097df77ee0fd4eb")];

   function Cases return Case_Array is (Table);

   function Generated_Ogg (Item : Case_Info) return Byte_Array is (V.Ogg_File (Item.Spec));

   --  A hash of N to 0 .. 1.
   function Noise (N : Natural; Channel : Positive) return Long_Float is
      X : Unsigned_32 := Unsigned_32'Mod (N) * 16#9E37_79B1# + Unsigned_32 (Channel) * 16#85EB_CA77#;
   begin
      X := X xor Shift_Right (X, 15);
      X := X * 16#2C1B_3C6D#;
      X := X xor Shift_Right (X, 12);
      X := X * 16#297A_2D39#;
      X := X xor Shift_Right (X, 15);
      return Long_Float (X) / 4_294_967_296.0;
   end Noise;

   function Signal (Channel : Positive; Frame : Natural; Rate : Positive) return Long_Float is
      T      : constant Long_Float := Long_Float (Frame) / Long_Float (Rate);
      Limit  : constant Long_Float := 0.45 * Long_Float (Rate);
      F1     : constant Long_Float := Long_Float'Min (Limit, 110.0 * Long_Float (Channel) + 30.0);
      F2     : constant Long_Float := Long_Float'Min (Limit, 1_000.0 + 370.0 * Long_Float (Channel));
      Sweep  : constant Long_Float := Long_Float'Min (0.4 * Long_Float (Rate), 6_000.0);
      Phase  : constant Long_Float := Long_Float (Frame mod (Rate / 4)) / Long_Float (Rate);
      Half   : constant Long_Float := Long_Float (Frame mod (Rate / 2)) / Long_Float (Rate);
      Value  : Long_Float;
   begin
      Value := 0.18 * Sin (2.0 * Pi * F1 * T) + 0.10 * Sin (2.0 * Pi * F2 * T + Long_Float (Channel))
        + 0.08 * Sin (2.0 * Pi * (200.0 + Sweep * T) * T);
      --  A 20 ms noise burst every quarter second, later in each channel.
      if Phase >= 0.1 + 0.01 * Long_Float (Channel) and then Phase < 0.12 + 0.01 * Long_Float (Channel) then
         Value := Value + 0.3 * (2.0 * Noise (Frame, Channel) - 1.0);
      end if;
      --  A silent 40 ms stretch.
      if Half >= 0.40 and then Half < 0.44 then
         Value := 0.0;
      end if;
      return Value;
   end Signal;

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
         for C in 1 .. Item.Channels loop
            B.U32_LE (Bits_Of (IEEE_Float_32 (Signal (C, N, Item.Rate))));
         end loop;
      end loop;
      return B.To_Array;
   end Signal_WAV;

end Audiolib_Fixtures.Oracle;
