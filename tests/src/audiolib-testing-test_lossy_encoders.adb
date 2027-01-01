with Ada.Containers.Indefinite_Vectors;
with Ada.Containers.Vectors;
with Ada.Numerics.Long_Elementary_Functions;
with Interfaces;
with Audiolib.Buffers;
with Audiolib.Decoders;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Encoders;
with Audiolib.Limits;
with Audiolib.Testing.Support;
with Audiolib_Fixtures.Encoded;

package body Audiolib.Testing.Test_Lossy_Encoders is

   use Ada.Numerics.Long_Elementary_Functions;
   use Audiolib.Testing.Support;
   use Audiolib_Fixtures.Encoded;
   use type Byte_Array;
   use type Audiolib.Descriptions.Speaker_Position;

   package Desc renames Audiolib.Descriptions;
   package Enc renames Audiolib.Encoders;

   package Packet_Lists is new Ada.Containers.Indefinite_Vectors (Positive, Byte_Array);
   use type Packet_Lists.Vector;

   overriding function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M26 lossy sound encoders"));

   type Codec_List is array (Positive range <>) of Codec_Id;
   Codecs : constant Codec_List := [Audiolib.AAC, Audiolib.Vorbis, Audiolib.Opus];

   type Sound_Kinds is array (Positive range <>) of Sound_Kind;
   type Rate_List is array (Positive range <>) of Positive;

   function Label (Want : Enc.Settings) return String is
     (Codec_Image (Want.Codec) & Want.Sample_Rate'Image & " Hz," & Want.Channels'Image & " channels,"
      & Want.Bit_Rate'Image & " bits a second, " & Want.Effort'Image);

   --  The frames of the stream for Frames of the sound.
   function Coded (Want : Enc.Settings; Frames : Natural) return Natural is
     (if Want.Codec = Audiolib.Opus then Natural
        ((Long_Long_Integer (Frames) * 48_000 + Long_Long_Integer (Want.Sample_Rate) - 1)
         / Long_Long_Integer (Want.Sample_Rate))
      else Frames);

   package Length_Lists is new Ada.Containers.Vectors (Natural, Natural);

   --  What Packet_Frames said about each packet of the latest stream.
   Lengths : Length_Lists.Vector;

   --  Encode Frames frames, in buffers of Part frames or of changing sizes.
   procedure Encode
     (Coder : in out Enc.Encoder; Want : Enc.Settings; Kind : Sound_Kind; Frames : Natural;
      Packets : out Packet_Lists.Vector; Told : out Natural; Part : Natural := 0)
   is
      Sound  : Audiolib.Buffers.Buffer;
      Status : Status_Code;
      Given  : Natural := 0;
      Size   : Positive := 1;

      procedure Receive (Packet : Byte_Array; Frames : Natural) is
      begin
         Packets.Append (Packet);
         Lengths.Append (Coder.Packet_Frames);
         Told := Told + Frames;
         Check (Frames <= Coder.Packet_Frames, Label (Want) & ": a packet stands for no more than its length");
      end Receive;
   begin
      Lengths.Clear;
      Packets.Clear;
      Told := 0;
      Coder.Configure (Want, Status);
      Check_Status (Status, Ok, Label (Want) & ": the encoder");
      while Given < Frames loop
         Size := Positive'Min ((if Part > 0 then Part else (Size * 7 + 13) mod 5_003 + 1), Frames - Given);
         Fill (Sound, Kind, Want.Channels, 16, Given, Size);
         Coder.Encode (Sound, Receive'Access, Status);
         Check_Status (Status, Ok, Label (Want) & ": encoding");
         Given := Given + Size;
      end loop;
      Coder.Finish (Receive'Access, Status);
      Check_Status (Status, Ok, Label (Want) & ": the end");
      Check (Coder.Total_Frames = Frame_Count (Frames), Label (Want) & ": the total");
      Check_Equal (Long_Long_Integer (Told),
                   Long_Long_Integer (if Frames = 0 then 0 else Coded (Want, Frames) + Coder.Lead_In),
                   Label (Want) & ": the frames of the packets");
   end Encode;

   type Quality_List is array (Channel_Index) of Long_Float;

   --  Encode and decode a sound. Quality becomes how many decibels each channel lies above what is wrong in it; Bytes
   --  are those of the packets. At another rate than the sound's nothing can be compared.
   procedure Round_Trip
     (Want : Enc.Settings; Kind : Sound_Kind; Frames : Natural; Quality : out Quality_List; Bytes : out Natural)
   is
      use type Audiolib.Descriptions.Position_Array;
      Coder   : Enc.Encoder;
      Decoder : Audiolib.Decoders.Decoder;
      Config  : Audiolib.Decoders.Configuration;
      Diags   : Audiolib.Diagnostics.Diagnostic_List;
      Back    : Audiolib.Buffers.Buffer;
      Packets : Packet_Lists.Vector;
      Status  : Status_Code;
      Told    : Natural;
      Seen    : Integer;
      Sound, Wrong : array (1 .. Want.Channels) of Long_Float := [others => 1.0E-9];
      Given   : array (1 .. Want.Channels) of Channel_Index := [for C in 1 .. Want.Channels => C];
      A, B    : Long_Float;
   begin
      Bytes := 0;
      Quality := [others => 0.0];
      Encode (Coder, Want, Kind, Frames, Packets, Told);
      Audiolib.Decoders.From_Container
        ((case Want.Codec is
             when Audiolib.AAC => "A_AAC", when Audiolib.Vorbis => "A_VORBIS", when others => "A_OPUS"),
         Coder.Setup, (if Want.Codec = Audiolib.Opus then 48_000 else Want.Sample_Rate), Want.Channels, 0, Config,
         Diags, Status);
      Check_Status (Status, Ok, Label (Want) & ": the setup");
      Decoder.Configure (Config, Status);
      Check_Status (Status, Ok, Label (Want) & ": the decoder");
      if Want.Positions /= Enc.Unknown_Positions then
         for C in Given'Range loop
            for G in 1 .. Want.Channels loop
               if Want.Positions (G) = Decoder.Description.Positions (C) then
                  Given (C) := G;
               end if;
            end loop;
         end loop;
      end if;
      Seen := -Coder.Lead_In;
      for Packet of Packets loop
         Bytes := Bytes + Packet'Length;
         Decoder.Decode (Packet, Back, Status);
         Check_Status (Status, Ok, Label (Want) & ": the packet at" & Seen'Image);
         Check_Equal (Long_Long_Integer (Lengths.First_Element), Long_Long_Integer (Back.Frames),
                      Label (Want) & ": the length of the packet at" & Seen'Image);
         Lengths.Delete_First;
         for N in 0 .. Back.Frames - 1 loop
            if Seen + N in 0 .. Coded (Want, Frames) - 1 and then Coded (Want, Frames) = Frames then
               for C in 1 .. Want.Channels loop
                  A := Long_Float (Sample (Kind, Given (C), Seen + N, 16)) / 32_768.0;
                  B := Back.Normalised_Sample (C, N);
                  Sound (C) := Sound (C) + A * A;
                  Wrong (C) := Wrong (C) + (A - B) ** 2;
               end loop;
            end if;
         end loop;
         Seen := Seen + Back.Frames;
      end loop;
      Check (Seen >= Coded (Want, Frames) or else Frames = 0, Label (Want) & ": all of the sound comes back");
      for C in Sound'Range loop
         Quality (C) := 10.0 * Log (Sound (C) / Wrong (C), 10.0);
      end loop;
   end Round_Trip;

   procedure Check_Quality (Want : Enc.Settings; Frames : Positive; Least : Long_Float) is
      Quality : Quality_List;
      Bytes   : Natural;
   begin
      Round_Trip (Want, Tones, Frames, Quality, Bytes);
      for C in 1 .. Want.Channels loop
         Check (Quality (C) >= Least,
                Label (Want) & ": channel" & C'Image & " has" & Integer (Quality (C))'Image & " dB");
      end loop;
   end Check_Quality;

   procedure Every_Form (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for Codec of Codecs when Enc.Can_Encode (Codec) loop
         for Channels in 1 .. 8 loop
            if Codec /= Audiolib.AAC or else Channels /= 7 then
               Check_Quality ((Codec => Codec, Channels => Channels, Bit_Rate => 96_000 * Channels, others => <>),
                              20_000, 12.0);
            end if;
         end loop;
         for Effort in Enc.Effort_Level loop
            Check_Quality ((Codec => Codec, Effort => Effort, others => <>), 20_000, 10.0);
         end loop;
         if Codec /= Audiolib.Opus then
            for Rate of Rate_List'(8_000, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 64_000, 88_200,
                                   96_000)
            loop
               Check_Quality ((Codec => Codec, Sample_Rate => Rate, others => <>), Rate / 2, 8.0);
            end loop;
         end if;
      end loop;
      Check_Quality ((Codec => Audiolib.Vorbis, Sample_Rate => 9_999, others => <>), 9_999, 8.0);
      Check_Quality ((Codec => Audiolib.Vorbis, Sample_Rate => 192_000, others => <>), 50_000, 8.0);
      --  High rates come close to the sound.
      if Patented then
         Check_Quality ((Codec => Audiolib.AAC, Bit_Rate => 320_000, others => <>), 40_000, 30.0);
      end if;
      Check_Quality ((Codec => Audiolib.Vorbis, Bit_Rate => 400_000, others => <>), 40_000, 30.0);
      if Patented then
         Check_Quality ((Codec => Audiolib.Opus, Bit_Rate => 400_000, others => <>), 40_000, 30.0);
      end if;
   end Every_Form;

   procedure Channel_Orders (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Desc;
      Backs : constant Position_Array :=
        [Front_Left, Front_Right, Front_Center, Low_Frequency, Back_Left, Back_Right, others => Unassigned];
      Odd   : constant Position_Array := [Low_Frequency, Low_Frequency_2, others => Unassigned];
      Seven : constant Position_Array :=
        [Front_Left, Front_Right, Front_Center, Low_Frequency, Back_Center, Side_Left, Side_Right,
         others => Unassigned];
      Eight : constant Position_Array :=
        [Front_Left, Front_Right, Front_Center, Low_Frequency, Back_Left, Back_Right, Side_Left, Side_Right,
         others => Unassigned];
      Three : constant Position_Array := [Front_Left, Front_Right, Low_Frequency, others => Unassigned];
      Coder  : Enc.Encoder;
      Status : Status_Code;
   begin
      if Patented then
         Check_Quality ((Codec => Audiolib.AAC, Channels => 3, Positions => Three, others => <>), 20_000, 6.0);
      end if;
      for Codec of Codecs when Enc.Can_Encode (Codec) loop
         Check_Quality ((Codec => Codec, Channels => 7, Positions => Seven, Bit_Rate => 700_000, others => <>), 20_000,
                        8.0);
         Check_Quality ((Codec => Codec, Channels => 8, Positions => Eight, Bit_Rate => 800_000, others => <>), 20_000,
                        8.0);
         Check_Quality ((Codec => Codec, Channels => 6, Positions => Backs, Bit_Rate => 600_000, others => <>), 20_000,
                        8.0);
         Coder.Configure ((Codec => Codec, Channels => 2, Positions => Odd, others => <>), Status);
         Check_Status (Status, Unsupported_Feature, Codec_Image (Codec) & ": loudspeakers without an order");
      end loop;
   end Channel_Orders;

   --  The sound at another rate than 48 kHz is converted: a tone keeps its pitch, loudness and time.
   procedure Converted_Rates (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure Try (Rate : Positive) is
         Want    : constant Enc.Settings :=
           (Codec => Audiolib.Opus, Sample_Rate => Rate, Channels => 1, Bit_Rate => 128_000, others => <>);
         Turn    : constant Long_Float := 2.0 * Ada.Numerics.Pi * 997.0;
         Coder   : Enc.Encoder;
         Decoder : Audiolib.Decoders.Decoder;
         Config  : Audiolib.Decoders.Configuration;
         Diags   : Audiolib.Diagnostics.Diagnostic_List;
         Sound, Back : Audiolib.Buffers.Buffer;
         Data    : Audiolib.Buffers.Float_Samples (0 .. Rate - 1);
         Status  : Status_Code;
         Seen    : Integer := 0;
         Total, Wrong : Long_Float := 0.0;

         procedure Receive (Packet : Byte_Array; Frames : Natural) is
            Result : Status_Code;
            A      : Long_Float;
         begin
            Decoder.Decode (Packet, Back, Result);
            Check_Status (Result, Ok, Label (Want) & ": a packet");
            for N in 0 .. Frames - 1 loop
               --  Leave out the ends, where the tone breaks off.
               if Seen + N in 2_000 .. 46_000 then
                  A := 0.25 * Sin (Turn * Long_Float (Seen + N) / 48_000.0);
                  Total := Total + A * A;
                  Wrong := Wrong + (A - Back.Normalised_Sample (1, N)) ** 2;
               end if;
            end loop;
            Seen := Seen + Frames;
         end Receive;
      begin
         Coder.Configure (Want, Status);
         Check_Status (Status, Ok, Label (Want));
         Seen := -Coder.Lead_In;
         Audiolib.Decoders.From_Container ("A_OPUS", Coder.Setup, 48_000, 1, 0, Config, Diags, Status);
         Decoder.Configure (Config, Status);
         Check_Status (Status, Ok, Label (Want) & ": the decoder");
         for N in Data'Range loop
            Data (N) := 0.25 * Sin (Turn * Long_Float (N) / Long_Float (Rate));
         end loop;
         Sound.Prepare (1, Rate, Desc.Float_Samples, 0, Status);
         Sound.Put (1, 0, Data);
         Sound.Set_Frames (Rate);
         Coder.Encode (Sound, Receive'Access, Status);
         Check_Status (Status, Ok, Label (Want) & ": encoding");
         Coder.Finish (Receive'Access, Status);
         Check_Equal (Long_Long_Integer (Seen), 48_000, Label (Want) & ": a second is a second");
         Check (Total > 1_000.0 * Wrong, Label (Want) & ": the tone comes back, wrong by"
                & Long_Float'Image (Wrong / Total));
      end Try;
   begin
      for Rate of Rate_List'(8_000, 11_025, 12_345, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000, 88_200, 96_000,
                             192_000)
      loop
         Try (Rate);
      end loop;
   end Converted_Rates;

   procedure Rates (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Length  : constant := 8 * 48_000;
      Quality : Quality_List;
      Bytes   : Natural;
      Real    : Long_Float;
      Before  : Long_Float;
   begin
      for Codec of Codecs when Enc.Can_Encode (Codec) loop
         Before := 0.0;
         for Rate of Rate_List'(48_000, 96_000, 160_000, 256_000) loop
            Round_Trip ((Codec => Codec, Bit_Rate => Rate, others => <>), Tones, Length, Quality, Bytes);
            Real := Long_Float (Bytes) * 8.0 * 48_000.0 / Long_Float (Length);
            Check (abs (Real / Long_Float (Rate) - 1.0) < 0.05,
                   Codec_Image (Codec) & " at" & Rate'Image & " has" & Integer (Real)'Image & " bits a second");
            Check (Quality (1) > Before, Codec_Image (Codec) & " at" & Rate'Image & ": more bits are better");
            Before := Quality (1);
         end loop;
         --  Silence takes next to nothing.
         Round_Trip ((Codec => Codec, others => <>), Silence, 48_000, Quality, Bytes);
         Check (Bytes < 1_000, Codec_Image (Codec) & ": silence takes" & Bytes'Image & " bytes");
      end loop;
   end Rates;

   procedure Buffers_Do_Not_Matter (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Coder       : Enc.Encoder;
      Told        : Natural;
      First, Next : Packet_Lists.Vector;
   begin
      for Codec of Codecs when Enc.Can_Encode (Codec) loop
         for Rate of Rate_List'(44_100, 48_000) loop
            Encode (Coder, (Codec => Codec, Sample_Rate => Rate, others => <>), Tones, 30_000, First, Told);
            for Part of Rate_List'(1_024, 30_000, 77) loop
               Encode (Coder, (Codec => Codec, Sample_Rate => Rate, others => <>), Tones, 30_000, Next, Told, Part);
               Check (Next = First, Codec_Image (Codec) & ": buffers of" & Part'Image & " frames change the stream");
            end loop;
         end loop;
      end loop;
   end Buffers_Do_Not_Matter;

   procedure Odd_Sound (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Quality : Quality_List;
      Bytes   : Natural;
   begin
      for Codec of Codecs when Enc.Can_Encode (Codec) loop
         for Frames of Rate_List'(1, 2, 119, 120, 121, 839, 840, 841, 960, 1_023, 1_024, 1_025, 2_048, 2_049) loop
            Round_Trip ((Codec => Codec, others => <>), Tones, Frames, Quality, Bytes);
         end loop;
         Round_Trip ((Codec => Codec, others => <>), Tones, 0, Quality, Bytes);
         Check (Bytes = 0, Codec_Image (Codec) & ": no packets without sound");
         for Kind of Sound_Kinds'(Noise, Extremes, Sparse, Coarse) loop
            for Rate of Rate_List'(24_000, 128_000, 500_000) loop
               Round_Trip ((Codec => Codec, Bit_Rate => Rate, others => <>), Kind, 20_000, Quality, Bytes);
            end loop;
            Round_Trip ((Codec => Codec, Channels => 6, Sample_Rate => 44_100, others => <>), Kind, 10_000, Quality,
                        Bytes);
         end loop;
      end loop;
      --  Numbers far beyond full scale, and what is no number, do not stop an encoder.
      for Codec of Codecs when Enc.Can_Encode (Codec) loop
         declare
            Coder   : Enc.Encoder;
            Sound   : Audiolib.Buffers.Buffer;
            Status  : Status_Code;
            Packets : Natural := 0;
            --  Written as bits: what is no number may not be assigned as one.
            Bits    : array (0 .. 4_999) of Interfaces.Unsigned_64;
            Values  : Audiolib.Buffers.Float_Samples (0 .. 4_999) with Import, Address => Bits'Address;

            procedure Receive (Packet : Byte_Array; Frames : Natural) is
               pragma Unreferenced (Frames);
            begin
               Check (Packet'Length > 0, "a packet has bytes");
               Packets := Packets + 1;
            end Receive;
         begin
            for K in Values'Range loop
               Bits (K) :=
                 (case K mod 7 is
                     when 0 => 16#7FF0_0000_0000_0000#,       --  infinite
                     when 1 => 16#FFF8_0000_0000_0000#,       --  not a number
                     when 2 => 16#FFEF_FFFF_FFFF_FFFF#,       --  the least there is
                     when 3 => 16#0000_0000_0000_0001#,       --  the smallest above 0
                     when 4 => 16#46FF_FFFF_FFFF_FFFF#,
                     when 5 => 16#C340_0000_0000_0000#,
                     when others => 0);
            end loop;
            Coder.Configure ((Codec => Codec, others => <>), Status);
            Check_Status (Status, Ok, Codec_Image (Codec) & ": the encoder");
            Sound.Prepare (2, Values'Length, Audiolib.Descriptions.Float_Samples, 0, Status);
            Check_Status (Status, Ok, "a buffer");
            Sound.Put (1, 0, Values);
            Sound.Put (2, 0, Values);
            Sound.Set_Frames (Values'Length);
            Coder.Encode (Sound, Receive'Access, Status);
            Check_Status (Status, Ok, Codec_Image (Codec) & ": impossible samples");
            Coder.Finish (Receive'Access, Status);
            Check (Status = Ok and then Packets > 0, Codec_Image (Codec) & ": the end of impossible samples");
         end;
      end loop;
   end Odd_Sound;

   procedure Refusals (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Coder  : Enc.Encoder;
      Status : Status_Code;

      procedure Refused (Want : Enc.Settings; Expected : Status_Code; What : String) is
      begin
         Coder.Configure (Want, Status);
         Check_Status (Status, Expected, What);
         Check (Coder.Diagnostics.Count = 1, What & ": a diagnostic");
      end Refused;
   begin
      if Patented then
         Refused ((Codec => Audiolib.AAC, Channels => 7, others => <>), Unsupported_Feature, "AAC of 7 channels");
      end if;
      if Patented then
         Refused ((Codec => Audiolib.AAC, Sample_Rate => 12_345, others => <>), Unsupported_Feature,
                  "AAC of an odd rate");
      end if;
      if Patented then
         Refused ((Codec => Audiolib.AAC, Block_Frames => 960, others => <>), Unsupported_Feature, "AAC of 960 frames");
      end if;
      Refused ((Codec => Audiolib.Vorbis, Sample_Rate => 7_999, others => <>), Unsupported_Feature, "a low rate");
      Refused ((Codec => Audiolib.Vorbis, Block_Frames => 2_048, others => <>), Unsupported_Feature, "Vorbis blocks");
      if Patented then
         Refused ((Codec => Audiolib.Opus, Sample_Rate => 200_000, others => <>), Unsupported_Feature, "a high rate");
      end if;
      if Patented then
         Refused ((Codec => Audiolib.Opus, Block_Frames => 480, others => <>), Unsupported_Feature, "Opus of 10 ms");
      end if;
      for Codec of Codecs when Enc.Can_Encode (Codec) loop
         declare
            Bounds : Audiolib.Limits.Limits := Audiolib.Limits.Default;
         begin
            Check (Enc.Can_Encode (Codec) and then Enc.Lossy (Codec), Codec_Image (Codec) & " can be encoded");
            Bounds.Max_Channels := 1;
            Coder.Configure ((Codec => Codec, others => <>), Status, Bounds);
            Check_Status (Status, Over_Limit, Codec_Image (Codec) & ": channels beyond the limit");
         end;
      end loop;
   end Refusals;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Every_Form'Access, "M26-01 AAC, Vorbis and Opus come back at every rate and layout");
      Register_Routine (T, Channel_Orders'Access, "M26-01 channels are put into the order of the codec");
      if Patented then
         Register_Routine (T, Converted_Rates'Access, "M26-01 Opus converts sound of other rates");
      end if;
      Register_Routine (T, Rates'Access, "M26-02 the bit rate is kept, and more bits are better");
      Register_Routine (T, Buffers_Do_Not_Matter'Access, "M26-02 the size of the buffers does not change the stream");
      Register_Routine (T, Odd_Sound'Access, "M26-03 short, loud and strange sound");
      Register_Routine (T, Refusals'Access, "M26-03 what cannot be encoded is refused");
   end Register_Tests;

end Audiolib.Testing.Test_Lossy_Encoders;
