with AUnit.Test_Cases;
with Audiolib.Testing.Test_AAC;
with Audiolib.Testing.Test_HE_AAC;
with Audiolib.Testing.Test_AC3;
with Audiolib.Testing.Test_MPEG;
with Audiolib.Testing.Test_ADPCM;
with Audiolib.Testing.Test_Flash;
with Audiolib.Testing.Test_WMA;
with Audiolib.Testing.Test_DTS;
with Audiolib.Testing.Test_Encoders;
with Audiolib.Testing.Test_Lossy_Encoders;
with Audiolib.Testing.Test_DTS_HD;
with Audiolib.Testing.Test_ALAC;
with Audiolib.Testing.Test_Lossless;
with Audiolib.Testing.Test_MLP;
with Audiolib.Testing.Test_Speex;
with Audiolib.Testing.Test_AMR;
with Audiolib.Testing.Test_CAF;
with Audiolib.Testing.Test_Mixing;
with Audiolib.Testing.Test_MP4;
with Audiolib.Testing.Test_FLAC;
with Audiolib.Testing.Test_Foundation;
with Audiolib.Testing.Test_Ogg;
with Audiolib.Testing.Test_Opus;
with Audiolib.Testing.Test_Playback;
with Audiolib.Testing.Test_USAC;
with Audiolib.Testing.Test_Vorbis;
with Audiolib.Testing.Test_WAV;

package body Audiolib.Testing.Suite is

   procedure Add (Suite : AUnit.Test_Suites.Access_Test_Suite; Item : AUnit.Test_Cases.Test_Case_Access) is
   begin
      Suite.Add_Test (Item);
   end Add;

   function All_Tests return AUnit.Test_Suites.Access_Test_Suite is
      Result : constant AUnit.Test_Suites.Access_Test_Suite := AUnit.Test_Suites.New_Suite;
   begin
      Add (Result, new Audiolib.Testing.Test_Foundation.Test);
      Add (Result, new Audiolib.Testing.Test_WAV.Test);
      Add (Result, new Audiolib.Testing.Test_FLAC.Test);
      Add (Result, new Audiolib.Testing.Test_Ogg.Test);
      Add (Result, new Audiolib.Testing.Test_Vorbis.Test);
      Add (Result, new Audiolib.Testing.Test_Opus.Test);
      Add (Result, new Audiolib.Testing.Test_AAC.Test);
      Add (Result, new Audiolib.Testing.Test_HE_AAC.Test);
      Add (Result, new Audiolib.Testing.Test_USAC.Test);
      Add (Result, new Audiolib.Testing.Test_AC3.Test);
      Add (Result, new Audiolib.Testing.Test_MPEG.Test);
      Add (Result, new Audiolib.Testing.Test_ALAC.Test);
      Add (Result, new Audiolib.Testing.Test_CAF.Test);
      Add (Result, new Audiolib.Testing.Test_MP4.Test);
      Add (Result, new Audiolib.Testing.Test_Playback.Test);
      Add (Result, new Audiolib.Testing.Test_ADPCM.Test);
      Add (Result, new Audiolib.Testing.Test_DTS.Test);
      Add (Result, new Audiolib.Testing.Test_DTS_HD.Test);
      Add (Result, new Audiolib.Testing.Test_Lossless.Test);
      Add (Result, new Audiolib.Testing.Test_MLP.Test);
      Add (Result, new Audiolib.Testing.Test_Mixing.Test);
      Add (Result, new Audiolib.Testing.Test_Speex.Test);
      Add (Result, new Audiolib.Testing.Test_AMR.Test);
      Add (Result, new Audiolib.Testing.Test_Flash.Test);
      Add (Result, new Audiolib.Testing.Test_WMA.Test);
      Add (Result, new Audiolib.Testing.Test_Encoders.Test);
      Add (Result, new Audiolib.Testing.Test_Lossy_Encoders.Test);
      return Result;
   end All_Tests;

end Audiolib.Testing.Suite;
