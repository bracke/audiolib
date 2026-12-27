with Audiolib.Diagnostics;
with Audiolib.Internal.AAC;
with Audiolib.Internal.FLAC;

package body Audiolib.Formats is

   use type Byte;

   --  The bytes searched for a FLAC frame header when no signature is found.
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

   --  Whether the four bytes at Prefix'First are a plausible MPEG audio frame header: the 11-bit sync, a
   --  defined version and layer, a bit rate index other than 15 and a defined sample rate.
   function MPEG_Header (Prefix : Byte_Array) return Boolean is
   begin
      if Prefix'Length < 4 then
         return False;
      end if;
      declare
         B1 : constant Byte := Prefix (Prefix'First + 1);
         B2 : constant Byte := Prefix (Prefix'First + 2);
      begin
         return Prefix (Prefix'First) = 16#FF# and then B1 >= 16#E0#
           and then (B1 / 8) mod 4 /= 1 and then (B1 / 2) mod 4 /= 0
           and then B2 / 16 /= 15 and then (B2 / 4) mod 4 /= 3;
      end;
   end MPEG_Header;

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
   function ADTS_Header (Prefix : Byte_Array) return Boolean is
      Header : Internal.AAC.ADTS_Header;
      Valid  : Boolean;
   begin
      Internal.AAC.Parse_ADTS (Prefix, Prefix'First, Header, Valid);
      return Valid;
   end ADTS_Header;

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
      elsif Text (Prefix, 0, 3) = "ID3" or else MPEG_Header (Prefix) then
         return MP3_Stream;
      elsif FLAC_Frame (Prefix, Prefix'First) then
         --  A FLAC stream that starts at a frame header (RFC 9639 §9). 16#FFF8# and 16#FFF9# have the reserved
         --  MPEG layer 0, so they are never an MPEG audio header.
         return FLAC_Stream;
      elsif ADTS_Header (Prefix) then
         --  The layer is 0 here too, and a FLAC header was ruled out by its CRC-8.
         return ADTS;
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
            Next  : Byte_Array (0 .. Internal.AAC.ADTS_Header_Bytes - 1) := [others => 0];
         begin
            Source.Read_At (After, Next, Last, Status);
            if Status /= Ok then
               Kind := Unknown_Container;
               return;
            end if;
            if Last >= 3 and then Text (Next, 0, 4) = "fLaC" then
               Kind := FLAC_Stream;
               Start := After;
            elsif ADTS_Header (Next (0 .. Last)) then
               Kind := ADTS;
               Start := After;
            end if;
         end;
      elsif Kind = Unknown_Container then
         --  A FLAC stream joined mid-way (multicast): bytes that are not a frame, then frame headers. The first
         --  header within Scan_Bytes that passes its CRC-8 is taken; the reader then verifies the frames.
         declare
            Window : Byte_Array (0 .. Scan_Bytes - 1);
         begin
            Source.Read_At (0, Window, Last, Status);
            if Status /= Ok then
               return;
            end if;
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
