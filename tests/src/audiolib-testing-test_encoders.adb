with GNAT.SHA256;
with Interfaces;
with Audiolib.Buffers;
with Audiolib.Capabilities;
with Audiolib.Decoders;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Encoders;
with Audiolib.PCM_Layouts;
with Audiolib.Testing.Support;
with Audiolib_Fixtures.Encoded;

package body Audiolib.Testing.Test_Encoders is

   use Audiolib.Testing.Support;
   use Audiolib_Fixtures.Encoded;
   use type Interfaces.Integer_32;
   use type Byte;
   use type Byte_Offset;
   use type Byte_Array;
   use type Audiolib.Capabilities.Support_Level;
   use type Audiolib.Descriptions.Sample_Kind;
   use type Audiolib.Descriptions.Position_Array;

   package Desc renames Audiolib.Descriptions;
   package Enc renames Audiolib.Encoders;
   package PL renames Audiolib.PCM_Layouts;

   overriding function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M25 sound encoders"));

   --  What a decoder is told about the stream of Coder.
   procedure Prepare
     (Decoder : in out Audiolib.Decoders.Decoder; Coder : Enc.Encoder; Want : Enc.Settings; What : String)
   is
      Config : Audiolib.Decoders.Configuration;
      Diags  : Audiolib.Diagnostics.Diagnostic_List;
      Status : Status_Code := Ok;
   begin
      if Want.Codec = Audiolib.PCM then
         Config.Codec := Audiolib.PCM;
         Config.Sample_Rate := Want.Sample_Rate;
         Config.Channels := Want.Channels;
         Config.Layout := Want.Layout;
      else
         Audiolib.Decoders.From_Container
           ((if Want.Codec = Audiolib.FLAC then "A_FLAC" else "A_ALAC"), Coder.Setup, Want.Sample_Rate, Want.Channels,
            Want.Bits, Config, Diags, Status);
      end if;
      Check_Status (Status, Ok, What & ": the setup");
      Decoder.Configure (Config, Status);
      Check_Status (Status, Ok, What & ": the decoder");
   end Prepare;

   --  Encode Frames frames in buffers of odd sizes, and compare what a decoder makes of the packets.
   procedure Round_Trip (Want : Enc.Settings; Kind : Sound_Kind; Frames : Positive; Bytes : out Natural) is
      What    : constant String :=
        Codec_Image (Want.Codec) & Want.Bits'Image & " bits," & Want.Channels'Image & " channels, " & Kind'Image & ", "
        & Want.Effort'Image & " " & Want.Layout.Kind'Image & Want.Layout.Container_Bits'Image;
      Bits    : constant Positive :=
        (if Want.Codec = Audiolib.PCM then PL.Decoded_Bits (Want.Layout) else Want.Bits);
      Coder   : Enc.Encoder;
      Decoder : Audiolib.Decoders.Decoder;
      Sound   : Audiolib.Buffers.Buffer;
      Back    : Audiolib.Buffers.Buffer;
      Status  : Status_Code;
      Given   : Natural := 0;
      Heard   : Natural := 0;
      Part    : Positive := 1;

      procedure Receive (Packet : Byte_Array; Frames : Natural) is
         Result : Status_Code;
      begin
         Bytes := Bytes + Packet'Length;
         Decoder.Decode (Packet, Back, Result);
         Check_Status (Result, Ok, What & ": the packet at" & Heard'Image
                       & (if Decoder.Diagnostics.Count = 0 then ""
                          else " " & Decoder.Diagnostics.Items (Decoder.Diagnostics.Count).Code'Image));
         Check (Back.Frames = Frames and then Back.Kind = Desc.Integer_Samples and then Back.Bits = Bits,
                What & ": the form of the packet at" & Heard'Image);
         for C in 1 .. Want.Channels loop
            for N in 0 .. Frames - 1 loop
               if Back.Integer_Sample (C, N) /= Sample (Kind, C, Heard + N, Bits) then
                  Check (False, What & ": sample" & Natural'Image (Heard + N) & " of channel" & C'Image);
               end if;
            end loop;
         end loop;
         Heard := Heard + Frames;
      end Receive;
   begin
      Bytes := 0;
      Coder.Configure (Want, Status);
      Check_Status (Status, Ok, What & ": the encoder");
      Prepare (Decoder, Coder, Want, What);
      while Given < Frames loop
         Part := Positive'Min ((Part * 7 + 13) mod 5_003 + 1, Frames - Given);
         Fill (Sound, Kind, Want.Channels, Bits, Given, Part);
         Coder.Encode (Sound, Receive'Access, Status);
         Check_Status (Status, Ok, What & ": encoding");
         Given := Given + Part;
      end loop;
      Coder.Finish (Receive'Access, Status);
      Check_Status (Status, Ok, What & ": the end");
      Check_Equal (Long_Long_Integer (Heard), Long_Long_Integer (Frames), What & ": the frames");
      Check (Coder.Total_Frames = Frame_Count (Frames), What & ": the total");
   end Round_Trip;

   procedure Lossless (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Bytes : Natural;
      Depth : Positive;
   begin
      for Kind in Sound_Kind loop
         for Effort in Enc.Effort_Level loop
            for Bits in 4 .. 32 loop
               if Bits in 4 | 7 | 8 | 12 | 16 | 20 | 24 | 31 | 32 and then (Kind /= Coarse or else Bits >= 8) then
                  Round_Trip ((Codec => Audiolib.FLAC, Bits => Bits, Effort => Effort, Block_Frames => 1_152,
                               others => <>), Kind, 2_500, Bytes);
               end if;
               if Bits in 16 | 20 | 24 | 32 then
                  Round_Trip ((Codec => Audiolib.ALAC, Bits => Bits, Effort => Effort, Block_Frames => 1_024,
                               others => <>), Kind, 2_500, Bytes);
               end if;
            end loop;
         end loop;
         for Channels in 1 .. 8 loop
            Depth := (if Channels mod 2 = 0 then 24 else 16);
            Round_Trip ((Codec => Audiolib.FLAC, Bits => Depth, Channels => Channels, Block_Frames => 700,
                         others => <>), Kind, 1_500, Bytes);
            Round_Trip ((Codec => Audiolib.ALAC, Bits => Depth, Channels => Channels, Block_Frames => 700,
                         others => <>), Kind, 1_500, Bytes);
         end loop;
      end loop;
      --  Every rate that frame headers code in another way, and the smallest and largest blocks.
      for Rate of Positive_Array'(1, 8_000, 11_025, 12_345, 44_100, 48_000, 88_200, 96_000, 176_400, 192_000, 352_800,
                                  655_350, 705_600, 768_000)
      loop
         Round_Trip ((Codec => Audiolib.FLAC, Sample_Rate => Rate, others => <>), Tones, 100, Bytes);
      end loop;
      for Block of Positive_Array'(16, 17, 192, 256, 257, 576, 4_608, 16_384, 65_535) loop
         Round_Trip ((Codec => Audiolib.FLAC, Block_Frames => Block, others => <>), Tones, 2 * Block + 5, Bytes);
      end loop;
      for Block of Positive_Array'(1, 2, 9, 4_096) loop
         Round_Trip ((Codec => Audiolib.ALAC, Block_Frames => Block, others => <>), Tones, 2 * Block + 1, Bytes);
      end loop;
      --  Enough frames for numbers of three bytes.
      Round_Trip ((Codec => Audiolib.FLAC, Channels => 1, Block_Frames => 16, Effort => Enc.Fast, others => <>), Sparse,
                  40_000, Bytes);
   end Lossless;

   procedure Layouts (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Bytes : Natural;
   begin
      for Order in PL.Byte_Order loop
         for Kind in PL.Signed_Integer .. PL.Unsigned_Integer loop
            for Size in 1 .. 4 loop
               Round_Trip ((Codec => Audiolib.PCM, Channels => 3,
                            Layout => (Kind, 8 * Size, 8 * Size, Order), others => <>), Noise, 5_000, Bytes);
               Check_Equal (Long_Long_Integer (Bytes), Long_Long_Integer (5_000 * 3 * Size), "the bytes of PCM");
            end loop;
            Round_Trip ((Codec => Audiolib.PCM, Channels => 1, Layout => (Kind, 24, 20, Order), others => <>), Noise,
                        500, Bytes);
         end loop;
      end loop;
   end Layouts;

   --  Floating point and companded samples: what a decoder gives is given back.
   procedure Other_Samples (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure Again (Layout : PL.Layout; Data : Byte_Array) is
         Want    : constant Enc.Settings :=
           (Codec => Audiolib.PCM, Channels => 1, Layout => Layout, Block_Frames => 100, others => <>);
         Coder   : Enc.Encoder;
         Decoder : Audiolib.Decoders.Decoder;
         Sound   : Audiolib.Buffers.Buffer;
         Second  : Audiolib.Buffers.Buffer;
         Status  : Status_Code;
         First   : Natural := 0;

         procedure Receive (Packet : Byte_Array; Frames : Natural) is
            Result : Status_Code;
         begin
            Decoder.Decode (Packet, Second, Result);
            Check_Status (Result, Ok, "decoding again");
            for N in 0 .. Frames - 1 loop
               Check (Second.Normalised_Sample (1, N) = Sound.Normalised_Sample (1, First + N),
                      Layout.Kind'Image & Layout.Container_Bits'Image & ": sample" & Natural'Image (First + N));
            end loop;
            First := First + Frames;
         end Receive;
      begin
         Coder.Configure (Want, Status);
         Check_Status (Status, Ok, "the encoder");
         Prepare (Decoder, Coder, Want, "PCM");
         Decoder.Decode (Data, Sound, Status);
         Check_Status (Status, Ok, "the samples");
         Coder.Encode (Sound, Receive'Access, Status);
         Check_Status (Status, Ok, "encoding");
         Coder.Finish (Receive'Access, Status);
         Check_Equal (Long_Long_Integer (First), Long_Long_Integer (Sound.Frames), "the frames");
      end Again;

      Codes  : Byte_Array (0 .. 255);
      Floats : Byte_Array (0 .. 8 * 256 - 1) := [others => 0];
   begin
      for K in Codes'Range loop
         Codes (K) := Byte (K);
      end loop;
      Again ((PL.A_Law, 8, 8, PL.Little_Endian), Codes);
      Again ((PL.Mu_Law, 8, 8, PL.Little_Endian), Codes);
      for K in 0 .. Byte_Offset'(255) loop
         --  Numbers around 1.0 with random fractions.
         Floats (8 * K .. 8 * K + 7) :=
           [(if K mod 2 = 0 then 16#3F# else 16#BF#), 16#80# + Byte (K mod 100), Byte (K), Byte (255 - K),
            Byte (K * 7 mod 256), Byte (K * 13 mod 256), Byte (K), 1];
      end loop;
      for Order in PL.Byte_Order loop
         Again ((PL.IEEE_Float, 32, 32, Order), Floats);
         Again ((PL.IEEE_Float, 64, 64, Order), Floats);
      end loop;
   end Other_Samples;

   procedure Confirmed_Streams (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Wrong : Natural := 0;
   begin
      for Item of Cases loop
         declare
            Got : constant String := GNAT.SHA256.Digest (Stream (Item));
         begin
            if Got /= Item.Digest.all then
               Wrong := Wrong + 1;
               Check (False, Item.Name.all & " has the digest " & Got);
            end if;
         end;
      end loop;
      Check (Wrong = 0, "all streams are those that FFmpeg confirmed");
   end Confirmed_Streams;

   procedure Whole_File (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Sound  : Audiolib.Buffers.Buffer;
      Status : Status_Code;
   begin
      for Item of Cases loop
         if Item.Want.Codec = Audiolib.FLAC then
            --  Reading verifies the checksums of the frames and of the whole sound.
            Read_All (Stream (Item), 1_000, Sound, Status);
            Check_Status (Status, Ok, Item.Name.all);
            Check (Sound.Frames = Item.Frames, Item.Name.all & ": the frames");
            Check ((for all N in 0 .. Item.Frames - 1 =>
                      Sound.Integer_Sample (1, N) = Sample (Item.Kind, 1, N, Item.Want.Bits)),
                   Item.Name.all & ": the samples");
         end if;
      end loop;
   end Whole_File;

   --  Effort makes packets smaller, and tones become smaller than their samples.
   procedure Sizes (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Fast, Normal, Best : Natural;
      Plain : constant := 40_000 * 2 * 2;
      type Pair is array (1 .. 2) of Codec_Id;
   begin
      for Codec of Pair'(Audiolib.FLAC, Audiolib.ALAC) loop
         Round_Trip ((Codec => Codec, Effort => Enc.Fast, others => <>), Tones, 40_000, Fast);
         Round_Trip ((Codec => Codec, Effort => Enc.Normal, others => <>), Tones, 40_000, Normal);
         Round_Trip ((Codec => Codec, Effort => Enc.Best, others => <>), Tones, 40_000, Best);
         Check (Best <= Normal and then Normal <= Fast and then Normal < Plain * 7 / 10,
                Codec_Image (Codec) & " sizes" & Fast'Image & Normal'Image & Best'Image);
         --  Noise grows by no more than the headers.
         Round_Trip ((Codec => Codec, others => <>), Noise, 40_000, Normal);
         Check (Normal <= Plain + 10 * 32, Codec_Image (Codec) & " of noise:" & Normal'Image);
      end loop;
   end Sizes;

   procedure Refusals (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Coder  : Enc.Encoder;
      Sound  : Audiolib.Buffers.Buffer;
      Status : Status_Code;

      procedure Nothing (Packet : Byte_Array; Frames : Natural) is null;

      procedure Refused (Want : Enc.Settings; Expected : Status_Code; What : String) is
      begin
         Coder.Configure (Want, Status);
         Check_Status (Status, Expected, What);
         Check (Coder.Diagnostics.Count = 1, What & ": a diagnostic");
         Check (Coder.Setup'Length = 0 and then Coder.Packet_Frames = 0, What & ": nothing is configured");
      end Refused;
   begin
      Fill (Sound, Tones, 2, 16, 0, 10);
      Coder.Encode (Sound, Nothing'Access, Status);
      Check_Status (Status, Invalid_State, "encoding before Configure");
      Coder.Finish (Nothing'Access, Status);
      Check_Status (Status, Invalid_State, "finishing before Configure");
      Refused ((Codec => Audiolib.TTA, others => <>), Unsupported_Codec, "a codec without an encoder");
      Refused ((Channels => 0, others => <>), Invalid_Argument, "no channels");
      Refused ((Sample_Rate => 0, others => <>), Invalid_Argument, "no rate");
      Refused ((Codec => Audiolib.PCM, Layout => (PL.Signed_Integer, 12, 12, PL.Little_Endian), others => <>),
               Invalid_Argument, "an invalid layout");
      Refused ((Sample_Rate => 1_000_000, others => <>), Over_Limit, "a rate beyond the limit");
      Refused ((Channels => 9, others => <>), Over_Limit, "channels beyond the limit");
      Refused ((Bits => 3, others => <>), Unsupported_Feature, "FLAC of 3 bits");
      Refused ((Bits => 33, others => <>), Unsupported_Feature, "FLAC of 33 bits");
      Refused ((Block_Frames => 15, others => <>), Unsupported_Feature, "FLAC blocks of 15 frames");
      Refused ((Codec => Audiolib.ALAC, Bits => 8, others => <>), Unsupported_Feature, "ALAC of 8 bits");
      Coder.Configure ((others => <>), Status);
      Check_Status (Status, Ok, "the usual settings");
      Check (Audiolib.Capabilities.Feature_Support (Audiolib.Capabilities.Encoding) = Audiolib.Capabilities.Verified,
             "the capability table");
      Check ((for all C in Codec_Id =>
                Enc.Can_Encode (C) = ((Enc.Lossy (C) and then (Patented or else C = Audiolib.Vorbis))
                                      or else C in Audiolib.PCM | Audiolib.FLAC | Audiolib.ALAC)),
             "what can be encoded");
      for Wrong in 1 .. 3 loop
         case Wrong is
            when 1 => Fill (Sound, Tones, 1, 16, 0, 10);
            when 2 => Fill (Sound, Tones, 2, 24, 0, 10);
            when others => Sound.Prepare (2, 10, Desc.Float_Samples, 0, Status);
               Sound.Set_Frames (10);
         end case;
         Coder.Encode (Sound, Nothing'Access, Status);
         Check_Status (Status, Invalid_Argument, "sound of another form" & Wrong'Image);
      end loop;
      Coder.Finish (Nothing'Access, Status);
      Check_Status (Status, Ok, "a stream without sound");
      Coder.Encode (Sound, Nothing'Access, Status);
      Check_Status (Status, Invalid_State, "encoding after Finish");
   end Refusals;

   procedure Channel_Orders (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Desc;
      Unknown : constant Position_Array := Enc.Unknown_Positions;

      --  Encode channels of the given positions, and see which one comes back where.
      procedure Try
        (Codec : Codec_Id; Channels : Positive; Given, Expected : Position_Array; Status : Status_Code; What : String)
      is
         Want    : constant Enc.Settings :=
           (Codec => Codec, Channels => Channels, Positions => Given, others => <>);
         Coder   : Enc.Encoder;
         Decoder : Audiolib.Decoders.Decoder;
         Sound   : Audiolib.Buffers.Buffer;
         Result  : Status_Code;

         procedure Receive (Packet : Byte_Array; Frames : Natural) is
            Back : Audiolib.Buffers.Buffer;
         begin
            Decoder.Decode (Packet, Back, Result);
            Check_Status (Result, Ok, What & ": the packet");
            for C in 1 .. Channels loop
               for G in 1 .. Channels loop
                  if Expected (C) = Given (G) then
                     Check ((for all N in 0 .. Frames - 1 => Back.Integer_Sample (C, N) = Sample (Noise, G, N, 16)),
                            What & ": channel" & C'Image);
                  end if;
               end loop;
            end loop;
         end Receive;
      begin
         Coder.Configure (Want, Result);
         Check_Status (Result, Status, What);
         if Result = Ok then
            Prepare (Decoder, Coder, Want, What);
            Fill (Sound, Noise, Channels, 16, 0, 500);
            Coder.Encode (Sound, Receive'Access, Result);
            Coder.Finish (Receive'Access, Result);
            Check_Status (Result, Ok, What & ": the end");
         end if;
      end Try;

      Wave_Six  : constant Position_Array :=
        [Front_Left, Front_Right, Front_Center, Low_Frequency, Back_Left, Back_Right, others => Unassigned];
      Apple_Six : constant Position_Array :=
        [Front_Center, Front_Left, Front_Right, Back_Left, Back_Right, Low_Frequency, others => Unassigned];
      Sides     : constant Position_Array :=
        [Front_Left, Front_Right, Front_Center, Low_Frequency, Side_Left, Side_Right, others => Unassigned];
      Odd       : constant Position_Array := [Front_Right, Low_Frequency, Front_Left, others => Unassigned];
      Decoder   : Audiolib.Decoders.Decoder;
      Coder     : Enc.Encoder;
      Want      : Enc.Settings := (Channels => 3, Positions => Odd, others => <>);
      Status    : Status_Code;
   begin
      Try (Audiolib.ALAC, 6, Wave_Six, Apple_Six, Ok, "5.1 to ALAC");
      Try (Audiolib.FLAC, 6, Apple_Six, Wave_Six, Ok, "5.1 to FLAC");
      Try (Audiolib.ALAC, 6, Sides, [Front_Center, Front_Left, Front_Right, Side_Left, Side_Right, Low_Frequency,
                                     others => Unassigned], Ok, "5.1 with side channels to ALAC");
      Try (Audiolib.FLAC, 1, [Front_Center, others => Unassigned], [Front_Center, others => Unassigned], Ok, "mono");
      Try (Audiolib.FLAC, 3, Odd, [Front_Left, Front_Right, Low_Frequency, others => Unassigned], Ok,
           "loudspeakers that a mask names");
      Try (Audiolib.ALAC, 3, Odd, Unknown, Unsupported_Feature, "loudspeakers that ALAC has no order for");
      Try (Audiolib.FLAC, 2, [Low_Frequency_2, Front_Left, others => Unassigned], Unknown, Unsupported_Feature,
           "loudspeakers that no mask names");
      --  The mask comes back.
      Coder.Configure (Want, Status);
      Prepare (Decoder, Coder, Want, "a mask");
      Check (Decoder.Description.Positions
             = Position_Array'[Front_Left, Front_Right, Low_Frequency, others => Unassigned], "the mask");
      Want.Positions := Unknown;
      Coder.Configure (Want, Status);
      Prepare (Decoder, Coder, Want, "no mask");
      Check (not Decoder.Description.Channel_Mask_Known, "no mask without positions");
   end Channel_Orders;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Lossless'Access, "M25-01 FLAC and ALAC give back every sample");
      Register_Routine (T, Layouts'Access, "M25-01 PCM of every layout gives back every sample");
      Register_Routine (T, Other_Samples'Access, "M25-01 floating point and G.711 give back what was decoded");
      Register_Routine (T, Confirmed_Streams'Access, "M25-02 streams that FFmpeg confirmed match their digests");
      Register_Routine (T, Whole_File'Access, "M25-02 setup and packets are a FLAC file with a right checksum");
      Register_Routine (T, Sizes'Access, "M25-03 effort makes packets smaller, and noise hardly grows");
      Register_Routine (T, Refusals'Access, "M25-03 what cannot be encoded is refused");
      Register_Routine (T, Channel_Orders'Access, "M25-03 channels come in the order of the codec");
   end Register_Tests;

end Audiolib.Testing.Test_Encoders;
