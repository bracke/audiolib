with Interfaces;
with Audiolib_Fixtures.FLAC;
with Audiolib_Fixtures.Ogg;
with Audiolib_Fixtures.Vorbis;

package body Audiolib_Fixtures.Catalogue is

   package FF renames Audiolib_Fixtures.FLAC;
   package V renames Audiolib_Fixtures.Vorbis;
   use type Ada.Streams.Stream_Element_Array;
   use type Interfaces.Unsigned_32;

   type Entry_Kind is (Plain_WAV, FLAC_File, Ogg_Vorbis, Ogg_FLAC, Ogg_Chain);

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
      Stream   : V.Stream_Spec;
   end record;

   function W (Name, Text : String; Channels, Rate : Positive; Frames : Natural; Shape : WAV_Shape;
               Tags, Odd : Boolean) return Item is
     (Plain_WAV, new String'(Name), new String'(Text), Channels, Rate, Frames, Shape, Tags, Odd, (others => <>),
      (others => <>));

   function F (Name, Text : String; Spec : FF.Stream_Spec) return Item is
     (FLAC_File, new String'(Name), new String'(Text), Spec.Channels, Spec.Rate, Spec.Frames, (others => <>),
      False, False, Spec, (others => <>));

   function OV (Name, Text : String; Stream : V.Stream_Spec; Kind : Entry_Kind := Ogg_Vorbis) return Item is
     (Kind, new String'(Name), new String'(Text), Stream.Channels, Stream.Rate, V.Total_Frames (Stream),
      (others => <>), False, False, (others => <>), Stream);

   function OF_Item (Name, Text : String; Spec : FF.Stream_Spec) return Item is
     ((F (Name, Text, Spec) with delta Kind => Ogg_FLAC));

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
          Assignment => FF.Left_Side, others => <>)),
      OV ("vorbis_floor1_stereo.ogg", "Ogg Vorbis, floor 1, residue 2, coupled stereo",
          (Channels => 2, Floor => V.Floor_One, Residue => 2, Coupling => True, Level => 62, Packets => 40,
           Seed => 41, Max_Body => 1_000, others => <>)),
      OV ("vorbis_floor0_mono_trimmed.ogg", "Ogg Vorbis, floor 0, residue 0, lookup 1, trimmed both ends",
          (Channels => 1, Floor => V.Floor_Zero, Floor_Order => 12, Residue => 0, Lookup => 1, Level => 10,
           Packets => 40, Start_Discard => 200, End_Trim => 300, Seed => 42, Max_Body => 600, others => <>)),
      OV ("vorbis_res1_51_submaps.ogg", "Ogg Vorbis 5.1, residue 1, two submaps, short blocks, cut packets",
          (Channels => 6, Floor => V.Floor_One, Residue => 1, Coding => V.Sparse, Coupling => True, Submaps => 2,
           Level => 60, Short_Exponent => 7, Long_Exponent => 11, Cut_Every => 6, Unused_Every => 5,
           Packets => 30, Seed => 43, Max_Body => 2_000, others => <>)),
      OV ("vorbis_chained.ogg", "Ogg Vorbis, two chained links of one format",
          (Channels => 2, Floor => V.Floor_One, Residue => 1, Level => 62, Packets => 20, Seed => 44,
           Max_Body => 800, others => <>), Ogg_Chain),
      OF_Item ("flac_s16_stereo.oga", "Ogg FLAC 16-bit stereo, fixed blocks",
               (Frames => 20_000, Block => 2_048, Comments => True, others => <>)),
      OF_Item ("flac_s24_variable.oga", "Ogg FLAC 24-bit mono, variable blocks, LPC, 5-bit Rice parameters",
               (Channels => 1, Bits => 24, Frames => 15_000, Variable => True, Block => 1_500,
                Kind => FF.LPC_Subframe, Order => 8, Rice_Five => True, others => <>))];

   function Count return Positive is (Items'Length);

   function Name (Index : Positive) return String is (Items (Index).Name.all);

   function Description (Index : Positive) return String is (Items (Index).Text.all);

   function Build (Index : Positive) return Byte_Array is
      It : Item renames Items (Index);
   begin
      case It.Kind is
         when Plain_WAV => return WAV_File (It.Channels, It.Rate, It.Frames, It.Shape, It.Tags, It.Odd);
         when FLAC_File => return FF.File_Of (It.Spec);
         when Ogg_Vorbis => return V.Ogg_File (It.Stream);
         when Ogg_Chain =>
            return V.Ogg_File (It.Stream, 1) & V.Ogg_File ((It.Stream with delta Seed => It.Stream.Seed + 1), 2);
         when Ogg_FLAC => return Ogg.Join (Ogg.Ogg_FLAC (It.Spec, 16#F1AC#, 4_000));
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
