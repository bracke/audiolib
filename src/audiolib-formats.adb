with Audiolib.Diagnostics;
with Audiolib.Internal.AC3;
with Audiolib.Internal.DTS;
with Audiolib.Internal.DTS_Frames;
with Audiolib.Internal.FLAC;
with Audiolib.Internal.MLP;
with Audiolib.Internal.MPEG_Audio;

package body Audiolib.Formats is

   use type Byte;

   --  The bytes searched for frame headers when no signature is found.
   Scan_Bytes : constant := 64 * 1024;
   use type Byte_Offset;

   function Text (Prefix : Byte_Array; At_Byte : Natural; Length : Positive) return String is
      Result : String (1 .. Length) := [others => ' '];
   begin
      for K in 1 .. Length loop
         exit when At_Byte + K - 1 >= Prefix'Length;
         Result (K) := Character'Val (Prefix (Prefix'First + Byte_Offset (At_Byte + K - 1)));
      end loop;
      return Result;
   end Text;

   --  Whether an MPEG audio frame header is at Prefix'First.
   function MPEG_Header (Prefix : Byte_Array) return Boolean is
      Header : Internal.MPEG_Audio.Frame_Header;
      Valid  : Boolean;
   begin
      Internal.MPEG_Audio.Parse_Header (Prefix, Prefix'First, Header, Valid);
      return Valid;
   end MPEG_Header;

   --  Whether three MPEG audio frames of one stream follow each other from From.
   function MPEG_Run (Prefix : Byte_Array; From : Byte_Offset) return Boolean is
      First, Next : Internal.MPEG_Audio.Frame_Header;
      Valid       : Boolean;
      Place       : Byte_Offset := From;
   begin
      Internal.MPEG_Audio.Parse_Header (Prefix, Place, First, Valid);
      Next := First;
      for K in 1 .. 2 loop
         exit when not Valid or else Next.Frame_Bytes = 0;
         Place := Place + Byte_Offset (Next.Frame_Bytes);
         Internal.MPEG_Audio.Parse_Header (Prefix, Place, Next, Valid);
         Valid := Valid and then Internal.MPEG_Audio.Same_Stream (First, Next);
      end loop;
      return Valid and then Next.Frame_Bytes > 0;
   end MPEG_Run;

   --  Whether a FLAC frame header that passes its CRC-8 starts at From.
   function FLAC_Frame (Prefix : Byte_Array; From : Byte_Offset) return Boolean is
      Header : Internal.FLAC.Frame_Header;
      Code   : Diagnostics.Diagnostic_Code;
      Status : Status_Code;
   begin
      if not Internal.FLAC.Is_Sync (Prefix, From) then
         return False;
      end if;
      Internal.FLAC.Parse_Header (Prefix, From, Header, Code, Status);
      return Status = Ok;
   end FLAC_Frame;

   --  Whether an ADTS frame header (AAC) starts at Prefix'First.
   --  It has the twelve bits of its sync word, layer 0, one of 13 sampling rates and a length beyond its own.
   function ADTS_Header (Prefix : Byte_Array) return Boolean is
     (Prefix'Length >= 7
      and then Prefix (Prefix'First) = 16#FF#
      and then (Prefix (Prefix'First + 1) and 16#F6#) = 16#F0#
      and then (Prefix (Prefix'First + 2) / 4 and 15) <= 12
      and then Natural (Prefix (Prefix'First + 3) and 3) * 2_048 + Natural (Prefix (Prefix'First + 4)) * 8
               + Natural (Prefix (Prefix'First + 5)) / 32 > 7);

   --  Whether an AC-3 or Enhanced AC-3 frame header that starts an access unit is at Prefix'First.
   function AC3_Header (Prefix : Byte_Array) return Boolean is
      use type Internal.AC3.Problem;
      Header : Internal.AC3.Frame_Header;
      Result : Internal.AC3.Problem;
   begin
      Internal.AC3.Parse_Header (Prefix, Prefix'First, Header, Result);
      return Result in Internal.AC3.No_Problem | Internal.AC3.Reduced_Rate and then Internal.AC3.Starts_Unit (Header);
   end AC3_Header;

   --  Whether a DTS core frame, or a DTS-HD stream without a core, starts at Prefix'First.
   function DTS_Header (Prefix : Byte_Array) return Boolean is
      Header : Internal.DTS.Frame_Header;
      Result : Internal.DTS.Problem;
   begin
      Internal.DTS.Parse_Header (Prefix, Prefix'First, Header, Result);
      return Result in Internal.DTS.No_Problem | Internal.DTS.Unsupported_Problem
        or else Internal.DTS_Frames.Is_Substream (Prefix, Prefix'First);
   end DTS_Header;

   --  Whether an MLP or TrueHD unit with a major sync starts at Prefix'First.
   function MLP_Header (Prefix : Byte_Array) return Boolean is
      Length : Natural;
      Major  : Boolean;
   begin
      Internal.MLP.Measure (Prefix, Prefix'First, Length, Major);
      return Length > 0 and then Major;
   end MLP_Header;

   function Detect (Prefix : Byte_Array) return Container_Kind is
      Head : constant String := Text (Prefix, 0, 4);
   begin
      if Prefix'Length < 4 then
         return Unknown_Container;
      elsif Head = "fLaC" then
         return FLAC_Stream;
      elsif Head = "OggS" then
         return Ogg;
      elsif Prefix'Length >= 12 and then Head = "RIFF" and then Text (Prefix, 8, 4) = "WAVE" then
         return WAV;
      elsif Prefix'Length >= 12 and then Head in "RF64" | "BW64" and then Text (Prefix, 8, 4) = "WAVE" then
         return RF64;
      elsif Prefix'Length >= 12 and then Head = "FORM" and then Text (Prefix, 8, 4) in "AIFF" | "AIFC" then
         return AIFF;
      elsif Prefix'Length >= 12 and then Head = "riff" and then Prefix (Prefix'First + 4) = 16#2E#
        and then Prefix (Prefix'First + 5) = 16#91#
      then
         return Wave64;
      elsif Prefix'Length >= 8 and then Head = ".snd" and then Prefix (Prefix'First + 4) = 0 then
         return AU;
      elsif Head = "TTA1" then
         return TTA_File;
      elsif Head = "wvpk" then
         return WavPack_File;
      elsif Head = "#!AM" and then Prefix'Length >= 5 and then Text (Prefix, 0, 5) = "#!AMR" then
         return AMR_File;
      elsif Head = "caff" then
         return CAF;
      elsif Prefix'Length >= 8 and then Text (Prefix, 4, 4) = "ftyp" then
         return MP4_File;
      elsif MLP_Header (Prefix) then
         return MLP_Stream;
      elsif Text (Prefix, 0, 3) = "ID3" or else MPEG_Header (Prefix) then
         return MP3_Stream;
      elsif FLAC_Frame (Prefix, Prefix'First) then
         --  A FLAC stream that starts at a frame header (RFC 9639 §9). 16#FFF8# and 16#FFF9# have the reserved
         --  MPEG layer 0, so they are never an MPEG audio header.
         return FLAC_Stream;
      elsif ADTS_Header (Prefix) then
         --  The layer is 0 here too, and a FLAC header was ruled out by its CRC-8.
         return ADTS;
      elsif AC3_Header (Prefix) then
         return AC3_Stream;
      elsif DTS_Header (Prefix) or else (Prefix'Length >= 8 and then Text (Prefix, 0, 8) = "DTSHDHDR") then
         return DTS_Stream;
      else
         return Unknown_Container;
      end if;
   end Detect;

   procedure Detect_Source
     (Source : in out Sources.Source'Class;
      Kind   : out Container_Kind;
      Start  : out Byte_Count;
      Status : out Status_Code)
   is
      Prefix : Byte_Array (0 .. Signature_Bytes - 1) := [others => 0];
      Last   : Byte_Offset;
   begin
      Start := 0;
      Source.Read_At (0, Prefix, Last, Status);
      if Status /= Ok then
         Kind := Unknown_Container;
         return;
      end if;
      Kind := Detect (Prefix (0 .. Last));
      --  An ID3v2 tag: a ten-byte header whose size is four 7-bit bytes, then an optional ten-byte footer.
      if Kind = MP3_Stream and then Last >= 9 and then Text (Prefix, 0, 3) = "ID3"
        and then (for all K in 6 .. 9 => Prefix (Byte_Offset (K)) < 16#80#)
      then
         declare
            Size : constant Byte_Count :=
              Byte_Count (Prefix (6)) * 2 ** 21 + Byte_Count (Prefix (7)) * 2 ** 14
              + Byte_Count (Prefix (8)) * 2 ** 7 + Byte_Count (Prefix (9));
            After : constant Byte_Count := 10 + Size + (if (Prefix (5) and 16#10#) /= 0 then 10 else 0);
            Next  : Byte_Array (0 .. Signature_Bytes - 1) := [others => 0];
         begin
            Source.Read_At (After, Next, Last, Status);
            if Status /= Ok then
               Kind := Unknown_Container;
               return;
            end if;
            if Last >= 3 and then Text (Next, 0, 4) = "fLaC" then
               Kind := FLAC_Stream;
               Start := After;
            elsif Last >= 3 and then Text (Next, 0, 4) = "TTA1" then
               Kind := TTA_File;
               Start := After;
            elsif Last >= 3 and then Text (Next, 0, 4) = "wvpk" then
               Kind := WavPack_File;
               Start := After;
            elsif ADTS_Header (Next (0 .. Last)) then
               Kind := ADTS;
               Start := After;
            elsif AC3_Header (Next (0 .. Last)) then
               Kind := AC3_Stream;
               Start := After;
            elsif DTS_Header (Next (0 .. Last)) then
               Kind := DTS_Stream;
               Start := After;
            elsif MLP_Header (Next (0 .. Last)) then
               Kind := MLP_Stream;
               Start := After;
            else
               Start := After;
            end if;
         end;
      elsif Kind = Unknown_Container then
         --  An MLP or TrueHD stream that starts between two major syncs: the first one with a right checksum.
         --  An MPEG audio stream that starts within a frame: the first place with three headers in a row.
         --  A FLAC stream joined mid-way (multicast): bytes that are not a frame, then frame headers. The first
         --  header within Scan_Bytes that passes its CRC-8 is taken; the reader then verifies the frames.
         declare
            use type Internal.MLP.Failure;
            Window  : Byte_Array (0 .. Scan_Bytes - 1);
            Stream  : Internal.MLP.Stream_Info;
            Bytes   : Natural;
            Problem : Internal.MLP.Failure;
         begin
            Source.Read_At (0, Window, Last, Status);
            if Status /= Ok then
               return;
            end if;
            for K in 1 .. Last - Internal.MLP.Header_Bytes loop
               if Window (K + 4) = 16#F8# and then MLP_Header (Window (K .. Last)) then
                  Internal.MLP.Read_Sync (Window (0 .. Last), K, Stream, Bytes, Problem);
                  if Problem = Internal.MLP.Nothing then
                     Kind := MLP_Stream;
                     Start := Byte_Count (K);
                     return;
                  end if;
               end if;
            end loop;
            for K in 1 .. Last - 1 loop
               if Window (K) = 16#FF# and then MPEG_Run (Window (0 .. Last), K) then
                  Kind := MP3_Stream;
                  Start := Byte_Count (K);
                  return;
               end if;
            end loop;
            for K in 1 .. Last - 1 loop
               if FLAC_Frame (Window (0 .. Last), K) then
                  Kind := FLAC_Stream;
                  Start := Byte_Count (K);
                  return;
               end if;
            end loop;
         end;
      end if;
   end Detect_Source;

end Audiolib.Formats;
