with Audiolib.Capabilities;
with Audiolib.Decoders;
with Audiolib.Diagnostics;
with Audiolib.Encoders;
with Audiolib.Readers;
with Audiolib.Testing.DTS_Support;
with Audiolib.Testing.Support;

package body Audiolib.Testing.Test_Left_Out is

   use Audiolib.Testing.Support;
   package DG renames Audiolib.Diagnostics;
   use type Audiolib.Capabilities.Support_Level;

   overriding function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("left out formats"));

   type Codec_List is array (Positive range <>) of Codec_Id;

   Oracle : constant String := "tests/fixtures/oracle/";

   --  Files are recognised, and refused with the reason.
   procedure Files (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure Refuse (File : String; Codec : Codec_Id) is
         R : Audiolib.Readers.Reader;
         S : Status_Code;
      begin
         R.Open_Memory (DTS_Support.Load (DTS_Support.In_Tests (Oracle & File)), S);
         Check_Status (S, (if Codec = DTS then Unsupported_Feature else Unsupported_Codec), File);
         Check (not R.Is_Open, File & " is not open");
         Check ((for some K in 1 .. R.Diagnostics.Count =>
                   DG."=" (R.Diagnostics.Items (K).Code, (case Codec is
                                                             when Opus => DG.Ogg_No_Audio_Stream,
                                                             when DTS => DG.Dts_Unsupported,
                                                             when others => DG.Generic_Unsupported))),
                File & " tells why");
      end Refuse;
   begin
      Refuse ("aac_stereo_44100.aac", AAC);
      Refuse ("amr_wb_0.awb", AMR_WB);
      Refuse ("opus_celt_stereo_10ms.opus", Opus);
      Refuse ("express_51_48000.dts", DTS);
      Refuse ("../external/lossless-samples/truehd/atmos.thd", TrueHD);
   end Files;

   --  The same for the packets of other containers.
   procedure Packets (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure Refuse (Identifier : String; Setup : Byte_Array; Codec : Codec_Id) is
         Config : Audiolib.Decoders.Configuration;
         Diags  : DG.Diagnostic_List;
         S      : Status_Code;
      begin
         Audiolib.Decoders.From_Container (Identifier, Setup, 48_000, 2, 16, Config, Diags, S);
         Check_Status (S, Unsupported_Codec, Identifier);
         Check (Config.Codec = Codec, Identifier & " is recognised: " & Config.Codec'Image);
         Check_Diagnostic (Diags, DG.Generic_Unsupported, Identifier);
      end Refuse;

      Nothing : constant Byte_Array := [1 .. 0 => 0];

      --  A WAVEFORMATEX of a format tag.
      function Wave (Tag_Low, Tag_High : Byte) return Byte_Array is
        ([Tag_Low, Tag_High, 2, 0, 16#80#, 16#BB#, 0, 0, 0, 16#40#, 0, 0, 0, 16#10#, 16, 0, 18, 0, 24, 0, 3, 0, 0, 0,
          0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
   begin
      Refuse ("A_AAC", [16#11#, 16#90#], AAC);
      Refuse ("mp4a", [16#11#, 16#90#], AAC);
      Refuse ("A_OPUS", Nothing, Opus);
      Refuse ("Opus", Nothing, Opus);
      Refuse ("A_TRUEHD", Nothing, TrueHD);
      Refuse ("mlpa", Nothing, TrueHD);
      Refuse ("sawb", Nothing, AMR_WB);
      Refuse ("A_MS/ACM", Wave (16#62#, 1), WMA_Pro);
      Refuse ("A_MS/ACM", Wave (16#63#, 1), WMA_Lossless);
      Refuse ("A_MS/ACM", Wave (16#0A#, 0), WMA_Voice);
      Refuse ("A_MS/ACM", Wave (16#FF#, 0), AAC);
   end Packets;

   --  What the library says about itself agrees, for every codec and container.
   procedure Statements (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      package C renames Audiolib.Capabilities;
      Coder : Audiolib.Encoders.Encoder;
      S     : Status_Code;
   begin
      Check (not C.Patented_Formats, "the build without the patented formats");
      for Codec in Supported_Codec loop
         Check (C.Is_Patented_Format (Codec)
                = (Codec in AAC | Opus | TrueHD | AMR_WB | WMA_Pro | WMA_Lossless | WMA_Voice),
                Codec'Image & " is one of them or not");
         for Kind in Container_Kind loop
            Check (not C.Is_Patented_Format (Codec) or else C.Binding_Support (Kind, Codec) = C.Unsupported,
                   Codec'Image & " is not advertised");
         end loop;
         if C.Is_Patented_Format (Codec) then
            Check (not Audiolib.Encoders.Can_Encode (Codec), Codec'Image & " is not encoded");
         end if;
      end loop;
      Check (C.Container_Support (ADTS) = C.Unsupported, "ADTS files are not advertised");
      for Codec of Codec_List'[AAC, Opus] loop
         Coder.Configure ((Codec => Codec, others => <>), S);
         Check_Status (S, Unsupported_Codec, Codec'Image & " is refused by the encoder");
      end loop;
   end Statements;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Files'Access, "M27-01 files of the left out formats are refused");
      Register_Routine (T, Packets'Access, "M27-01 packets of the left out formats are refused");
      Register_Routine (T, Statements'Access, "M27-02 the left out formats are not advertised");
   end Register_Tests;

end Audiolib.Testing.Test_Left_Out;
