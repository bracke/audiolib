with Ada.Streams;
with Audiolib.Descriptions;
with Audiolib.PCM_Layouts;

package body Audiolib_Fixtures.Encoded is

   use Interfaces;
   use Audiolib;
   use type Ada.Streams.Stream_Element_Offset;

   --  A number that looks random, of 32 bits.
   function Hash (Seed : Unsigned_64) return Unsigned_64 is
      V : Unsigned_64 := Seed * 16#9E37_79B9_7F4A_7C15#;
   begin
      V := (V xor Shift_Right (V, 30)) * 16#BF58_476D_1CE4_E5B9#;
      V := (V xor Shift_Right (V, 27)) * 16#94D0_49BB_1331_11EB#;
      return Shift_Right (V, 32);
   end Hash;

   --  A wave of Period frames between -2 ** 30 and 2 ** 30, made of parabolas.
   function Wave (Frame, Period : Natural) return Integer_64 is
      Place : constant Integer_64 := Integer_64 (Frame mod Period) * 65_536 / Integer_64 (Period);
      Half  : constant Integer_64 := Place mod 32_768;
      Arch  : constant Integer_64 := 4 * Half * (32_768 - Half);
   begin
      return (if Place < 32_768 then Arch else -Arch);
   end Wave;

   function Sample (Kind : Sound_Kind; Channel : Positive; Frame : Natural; Bits : Positive) return Integer_32 is
      Most  : constant Integer_64 := 2 ** (Bits - 1) - 1;
      Seed  : constant Unsigned_64 := Unsigned_64 (Channel) * 2 ** 40 + Unsigned_64 (Frame);
      Group : constant Positive := (Channel + 1) / 2;
      Value : Integer_64;
   begin
      case Kind is
         when Tones | Coarse =>
            Value := (Wave (Frame, 101 * Group + 7) / 2 + Wave (Frame, 37) / 8 * Integer_64 (Channel mod 2 + 1)
                      + Wave (Frame + 11 * Channel, 1_009) / 8 + Integer_64 (Hash (Seed) / 2 ** 8) - 2 ** 23) / 2;
            Value := Value / 2 ** (32 - Bits);
            if Kind = Coarse then
               Value := Value / 16 * 16;
            end if;
         when Noise =>
            Value := Integer_64 (Hash (Seed) / 2 ** (32 - Bits)) - Most - 1;
         when Silence =>
            Value := 0;
         when Extremes =>
            Value := (if Hash (Seed / 13) mod 2 = 0 then Most else -Most - 1);
         when Sparse =>
            Value := (if Hash (Seed) mod 97 = 0 then Integer_64 (Hash (Seed + 1) mod 7) - 3 else 0);
      end case;
      return Integer_32 (Value);
   end Sample;

   procedure Fill
     (Into : in out Audiolib.Buffers.Buffer; Kind : Sound_Kind; Channels, Bits : Positive; First : Natural;
      Frames : Positive)
   is
      Status : Status_Code;
      Data   : Audiolib.Buffers.Integer_Samples (0 .. Frames - 1);
   begin
      Into.Prepare (Channels, Frames, Audiolib.Descriptions.Integer_Samples, Bits, Status);
      if Status /= Ok then
         raise Program_Error with "no room for the sound";
      end if;
      for C in 1 .. Channels loop
         for N in Data'Range loop
            Data (N) := Sample (Kind, C, First + N, Bits);
         end loop;
         Into.Put (C, 0, Data);
      end loop;
      Into.Set_Frames (Frames);
   end Fill;

   function Stream (Item : Case_Info) return Byte_Array is
      type Bytes_Access is access Byte_Array;
      Coder  : Audiolib.Encoders.Encoder;
      Sound  : Audiolib.Buffers.Buffer;
      Status : Status_Code;
      Bits   : constant Positive :=
        (if Item.Want.Codec = Audiolib.PCM then Audiolib.PCM_Layouts.Decoded_Bits (Item.Want.Layout)
         else Item.Want.Bits);
      Result : constant Bytes_Access :=
        new Byte_Array (1 .. Ada.Streams.Stream_Element_Offset (Item.Frames * Item.Want.Channels * 5 + 65_536));
      Last   : Ada.Streams.Stream_Element_Offset := 0;

      procedure Add (Data : Byte_Array) is
      begin
         Result (Last + 1 .. Last + Data'Length) := Data;
         Last := Last + Data'Length;
      end Add;

      procedure Receive (Packet : Byte_Array; Frames : Positive) is
         pragma Unreferenced (Frames);
      begin
         Add (Packet);
      end Receive;
   begin
      Coder.Configure (Item.Want, Status);
      if Status /= Ok then
         raise Program_Error with "a stream that cannot be encoded: " & Item.Name.all;
      end if;
      Last := Coder.Setup'Length;
      Fill (Sound, Item.Kind, Item.Want.Channels, Bits, 0, Item.Frames);
      Coder.Encode (Sound, Receive'Access, Status);
      if Status = Ok then
         Coder.Finish (Receive'Access, Status);
      end if;
      if Status /= Ok then
         raise Program_Error with "a stream that cannot be encoded: " & Item.Name.all;
      end if;
      --  The setup is complete only now; its length has not changed.
      Result (1 .. Coder.Setup'Length) := Coder.Setup;
      return Result (1 .. Last);
   end Stream;

   function T (Item : String) return Text is (new String'(Item));

   function Cases return Case_Array is
      use Audiolib.Encoders;
      use Audiolib.PCM_Layouts;
   begin
      return
        [(T ("flac_16_stereo"), Tones, 20_000, (Codec => Audiolib.FLAC, Effort => Fast, others => <>),
          T ("557a39a95eb4acf4c41c50e611f5adadc17b37a941ea6eca9c2b04d4204e601e")),
         (T ("flac_24_six"), Tones, 9_000,
          (Codec => Audiolib.FLAC, Channels => 6, Bits => 24, Effort => Fast, others => <>),
          T ("c2760d897883a6b48e1e35eb0ce6abda3275e91a9baef022aa6b1951a5ad09b4")),
         (T ("flac_8_mono"), Coarse, 5_000,
          (Codec => Audiolib.FLAC, Channels => 1, Bits => 8, Sample_Rate => 11_025, Block_Frames => 1_000,
           Effort => Fast, others => <>),
          T ("e191033ee057dd2b4ea3b37e4975ea46661e6d16e4f64a8256c6b22ba8a4eff0")),
         (T ("flac_32_stereo"), Noise, 5_000,
          (Codec => Audiolib.FLAC, Bits => 32, Sample_Rate => 96_000, Effort => Fast, others => <>),
          T ("fd97a4cbefdbc3dd989e9923350cfc661c0b1c6310b32178f788584134922392")),
         (T ("alac_16_stereo"), Tones, 20_000, (Codec => Audiolib.ALAC, others => <>),
          T ("359187be9323ee12aa3446357577c2d4cc632808401e40fe5a7f85c69cc0f867")),
         (T ("alac_16_extremes"), Extremes, 5_000, (Codec => Audiolib.ALAC, others => <>),
          T ("9955bcb459f329494e6aeb2fd07e9617cb31f2c444247f7b50f8943115497db0")),
         (T ("alac_16_sparse"), Sparse, 9_000, (Codec => Audiolib.ALAC, others => <>),
          T ("8a1f217005c5e1ce5f7f04a53be82ff84f5632b595e6720b6f5e5c8dfc79f928")),
         (T ("alac_20_mono"), Tones, 5_000,
          (Codec => Audiolib.ALAC, Channels => 1, Bits => 20, others => <>),
          T ("fcd5676467ee4c36504885f46fbf8f0647cb9d8ba9f99afe6331311b2144c95b")),
         (T ("alac_24_six"), Tones, 9_000,
          (Codec => Audiolib.ALAC, Channels => 6, Bits => 24, others => <>),
          T ("313ad752b464aa139ee63f768ce56bbf76833a830526563c511456d2ed7b995e")),
         (T ("alac_32_stereo"), Tones, 5_000, (Codec => Audiolib.ALAC, Bits => 32, others => <>),
          T ("41a540c921f5bc3eab502ee49e13b24d8bfb3671a8ce622aae93077cd76cb8ce")),
         (T ("pcm_a_law"), Tones, 5_000,
          (Codec => Audiolib.PCM, Channels => 1, Sample_Rate => 8_000, Layout => (A_Law, 8, 8, Little_Endian),
           others => <>),
          T ("7bb2b4239dde93ef2d99e81c1988319af43c4b1f32861f4cd5751bb95c9da30c")),
         (T ("pcm_mu_law"), Tones, 5_000,
          (Codec => Audiolib.PCM, Channels => 1, Sample_Rate => 8_000, Layout => (Mu_Law, 8, 8, Little_Endian),
           others => <>),
          T ("6818b5326d6928160009c92ab9daefb095bc93d737483ae6b4232007618435db")),
         (T ("pcm_24_big"), Tones, 5_000,
          (Codec => Audiolib.PCM, Layout => (Signed_Integer, 24, 24, Big_Endian), others => <>),
          T ("93b54cbdbd608ba783eb230b3d351544ed6739a8ed03388c4bf83f4b007b818a"))];
   end Cases;

end Audiolib_Fixtures.Encoded;
