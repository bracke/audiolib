with Ada.Unchecked_Deallocation;
with Audiolib.Internal.Codecs.AAC;
with Audiolib.Internal.Codecs.AC3;
with Audiolib.Internal.Codecs.AMR;
with Audiolib.Internal.Codecs.DTS;
with Audiolib.Internal.Codecs.TTA;
with Audiolib.Internal.Codecs.Speex;
with Audiolib.Internal.Speex;
with Audiolib.Internal.Codecs.WMA;
with Audiolib.Internal.Codecs.WavPack;
with Audiolib.Internal.WavPack;
with Audiolib.Internal.Codecs.ADPCM;
with Audiolib.Internal.Codecs.Flash;
with Audiolib.Internal.Codecs.ALAC;
with Audiolib.Internal.Codecs.FLAC;
with Audiolib.Internal.Codecs.MLP;
with Audiolib.Internal.Codecs.MPEG_Audio;
with Audiolib.Internal.Codecs.Opus;
with Audiolib.Internal.Codecs.Streams;
with Audiolib.Internal.Codecs.Vorbis;
with Audiolib.Internal.Codecs.PCM;
with Audiolib.Internal.AAC;
with Audiolib.Internal.FLAC;
with Audiolib.Internal.Opus.Multistream;
with Audiolib.Internal.Vorbis;
with Audiolib.Internal.Containers.WAV;
with Audiolib.Internal.Optional_Formats;
with Audiolib.Internal.Reads;

