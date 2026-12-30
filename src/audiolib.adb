with Ada.Characters.Handling;

package body Audiolib is

   function Status_Image (Status : Status_Code) return String is
     (Ada.Characters.Handling.To_Lower (Status_Code'Image (Status)));

   function Container_Image (Kind : Container_Kind) return String is
     (case Kind is
         when Unknown_Container => "unknown",
         when WAV               => "wav",
         when FLAC_Stream       => "flac",
         when Ogg               => "ogg",
         when ADTS              => "adts",
         when AC3_Stream        => "ac3",
         when CAF               => "caf",
         when DTS_Stream        => "dts",
         when MP4_File          => "mp4",
         when RF64              => "rf64",
         when Wave64            => "w64",
         when AIFF              => "aiff",
         when AU                => "au",
         when TTA_File          => "tta",
         when WavPack_File      => "wavpack",
         when AMR_File          => "amr",
         when MLP_Stream        => "mlp",
         when MP3_Stream        => "mpeg-audio");

   function Codec_Image (Codec : Codec_Id) return String is
     (case Codec is
         when Unknown_Codec => "unknown",
         when PCM           => "pcm",
         when FLAC          => "flac",
         when Vorbis        => "vorbis",
         when Opus          => "opus",
         when Speex         => "speex",
         when Nellymoser    => "nellymoser",
         when AAC           => "aac",
         when AC3           => "ac3",
         when EAC3          => "eac3",
         when ALAC          => "alac",
         when MPEG_Audio    => "mpeg-audio",
         when ADPCM         => "adpcm",
         when DTS           => "dts",
         when TTA           => "tta",
         when WavPack       => "wavpack",
         when AMR_NB        => "amr-nb",
         when AMR_WB        => "amr-wb",
         when TrueHD        => "truehd",
         when MLP           => "mlp",
         when WMA           => "wma",
         when WMA_Pro       => "wma-pro",
         when WMA_Lossless  => "wma-lossless",
         when WMA_Voice     => "wma-voice",
         when Other_Codec   => "other");

end Audiolib;
