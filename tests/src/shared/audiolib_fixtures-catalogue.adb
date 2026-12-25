package body Audiolib_Fixtures.Catalogue is

   type Entry_Kind is (Plain_WAV);

   type Text_Access is access constant String;

   type Item is record
      Kind     : Entry_Kind;
      Name     : Text_Access;
      Text     : Text_Access;
      Channels : Positive;
      Rate     : Positive;
      Frames   : Natural;
      Shape    : WAV_Shape;
      Tags     : Boolean;
      Odd      : Boolean;
   end record;

   Items : constant array (Positive range <>) of Item :=
     [(Plain_WAV, new String'("pcm_u8_mono.wav"), new String'("unsigned 8-bit mono"), 1, 8_000, 800,
       (Container => 8, Valid => 8, others => <>), False, False),
      (Plain_WAV, new String'("pcm_s16_stereo.wav"), new String'("signed 16-bit stereo with INFO tags"), 2,
       44_100, 4_410, (others => <>), True, False),
      (Plain_WAV, new String'("pcm_s24_stereo.wav"), new String'("signed 24-bit stereo, odd junk chunk"), 2,
       48_000, 4_800, (Container => 24, Valid => 24, others => <>), False, True),
      (Plain_WAV, new String'("pcm_s32_mono.wav"), new String'("signed 32-bit mono"), 1, 96_000, 9_600,
       (Container => 32, Valid => 32, others => <>), False, False),
      (Plain_WAV, new String'("pcm_f32_stereo.wav"), new String'("IEEE float 32-bit stereo"), 2, 48_000, 4_800,
       (Float_Samples => True, Container => 32, Valid => 32, others => <>), True, False),
      (Plain_WAV, new String'("pcm_f64_mono.wav"), new String'("IEEE float 64-bit mono"), 1, 22_050, 2_205,
       (Float_Samples => True, Container => 64, Valid => 64, others => <>), False, False),
      (Plain_WAV, new String'("ext_s20_stereo.wav"), new String'("extensible, 20 valid bits of 24, stereo"), 2,
       48_000, 4_800, (Container => 24, Valid => 20, Extensible => True, Mask => 16#3#, others => <>), False,
       False),
      (Plain_WAV, new String'("ext_s24in32_51.wav"), new String'("extensible, 24 valid bits of 32, 5.1"), 6,
       48_000, 2_400, (Container => 32, Valid => 24, Extensible => True, Mask => 16#3F#, others => <>), True,
       False),
      (Plain_WAV, new String'("ext_s16_71.wav"), new String'("extensible 16-bit 7.1"), 8, 44_100, 2_205,
       (Container => 16, Valid => 16, Extensible => True, Mask => 16#63F#, others => <>), False, True),
      (Plain_WAV, new String'("ext_f32_quad.wav"), new String'("extensible IEEE float 32-bit quadraphonic"), 4,
       32_000, 1_600, (Float_Samples => True, Container => 32, Valid => 32, Extensible => True, Mask => 16#33#),
       True, False)];

   function Count return Positive is (Items'Length);

   function Name (Index : Positive) return String is (Items (Index).Name.all);

   function Description (Index : Positive) return String is (Items (Index).Text.all);

   function Build (Index : Positive) return Byte_Array is
      It : Item renames Items (Index);
   begin
      return WAV_File (It.Channels, It.Rate, It.Frames, It.Shape, It.Tags, It.Odd);
   end Build;

   function Find (Fixture_Name : String) return Natural is
   begin
      for I in Items'Range loop
         if Items (I).Name.all = Fixture_Name then
            return I;
         end if;
      end loop;
      return 0;
   end Find;

end Audiolib_Fixtures.Catalogue;
