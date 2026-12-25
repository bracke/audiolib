with Audiolib_Fixtures.FLAC;

package body Audiolib_Fixtures.Catalogue is

   package FF renames Audiolib_Fixtures.FLAC;

   type Entry_Kind is (Plain_WAV, FLAC_File);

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
      Spec     : FF.Stream_Spec;
   end record;

   function W (Name, Text : String; Channels, Rate : Positive; Frames : Natural; Shape : WAV_Shape;
               Tags, Odd : Boolean) return Item is
     (Plain_WAV, new String'(Name), new String'(Text), Channels, Rate, Frames, Shape, Tags, Odd, (others => <>));

   function F (Name, Text : String; Spec : FF.Stream_Spec) return Item is
     (FLAC_File, new String'(Name), new String'(Text), Spec.Channels, Spec.Rate, Spec.Frames, (others => <>),
      False, False, Spec);

   Items : constant array (Positive range <>) of Item :=
     [W ("pcm_u8_mono.wav", "unsigned 8-bit mono", 1, 8_000, 800,
       (Container => 8, Valid => 8, others => <>), False, False),
      W ("pcm_s16_stereo.wav", "signed 16-bit stereo with INFO tags", 2,
       44_100, 4_410, (others => <>), True, False),
      W ("pcm_s24_stereo.wav", "signed 24-bit stereo, odd junk chunk", 2,
       48_000, 4_800, (Container => 24, Valid => 24, others => <>), False, True),
      W ("pcm_s32_mono.wav", "signed 32-bit mono", 1, 96_000, 9_600,
       (Container => 32, Valid => 32, others => <>), False, False),
      W ("pcm_f32_stereo.wav", "IEEE float 32-bit stereo", 2, 48_000, 4_800,
       (Float_Samples => True, Container => 32, Valid => 32, others => <>), True, False),
      W ("pcm_f64_mono.wav", "IEEE float 64-bit mono", 1, 22_050, 2_205,
       (Float_Samples => True, Container => 64, Valid => 64, others => <>), False, False),
      W ("ext_s20_stereo.wav", "extensible, 20 valid bits of 24, stereo", 2,
       48_000, 4_800, (Container => 24, Valid => 20, Extensible => True, Mask => 16#3#, others => <>), False,
       False),
      W ("ext_s24in32_51.wav", "extensible, 24 valid bits of 32, 5.1", 6,
       48_000, 2_400, (Container => 32, Valid => 24, Extensible => True, Mask => 16#3F#, others => <>), True,
       False),
      W ("ext_s16_71.wav", "extensible 16-bit 7.1", 8, 44_100, 2_205,
       (Container => 16, Valid => 16, Extensible => True, Mask => 16#63F#, others => <>), False, True),
      W ("ext_f32_quad.wav", "extensible IEEE float 32-bit quadraphonic", 4,
       32_000, 1_600, (Float_Samples => True, Container => 32, Valid => 32, Extensible => True, Mask => 16#33#),
       True, False),
      F ("flac_s16_stereo.flac", "FLAC 16-bit stereo, fixed predictors, seek table and comments",
         (Frames => 12_000, Block => 1_024, Seek_Table => True, Comments => True, others => <>)),
      F ("flac_s24_51_lpc.flac", "FLAC 24-bit 5.1, order-12 LPC, 5-bit Rice parameters, channel mask",
         (Channels => 6, Bits => 24, Rate => 48_000, Frames => 6_000, Kind => FF.LPC_Subframe, Order => 12,
          Rice_Five => True, Mask => 16#3F#, others => <>)),
      F ("flac_mid_side_variable.flac", "FLAC mid-side stereo, variable blocks, escaped partitions",
         (Frames => 12_000, Variable => True, Block => 1_500, Assignment => FF.Mid_Side, Escape => True,
          others => <>)),
      F ("flac_s8_mono_wasted.flac", "FLAC 8-bit mono, wasted bits, constant and silent blocks",
         (Channels => 1, Bits => 8, Rate => 8_000, Frames => 4_000, Block => 576, Wasted => 2,
          Silent_Blocks => True, others => <>)),
      F ("flac_s32_side_verbatim.flac", "FLAC 32-bit left-side stereo, verbatim subframes",
         (Bits => 32, Frames => 3_000, Block => 1_152, Kind => FF.Verbatim_Subframe,
          Assignment => FF.Left_Side, others => <>))];

   function Count return Positive is (Items'Length);

   function Name (Index : Positive) return String is (Items (Index).Name.all);

   function Description (Index : Positive) return String is (Items (Index).Text.all);

   function Build (Index : Positive) return Byte_Array is
      It : Item renames Items (Index);
   begin
      case It.Kind is
         when Plain_WAV => return WAV_File (It.Channels, It.Rate, It.Frames, It.Shape, It.Tags, It.Odd);
         when FLAC_File => return FF.File_Of (It.Spec);
      end case;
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
