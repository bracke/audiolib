with Ada.Unchecked_Conversion;
with Audiolib_Fixtures.Oracle;

package body Audiolib_Fixtures.WMA is

   use Interfaces;
   use type Ada.Streams.Stream_Element;
   use type Ada.Streams.Stream_Element_Array;
   use type Ada.Streams.Stream_Element_Offset;

   subtype Offset is Ada.Streams.Stream_Element_Offset;

   function Bits_Of is new Ada.Unchecked_Conversion (IEEE_Float_32, Unsigned_32);

   Signal_Frames : constant := 24_000;

   function C (Name : String; Kind : Case_Kind; Rate, Channels : Positive; Bit_Rate, Frames : Natural;
               Digest : String; Sums : Sum_List) return Case_Info is
     (Name => new String'(Name), Kind => Kind, Rate => Rate, Channels => Channels, Bit_Rate => Bit_Rate,
      Frames => Frames, Digest => new String'(Digest), Sums => Sums);

   function Cases return Case_Array is
     [C ("wma1_mono_16000.wma", Encoded, 16_000, 1, 24_000, 24_064,
         "36ee48ae6023332fbbb2c8ae2bcbd9734fb64db8397e7c788af03f0c81d1d8e3",
         [-11.077573474, 4.073847489, 4.183876050, -17.297971660]),
      C ("wma1_stereo_44100.wma", Encoded, 44_100, 2, 64_000, 24_576,
         "1bb7ad5dcf5c5fa2770cb248fb650401a9044dad66c6963f163240c6e724c144",
         [7.095262370, 32.132037166, -6.286174887, -32.192647254]),
      C ("wma1_stereo_22050.wma", Encoded, 22_050, 2, 48_000, 24_576,
         "9cf7f896acfa280aa60330b34d521aa3f0939c1c9d7f932a5d665e05bab159f5",
         [8.336290443, -33.911104135, 27.426269524, -3.305291553]),
      C ("wma2_mono_22050.wma", Encoded, 22_050, 1, 24_000, 24_576,
         "25abd517406c3c1bfae14724225a3e3b2b22891b55c9b3602f7c428e794b307c",
         [0.025054123, -7.227413499, -8.749350242, -16.589602075]),
      C ("wma2_stereo_32000.wma", Encoded, 32_000, 2, 48_000, 24_576,
         "fc378de676e610df709938bb06bcc7c68388ee2a70c32ebafed403aebc38206c",
         [20.994366303, 0.844894161, 5.942820227, -13.643944840]),
      C ("wma2_stereo_44100.wma", Encoded, 44_100, 2, 96_000, 24_576,
         "baddaa94ce261892d82f6217c465d89c607d7fde57d791d6a79895483342efbb",
         [7.969313971, 25.667152397, -4.106247324, -31.602492201]),
      C ("wma2_stereo_48000.wma", Encoded, 48_000, 2, 192_000, 24_576,
         "c9da906d646072c5dd1c719aa23127aeaf3d3dcc450bc414654c79a5fa6e56c8",
         [5.303471769, -0.353555047, 5.197793900, -5.880665345]),
      C ("wmv8/wmv8_x8intra.wmv", Sample, 16_000, 1, 0, 560_128,
         "",
         [2.415079968, 13.917325669, -18.879150157, -22.371035496]),
      C ("wmapro/8ch_nolfe.wma", Sample, 48_000, 8, 0, 240_000,
         "",
         [7.863198024, 43.818856532, -3.227850874, 8.529303553]),
      C ("wmapro/Beethovens_9th-1_small.wma", Sample, 48_000, 2, 0, 90_112,
         "",
         [-15.237386381, 2.149144359, 9.789259006, -26.408446528]),
      C ("wmapro/Classical_96_24_6_Q75_2_13_cut.wma", Sample, 96_000, 6, 0, 59_264,
         "",
         [-1.839645604, 4.562165220, -1.941145521, -1.671975035]),
      C ("wmapro/last_frame.wma", Sample, 96_000, 6, 0, 76_800,
         "",
         [2.534265125, 5.081923814, 15.544612246, 17.004896152]),
      C ("wmapro/latin_192_mulitchannel_cut.wma", Sample, 48_000, 6, 0, 208_896,
         "",
         [-1.418073949, 7.746806025, 1.586337277, 5.785836853]),
      C ("wmapro/phantom_center.wma", Sample, 48_000, 6, 0, 53_248,
         "",
         [3.191452849, 37.877738272, 28.586618473, -3.759036766]),
      C ("wmapro/silent_packet.wma", Sample, 32_000, 2, 0, 38_400,
         "",
         [-6.116681209, -1.235573965, 0.000000000, 0.280192053]),
      C ("lossless-audio/Mega_Weird_Audio_Test_24bit.wma", Sample, 48_000, 2, 0, 16_384,
         "4a1e10b9b3b359c49a50607ec264b545274e41def338a4b5f0a04ab3d5719a45",
         [0.0, 0.0, 0.0, 0.0]),
      C ("lossless-audio/g2_24bit.wma", Sample, 44_100, 2, 0, 10_143,
         "a16924e258f94881acdfcd686ebde955d4a56ef8d813a3e1c3e0b25b1b8d8729",
         [0.0, 0.0, 0.0, 0.0]),
      C ("lossless-audio/luckynight-partial.wma", Sample, 44_100, 2, 0, 428_032,
         "dddbc0f70e6ded439f572b96eadb995497767ae65d3135d57ad2707a9af578df",
         [0.0, 0.0, 0.0, 0.0]),
      C ("lossless-audio/master_audio_2.0_24bit.wma", Sample, 48_000, 2, 0, 92_160,
         "20fcf53bcd8ec4eaeb138cd08d681443ebd3914531131561439955548bd2df81",
         [0.0, 0.0, 0.0, 0.0]),
      C ("wmavoice/streaming_CBR-7K.wma", Unfiltered, 8_000, 1, 0, 132_007,
         "",
         [-68.086389432, 19.717066794, -40.650140803, 18.799760654]),
      C ("wmavoice/streaming_CBR-11K.wma", Unfiltered, 8_000, 1, 0, 132_007,
         "",
         [-52.400786582, 14.210404952, -8.110266565, 18.961170142]),
      C ("wmavoice/streaming_CBR-19K.wma", Unfiltered, 16_000, 1, 0, 263_953,
         "",
         [-80.618349556, 53.042799951, -70.667580257, 7.480151966])];

   procedure Add (Item : in out Adder; Value : Long_Float) is
      Quarter : Positive;
   begin
      if Item.Count >= Item.Total then
         return;
      end if;
      Quarter := 1 + Natural (4 * Long_Long_Integer (Item.Count) / Long_Long_Integer (Item.Total));
      Item.Sums (Quarter) := Item.Sums (Quarter) + (if Item.Seed / 256 mod 2 = 0 then Value else -Value);
      Item.Count := Item.Count + 1;
      Item.Seed := (Item.Seed * 16_807 + 11) mod 65_521;
   end Add;

   ---------------------------------------------------------------------------------------------------------------
   --  ASF, as far as these files need it

   function U32 (Data : Byte_Array; Place : Offset) return Natural is
     (Natural (Data (Place)) + 2 ** 8 * Natural (Data (Place + 1)) + 2 ** 16 * Natural (Data (Place + 2))
      + 2 ** 24 * Natural (Data (Place + 3) mod 128));

   function U16 (Data : Byte_Array; Place : Offset) return Natural is
     (Natural (Data (Place)) + 2 ** 8 * Natural (Data (Place + 1)));

   --  The first bytes of the identifiers tell these objects apart.
   File_Properties   : constant Byte_Array := [16#A1#, 16#DC#, 16#AB#, 16#8C#];
   Stream_Properties : constant Byte_Array := [16#91#, 16#07#, 16#DC#, 16#B7#];
   Sound_Type        : constant Byte_Array := [16#40#, 16#9E#, 16#69#, 16#F8#];
   Extension         : constant Byte_Array := [16#B5#, 16#03#, 16#BF#, 16#5F#];
   Data_Object       : constant Byte_Array := [16#36#, 16#26#, 16#B2#, 16#75#];

   --  What the header says: where the WAVEFORMATEX is, and how the packets are laid out.
   type Layout is record
      Format      : Offset := 0;
      Format_Size : Natural := 0;
      Stream      : Natural := 0;
      Packet      : Natural := 0;
      First       : Offset := 0;                 --  the first packet
   end record;

   function Layout_Of (File : Byte_Array) return Layout is
      Result : Layout;

      procedure Look (From, To : Offset) is
         Place : Offset := From;
         Size  : Natural;
      begin
         while Place + 24 <= To loop
            Size := U32 (File, Place + 16);
            declare
               Mark : constant Byte_Array := File (Place .. Place + 3);
            begin
               if Mark = File_Properties then
                  Result.Packet := U32 (File, Place + 92);
               elsif Mark = Stream_Properties and then File (Place + 24 .. Place + 27) = Sound_Type
                 and then Result.Format = 0
               then
                  Result.Format := Place + 78;
                  Result.Format_Size := U32 (File, Place + 64);
                  Result.Stream := U16 (File, Place + 72) mod 128;
               elsif Mark = Extension then
                  Look (Place + 46, Place + Offset (Size));
               elsif Mark = Data_Object then
                  Result.First := Place + 50;
                  return;
               end if;
            end;
            Place := Place + Offset (Integer'Max (Size, 24));
         end loop;
      end Look;
   begin
      Look (File'First + 30, File'Last + 1);
      return Result;
   end Layout_Of;

   function Format_Of (File : Byte_Array) return Byte_Array is
      Known : constant Layout := Layout_Of (File);
   begin
      return File (Known.Format .. Known.Format + Offset (Known.Format_Size) - 1);
   end Format_Of;

   function Packets_In (File : Byte_Array) return Packet_Lists.Vector is
      Known  : constant Layout := Layout_Of (File);
      Result : Packet_Lists.Vector;
      Whole  : Byte_Vectors.Vector;              --  the packet collected
      Wanted : Natural := 0;                     --  its size
      Start  : Offset := Known.First;
      Place  : Offset;

      --  A number of 0, 1, 2 or 4 bytes.
      procedure Take (Kind : Natural; Value : out Natural) is
      begin
         case Kind mod 4 is
            when 0      => Value := 0;
            when 1      => Value := Natural (File (Place)); Place := Place + 1;
            when 2      => Value := U16 (File, Place); Place := Place + 2;
            when others => Value := U32 (File, Place); Place := Place + 4;
         end case;
      end Take;
   begin
      while Known.Packet > 0 and then Start + Offset (Known.Packet) - 1 <= File'Last loop
         declare
            Flags, Kinds, Length, Padding, Ignored, Count, Sizes : Natural;
            Ending : Offset;
         begin
            Place := Start;
            if File (Place) >= 128 then
               Place := Place + 1 + Offset (File (Place) mod 16);
            end if;
            Flags := Natural (File (Place));
            Kinds := Natural (File (Place + 1));
            Place := Place + 2;
            Take (Flags / 32, Length);
            Take (Flags / 2, Ignored);
            Take (Flags / 8, Padding);
            Place := Place + 6;
            Ending := Start + Offset ((if Length = 0 then Known.Packet else Length) - Padding);
            Sizes := 0;
            Count := 1;
            if Flags mod 2 = 1 then
               Count := Natural (File (Place) mod 64);
               Sizes := Natural (File (Place) / 64);
               Place := Place + 1;
            end if;
            for K in 1 .. Count loop
               declare
                  Stream : constant Natural := Natural (File (Place) mod 128);
                  From, Extra, Size : Natural;
               begin
                  Place := Place + 1;
                  Take (Kinds / 16, Ignored);
                  Take (Kinds / 4, From);
                  Take (Kinds, Extra);
                  if Extra >= 8 and then From = 0 then
                     if Stream = Known.Stream then
                        Wanted := U32 (File, Place);
                        Whole.Clear;
                     end if;
                  end if;
                  Place := Place + Offset (Extra);
                  Take (Sizes, Size);
                  if Sizes = 0 then
                     Size := Natural (Ending - Place);
                  end if;
                  if Stream = Known.Stream then
                     for Value of File (Place .. Place + Offset (Size) - 1) loop
                        Whole.Append (Value);
                     end loop;
                     if Wanted > 0 and then Natural (Whole.Length) >= Wanted then
                        Result.Append (To_Array (Builder'(Data => Whole)));
                        Whole.Clear;
                        Wanted := 0;
                     end if;
                  end if;
                  Place := Place + Offset (Size);
               end;
            end loop;
         end;
         Start := Start + Offset (Known.Packet);
      end loop;
      return Result;
   end Packets_In;

   function Known_Formats return Packet_Lists.Vector is
      Result : Packet_Lists.Vector;
   begin
      Result.Append
        (Byte_Array'
           (16#60#, 16#01#, 16#02#, 16#00#, 16#44#, 16#AC#, 16#00#, 16#00#, 16#40#, 16#1F#, 16#00#, 16#00#,
            16#73#, 16#01#, 16#10#, 16#00#, 16#04#, 16#00#, 16#00#, 16#00#, 16#01#, 16#00#));
      Result.Append
        (Byte_Array'
           (16#61#, 16#01#, 16#01#, 16#00#, 16#80#, 16#3E#, 16#00#, 16#00#, 16#D0#, 16#07#, 16#00#, 16#00#,
            16#80#, 16#02#, 16#10#, 16#00#, 16#0A#, 16#00#, 16#00#, 16#22#, 16#00#, 16#00#, 16#2E#, 16#00#,
            16#80#, 16#07#, 16#00#, 16#00#));
      Result.Append
        (Byte_Array'
           (16#62#, 16#01#, 16#08#, 16#00#, 16#80#, 16#BB#, 16#00#, 16#00#, 16#82#, 16#3E#, 16#00#, 16#00#,
            16#56#, 16#15#, 16#10#, 16#00#, 16#12#, 16#00#, 16#10#, 16#00#, 16#F7#, 16#01#, 16#00#, 16#00#,
            16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#E0#, 16#00#, 16#00#, 16#00#));
      Result.Append
        (Byte_Array'
           (16#62#, 16#01#, 16#02#, 16#00#, 16#00#, 16#7D#, 16#00#, 16#00#, 16#A0#, 16#0F#, 16#00#, 16#00#,
            16#00#, 16#06#, 16#10#, 16#00#, 16#12#, 16#00#, 16#10#, 16#00#, 16#03#, 16#00#, 16#00#, 16#00#,
            16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#60#, 16#00#, 16#C6#, 16#20#));
      Result.Append
        (Byte_Array'
           (16#63#, 16#01#, 16#02#, 16#00#, 16#44#, 16#AC#, 16#00#, 16#00#, 16#27#, 16#A8#, 16#01#, 16#00#,
            16#3F#, 16#34#, 16#10#, 16#00#, 16#12#, 16#00#, 16#10#, 16#00#, 16#03#, 16#00#, 16#00#, 16#00#,
            16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#21#, 16#00#, 16#00#, 16#00#));
      Result.Append
        (Byte_Array'
           (16#63#, 16#01#, 16#02#, 16#00#, 16#44#, 16#AC#, 16#00#, 16#00#, 16#80#, 16#32#, 16#02#, 16#00#,
            16#3F#, 16#34#, 16#18#, 16#00#, 16#12#, 16#00#, 16#18#, 16#00#, 16#03#, 16#00#, 16#00#, 16#00#,
            16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#A1#, 16#01#, 16#00#, 16#00#));
      Result.Append
        (Byte_Array'
           (16#0A#, 16#00#, 16#01#, 16#00#, 16#40#, 16#1F#, 16#00#, 16#00#, 16#F4#, 16#01#, 16#00#, 16#00#,
            16#96#, 16#00#, 16#10#, 16#00#, 16#2E#, 16#00#, 16#10#, 16#00#, 16#04#, 16#00#, 16#00#, 16#00#,
            16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#,
            16#A7#, 16#80#, 16#1A#, 16#00#, 16#00#, 16#12#, 16#5A#, 16#92#, 16#A4#, 16#EB#, 16#80#, 16#00#,
            16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#,
            16#00#, 16#00#, 16#00#, 16#00#));
      Result.Append
        (Byte_Array'
           (16#0A#, 16#00#, 16#01#, 16#00#, 16#80#, 16#3E#, 16#00#, 16#00#, 16#D0#, 16#07#, 16#00#, 16#00#,
            16#58#, 16#02#, 16#10#, 16#00#, 16#2E#, 16#00#, 16#10#, 16#00#, 16#04#, 16#00#, 16#00#, 16#00#,
            16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#10#, 16#00#, 16#00#, 16#00#,
            16#8D#, 16#99#, 16#5A#, 16#00#, 16#05#, 16#C9#, 16#2D#, 16#48#, 16#90#, 16#1A#, 16#60#, 16#00#,
            16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#, 16#00#,
            16#00#, 16#00#, 16#00#, 16#00#));
      return Result;
   end Known_Formats;

   function Without_Filter (File : Byte_Array) return Byte_Array is
      Place  : constant Offset := Layout_Of (File).Format + 18 + 18;
      Result : Byte_Array := File;
   begin
      Result (Place) := Result (Place) and 16#FE#;
      return Result;
   end Without_Filter;

   function Signal_WAV (Item : Case_Info) return Byte_Array is
      B     : Builder;
      Bytes : constant Natural := Signal_Frames * 4 * Item.Channels;
   begin
      B.Text ("RIFF");
      B.U32_LE (Unsigned_32 (36 + Bytes));
      B.Text ("WAVEfmt ");
      B.U32_LE (16);
      B.U16_LE (3);
      B.U16_LE (Item.Channels);
      B.U32_LE (Unsigned_32 (Item.Rate));
      B.U32_LE (Unsigned_32 (Item.Rate * 4 * Item.Channels));
      B.U16_LE (4 * Item.Channels);
      B.U16_LE (32);
      B.Text ("data");
      B.U32_LE (Unsigned_32 (Bytes));
      for N in 0 .. Signal_Frames - 1 loop
         for Channel in 1 .. Item.Channels loop
            B.U32_LE (Bits_Of (IEEE_Float_32 (Oracle.Signal (Channel, N, Item.Rate))));
         end loop;
      end loop;
      return B.To_Array;
   end Signal_WAV;

end Audiolib_Fixtures.WMA;
