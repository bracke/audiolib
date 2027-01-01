with Ada.Command_Line;
with Ada.Directories;
with Ada.Exceptions;
with Ada.Real_Time;
with Ada.Strings.Unbounded;
with Ada.Streams;
with Ada.Text_IO;
with Interfaces;
with Audiolib;
with Audiolib.Buffers;
with Audiolib.Decoders;
with Audiolib.Diagnostics;
with Audiolib.Fixture_Codes;
with Audiolib.Fixture_Express_Codes;
with Audiolib.Limits;
with Audiolib_Fixtures.ADPCM;
with Audiolib_Fixtures.DTS;
with Audiolib_Fixtures.DTS_Express;
with Audiolib_Fixtures.ALAC;
with Audiolib_Fixtures.Catalogue;
with Audiolib_Fixtures.FLAC;
with Audiolib_Fixtures.Lossless;
with Audiolib_Fixtures.MLP;
with Audiolib_Fixtures.Vorbis;
with Audiolib_Fixtures.WMA;
with Audiolib_Tool_Support;

--  Deterministic mutation fuzzing of every catalogue fixture through the reader (read, seek, read) and of
--  PCM, FLAC, Vorbis, Opus, AAC, AC-3, DTS, TrueHD, ALAC, ADPCM, TTA, WavPack, Speex, AMR, Flash and WMA packets (and
--  most configurations) through the packet decoder under small limits; with --corpus DIR (or --flac DIR), the
--  .flac, .ogg,
--  .oga, .opus, .aac, .ac3, .eac3, .dts, .dtshd, .thd, .mlp, .mp3, .mp2, .wv, .tta, .spx, .amr and .awb files of
--  DIR and its subdirectories up to 512 KiB (the FLAC testbench, fetched by fetch_vectors; the oracle streams) are
--  seeds too.
--  A run fails when any input raises an exception or takes longer than the per-input time bound; the failing
--  input is written to tests/fixtures/generated/ for reproduction.
--
--     alr --chdir=tools exec -- ./bin/fuzz_audio [--iterations N] [--seed S] [--corpus DIR]
--
--  Mutations: bit flips, byte overwrites with boundary values, truncation, insertion, deletion, chunk
--  duplication and size-field corruption (32-bit words set to 0, 1, 2**31 and 2**32 - 1).
procedure Fuzz_Audio is
   use Interfaces;
   use type Ada.Streams.Stream_Element_Offset;
   use type Ada.Streams.Stream_Element;
   use type Ada.Streams.Stream_Element_Array;
   use type Ada.Real_Time.Time_Span;
   use type Ada.Real_Time.Time;
   use type Audiolib.Byte_Count;
   subtype Byte_Array is Audiolib_Fixtures.Byte_Array;
   subtype Byte is Audiolib_Fixtures.Byte;

   Iterations : Natural := 200;
   Seed       : Unsigned_64 := 16#5EED#;
   Bound      : constant Ada.Real_Time.Time_Span := Ada.Real_Time.Seconds (5);

   --  How often a slow input is timed.
   Attempts : constant := 3;
   Failures   : Natural := 0;
   Runs       : Natural := 0;
   Decoded    : Long_Long_Integer := 0;

   --  Small limits, so that limit paths are exercised too.
   Fuzz_Limits : constant Audiolib.Limits.Limits :=
     (Audiolib.Limits.Default with delta Max_Input_Bytes => 2 ** 24, Max_Block_Frames => 8_192,
                                         Max_Packet_Bytes => 2 ** 20, Max_Metadata_Bytes => 2 ** 16,
                                         Max_Tags => 32, Max_Tag_Bytes => 256, Max_Setup_Bytes => 2 ** 16,
                                         Max_Decoder_Memory => 2 ** 24);
   WMA_Formats : constant Audiolib_Fixtures.WMA.Packet_Lists.Vector := Audiolib_Fixtures.WMA.Known_Formats;

   function Next return Unsigned_64 is
   begin
      --  SplitMix64.
      Seed := Seed + 16#9E37_79B9_7F4A_7C15#;
      declare
         Z : Unsigned_64 := Seed;
      begin
         Z := (Z xor Shift_Right (Z, 30)) * 16#BF58_476D_1CE4_E5B9#;
         Z := (Z xor Shift_Right (Z, 27)) * 16#94D0_49BB_1331_11EB#;
         return Z xor Shift_Right (Z, 31);
      end;
   end Next;

   function Below (Limit : Positive) return Natural is (Natural (Next mod Unsigned_64 (Limit)));

   function Mutate (Data : Byte_Array) return Byte_Array is
      Length : constant Natural := Data'Length;
      At_Pos : constant Ada.Streams.Stream_Element_Offset :=
        Data'First + Ada.Streams.Stream_Element_Offset (if Length = 0 then 0 else Below (Length));
   begin
      if Length = 0 then
         --  An earlier truncation left nothing: grow one byte.
         return [1 => Byte (Below (256))];
      end if;
      case Below (7) is
         when 0 =>
            declare
               Result : Byte_Array := Data;
            begin
               for Flip in 1 .. 1 + Below (8) loop
                  declare
                     I : constant Ada.Streams.Stream_Element_Offset :=
                       Data'First + Ada.Streams.Stream_Element_Offset (Below (Length));
                  begin
                     Result (I) := Result (I) xor Byte (2 ** Below (8));
                  end;
               end loop;
               return Result;
            end;
         when 1 =>
            declare
               Result : Byte_Array := Data;
               Values : constant array (0 .. 5) of Byte := [0, 1, 16#7F#, 16#80#, 16#FE#, 16#FF#];
            begin
               Result (At_Pos) := Values (Below (6));
               return Result;
            end;
         when 2 =>
            return Data (Data'First .. At_Pos - 1);
         when 3 =>
            return Data (Data'First .. At_Pos) & Byte (Below (256)) & Data (At_Pos + 1 .. Data'Last);
         when 4 =>
            return Data (Data'First .. At_Pos - 1) & Data (At_Pos + 1 .. Data'Last);
         when 5 =>
            declare
               Span : constant Ada.Streams.Stream_Element_Offset :=
                 Ada.Streams.Stream_Element_Offset'Min (Data'Last - At_Pos + 1,
                                                        Ada.Streams.Stream_Element_Offset (1 + Below (64)));
            begin
               return Data (Data'First .. At_Pos + Span - 1) & Data (At_Pos .. Data'Last);
            end;
         when others =>
            declare
               Result : Byte_Array := Data;
               Words  : constant array (0 .. 3) of Unsigned_32 := [0, 1, 2 ** 31, Unsigned_32'Last];
               W      : constant Unsigned_32 := Words (Below (4));
            begin
               if At_Pos + 3 <= Data'Last then
                  for K in 0 .. 3 loop
                     Result (At_Pos + Ada.Streams.Stream_Element_Offset (K)) :=
                       Byte (Shift_Right (W, 8 * (3 - K)) and 16#FF#);
                  end loop;
               end if;
               return Result;
            end;
      end case;
   end Mutate;

   --  A frame of DTS Express without a checksum, which describes its stream.
   Express_Frame : constant Byte_Array := Audiolib_Fixtures.DTS_Express.Random_Stream
     ((Centre => True, Surround => True, Low => True, Checked => False, others => <>), 1, 1,
      Audiolib.Fixture_Express_Codes.Express_Code'Access);

   --  A TrueHD unit of two substreams without checksums, which describes its stream.
   MLP_Unit : constant Byte_Array := Audiolib_Fixtures.MLP.Stream
     ((Map => 16#0F#, Channels => 6, Substreams => 2, Checked => False, others => <>), 1, 1);

   procedure Save (Name : String; Data : Byte_Array) is
      Dir : constant String := Audiolib_Tool_Support.Root & "/tests/fixtures/generated";
   begin
      Ada.Directories.Create_Path (Dir);
      Audiolib_Tool_Support.Write_Bytes (Dir & "/" & Name, Data);
      Ada.Text_IO.Put_Line ("  input saved as tests/fixtures/generated/" & Name);
   end Save;

   --  The FLAC configuration packets are decoded against: a 16-bit stereo STREAMINFO.
   FLAC_Private : constant Byte_Array :=
     Byte_Array'([16#66#, 16#4C#, 16#61#, 16#43#]) & Audiolib_Fixtures.FLAC.Metadata_Of ((others => <>));

   --  The Vorbis configuration packets are decoded against: a 3-channel stream with two submaps.
   Vorbis_Spec    : constant Audiolib_Fixtures.Vorbis.Stream_Spec :=
     (Channels => 3, Residue => 2, Coupling => True, Submaps => 2, others => <>);
   Vorbis_Private : constant Byte_Array := Audiolib_Fixtures.Vorbis.Codec_Private (Vorbis_Spec);

   --  The Opus configurations packets are decoded against (RFC 7845 section 5.1): a stereo family 0 head
   --  and a 5.1 family 1 head of four streams, two of them coupled.
   Opus_Stereo   : constant Byte_Array :=
     [16#4F#, 16#70#, 16#75#, 16#73#, 16#48#, 16#65#, 16#61#, 16#64#, 1, 2, 16#38#, 1, 16#80#, 16#BB#, 0, 0,
      0, 0, 0];
   Opus_Surround : constant Byte_Array :=
     [16#4F#, 16#70#, 16#75#, 16#73#, 16#48#, 16#65#, 16#61#, 16#64#, 1, 6, 16#38#, 1, 16#80#, 16#BB#, 0, 0,
      0, 0, 1, 4, 2, 0, 4, 1, 2, 3, 5];

   --  The mark at the start of a Speex header.
   Speex_Mark : constant Byte_Array := [16#53#, 16#70#, 16#65#, 16#65#, 16#78#, 16#20#, 16#20#, 16#20#];

   --  A WavPack packet of the public samples, when they are there: its head makes the input reach the entropy code.
   WavPack_Sample : constant String :=
     Audiolib_Tool_Support.Root & "/tests/fixtures/external/lossless-samples/wavpack/lossless/16bit-partial.wv";
   WavPack_Packet : constant Byte_Array :=
     (if Ada.Directories.Exists (WavPack_Sample)
      then Audiolib_Fixtures.Lossless.Matroska_WavPack (Audiolib_Tool_Support.Read_Bytes (WavPack_Sample), 0)
      else [1 .. 0 => 0]);

   --  Decode Input as packets of every PCM identifier, as a FLAC frame, as Vorbis and Opus audio packets;
   --  and as the Vorbis setup header and the OpusHead of a configuration.
   procedure Exercise_Packets (Input : Byte_Array) is
      use type Audiolib.Status_Code;
      type Text_Access is access constant String;
      Identifiers : constant array (1 .. 6) of Text_Access :=
        [new String'("A_PCM/INT/LIT"), new String'("A_PCM/INT/BIG"), new String'("A_PCM/FLOAT/IEEE"),
         new String'("lpcm"), new String'("ipcm"), new String'("A_MS/ACM")];
      AC3_Identifiers : constant array (1 .. 2) of Text_Access := [new String'("ac-3"), new String'("ec-3")];
      Config : Audiolib.Decoders.Configuration;
      Diags  : Audiolib.Diagnostics.Diagnostic_List;
      Dec    : Audiolib.Decoders.Decoder;
      Buffer : Audiolib.Buffers.Buffer;
      S      : Audiolib.Status_Code;
      type Bytes_Access is access constant Byte_Array;
      Opus_Heads : constant array (1 .. 2) of Bytes_Access :=
        [new Byte_Array'(Opus_Stereo), new Byte_Array'(Opus_Surround)];
   begin
      for Id of Identifiers loop
         Audiolib.Decoders.From_Container
           (Id.all, Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min (Input'Length, 40) - 1),
            48_000, 1 + Natural (Input'Length mod 3), 8 * (1 + Natural (Input'Length mod 4)), Config, Diags, S);
         if S = Audiolib.Ok then
            Dec.Configure (Config, S, Fuzz_Limits);
            if S = Audiolib.Ok then
               Dec.Decode (Input, Buffer, S);
            end if;
         end if;
      end loop;
      Audiolib.Decoders.From_Container ("A_FLAC", FLAC_Private, 0, 0, 0, Config, Diags, S);
      if S = Audiolib.Ok then
         Dec.Configure (Config, S, Fuzz_Limits);
         if S = Audiolib.Ok then
            Dec.Decode (Input, Buffer, S);
            Dec.Decode (Input (Input'First .. Input'First + Input'Length / 2 - 1), Buffer, S);
         end if;
      end if;
      Audiolib.Decoders.From_Container ("A_VORBIS", Vorbis_Private, 0, 0, 0, Config, Diags, S);
      if S = Audiolib.Ok then
         Dec.Configure (Config, S, Fuzz_Limits);
         if S = Audiolib.Ok then
            Dec.Decode (Audiolib_Fixtures.Vorbis.Audio_Packet (Vorbis_Spec, 1), Buffer, S);
            Dec.Decode (Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min (Input'Length, 8_192)
                               - 1), Buffer, S);
         end if;
      end if;
      for Opus_Head of Opus_Heads loop
         Audiolib.Decoders.From_Container ("A_OPUS", Opus_Head.all, 0, 0, 0, Config, Diags, S);
         if S = Audiolib.Ok then
            Dec.Configure (Config, S, Fuzz_Limits);
            if S = Audiolib.Ok then
               Dec.Decode (Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min
                                    (Input'Length, 8_192) - 1), Buffer, S);
               Dec.Decode (Input (Input'First .. Input'First + Input'Length / 3 - 1), Buffer, S);
            end if;
         end if;
      end loop;
      Audiolib.Decoders.From_Container
        ("A_OPUS", Opus_Stereo (Opus_Stereo'First .. Opus_Stereo'First + 7)
                   & Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min (Input'Length, 300)
                            - 1), 0, 0, 0, Config, Diags, S);
      if S = Audiolib.Ok then
         Dec.Configure (Config, S, Fuzz_Limits);
      end if;
      --  AAC blocks of every channel configuration: the input as it is, and behind a pair element's identifier;
      --  and the input as an AudioSpecificConfig.
      --  Then the same in the Main and the Long Term Prediction profile.
      for Kind in 0 .. 20 loop
         Audiolib.Decoders.From_Container
           ("mp4a", [(case Kind / 7 is when 0 => 16#12#, when 1 => 16#0A#, when others => 16#22#),
                     Byte ((Kind mod 7 + 1) * 8)], 0, 0, 0, Config, Diags, S);
         if S = Audiolib.Ok then
            Dec.Configure (Config, S, Fuzz_Limits);
            if S = Audiolib.Ok then
               Dec.Decode (Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min
                                    (Input'Length, 8_192) - 1), Buffer, S);
               Dec.Decode ([16#20#] & Input (Input'First .. Input'First + Input'Length / 3 - 1), Buffer, S);
            end if;
         end if;
      end loop;
      for Object_Bits of Byte_Array'[16#10#, 16#12#, 16#14#, 16#17#] loop
         Audiolib.Decoders.From_Container
           ("mp4a", [Object_Bits] & Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min
                                             (Input'Length, 64) - 1), 0, 0, 0, Config, Diags, S);
         if S = Audiolib.Ok then
            Dec.Configure (Config, S, Fuzz_Limits);
         end if;
      end loop;
      --  HE-AAC: a silent channel and the input as its band replication data, with a header first.
      declare
         Count : constant Ada.Streams.Stream_Element_Offset :=
           Ada.Streams.Stream_Element_Offset'Min (Input'Length, 260);
         Coded : constant Byte := Byte (Integer'Max (0, Integer (Count) + 1 - 14));
      begin
         for Setup in 1 .. 3 loop
            Audiolib.Decoders.From_Container
              ("mp4a", (case Setup is when 1      => [16#2B#, 16#09#, 16#88#, 0],    --  band replication
                                      when 2      => [16#EB#, 16#09#, 16#88#, 0],    --  and parametric stereo
                                      when others => [16#2B#, 16#09#, 16#8A#, 0]),   --  960-sample frames
               0, 0, 0, Config, Diags, S);
            if S = Audiolib.Ok and then Count > 14 then
               Dec.Configure (Config, S, Fuzz_Limits);
               if S = Audiolib.Ok then
                  for Checked in Byte range 0 .. 1 loop
                     Dec.Decode ([0, 0, 0, 16#06#, 16#F0# or Coded / 16, Coded mod 16 * 16 + 13 + Checked]
                                 & [Input (Input'First) or 16#80#]
                                 & Input (Input'First + 1 .. Input'First + Count - 1) & [16#E0#], Buffer, S);
                     Dec.Decode ([0, 0, 0, 16#06#, 16#F0# or Coded / 16, Coded mod 16 * 16 + 13 + Checked]
                                 & Input (Input'First .. Input'First + Count - 1) & [16#E0#], Buffer, S);
                  end loop;
               end if;
            end if;
         end loop;
      end;
      --  xHE-AAC: the input as a unit to start at and as the next one, for each way of coding a channel or a pair, and
      --  as the configuration.
      for Setup in 1 .. 8 loop
         Audiolib.Decoders.From_Container
           ("mp4a", (case Setup is
                        when 1 => [16#F9#, 16#46#, 16#23#, 16#21#, 16#01#, 16#00#],   --  one channel
                        when 2 => [16#F9#, 16#46#, 16#43#, 16#22#, 16#05#, 16#00#],   --  two channels
                        when 3 =>   --  band replication by three eighths, harmonic
                          [16#F9#, 16#46#, 16#43#, 16#42#, 16#05#, 16#8B#, 16#20#],
                        when 4 =>   --  four times, predicted envelopes
                          [16#F9#, 16#46#, 16#23#, 16#81#, 16#01#, 16#EB#, 16#20#],
                        when 5 =>   --  stereo of one channel
                          [16#F9#, 16#46#, 16#43#, 16#62#, 16#05#, 16#8B#, 16#22#, 16#42#, 16#72#, 16#80#],
                        when 6 =>   --  with a residual
                          [16#F9#, 16#46#, 16#43#, 16#62#, 16#05#, 16#4B#, 16#24#, 16#44#, 16#72#, 16#9E#, 16#00#],
                        when 7 =>   --  and before replication
                          [16#F9#, 16#46#, 16#43#, 16#62#, 16#05#, 16#8B#, 16#26#, 16#42#, 16#72#, 16#9E#],
                        when others =>
                          [16#F9#, 16#46#] & Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min
                                                                                   (Input'Length, 64) - 1)),
            0, 0, 0, Config, Diags, S);
         if S = Audiolib.Ok then
            Dec.Configure (Config, S, Fuzz_Limits);
            if S = Audiolib.Ok and then Input'Length > 0 then
               for Trial in Ada.Streams.Stream_Element_Offset range 1 .. 3 loop
                  Dec.Decode ([Input (Input'First) or (if Trial = 1 then 16#80# else 0)]
                              & Input (Input'First + 1 .. Input'First + Ada.Streams.Stream_Element_Offset'Min
                                                                         (Input'Length, 4_096) / Trial - 1), Buffer, S);
               end loop;
            end if;
         end if;
      end loop;
      --  AC-3 frames: the input behind a configuration of six channels, and as the configuration.
      for Id of AC3_Identifiers loop
         Audiolib.Decoders.From_Container (Id.all, [1 .. 0 => 0], 48_000, 6, 0, Config, Diags, S);
         Dec.Configure (Config, S, Fuzz_Limits);
         if S = Audiolib.Ok then
            Dec.Decode (Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min
                                 (Input'Length, 16_384) - 1), Buffer, S);
         end if;
         Audiolib.Decoders.From_Container
           (Id.all, Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min (Input'Length, 4_096)
                           - 1), 0, 0, 0, Config, Diags, S);
         if S = Audiolib.Ok then
            Dec.Configure (Config, S, Fuzz_Limits);
         end if;
      end loop;
      --  DTS frames: the input as it is and behind the 12-byte header of a frame, and as the setup.
      Audiolib.Decoders.From_Container ("A_DTS", [1 .. 0 => 0], 48_000, 6, 0, Config, Diags, S);
      Dec.Configure (Config, S, Fuzz_Limits);
      if S = Audiolib.Ok then
         Dec.Decode (Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min
                              (Input'Length, 16_384) - 1), Buffer, S);
         declare
            Frame : Byte_Array := Audiolib_Fixtures.DTS.Random_Frame
              ((Mode => 9, Low_Frequency => 2, others => <>), 1, Audiolib.Fixture_Codes.DTS_Code'Access);
            Tail  : constant Ada.Streams.Stream_Element_Offset :=
              Ada.Streams.Stream_Element_Offset'Min (Input'Length, Frame'Length - 12);
         begin
            Frame (Frame'First + 12 .. Frame'First + 11 + Tail) := Input (Input'First .. Input'First + Tail - 1);
            Dec.Decode (Frame, Buffer, S);
         end;
      end if;
      --  DTS Express without a checksum: the input in the place of the sound behind the description of the stream.
      declare
         Frame : Byte_Array := Express_Frame;
         Tail  : constant Ada.Streams.Stream_Element_Offset :=
           Ada.Streams.Stream_Element_Offset'Min (Input'Length, Frame'Length - 50);
      begin
         Audiolib.Decoders.From_Container ("A_DTS", Frame, 48_000, 6, 0, Config, Diags, S);
         Dec.Configure (Config, S, Fuzz_Limits);
         if S = Audiolib.Ok then
            Frame (Frame'First + 50 .. Frame'First + 49 + Tail) := Input (Input'First .. Input'First + Tail - 1);
            Dec.Decode (Frame, Buffer, S);
         end if;
      end;
      Audiolib.Decoders.From_Container
        ("A_DTS", Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min (Input'Length, 4_096)
                         - 1), 48_000, 6, 0, Config, Diags, S);
      if S = Audiolib.Ok then
         Dec.Configure (Config, S, Fuzz_Limits);
      end if;
      --  A TrueHD unit without checksums: the input in the place of the sound behind the major sync.
      declare
         Unit : Byte_Array := MLP_Unit;
         Tail : constant Ada.Streams.Stream_Element_Offset :=
           Ada.Streams.Stream_Element_Offset'Min (Input'Length, Unit'Length - 36);
      begin
         Audiolib.Decoders.From_Container ("A_TRUEHD", Unit, 0, 0, 0, Config, Diags, S);
         Dec.Configure (Config, S, Fuzz_Limits);
         if S = Audiolib.Ok then
            Unit (Unit'First + 36 .. Unit'First + 35 + Tail) := Input (Input'First .. Input'First + Tail - 1);
            Dec.Decode (Unit, Buffer, S);
         end if;
      end;
      --  AMR frames of every kind, intact and marked as damaged.
      for Wide in Boolean loop
         Audiolib.Decoders.From_Container
           ((if Wide then "sawb" else "samr"), [1 .. 0 => 0], 0, 0, 0, Config, Diags, S);
         Dec.Configure (Config, S, Fuzz_Limits);
         if S = Audiolib.Ok and then Input'Length >= 64 then
            for Kind in Byte range 0 .. 15 loop
               for Size in Ada.Streams.Stream_Element_Offset range 0 .. 60 loop
                  Dec.Decode ([Kind * 8 or (Input (Input'First) and 4)]
                              & Input (Input'First + 1 .. Input'First + Size), Buffer, S);
                  exit when S = Audiolib.Ok;
               end loop;
            end loop;
         end if;
      end loop;
      --  Speex packets of one and two channels in every mode, and the input as a header.
      for Shift in 0 .. 5 loop
         Audiolib.Decoders.From_Container
           ("speex", [1 .. 0 => 0], 8_000 * 2 ** (Shift / 2), 1 + Shift mod 2, 0, Config, Diags, S);
         Dec.Configure (Config, S, Fuzz_Limits);
         if S = Audiolib.Ok then
            for Mode in Byte range 0 .. 8 loop
               Dec.Decode ([Mode * 8 or (if Input'Length = 0 then 0 else Input (Input'First) and 7)]
                           & Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min
                                      (Input'Length, 1_000) - 1), Buffer, S);
            end loop;
         end if;
      end loop;
      Audiolib.Decoders.From_Container
        ("speex", Speex_Mark & Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min
                                        (Input'Length, 100) - 1), 0, 0, 0, Config, Diags, S);
      if S = Audiolib.Ok then
         Dec.Configure (Config, S, Fuzz_Limits);
      end if;
      --  TTA packets of every sample size; WavPack packets: the input as it is, and in the middle of a real one.
      for Bytes in 1 .. 3 loop
         Audiolib.Decoders.From_Container ("A_TTA1", [1 .. 0 => 0], 8_000, Bytes, 8 * Bytes, Config, Diags, S);
         Dec.Configure (Config, S, Fuzz_Limits);
         if S = Audiolib.Ok then
            Dec.Decode (Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min
                                 (Input'Length, 16_384) - 1), Buffer, S);
         end if;
      end loop;
      Audiolib.Decoders.From_Container ("A_WAVPACK4", [1 .. 0 => 0], 44_100, 2, 16, Config, Diags, S);
      Dec.Configure (Config, S, Fuzz_Limits);
      if S = Audiolib.Ok then
         Dec.Decode (Input, Buffer, S);
         if WavPack_Packet'Length > 0 then
            declare
               Packet : Byte_Array := WavPack_Packet;
               First  : constant Ada.Streams.Stream_Element_Offset :=
                 Packet'First + Ada.Streams.Stream_Element_Offset (4 + Below (200));
               Tail   : constant Ada.Streams.Stream_Element_Offset :=
                 Ada.Streams.Stream_Element_Offset'Min (Input'Length, Packet'Last - First + 1);
            begin
               --  2048 samples, within the limits.
               Packet (Packet'First .. Packet'First + 3) := [0, 8, 0, 0];
               Packet (First .. First + Tail - 1) := Input (Input'First .. Input'First + Tail - 1);
               Audiolib.Decoders.Examine (Config, Packet);
               Dec.Configure (Config, S, Fuzz_Limits);
               if S = Audiolib.Ok then
                  Dec.Decode (Packet, Buffer, S);
               end if;
            end;
         end if;
      end if;
      --  MPEG audio frames of every layer: the input behind a header.
      for Second of Byte_Array'[16#FB#, 16#FD#, 16#FF#, 16#F3#, 16#F5#, 16#E3#] loop
         for Mode of Byte_Array'[16#00#, 16#70#, 16#C0#] loop
            Audiolib.Decoders.From_Container
              ("A_MPEG/L3", [1 .. 0 => 0], (case Second is when 16#F3# | 16#F5# => 22_050, when 16#E3# => 11_025,
                                                           when others => 44_100), 2, 0, Config, Diags, S);
            Dec.Configure (Config, S, Fuzz_Limits);
            if S = Audiolib.Ok then
               Dec.Decode ([16#FF#, Second, 16#90#, Mode]
                           & Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min
                                      (Input'Length, 2_048) - 1), Buffer, S);
               Dec.Decode ([16#FF#, Second, 16#90#, Mode] & Input (Input'First .. Input'First + Input'Length / 2 - 1),
                           Buffer, S);
            end if;
         end loop;
      end loop;
      --  The sound of Flash, whose packets have no fixed length.
      for Kind in 1 .. 3 loop
         Audiolib.Decoders.From_Container
           ((if Kind = 3 then "nellymoser" else "adpcm_swf"), [1 .. 0 => 0], 22_050, Integer'Min (Kind, 2), 0, Config,
            Diags, S);
         Dec.Configure (Config, S, Fuzz_Limits);
         if S = Audiolib.Ok then
            Dec.Decode (Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min
                                 (Input'Length, 1_024) - 1), Buffer, S);
         end if;
      end loop;
      --  ADPCM blocks: the input as blocks, and as what follows the first 16 bytes of the configuration.
      for Item of Audiolib_Fixtures.ADPCM.Cases loop
         declare
            Format : constant Byte_Array := Audiolib_Fixtures.ADPCM.Format (Item.Shape);
         begin
            Audiolib.Decoders.From_Container
              ((if Format'Length = 0 then "ima4" else "A_MS/ACM"), Format, 44_100, Item.Shape.Channels, 0, Config,
               Diags, S);
            Dec.Configure (Config, S, Fuzz_Limits);
            if S = Audiolib.Ok then
               Dec.Decode (Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min
                                    (Input'Length, 16_384) - 1), Buffer, S);
            end if;
            if Format'Length > 0 then
               Audiolib.Decoders.From_Container
                 ("A_MS/ACM", Format (Format'First .. Format'First + 15)
                  & Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min
                             (Input'Length, 1_100) - 1),
                  0, 0, 0, Config, Diags, S);
               if S = Audiolib.Ok then
                  Dec.Configure (Config, S, Fuzz_Limits);
               end if;
            end if;
         end;
      end loop;
      --  Windows Media Audio of every version: three packets of the input, and a format with a part of it.
      for Format of WMA_Formats loop
         declare
            Align  : constant Ada.Streams.Stream_Element_Offset :=
              Ada.Streams.Stream_Element_Offset (Format (Format'First + 12))
              + 256 * Ada.Streams.Stream_Element_Offset (Format (Format'First + 13));
            Packet : Byte_Array (1 .. Align);
            Other  : Byte_Array := Format;
            Tail   : constant Ada.Streams.Stream_Element_Offset :=
              Ada.Streams.Stream_Element_Offset'Min (Input'Length, Format'Length - 14);
         begin
            Audiolib.Decoders.From_Container ("A_MS/ACM", Format, 0, 0, 0, Config, Diags, S);
            Dec.Configure (Config, S, Fuzz_Limits);
            if S = Audiolib.Ok and then Input'Length > 0 then
               for Number in Ada.Streams.Stream_Element_Offset range 0 .. 2 loop
                  for K in Packet'Range loop
                     Packet (K) := Input (Input'First + (K + Number * Align) mod Input'Length);
                  end loop;
                  Dec.Decode (Packet, Buffer, S);
               end loop;
               Dec.Drain (Buffer, S);
            end if;
            Other (Other'Last - Tail + 1 .. Other'Last) := Input (Input'First .. Input'First + Tail - 1);
            Audiolib.Decoders.From_Container ("A_MS/ACM", Other, 0, 0, 0, Config, Diags, S);
            if S = Audiolib.Ok then
               Dec.Configure (Config, S, Fuzz_Limits);
               if S = Audiolib.Ok then
                  Dec.Decode (Packet, Buffer, S);
               end if;
            end if;
         end;
      end loop;
      --  ALAC packets: the input behind an element header that reaches the entropy code; and as the cookie.
      for Seed in 1 .. 4 loop
         Audiolib.Decoders.From_Container
           ("A_ALAC", Audiolib_Fixtures.ALAC.Cookie (Audiolib_Fixtures.ALAC.Random_Shape (Seed)), 0, 0, 0, Config,
            Diags, S);
         Dec.Configure (Config, S, Fuzz_Limits);
         if S = Audiolib.Ok then
            Dec.Decode
              (Audiolib_Fixtures.ALAC.Random_Packet (Seed) (1 .. 8)
               & Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min (Input'Length, 16_384) - 1),
               Buffer, S);
         end if;
      end loop;
      Audiolib.Decoders.From_Container
        ("alac", Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min (Input'Length, 64) - 1),
         0, 0, 0, Config, Diags, S);
      if S = Audiolib.Ok then
         Dec.Configure (Config, S, Fuzz_Limits);
      end if;
      declare
         Head : constant Byte_Array := Vorbis_Private
           (Vorbis_Private'First .. Vorbis_Private'Last - Audiolib_Fixtures.Vorbis.Setup (Vorbis_Spec)'Length);
      begin
         Audiolib.Decoders.From_Container
           ("A_VORBIS", Head & Input (Input'First .. Input'First + Ada.Streams.Stream_Element_Offset'Min
                                        (Input'Length, 16_384) - 1), 0, 0, 0, Config, Diags, S);
         if S = Audiolib.Ok then
            Dec.Configure (Config, S, Fuzz_Limits);
         end if;
      end;
   end Exercise_Packets;

   --  Fuzz every .flac, .ogg, .oga, .opus, .aac, .ac3, .eac3, .dts, .mp3, .mp2, .wv and .tta file of
   --  Folder and its subdirectories up to 512 KiB.
   procedure Fuzz_Directory (Folder : String);

   procedure Fuzz_Seed (Name : String; Original : Byte_Array) is
      Frames : Natural;
      Status : Audiolib.Status_Code;
   begin
      for Iteration in 1 .. Iterations loop
         declare
            Case_Seed : constant Unsigned_64 := Seed;
            Input     : constant Byte_Array := Mutate (Mutate (Original));
            Start     : Ada.Real_Time.Time := Ada.Real_Time.Clock;
            Case_Name : constant String :=
              "fuzz_" & Ada.Directories.Base_Name (Name) & "_" & Audiolib_Tool_Support.Hex (Case_Seed) & ".bin";
         begin
            Runs := Runs + 1;
            begin
               Audiolib_Tool_Support.Decode_All (Input, Fuzz_Limits, Frames, Status);
               Decoded := Decoded + Long_Long_Integer (Frames);
               Exercise_Packets (Input);
               --  A busy machine can hold any input up: only one that is slow each time counts.
               for Attempt in 2 .. Attempts loop
                  exit when Ada.Real_Time.Clock - Start <= Bound;
                  Start := Ada.Real_Time.Clock;
                  Audiolib_Tool_Support.Decode_All (Input, Fuzz_Limits, Frames, Status);
                  Exercise_Packets (Input);
               end loop;
               if Ada.Real_Time.Clock - Start > Bound then
                  Ada.Text_IO.Put_Line ("SLOW " & Case_Name);
                  Save (Case_Name, Input);
                  Failures := Failures + 1;
               end if;
            exception
               when E : others =>
                  Ada.Text_IO.Put_Line ("RAISED " & Case_Name & ": " & Ada.Exceptions.Exception_Information (E));
                  Save (Case_Name, Input);
                  Failures := Failures + 1;
            end;
         end;
      end loop;
   end Fuzz_Seed;

   procedure Fuzz_Directory (Folder : String) is
      use Ada.Directories;
      Search : Search_Type;
      Item   : Directory_Entry_Type;
   begin
      Start_Search (Search, Folder, "", [Directory => True, Ordinary_File => True, Special_File => False]);
      while More_Entries (Search) loop
         Get_Next_Entry (Search, Item);
         declare
            Name : constant String := Simple_Name (Item);
            Path : constant String := Full_Name (Item);
         begin
            if Kind (Item) = Ada.Directories.Directory then
               if Name /= "." and then Name /= ".." and then Name /= ".git" then
                  Fuzz_Directory (Path);
               end if;
            elsif (Extension (Name) = "flac" or else Extension (Name) = "ogg" or else Extension (Name) = "oga"
                   or else Extension (Name) = "opus" or else Extension (Name) = "aac"
                   or else Extension (Name) = "ac3" or else Extension (Name) = "dts"
                   or else Extension (Name) = "dtshd" or else Extension (Name) = "thd"
                   or else Extension (Name) = "mlp" or else Extension (Name) = "eac3"
                   or else Extension (Name) = "mp3" or else Extension (Name) = "mp2"
                   or else Extension (Name) = "wv" or else Extension (Name) = "tta" or else Extension (Name) = "spx"
                   or else Extension (Name) = "amr" or else Extension (Name) = "awb")
              and then Size (Item) <= 512 * 1_024
            then
               Fuzz_Seed (Name, Audiolib_Tool_Support.Read_Bytes (Path));
            end if;
         end;
      end loop;
      End_Search (Search);
   end Fuzz_Directory;

   FLAC_Directory : Ada.Strings.Unbounded.Unbounded_String;
   Index          : Positive := 1;
begin
   while Index <= Ada.Command_Line.Argument_Count loop
      if Ada.Command_Line.Argument (Index) = "--iterations" and then Index < Ada.Command_Line.Argument_Count then
         Iterations := Natural'Value (Ada.Command_Line.Argument (Index + 1));
         Index := Index + 2;
      elsif (Ada.Command_Line.Argument (Index) = "--flac" or else Ada.Command_Line.Argument (Index) = "--corpus")
        and then Index < Ada.Command_Line.Argument_Count
      then
         FLAC_Directory := Ada.Strings.Unbounded.To_Unbounded_String (Ada.Command_Line.Argument (Index + 1));
         Index := Index + 2;
      elsif Ada.Command_Line.Argument (Index) = "--seed" and then Index < Ada.Command_Line.Argument_Count then
         Seed := Unsigned_64'Value (Ada.Command_Line.Argument (Index + 1));
         Index := Index + 2;
      else
         Ada.Text_IO.Put_Line ("usage: fuzz_audio [--iterations N] [--seed S] [--corpus DIR]");
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         return;
      end if;
   end loop;
   for Fixture in 1 .. Audiolib_Fixtures.Catalogue.Count loop
      Fuzz_Seed (Audiolib_Fixtures.Catalogue.Name (Fixture), Audiolib_Fixtures.Catalogue.Build (Fixture));
   end loop;
   declare
      package L renames Audiolib_Fixtures.Lossless;
      Wave : constant Byte_Array := Audiolib_Fixtures.WAV_File (2, 48_000, 500, (others => <>), Tags => True);
   begin
      Fuzz_Seed ("truehd.thd", Audiolib_Fixtures.MLP.Stream
                   ((Map => 16#4F#, Channels => 8, Substreams => 3, Table_Noise => True, Checked => False,
                     others => <>), 1, 12));
      Fuzz_Seed ("mlp.mlp", Audiolib_Fixtures.MLP.Stream
                   ((TrueHD => False, Arrangement => 12, Channels => 6, Substreams => 2, Checked => False, Ends => True,
                     others => <>), 2, 12));
      Fuzz_Seed ("tta_16.tta", L.TTA_File ((Frames => 9_000, others => <>)));
      Fuzz_Seed ("tta_24.tta", L.TTA_File ((Channels => 3, Bits => 24, Rate => 8_000, Frames => 2_000)));
      Fuzz_Seed ("sowt.aiff", L.AIFF_File ("sowt", 2, 16, 500, Wave (Wave'Last - 1_999 .. Wave'Last)));
      Fuzz_Seed ("ima4.aiff", L.AIFF_File ("ima4", 1, 16, 50, Wave (Wave'Last - 1_699 .. Wave'Last)));
      Fuzz_Seed ("float.au", L.AU_File (6, 2, Wave (Wave'Last - 1_999 .. Wave'Last), Note => "note"));
      Fuzz_Seed ("rf64.wav", L.To_RF64 (Wave));
      Fuzz_Seed ("wave64.w64", L.To_Wave64 (Wave));
   end;
   if Ada.Strings.Unbounded.Length (FLAC_Directory) > 0 then
      if not Ada.Directories.Exists (Ada.Strings.Unbounded.To_String (FLAC_Directory)) then
         Ada.Text_IO.Put_Line ("fuzz_audio: " & Ada.Strings.Unbounded.To_String (FLAC_Directory)
                               & " is missing (run fetch_vectors)");
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         return;
      end if;
      Fuzz_Directory (Ada.Strings.Unbounded.To_String (FLAC_Directory));
   end if;
   Ada.Text_IO.Put_Line ("fuzz_audio:" & Runs'Image & " inputs," & Decoded'Image & " frames decoded,"
                         & Failures'Image & " failures");
   if Failures > 0 then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Fuzz_Audio;