package body Audiolib.Decoders is

   use type Byte;
   use type Byte_Offset;
   use type Byte_Array;

   use Interfaces;
   use type PCM_Layouts.Encoding;
   use type Internal.Codecs.Decoder_Access;
   use type Internal.AAC.Presence;
   use type Internal.AAC.Problem;

   package D renames Audiolib.Diagnostics;

   procedure Free is new Ada.Unchecked_Deallocation
     (Internal.Codecs.Packet_Decoder'Class, Internal.Codecs.Decoder_Access);

   --  The codec a known but unsupported identifier names, or Unknown_Codec.
   function Recognised (Identifier : String) return Codec_Id is
     (if Identifier in "A_AAC/MPEG2/LC/SBR" | "A_AAC/MPEG4/LC/SBR" then AAC
      elsif Identifier in "A_MPEG/L1" | "A_MPEG/L2" | "A_MPEG/L3" | ".mp3" then MPEG_Audio
      elsif Identifier in "A_QUICKTIME" | "A_REAL/14_4" | "A_REAL/28_8" | "A_REAL/COOK" | "A_REAL/SIPR"
                        | "A_REAL/RALF" | "A_REAL/ATRC" | "A_MPC"
      then Other_Codec
      else Unknown_Codec);

   --  The container width of a bit depth: whole bytes.
   function Container_Of (Bits : Positive) return Positive is ((Bits + 7) / 8 * 8);

   --  Whether a WAVEFORMATEX names Speex.
   function Is_Speex (Identifier : String; Format : Byte_Array) return Boolean is
     (Identifier in "A_MS/ACM" | "WAVEFORMATEX" and then Format'Length >= 16
      and then Format (Format'First .. Format'First + 1) = [16#09#, 16#A1#]);

   --  Whether a WAVEFORMATEX names AMR.
   function Is_AMR (Identifier : String; Format : Byte_Array) return Boolean is
     (Identifier in "A_MS/ACM" | "WAVEFORMATEX" and then Format'Length >= 16
      and then Format (Format'First) in 16#57# | 16#38# | 16#58# and then Format (Format'First + 1) = 0);

   --  What From_Container does, for all codecs.
   procedure Map_Container
     (Identifier   : String;
      Private_Data : Byte_Array;
      Sample_Rate  : Natural;
      Channels     : Natural;
      Bits         : Natural;
      Result       : out Configuration;
      Diags        : out Audiolib.Diagnostics.Diagnostic_List;
      Status       : out Status_Code)
   is
      procedure Integer_Layout (Order : PCM_Layouts.Byte_Order; Width : Natural; Unsigned_Eight : Boolean) is
      begin
         if Width not in 1 .. 32 then
            D.Add (Diags, D.Pcm_Bad_Layout, D.Error, "an integer bit depth outside 1 .. 32");
            Status := (if Width = 0 then Invalid_Argument else Unsupported_Feature);
            return;
         end if;
         Result.Layout :=
           (Kind           => (if Unsigned_Eight and then Container_Of (Width) = 8 then PCM_Layouts.Unsigned_Integer
                               else PCM_Layouts.Signed_Integer),
            Container_Bits => Container_Of (Width),
            Valid_Bits     => Width,
            Order          => Order);
      end Integer_Layout;

      procedure Float_Layout (Order : PCM_Layouts.Byte_Order; Width : Natural) is
      begin
         if Width not in 32 | 64 then
            D.Add (Diags, D.Pcm_Bad_Layout, D.Error, "a float bit depth other than 32 or 64");
            Status := (if Width = 0 then Invalid_Argument else Unsupported_Feature);
            return;
         end if;
         Result.Layout :=
           (Kind => PCM_Layouts.IEEE_Float, Container_Bits => Width, Valid_Bits => Width, Order => Order);
      end Float_Layout;

      --  The byte order of in24, in32, fl32 and fl64: big-endian unless an "enda" payload says otherwise.
      function Enda_Order return PCM_Layouts.Byte_Order is
        (if Private_Data'Length >= 2 and then Internal.Reads.U16_BE (Private_Data, 0) = 1 then PCM_Layouts.Little_Endian
         else PCM_Layouts.Big_Endian);
   begin
      Result := (others => <>);
      Diags := D.Empty;
      Status := Ok;
      Result.Codec := PCM;
      Result.Sample_Rate := Sample_Rate;
      Result.Channels := Channel_Count (Natural'Min (Channels, Max_Format_Channels));
      if Identifier = "A_PCM/INT/LIT" then
         Integer_Layout (PCM_Layouts.Little_Endian, Bits, True);
      elsif Identifier = "A_PCM/INT/BIG" then
         Integer_Layout (PCM_Layouts.Big_Endian, Bits, True);
      elsif Identifier = "A_PCM/FLOAT/IEEE" then
         Float_Layout (PCM_Layouts.Little_Endian, Bits);
      elsif Identifier = "sowt" then
         Integer_Layout (PCM_Layouts.Little_Endian, (if Bits in 8 | 24 | 32 then Bits else 16), False);
      elsif Identifier = "twos" then
         Integer_Layout (PCM_Layouts.Big_Endian, (if Bits = 8 then 8 else 16), False);
      elsif Identifier = "raw " then
         Integer_Layout (PCM_Layouts.Little_Endian, 8, True);
      elsif Identifier = "in24" then
         Integer_Layout (Enda_Order, 24, False);
      elsif Identifier = "in32" then
         Integer_Layout (Enda_Order, 32, False);
      elsif Identifier = "fl32" then
         Float_Layout (Enda_Order, 32);
      elsif Identifier = "fl64" then
         Float_Layout (Enda_Order, 64);
      elsif Identifier in "alaw" | "ulaw" then
         Result.Layout := (Kind => (if Identifier = "alaw" then PCM_Layouts.A_Law else PCM_Layouts.Mu_Law),
                           Container_Bits => 8, Valid_Bits => 8, Order => PCM_Layouts.Big_Endian);
      elsif Identifier = "lpcm" then
         if Private_Data'Length < 4 then
            D.Add (Diags, D.Config_Bad_Private, D.Error, "lpcm needs its 32-bit formatSpecificFlags");
            Status := Malformed;
            return;
         end if;
         declare
            Flags : constant Unsigned_32 := Internal.Reads.U32_BE (Private_Data, 0);
            Order : constant PCM_Layouts.Byte_Order :=
              (if (Flags and 2) /= 0 then PCM_Layouts.Big_Endian else PCM_Layouts.Little_Endian);
         begin
            if (Flags and 32) /= 0 then
               D.Add (Diags, D.Pcm_Bad_Layout, D.Error, "non-interleaved lpcm");
               Status := Unsupported_Feature;
               return;
            elsif (Flags and 1) /= 0 then
               Float_Layout (Order, Bits);
            else
               Integer_Layout (Order, Bits, False);
               if Status = Ok and then (Flags and 4) = 0 then
                  Result.Layout.Kind := PCM_Layouts.Unsigned_Integer;
               end if;
               if Status = Ok and then Bits mod 8 /= 0 and then (Flags and 16) = 0 then
                  D.Add (Diags, D.Pcm_Bad_Layout, D.Error, "lpcm samples aligned low in their container");
                  Status := Unsupported_Feature;
                  return;
               end if;
            end if;
         end;
      elsif Identifier in "ipcm" | "fpcm" then
         if Private_Data'Length < 6 then
            D.Add (Diags, D.Config_Bad_Private, D.Error, "pcmC needs six bytes");
            Status := Malformed;
            return;
         end if;
         declare
            Order : constant PCM_Layouts.Byte_Order :=
              (if (Private_Data (Private_Data'First + 4) and 1) /= 0 then PCM_Layouts.Little_Endian
               else PCM_Layouts.Big_Endian);
            Size  : constant Natural := Natural (Private_Data (Private_Data'First + 5));
         begin
            if Identifier = "fpcm" then
               Float_Layout (Order, Size);
            else
               Integer_Layout (Order, Size, False);
            end if;
         end;
      elsif Identifier in "A_FLAC" | "fLaC" then
         --  A_FLAC: "fLaC" and the metadata blocks (RFC 9639 §10.2). fLaC: the dfLa payload, a version byte 0,
         --  three flag bytes, then the metadata blocks. Both are kept as the blocks alone.
         declare
            Skip : constant Byte_Offset := 4;
            Info : Internal.FLAC.Stream_Info;
            Comment_At     : Byte_Offset;
            Comment_Length : Natural;
         begin
            Result.Codec := FLAC;
            if Private_Data'Length < Skip
              or else (Identifier = "A_FLAC"
                       and then Private_Data (Private_Data'First .. Private_Data'First + 3)
                                /= [16#66#, 16#4C#, 16#61#, 16#43#])
              or else (Identifier = "fLaC" and then Private_Data (Private_Data'First) /= 0)
            then
               D.Add (Diags, D.Config_Bad_Private, D.Error,
                      (if Identifier = "A_FLAC" then "A_FLAC CodecPrivate must start with fLaC"
                       else "dfLa must be version 0"));
               Status := Malformed;
               return;
            end if;
            declare
               Blocks : constant Byte_Array := Private_Data (Private_Data'First + Skip .. Private_Data'Last);
            begin
               Internal.Codecs.FLAC.Find_Streaminfo
                 (Blocks, Limits.Default, Info, Comment_At, Comment_Length, Diags, Status);
               if Status /= Ok then
                  return;
               end if;
               if (Sample_Rate /= 0 and then Sample_Rate /= Info.Sample_Rate)
                 or else (Channels /= 0 and then Channels /= Info.Channels)
                 or else (Bits /= 0 and then Bits /= Info.Bits)
               then
                  D.Add (Diags, D.Config_Mismatch, D.Warning,
                         "STREAMINFO disagrees with the container; STREAMINFO is used");
               end if;
               Result.Sample_Rate := Info.Sample_Rate;
               Result.Channels := Info.Channels;
               Result.Setup := Byte_Holders.To_Holder (Blocks);
            end;
         end;
         return;
      elsif Identifier in "A_OPUS" | "Opus" then
         --  A_OPUS: the CodecPrivate is the OpusHead of RFC 7845 section 5.1 (Matroska codec mappings). Opus: the
         --  dOps payload of ISO BMFF, the same fields big-endian and without a signature.
         declare
            Head     : Internal.Opus.Multistream.Head_Info;
            Setup    : constant Byte_Array :=
              (if Identifier = "A_OPUS" then Private_Data else Internal.Codecs.Opus.Head_Of_Box (Private_Data));
         begin
            Result.Codec := Opus;
            if Setup'Length = 0 and then Identifier = "Opus" then
               D.Add (Diags, D.Config_Bad_Private, D.Error, "dOps must be version 0 and hold at least 11 bytes");
               Status := Malformed;
               return;
            end if;
            Internal.Codecs.Opus.Check_Head (Setup, Limits.Default, Head, Diags, Status);
            if Status /= Ok then
               return;
            end if;
            if Channels /= 0 and then Channels /= Head.Channels then
               D.Add (Diags, D.Config_Mismatch, D.Warning,
                      "the OpusHead disagrees with the container's channel count; the header is used");
            end if;
            Result.Sample_Rate := 48_000;
            Result.Channels := Head.Channels;
            Result.Setup := Byte_Holders.To_Holder (Setup);
         end;
         return;
      elsif Identifier in "A_MPEG/L1" | "A_MPEG/L2" | "A_MPEG/L3" | ".mp3" then
         --  No configuration: every frame describes itself.
         Result.Codec := MPEG_Audio;
         declare
            Info : Descriptions.Description;
         begin
            Internal.Codecs.MPEG_Audio.Describe (Sample_Rate, Channels, Limits.Default, Info, Diags, Status);
         end;
         return;
      elsif Identifier in "A_ALAC" | "alac" then
         --  The magic cookie, in Matroska alone and in ISO BMFF behind the version and flags of its box.
         declare
            Parsed : Internal.Codecs.ALAC.Stream_Info;
         begin
            Result.Codec := ALAC;
            Internal.Codecs.ALAC.Parse_Setup (Private_Data, Parsed, Diags, Status);
            if Status /= Ok then
               return;
            end if;
            if (Sample_Rate /= 0 and then Sample_Rate /= Parsed.Sample_Rate)
              or else (Channels /= 0 and then Channels /= Parsed.Channels)
            then
               D.Add (Diags, D.Config_Mismatch, D.Warning,
                      "the ALAC configuration disagrees with the container; the ALAC configuration is used");
            end if;
            Result.Sample_Rate := Parsed.Sample_Rate;
            Result.Channels := Parsed.Channels;
            Result.Setup := Byte_Holders.To_Holder (Private_Data);
         end;
         return;
      elsif Identifier in "A_TTA1" | "A_WAVPACK4" then
         --  Matroska keeps no header of TTA: the track says what it would. The private data of WavPack is a version
         --  number; the blocks say how the samples are stored (Examine), and the track may leave that out.
         Result.Codec := (if Identifier = "A_TTA1" then TTA else WavPack);
         if Sample_Rate = 0 or else Channels = 0 or else Channels > Natural (Channel_Index'Last)
           or else (Result.Codec = TTA and then Bits not in 1 .. 24)
         then
            D.Add (Diags, D.Config_Mismatch, D.Error,
                   Codec_Image (Result.Codec) & " needs a sample rate, a channel count and a bit depth it knows");
            Status := Invalid_Argument;
            return;
         end if;
         Result.Sample_Rate := Sample_Rate;
         Result.Channels := Channels;
         if Result.Codec = TTA then
            Result.Setup := Byte_Holders.To_Holder (Internal.Codecs.TTA.Make_Header (Channels, Bits, Sample_Rate));
         elsif Bits in 1 .. 32 then
            Result.Layout.Container_Bits := 8 * ((Bits + 7) / 8);
            Result.Layout.Valid_Bits := Result.Layout.Container_Bits;
         end if;
         return;
      elsif Identifier in "samr" | "sawb" or else Is_AMR (Identifier, Private_Data) then
         --  A 3GP track has one channel; its sample entry says two, as TS 26.244 has it.
         declare
            Wide  : constant Boolean :=
              Identifier = "sawb"
              or else (Identifier /= "samr" and then Private_Data (Private_Data'First) = 16#58#);
            Count : constant Natural :=
              (if Identifier in "samr" | "sawb" then 1
               else Natural (Internal.Reads.U16_LE (Private_Data, 2)));
         begin
            Result.Codec := (if Wide then AMR_WB else AMR_NB);
            Result.Sample_Rate := Internal.Codecs.AMR.Sample_Rate (Wide);
            if Count not in 1 .. Internal.Codecs.AMR.Max_Channels then
               D.Add (Diags, D.Amr_Bad_Header, D.Error, "AMR has one to six channels");
               Status := Malformed;
               return;
            end if;
            Result.Channels := Count;
         end;
         return;
      elsif Identifier = "speex" or else Is_Speex (Identifier, Private_Data) then
         --  The header of an Ogg stream, wherever the private data holds one, or none.
         declare
            Stream : Internal.Codecs.Speex.Stream_Info;
            From   : Byte_Offset := Private_Data'First;
         begin
            Result.Codec := Speex;
            Result.Sample_Rate := Sample_Rate;
            Result.Channels := Channel_Count (Natural'Min (Channels, 2));
            while From <= Private_Data'Last
              and then not Internal.Codecs.Speex.Is_Header (Private_Data (From .. Private_Data'Last))
            loop
               From := From + 1;
            end loop;
            if From <= Private_Data'Last then
               Internal.Codecs.Speex.Parse_Header
                 (Private_Data (From .. Private_Data'Last), Limits.Default, Stream, Diags, Status);
               if Status /= Ok then
                  return;
               end if;
               Result.Sample_Rate := Stream.Sample_Rate;
               Result.Channels := Stream.Channels;
               Result.Setup := Byte_Holders.To_Holder (Private_Data (From .. Private_Data'Last));
            elsif Sample_Rate = 0 or else Channels not in 1 .. 2 then
               D.Add (Diags, D.Speex_Bad_Header, D.Error,
                      "Speex needs a header, or a sample rate and one or two channels");
               Status := Invalid_Argument;
            end if;
         end;
         return;
      elsif Identifier in "A_AC3" | "A_EAC3" | "ac-3" | "ec-3" then
         --  The dac3 or dec3 payload (ETSI TS 102 366 annex F), or nothing or the first frame.
         declare
            Parsed : Internal.Codecs.AC3.Stream_Info;
         begin
            Result.Codec := (if Identifier in "A_AC3" | "ac-3" then AC3 else EAC3);
            Internal.Codecs.AC3.Parse_Setup
              (Result.Codec, Private_Data, Sample_Rate, Channels, Parsed, Diags, Status);
            if Status /= Ok then
               return;
            end if;
            Result.Sample_Rate := Parsed.Sample_Rate;
            Result.Channels := Parsed.Layout.Count;
            Result.Setup := Byte_Holders.To_Holder (Private_Data);
         end;
         return;
      elsif Identifier in "A_DTS" | "A_DTS/LOSSLESS" | "A_DTS/EXPRESS" | "dtsc" | "dtsh" | "dtsl" | "dtse" then
         --  The first frame, or else a ddts payload (ETSI TS 102 114 annex E) or nothing.
         declare
            Parsed : Internal.Codecs.DTS.Stream_Info;
         begin
            Result.Codec := DTS;
            Internal.Codecs.DTS.Parse_Setup
              (Private_Data, Sample_Rate, Channels,
               (Limits.Default with delta Max_Channels => Limits.Hard_Max_Channels), True, Parsed, Diags, Status);
            if Status /= Ok then
               return;
            end if;
            Result.Sample_Rate := Parsed.Sample_Rate;
            Result.Channels := Parsed.Layout.Count;
            Result.Setup := Byte_Holders.To_Holder (Private_Data);
         end;
         return;
      elsif Identifier in "A_TRUEHD" | "A_MLP" | "mlpa" then
         --  The first unit, or else a dmlp payload or nothing.
         declare
            Parsed : Internal.Codecs.MLP.Stream_Info;
         begin
            Result.Codec := (if Identifier = "A_MLP" then MLP else TrueHD);
            Internal.Codecs.MLP.Parse_Setup
              (Private_Data, Result.Codec = TrueHD, Sample_Rate, Channels, Bits, True, Parsed, Diags, Status);
            if Status /= Ok then
               return;
            end if;
            Result.Codec := (if Parsed.TrueHD then TrueHD else MLP);
            Result.Sample_Rate := Parsed.Sample_Rate;
            Result.Channels := Parsed.Channels;
            Result.Layout :=
              (Kind => PCM_Layouts.Signed_Integer, Container_Bits => Container_Of (Parsed.Bits),
               Valid_Bits => Parsed.Bits, others => <>);
            Result.Setup := Byte_Holders.To_Holder (Private_Data);
         end;
         return;
      elsif Identifier in "mp4a" | "A_AAC" | "A_AAC/MPEG2/LC" | "A_AAC/MPEG4/LC" | "A_AAC/MPEG2/MAIN"
                           | "A_AAC/MPEG4/MAIN" | "A_AAC/MPEG4/LTP" | "A_AAC/MPEG2/SSR" | "A_AAC/MPEG4/SSR"
                           | "A_AAC/MPEG2/LC/SBR" | "A_AAC/MPEG4/LC/SBR"
      then
         --  An AudioSpecificConfig (ISO/IEC 14496-3 section 1.6.2.1). The older Matroska identifiers name the
         --  profile and may leave it out.
         declare
            Config  : Internal.AAC.Configuration;
            Problem : Internal.AAC.Problem;
         begin
            Result.Codec := AAC;
            if Private_Data'Length = 0 and then Identifier not in "mp4a" | "A_AAC" then
               if Sample_Rate not in 1 .. 2 ** 24 - 1 or else Channels not in 1 .. 6 | 8 then
                  D.Add (Diags, D.Config_Bad_Private, D.Error,
                         "AAC without an AudioSpecificConfig needs a sample rate and 1 to 6 or 8 channels");
                  Status := Invalid_Argument;
                  return;
               end if;
               Result.Setup := Byte_Holders.To_Holder
                 (Internal.Codecs.AAC.Plain_Setup
                      ((if Identifier in "A_AAC/MPEG2/MAIN" | "A_AAC/MPEG4/MAIN" then Internal.AAC.Main
                        elsif Identifier = "A_AAC/MPEG4/LTP" then Internal.AAC.Long_Term
                        elsif Identifier in "A_AAC/MPEG2/SSR" | "A_AAC/MPEG4/SSR" then Internal.AAC.Scalable_Rate
                        else Internal.AAC.Low_Complexity),
                       Sample_Rate, (if Channels = 8 then 7 else Channels)));
            else
               Result.Setup := Byte_Holders.To_Holder (Private_Data);
            end if;
            Internal.AAC.Parse_Configuration (Result.Setup.Element, Config, Problem);
            if Problem /= Internal.AAC.No_Problem then
               Internal.Codecs.AAC.Report_Configuration (Problem, Diags, Status);
               return;
            end if;
            if Config.Band_Replication = Internal.AAC.Unknown and then Identifier'Length > 4
              and then Identifier (Identifier'Last - 3 .. Identifier'Last) = "/SBR"
            then
               Config.Band_Replication := Internal.AAC.Present;
            else
               Internal.AAC.Adopt_Rate (Config, Sample_Rate);
            end if;
            Result.Setup := Byte_Holders.To_Holder (Internal.AAC.Announced (Result.Setup.Element, Config));
            if Sample_Rate not in 0 | Config.Sample_Rate | Internal.AAC.Output_Rate (Config)
              or else Channels not in 0 | Config.Channels | Internal.AAC.Output_Channels (Config)
            then
               D.Add (Diags, D.Config_Mismatch, D.Warning,
                      "the AAC configuration disagrees with the container; the AAC configuration is used");
            end if;
            Result.Sample_Rate := Internal.AAC.Output_Rate (Config);
            Result.Channels := Internal.AAC.Output_Channels (Config);
         end;
         return;
      elsif Identifier = "A_VORBIS" then
         --  A_VORBIS: the identification, comment and setup headers in Xiph lacing (Matroska §5.1.4.1.28.3).
         declare
            Firsts, Lasts : Internal.Codecs.Vorbis.Bound_Array;
            Ident         : Internal.Vorbis.Identification;
         begin
            Result.Codec := Vorbis;
            Internal.Codecs.Vorbis.Unlace (Private_Data, Firsts, Lasts, Status);
            if Status /= Ok then
               D.Add (Diags, D.Config_Bad_Private, D.Error,
                      "A_VORBIS CodecPrivate must hold three Xiph-laced header packets");
               return;
            end if;
            Internal.Vorbis.Parse_Identification
              (Private_Data (Firsts (1) .. Lasts (1)), Limits.Default, Ident, Diags, Status);
            if Status /= Ok then
               return;
            end if;
            if (Sample_Rate /= 0 and then Sample_Rate /= Ident.Sample_Rate)
              or else (Channels /= 0 and then Channels /= Ident.Channels)
            then
               D.Add (Diags, D.Config_Mismatch, D.Warning,
                      "the identification header disagrees with the container; the header is used");
            end if;
            Result.Sample_Rate := Ident.Sample_Rate;
            Result.Channels := Ident.Channels;
            Result.Setup := Byte_Holders.To_Holder (Private_Data);
         end;
         return;
      elsif Identifier in "adpcm_swf" | "nellymoser" then
         Result.Codec := (if Identifier = "nellymoser" then Nellymoser else ADPCM);
         Result.Flash := True;
         if Result.Codec = Nellymoser then
            Result.Channels := 1;
         end if;
         if Sample_Rate = 0 or else Result.Channels not in 1 .. 2 then
            D.Add (Diags, D.Flash_Bad_Configuration, D.Error,
                   "Flash sound needs a sample rate and one or two channels");
            Status := Invalid_Argument;
         end if;
         return;
      elsif Identifier = "ima4" then
         Result.Codec := ADPCM;
         if Sample_Rate = 0 or else Channels = 0 then
            D.Add (Diags, D.Adpcm_Bad_Configuration, D.Error, "ADPCM needs a sample rate and a channel count");
            Status := Invalid_Argument;
         end if;
         return;
      elsif Identifier in "A_MS/ACM" | "WAVEFORMATEX" then
         declare
            Format : Internal.Containers.WAV.Format_Info;
         begin
            Internal.Containers.WAV.Parse_Format (Private_Data, Limits.Default, Format, Diags, Status);
            Result.Codec := Format.Codec;
            if Status /= Ok then
               return;
            end if;
            if (Sample_Rate /= 0 and then Sample_Rate /= Format.Sample_Rate)
              or else (Channels /= 0 and then Channels /= Format.Channels)
            then
               D.Add (Diags, D.Config_Mismatch, D.Warning,
                      "the WAVEFORMATEX disagrees with the container; the WAVEFORMATEX is used");
            end if;
            Result.Sample_Rate := Format.Sample_Rate;
            Result.Channels := Format.Channels;
            Result.Layout := Format.Layout;
            Result.Byte_Stream := Format.Framed;
            Result.Mask_Known := Format.Mask_Known;
            Result.Mask := Format.Mask;
            Result.Setup_Given := Format.Setup_Last - Format.Setup_First >= 1;
            if Format.Codec in ADPCM | WMA .. WMA_Voice then
               Result.Setup := Byte_Holders.To_Holder (Private_Data);
            elsif Format.Codec = AAC then
               Result.Setup := Byte_Holders.To_Holder
                 (if Result.Setup_Given
                  then Private_Data (Format.Setup_First .. Format.Setup_Last)
                  elsif Format.Channels in 1 .. 6 | 8 and then Format.Sample_Rate in 1 .. 2 ** 24 - 1
                  then Internal.Codecs.AAC.Plain_Setup
                    (Internal.AAC.Low_Complexity, Format.Sample_Rate,
                     (if Format.Channels = 8 then 7 else Format.Channels))
                  else Byte_Array'(1 .. 0 => 0));
            end if;
         end;
      else
         Result.Codec := Recognised (Identifier);
         if Result.Codec = Unknown_Codec then
            D.Add (Diags, D.Config_Unknown_Identifier, D.Error, "no mapping for this codec identifier");
         else
            D.Add (Diags, D.Generic_Unsupported, D.Error, Codec_Image (Result.Codec) & " is not supported");
         end if;
         Status := Unsupported_Codec;
         return;
      end if;
      if Status = Ok and then (Result.Sample_Rate = 0 or else Result.Channels = 0) then
         D.Add (Diags, D.Pcm_Bad_Layout, D.Error, "PCM needs a sample rate and a channel count");
         Status := Invalid_Argument;
      end if;
   end Map_Container;

   procedure From_Container
     (Identifier   : String;
      Private_Data : Byte_Array;
      Sample_Rate  : Natural;
      Channels     : Natural;
      Bits         : Natural;
      Result       : out Configuration;
      Diags        : out Audiolib.Diagnostics.Diagnostic_List;
      Status       : out Status_Code) is
   begin
      Map_Container (Identifier, Private_Data, Sample_Rate, Channels, Bits, Result, Diags, Status);
      if Internal.Optional_Formats.Left_Out (Result.Codec) then
         Diags := Audiolib.Diagnostics.Empty;
         Internal.Optional_Formats.Refuse (Result.Codec, Diags, Status);
      end if;
   end From_Container;

   procedure Examine (Config : in out Configuration; Packet : Byte_Array) is
      Parsed  : Internal.AAC.Configuration;
      Problem : Internal.AAC.Problem;
      From    : Byte_Offset := Packet'First;
   begin
      if Config.Codec = WavPack then
         declare
            use type Internal.WavPack.Problem;
            use type Descriptions.Sample_Kind;
            Stream  : Internal.WavPack.Stream_Info;
            Samples : Natural;
            Result  : Internal.WavPack.Problem;
         begin
            Internal.Codecs.WavPack.Examine (Packet, Samples, Stream, Result);
            if Result = Internal.WavPack.No_Problem then
               Config.Layout :=
                 (Kind           => (if Stream.Kind = Descriptions.Float_Samples then Audiolib.PCM_Layouts.IEEE_Float
                                     else Audiolib.PCM_Layouts.Signed_Integer),
                  Container_Bits => Stream.Bits, Valid_Bits => Stream.Bits, others => <>);
               Config.Mask_Known := Stream.Mask_Known;
               Config.Mask := Stream.Mask;
            end if;
         end;
         return;
      elsif Config.Codec = DTS then
         declare
            Stream : Internal.Codecs.DTS.Stream_Info;
            Diags  : Audiolib.Diagnostics.Diagnostic_List;
            Result : Status_Code;
         begin
            Internal.Codecs.DTS.Parse_Setup
              (Packet, 0, 0, (Limits.Default with delta Max_Channels => Limits.Hard_Max_Channels), False, Stream, Diags,
               Result);
            if Result = Ok then
               Config.Sample_Rate := Stream.Sample_Rate;
               Config.Channels := Stream.Layout.Count;
               Config.Setup := Byte_Holders.To_Holder (Packet);
            end if;
         end;
         return;
      elsif Config.Codec in TrueHD | MLP then
         declare
            Stream : Internal.Codecs.MLP.Stream_Info;
            Diags  : Audiolib.Diagnostics.Diagnostic_List;
            Result : Status_Code;
         begin
            Internal.Codecs.MLP.Parse_Setup (Packet, True, 0, 0, 0, False, Stream, Diags, Result);
            if Result = Ok then
               Config.Codec := (if Stream.TrueHD then TrueHD else MLP);
               Config.Sample_Rate := Stream.Sample_Rate;
               Config.Channels := Stream.Channels;
               Config.Setup := Byte_Holders.To_Holder (Packet);
            end if;
         end;
         return;
      elsif Config.Codec /= AAC or else Config.Setup.Is_Empty or else Packet'Length = 0 then
         return;
      end if;
      Internal.AAC.Parse_Configuration (Config.Setup.Element, Parsed, Problem);
      if Problem /= Internal.AAC.No_Problem then
         return;
      end if;
      declare
         Header : Internal.AAC.ADTS_Header;
         Stream : Internal.AAC.Configuration;
         Valid  : Boolean;
      begin
         Internal.AAC.Parse_ADTS (Packet, From, Header, Valid);
         if Config.Byte_Stream and then Valid then
            Internal.AAC.Configuration_Of (Header, Stream, Problem);
            if Problem /= Internal.AAC.No_Problem or else not Stream.Layout_Known or else Config.Setup_Given
              or else Stream.Sample_Rate /= Parsed.Sample_Rate
            then
               return;
            end if;
            From := From + Byte_Offset (Header.Header_Bytes);
         elsif Config.Byte_Stream and then not Config.Setup_Given then
            return;
         end if;
      end;
      if not Parsed.Layout_Known or else From > Packet'Last then
         return;
      end if;
      Internal.AAC.Examine (Parsed, Packet, From);
      Config.Setup.Replace_Element (Internal.AAC.Announced (Config.Setup.Element, Parsed));
      Config.Sample_Rate := Internal.AAC.Output_Rate (Parsed);
      Config.Channels := Internal.AAC.Output_Channels (Parsed);
   exception
      when Storage_Error =>
         null;   --  Configure will tell
   end Examine;

   function Can_Start (Config : Configuration; Packet : Byte_Array) return Boolean is
      Parsed  : Internal.AAC.Configuration;
      Problem : Internal.AAC.Problem;
   begin
      if Config.Codec /= AAC or else Config.Setup.Is_Empty or else Packet'Length = 0 then
         return True;
      end if;
      Internal.AAC.Parse_Configuration (Config.Setup.Element, Parsed, Problem);
      return Problem /= Internal.AAC.No_Problem or else Internal.AAC.Independent (Parsed, Packet (Packet'First));
   end Can_Start;

   function Latency (Config : Configuration) return Natural is
      Parsed  : Internal.AAC.Configuration;
      Problem : Internal.AAC.Problem;
   begin
      if Config.Codec = Speex then
         declare
            Stream : Internal.Codecs.Speex.Stream_Info;
            Diags  : Audiolib.Diagnostics.Diagnostic_List;
            Status : Status_Code;
         begin
            Stream.Mode := Internal.Codecs.Speex.Mode_Of (Config.Sample_Rate);
            if not Config.Setup.Is_Empty then
               Internal.Codecs.Speex.Parse_Header (Config.Setup.Element, Limits.Default, Stream, Diags, Status);
               if Status /= Ok then
                  return 0;
               end if;
            end if;
            return Internal.Speex.Decoder_Delay (Stream.Mode);
         end;
      end if;
      if Config.Codec /= AAC or else Config.Setup.Is_Empty then
         return 0;
      end if;
      Internal.AAC.Parse_Configuration (Config.Setup.Element, Parsed, Problem);
      if Problem /= Internal.AAC.No_Problem then
         return 0;
      end if;
      Internal.AAC.Adopt_Rate (Parsed, Config.Sample_Rate);
      return Internal.AAC.Latency (Parsed);
   end Latency;

   procedure Configure
     (Item   : in out Decoder;
      Config : Configuration;
      Status : out Status_Code;
      Bounds : Limits.Limits := Limits.Default)
   is
      Setup_Bytes : constant Byte_Array :=
        (if Config.Setup.Is_Empty then Byte_Array'(1 .. 0 => 0) else Config.Setup.Element);
   begin
      Free (Item.Impl);
      Item.Diags := D.Empty;
      Item.Info := (others => <>);
      if not Limits.Valid (Bounds) then
         D.Add (Item.Diags, D.Generic_Limit, D.Error, "the limit set is invalid");
         Status := Invalid_Argument;
         return;
      end if;
      if Internal.Optional_Formats.Left_Out (Config.Codec) then
         Item.Info.Codec := Config.Codec;
         Internal.Optional_Formats.Refuse (Config.Codec, Item.Diags, Status);
         return;
      end if;
      if Config.Byte_Stream then
         Item.Impl := new Internal.Codecs.Streams.Stream_Decoder;
      else
         case Config.Codec is
            when PCM =>
               Item.Impl := new Internal.Codecs.PCM.PCM_Decoder;
            when FLAC =>
               Item.Impl := new Internal.Codecs.FLAC.FLAC_Decoder;
            when Vorbis =>
               Item.Impl := new Internal.Codecs.Vorbis.Vorbis_Decoder;
            when Opus =>
               Item.Impl := new Internal.Codecs.Opus.Opus_Decoder;
            when AAC =>
               Item.Impl := new Internal.Codecs.AAC.AAC_Decoder;
            when AC3 | EAC3 =>
               Item.Impl := new Internal.Codecs.AC3.AC3_Decoder;
            when ALAC =>
               Item.Impl := new Internal.Codecs.ALAC.ALAC_Decoder;
            when DTS =>
               Item.Impl := new Internal.Codecs.DTS.DTS_Decoder;
            when TrueHD | MLP =>
               Item.Impl := new Internal.Codecs.MLP.MLP_Decoder;
            when TTA =>
               Item.Impl := new Internal.Codecs.TTA.TTA_Decoder;
            when AMR_NB | AMR_WB =>
               Item.Impl := new Internal.Codecs.AMR.AMR_Decoder;
            when Speex =>
               Item.Impl := new Internal.Codecs.Speex.Speex_Decoder;
            when WavPack =>
               Item.Impl := new Internal.Codecs.WavPack.WavPack_Decoder;
            when ADPCM =>
               if Config.Flash then
                  Item.Impl := new Internal.Codecs.Flash.Flash_Decoder;
               else
                  Item.Impl := new Internal.Codecs.ADPCM.ADPCM_Decoder;
               end if;
            when Nellymoser =>
               Item.Impl := new Internal.Codecs.Flash.Flash_Decoder;
            when WMA .. WMA_Voice =>
               Item.Impl := new Internal.Codecs.WMA.WMA_Decoder;
            when MPEG_Audio =>
               Item.Impl := new Internal.Codecs.MPEG_Audio.MPEG_Decoder;
            when others =>
               D.Add (Item.Diags, D.Generic_Unsupported, D.Error, Codec_Image (Config.Codec) & " is not supported");
               Item.Info.Codec := Config.Codec;
               Status := Unsupported_Codec;
               return;
         end case;
      end if;
      Item.Impl.Configure
        ((Setup_Length => Setup_Bytes'Length, Codec => Config.Codec, Sample_Rate => Config.Sample_Rate,
          Channels => Config.Channels, Layout => Config.Layout,
          Setup_Given => Config.Setup_Given, Data => Setup_Bytes),
         Bounds, Item.Info, Item.Diags, Status);
      if Status /= Ok then
         Free (Item.Impl);
      elsif Config.Codec in PCM | WavPack and then Config.Mask_Known then
         --  The channel mask of an extensible wave format or a WavPack block, as the readers of files take it.
         Item.Info.Channel_Mask_Known := True;
         Item.Info.Channel_Mask := Config.Mask;
         Item.Info.Positions := Descriptions.Positions_Of_Mask (Config.Mask, Item.Info.Channels);
      end if;
   end Configure;

   function Is_Configured (Item : Decoder) return Boolean is (Item.Impl /= null);

   function Description (Item : Decoder) return Descriptions.Description is (Item.Info);

   procedure Decode
     (Item   : in out Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Status : out Status_Code) is
   begin
      Item.Diags := D.Empty;
      if Item.Impl = null then
         Into.Clear;
         Status := Invalid_State;
         return;
      end if;
      Item.Impl.Decode (Packet, Into, Item.Diags, Status);
   end Decode;

   procedure Drain (Item : in out Decoder; Into : in out Buffers.Buffer; Status : out Status_Code) is
   begin
      Item.Diags := D.Empty;
      Into.Clear;
      Status := Ok;
      if Item.Impl = null then
         Status := Invalid_State;
         return;
      end if;
      Item.Impl.Drain (Into, Status);
   end Drain;

   procedure Reset (Item : in out Decoder) is
   begin
      Item.Diags := D.Empty;
      if Item.Impl /= null then
         Item.Impl.Reset;
      end if;
   end Reset;

   function Diagnostics (Item : Decoder) return Audiolib.Diagnostics.Diagnostic_List is (Item.Diags);

   function Packet_Frames (Item : Decoder; Packet : Byte_Array) return Natural is
     (if Item.Impl = null then 0 else Item.Impl.Frames_Of (Packet));

   function Last_Placement (Item : Decoder) return Placement is
     (if Item.Impl = null then (others => <>)
      else (First_Byte => Item.Impl.Place.First_Byte, Unsettled => Item.Impl.Place.Unsettled,
            Timed => Item.Impl.Place.Timed, Early => Item.Impl.Place.Early,
            Strays => Item.Impl.Place.Strays));

   overriding procedure Finalize (Item : in out Decoder) is
   begin
      Free (Item.Impl);
   end Finalize;

end Audiolib.Decoders;
