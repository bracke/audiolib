with Ada.Characters.Handling;

package body Audiolib.Capabilities is

   function Container_Support (Kind : Container_Kind) return Support_Level is
     (case Kind is
         when WAV                         => Verified,
         when FLAC_Stream | Ogg           => Planned,
         when RF64 | AIFF | MP3_Stream    => Unsupported,
         when Unknown_Container           => Unsupported);

   function Binding_Support (Kind : Container_Kind; Codec : Codec_Id) return Support_Level is
     (case Kind is
         when WAV | Unknown_Container =>
           (case Codec is
               when PCM            => Verified,
               when FLAC | Vorbis  => (if Kind = Unknown_Container then Planned else Unsupported),
               when others         => Unsupported),
         when FLAC_Stream => (if Codec = FLAC then Planned else Unsupported),
         when Ogg         => (if Codec in FLAC | Vorbis then Planned else Unsupported),
         when others      => Unsupported);

   function Feature_Support (Item : Feature) return Support_Level is
     (case Item is
         when Exact_Seeking | Packet_Decoding | Tags | Interleaving => Verified,
         when Integrity_Checks => Planned);

   function Verified_Profile (Kind : Container_Kind; Codec : Codec_Id) return String is
     (if Kind = WAV and then Codec = PCM then
         "PCM and IEEE float, plain and extensible: unsigned 8-bit, signed 9 to 32-bit, float 32 and 64-bit"
      elsif Kind = Unknown_Container and then Codec = PCM then
         "Matroska A_PCM and A_MS/ACM, ISO BMFF and QuickTime sowt, twos, raw, in24, in32, fl32, fl64, lpcm,"
         & " ipcm, fpcm, and WAVEFORMATEX"
      else "");

   function Level_Image (Level : Support_Level) return String is
     (Ada.Characters.Handling.To_Lower (Support_Level'Image (Level)));

end Audiolib.Capabilities;
