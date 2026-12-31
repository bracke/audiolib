with Ada.Unchecked_Deallocation;
with Audiolib.Internal.Codecs.ADPCM;
with Audiolib.Internal.Containers.AC3;
with Audiolib.Internal.Containers.DTS;
with Audiolib.Internal.Containers.ADTS;
with Audiolib.Internal.Containers.MPEG_Audio;
with Audiolib.Internal.PCM;
with Audiolib.Internal.Text;

package body Audiolib.Internal.Containers.WAV is

   use type Byte_Array;

   use Interfaces;
   use Audiolib.Internal.Reads;
   use type Audiolib.PCM_Layouts.Encoding;
   use type Descriptions.Sample_Kind;

   package D renames Audiolib.Diagnostics;

   --  The most chunks one file may have; a longer list is treated as damage.
   Max_Chunks : constant := 65_536;

   --  The longest "fmt " chunk read; the bytes past it carry no field audiolib uses.
   --  ADPCM may list 256 coefficient pairs.
   Max_Format_Bytes : constant := 22 + 4 * 256;

   --  The tail shared by the KSDATAFORMAT subformat GUIDs of WAVE format tags (bytes 4 .. 15).
   GUID_Tail : constant Byte_Array (0 .. 11) :=
     [16#00#, 16#00#, 16#10#, 16#00#, 16#80#, 16#00#, 16#00#, 16#AA#, 16#00#, 16#38#, 16#9B#, 16#71#];

   procedure Free is new Ada.Unchecked_Deallocation (Container_Reader'Class, Reader_Access);

   overriding procedure Read_At
     (Item   : in out Part_Source;
      Offset : Byte_Count;
      Into   : out Byte_Array;
      Last   : out Byte_Offset;
      Status : out Status_Code) is
   begin
      if Offset >= Item.Length or else Into'Length = 0 then
         Into := [others => 0];
         Last := Into'First - 1;
         Status := Ok;
      elsif Byte_Count (Into'Length) > Item.Length - Offset then
         Into := [others => 0];
         Item.Whole.Read_At
           (Item.Start + Offset, Into (Into'First .. Into'First + Byte_Offset (Item.Length - Offset) - 1), Last,
            Status);
      else
         Item.Whole.Read_At (Item.Start + Offset, Into, Last, Status);
      end if;
   end Read_At;

   overriding procedure Finalize (Item : in out WAV_Reader) is
   begin
      Free (Item.Framed);
   end Finalize;

   function Codec_Of_Tag (Tag : Natural) return Codec_Id is
     (case Tag is
         when 16#0001# | 16#0003# | 16#0006# | 16#0007# => Audiolib.PCM,
         when 16#0002# | 16#0011# => Audiolib.ADPCM,
         when 16#0050# | 16#0055# => Audiolib.MPEG_Audio,
         when 16#00FF# | 16#1600# | 16#1610# | 16#4143# | 16#706D# => AAC,
         when 16#2000# => Audiolib.AC3,
         when 16#2001# => Audiolib.DTS,
         when 16#674F# | 16#6750# | 16#6751# | 16#676F# | 16#6770# | 16#6771# => Vorbis,
         when 16#F1AC# => FLAC,
         when 16#704F# | 16#7050# => Opus,
         when 16#0057# | 16#0038# => AMR_NB,
         when 16#0058# => AMR_WB,
         when 16#A109# => Speex,
         when 16#0160# | 16#0161# => WMA,
         when 16#0162# => WMA_Pro,
         when 16#0163# => WMA_Lossless,
         when 16#000A# => WMA_Voice,
         when others => Other_Codec);

   procedure Parse_Format
     (Data   : Byte_Array;
      Bounds : Limits.Limits;
      Result : out Format_Info;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code;
      Offset : Long_Long_Integer := -1)
   is
      procedure Fail (Code : D.Diagnostic_Code; With_Status : Status_Code; Detail : String) is
      begin
         D.Add (Diags, Code, D.Error, Detail, Offset);
         Status := With_Status;
      end Fail;

      Tag       : Natural;
      Channels  : Natural;
      Rate      : Unsigned_32;
      Byte_Rate : Unsigned_32;
      Align     : Natural;
      Bits      : Natural;
      Valid     : Natural;
      Sub_Tag   : Natural;
   begin
      Result := (others => <>);
      if Data'Length < 16 then
         Fail (D.Wav_Bad_Format, Malformed, "the format is shorter than 16 bytes");
         return;
      end if;
      Tag := Natural (U16_LE (Data, 0));
      Channels := Natural (U16_LE (Data, 2));
      Rate := U32_LE (Data, 4);
      Byte_Rate := U32_LE (Data, 8);
      Align := Natural (U16_LE (Data, 12));
      Bits := Natural (U16_LE (Data, 14));
      Sub_Tag := Tag;
      Valid := Bits;
      Result.Format_Tag := Tag;
      if Tag = 16#FFFE# then
         if Data'Length < 40 or else Natural (U16_LE (Data, 16)) < 22 then
            Fail (D.Wav_Bad_Format, Malformed, "an extensible format shorter than 40 bytes");
            return;
         end if;
         Valid := Natural (U16_LE (Data, 18));
         Result.Mask_Known := True;
         Result.Mask := U32_LE (Data, 20);
         if U32_LE (Data, 24) > 16#FFFF#
           or else Data (Data'First + 28 .. Data'First + 39) /= GUID_Tail
         then
            Result.Codec := Other_Codec;
            Fail (D.Wav_Unsupported_Format, Unsupported_Codec, "an extensible subformat other than a WAVE tag");
            return;
         end if;
         Sub_Tag := Natural (U32_LE (Data, 24));
         if Valid = 0 then
            Valid := Bits;
         end if;
      end if;
      Result.Codec := Codec_Of_Tag (Sub_Tag);
      Result.Channels := Channel_Count (Natural'Min (Channels, Max_Format_Channels));
      Result.Sample_Rate := (if Rate > Unsigned_32 (Natural'Last) then Natural'Last else Natural (Rate));
      Result.Block_Align := Align;
      Result.Framed := Result.Codec in Audiolib.MPEG_Audio | Audiolib.AC3 | Audiolib.DTS | AAC;
      if Result.Codec not in Audiolib.PCM | Audiolib.ADPCM | WMA .. WMA_Voice and then not Result.Framed then
         Fail (D.Wav_Unsupported_Format, Unsupported_Codec,
               "format tag" & Sub_Tag'Image & " (" & Codec_Image (Result.Codec) & ")");
         return;
      end if;
      if Channels = 0 then
         Fail (D.Wav_Bad_Format, Malformed, "zero channels");
         return;
      elsif Channels > Bounds.Max_Channels then
         Fail (D.Generic_Limit, Over_Limit, Channels'Image & " channels exceed Max_Channels");
         return;
      elsif Rate = 0 then
         Fail (D.Wav_Bad_Format, Malformed, "a sample rate of zero");
         return;
      elsif Rate > Unsigned_32 (Bounds.Max_Sample_Rate) then
         Fail (D.Generic_Limit, Over_Limit, "the sample rate exceeds Max_Sample_Rate");
         return;
      end if;
      if Result.Framed then
         if Result.Codec = AAC and then Tag /= 16#FFFE# and then Data'Length > 18 then
            --  HEAACWAVEINFO has 12 bytes of its own before the configuration.
            Result.Setup_First := Data'First + 18 + (if Tag = 16#1610# then 12 else 0);
            Result.Setup_Last :=
              Byte_Offset'Min (Data'Last, Data'First + 17 + Byte_Offset (U16_LE (Data, 16)));
         end if;
         Status := Ok;
         return;
      elsif Result.Codec in WMA .. WMA_Voice then
         --  The decoder looks at the rest.
         Status := Ok;
         return;
      elsif Result.Codec = Audiolib.ADPCM then
         if Tag = 16#FFFE# then
            Fail (D.Wav_Unsupported_Format, Unsupported_Feature, "ADPCM in an extensible format");
            return;
         end if;
         declare
            Fault : Internal.ADPCM.Problem;
         begin
            Internal.ADPCM.Parse (Data, Result.Blocks, Fault);
            Codecs.ADPCM.Report (Fault, Diags, Status, Offset);
         end;
         if Status = Ok then
            Codecs.ADPCM.Check_Limits (Result.Blocks, Bounds, Diags, Status);
         end if;
         return;
      elsif Sub_Tag = 16#0003# then
         if Bits not in 32 | 64 then
            Fail (D.Wav_Unsupported_Format, Unsupported_Feature, Bits'Image & "-bit float samples");
            return;
         elsif Valid /= Bits then
            Fail (D.Wav_Bad_Format, Malformed, "float samples with fewer valid bits than stored");
            return;
         end if;
         Result.Layout := (Kind => Audiolib.PCM_Layouts.IEEE_Float, Container_Bits => Bits, Valid_Bits => Bits,
                           Order => Audiolib.PCM_Layouts.Little_Endian);
      elsif Sub_Tag in 16#0006# | 16#0007# then
         if Bits /= 8 or else Valid /= 8 then
            Fail (D.Wav_Bad_Format, Malformed, "A-law or mu-law samples of" & Bits'Image & " bits");
            return;
         end if;
         Result.Layout := (Kind => (if Sub_Tag = 16#0006# then Audiolib.PCM_Layouts.A_Law
                                    else Audiolib.PCM_Layouts.Mu_Law),
                           Container_Bits => 8, Valid_Bits => 8, Order => Audiolib.PCM_Layouts.Little_Endian);
      else
         declare
            Container : constant Natural := (if Tag = 16#FFFE# then Bits else (Bits + 7) / 8 * 8);
         begin
            if Bits = 0 or else Valid = 0 then
               Fail (D.Wav_Bad_Format, Malformed, "zero bits per sample");
               return;
            elsif Container > 32 or else Container mod 8 /= 0 then
               Fail (D.Wav_Unsupported_Format, Unsupported_Feature, Bits'Image & "-bit integer containers");
               return;
            elsif Valid > Container then
               Fail (D.Wav_Bad_Format, Malformed, "more valid bits than stored bits");
               return;
            end if;
            Result.Layout :=
              (Kind           => (if Container = 8 then Audiolib.PCM_Layouts.Unsigned_Integer
                                  else Audiolib.PCM_Layouts.Signed_Integer),
               Container_Bits => Container,
               Valid_Bits     => Valid,
               Order          => Audiolib.PCM_Layouts.Little_Endian);
         end;
      end if;
      if Align /= Channels * Audiolib.PCM_Layouts.Sample_Bytes (Result.Layout) then
         Fail (D.Wav_Bad_Format, Malformed, "block align" & Align'Image & " is not channels times sample bytes");
         return;
      end if;
      if Unsigned_64 (Byte_Rate) /= Unsigned_64 (Rate) * Unsigned_64 (Align) then
         D.Add (Diags, D.Wav_Bad_Format, D.Warning, "the byte rate is not the sample rate times block align",
                Offset);
      end if;
      Status := Ok;
   end Parse_Format;

   --  The tag name of a LIST INFO identifier.
   function Info_Name (Id : String) return String is
     (if Id = "INAM" then "TITLE"
      elsif Id = "IART" then "ARTIST"
      elsif Id = "IPRD" then "ALBUM"
      elsif Id = "ICMT" then "COMMENT"
      elsif Id = "ICRD" then "DATE"
      elsif Id = "IGNR" then "GENRE"
      elsif Id = "ITRK" or else Id = "IPRT" then "TRACKNUMBER"
      elsif Id = "ISFT" then "ENCODER"
      elsif Id = "ICOP" then "COPYRIGHT"
      elsif Id = "IENG" then "ENGINEER"
      elsif Id = "ISBJ" then "SUBJECT"
      elsif Id = "IKEY" then "KEYWORDS"
      else Id);

   function Printable (Id : String) return Boolean is
     (for all C of Id => C in ' ' .. '~');

   overriding procedure Open
     (Item   : in out WAV_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      pragma Unreferenced (Start);  --  Detection finds WAV only at the start of the source.
      Header     : Byte_Array (0 .. 11);
      Got        : Natural;
      Riff_End   : Byte_Count;
      Pos        : Byte_Count := 12;
      Have_Fmt   : Boolean := False;
      Have_Data  : Boolean := False;
      Data_Size  : Byte_Count := 0;
      Chunks     : Natural := 0;
      Tag_Bytes  : Natural := 0;
      Tag_Full   : Boolean := False;
      Format_Status : Status_Code := Ok;
      Stated     : Frame_Count := 0;  --  the frames of the fact chunk, or 0
      --  RF64 and BW64 (EBU Tech 3306, ITU-R BS.2088): the sizes that do not fit in 32 bits are in a ds64 chunk.
      Long       : Boolean := False;
      Long_Data  : Byte_Count := 0;
      --  Wave64: chunks are named by 16 bytes, have sizes of 64 bits that count their header, and start at multiples
      --  of 8.
      Wide       : Boolean := False;
      Lead       : Byte_Count := 8;   --  the bytes of a chunk's header
      Grid       : Byte_Count := 2;

      --  A size of 64 bits, at most a quarter of what Byte_Count holds.
      function Size_At (Bytes : Byte_Array; At_Byte : Natural) return Byte_Count is
        (Byte_Count (Interfaces.Unsigned_64'Min (U64_LE (Bytes, At_Byte), 2 ** 61)));

      --  The identifier of a Wave64 chunk that WAV has too, or "?" for others.
      function Wide_Id (Bytes : Byte_Array) return String is
        (if U64_LE (Bytes, 4) = 16#D18C_11D3_ACF3# + 16#C000# * 2 ** 48 and then U32_LE (Bytes, 12) = 16#8ADB_8E4F#
         then Four_CC (Bytes, 0) else "????");

      procedure Add_Tag (Name : String; Raw : Byte_Array; Full_Length : Natural) is
         Changed, Cut : Boolean;
         Value : constant String := Text.Sanitise (Raw, Bounds.Max_Tag_Bytes, Changed, Cut);
      begin
         if Tag_Full then
            return;
         end if;
         if Natural (Info.Tags.Length) >= Bounds.Max_Tags
           or else Tag_Bytes + Value'Length > Bounds.Max_Metadata_Bytes
         then
            D.Add (Diags, D.Tag_Limit, D.Warning, "further INFO tags were skipped");
            Tag_Full := True;
            return;
         end if;
         if Changed then
            D.Add (Diags, D.Invalid_Utf8_Replaced, D.Warning, "INFO " & Name);
         end if;
         if Cut or else Full_Length > Raw'Length then
            D.Add (Diags, D.Field_Truncated, D.Warning, "INFO " & Name);
         end if;
         Info.Tags.Append (Descriptions.Make_Tag (Name, Value));
         Tag_Bytes := Tag_Bytes + Value'Length;
      end Add_Tag;

      procedure Read_Info (First, Last : Byte_Count) is
         At_Byte : Byte_Count := First;
         Sub     : Byte_Array (0 .. 7);
         Read_Status : Status_Code;
      begin
         while At_Byte + 8 <= Last and then not Tag_Full loop
            Read_Exact (Source.all, At_Byte, Sub, Got, Diags, Read_Status);
            exit when Read_Status /= Ok;
            declare
               Id   : constant String := Four_CC (Sub, 0);
               Size : constant Byte_Count := Byte_Count (U32_LE (Sub, 4));
            begin
               exit when not Printable (Id) or else At_Byte + 8 + Size > Last;
               declare
                  Raw : Byte_Array (0 .. Byte_Offset (Byte_Count'Min (Size, Byte_Count (Bounds.Max_Tag_Bytes))) - 1);
               begin
                  Read_Exact (Source.all, At_Byte + 8, Raw, Got, Diags, Read_Status);
                  exit when Read_Status /= Ok;
                  Add_Tag (Info_Name (Id), Raw, Natural (Byte_Count'Min (Size, Byte_Count (Natural'Last))));
               end;
               At_Byte := At_Byte + 8 + Size + Size mod 2;
            end;
         end loop;
      end Read_Info;
   begin
      Info := (others => <>);
      Info.Container := Audiolib.WAV;
      Item.Source := Source;
      Read_Exact (Source.all, 0, Header, Got, Diags, Status);
      if Status /= Ok then
         return;
      end if;
      if Four_CC (Header, 0) = "riff" then
         declare
            Whole : Byte_Array (0 .. 39);
         begin
            Info.Container := Audiolib.Wave64;
            Read_Exact (Source.all, 0, Whole, Got, Diags, Status);
            if Status /= Ok then
               return;
            elsif Wide_Id (Whole (24 .. 39)) /= "wave" then
               D.Add (Diags, D.Wav_Bad_Chunk, D.Error, "not a Wave64 file", 0);
               Status := Malformed;
               return;
            end if;
            Wide := True;
            Riff_End := Size_At (Whole, 16);
            Pos := 40;
            Lead := 24;
            Grid := 8;
         end;
      elsif Four_CC (Header, 0) in "RF64" | "BW64" and then Four_CC (Header, 8) = "WAVE" then
         declare
            Sizes : Byte_Array (0 .. 35);
         begin
            Info.Container := Audiolib.RF64;
            Read_Exact (Source.all, 12, Sizes, Got, Diags, Status);
            if Status /= Ok then
               return;
            elsif Four_CC (Sizes, 0) /= "ds64" or else U32_LE (Sizes, 4) < 28 then
               D.Add (Diags, D.Wav_Bad_Chunk, D.Error, "no ds64 chunk at the start", 12);
               Status := Malformed;
               return;
            end if;
            Long := True;
            Riff_End := (if U32_LE (Header, 4) = 16#FFFF_FFFF# then 8 + Size_At (Sizes, 8)
                         else 8 + Byte_Count (U32_LE (Header, 4)));
            Long_Data := Size_At (Sizes, 16);
         end;
      elsif Four_CC (Header, 0) = "RIFF" and then Four_CC (Header, 8) = "WAVE" then
         Riff_End := 8 + Byte_Count (U32_LE (Header, 4));
      else
         D.Add (Diags, D.Wav_Bad_Chunk, D.Error, "not a RIFF WAVE file", 0);
         Status := Malformed;
         return;
      end if;
      if Source.Size_Known and then Riff_End > Source.Size then
         D.Add (Diags, D.Wav_Size_Mismatch, D.Warning, "the RIFF size exceeds the source");
         Riff_End := Source.Size;
      end if;
      if Source.Size_Known and then Source.Size > Bounds.Max_Input_Bytes then
         D.Add (Diags, D.Source_Too_Large, D.Error, "the source exceeds Max_Input_Bytes");
         Status := Over_Limit;
         return;
      end if;
      while Pos + Lead <= Riff_End loop
         Chunks := Chunks + 1;
         if Chunks > Max_Chunks then
            if Have_Fmt and then Have_Data then
               D.Add (Diags, D.Generic_Limit, D.Warning, "chunks after the first 65536 were ignored");
               exit;
            end if;
            D.Add (Diags, D.Generic_Limit, D.Error, "more than 65536 chunks");
            Status := Over_Limit;
            return;
         end if;
         declare
            Chunk : Byte_Array (0 .. Byte_Offset (Lead) - 1);
            Id    : String (1 .. 4);
            Size  : Byte_Count;
         begin
            Read_Exact (Source.all, Pos, Chunk, Got, Diags, Status);
            if Status /= Ok then
               return;
            end if;
            if Wide then
               Id := Wide_Id (Chunk);
               Size := Size_At (Chunk, 16);
               if Size < Lead then
                  D.Add (Diags, D.Wav_Bad_Chunk, D.Error, "a Wave64 chunk smaller than its header",
                         Long_Long_Integer (Pos));
                  Status := Malformed;
                  return;
               end if;
               Size := Size - Lead;
            else
               Id := Four_CC (Chunk, 0);
               Size := Byte_Count (U32_LE (Chunk, 4));
               if Long and then Id = "data" and then Size = 16#FFFF_FFFF# then
                  Size := Long_Data;
               end if;
            end if;
            if not Printable (Id) then
               if Have_Fmt and then Have_Data then
                  D.Add (Diags, D.Wav_Bad_Chunk, D.Warning, "an invalid chunk identifier ended the file",
                         Long_Long_Integer (Pos));
                  exit;
               end if;
               D.Add (Diags, D.Wav_Bad_Chunk, D.Error, "an invalid chunk identifier", Long_Long_Integer (Pos));
               Status := Malformed;
               return;
            end if;
            if Pos + Lead + Size > Riff_End then
               if Id = "data" and then not Have_Data then
                  D.Add (Diags, D.Wav_Chunk_Overflow, D.Warning, "the data chunk was cut at the end of the file",
                         Long_Long_Integer (Pos));
                  Size := Riff_End - Pos - Lead;
               elsif Have_Fmt and then Have_Data then
                  D.Add (Diags, D.Wav_Chunk_Overflow, D.Warning, "chunk " & Id & " extends beyond the file",
                         Long_Long_Integer (Pos));
                  exit;
               else
                  D.Add (Diags, D.Wav_Chunk_Overflow, D.Error, "chunk " & Id & " extends beyond the file",
                         Long_Long_Integer (Pos));
                  Status := Malformed;
                  return;
               end if;
            end if;
            if Id = "fmt " then
               if Have_Fmt then
                  D.Add (Diags, D.Wav_Duplicate_Chunk, D.Warning, "a second fmt chunk", Long_Long_Integer (Pos));
               else
                  Have_Fmt := True;
                  declare
                     Body_Bytes : Byte_Array (0 .. Byte_Offset (Byte_Count'Min (Size, Max_Format_Bytes)) - 1);
                  begin
                     Read_Exact (Source.all, Pos + Lead, Body_Bytes, Got, Diags, Status);
                     if Status /= Ok then
                        return;
                     end if;
                     Parse_Format (Body_Bytes, Bounds, Item.Format, Diags, Format_Status, Long_Long_Integer (Pos));
                     if Format_Status in Malformed | Over_Limit then
                        Status := Format_Status;
                        return;
                     elsif Item.Format.Codec in WMA .. WMA_Voice then
                        D.Add (Diags, D.Wav_Unsupported_Format, D.Error, "Windows Media Audio in a WAVE file",
                               Long_Long_Integer (Pos));
                        Format_Status := Unsupported_Codec;
                     end if;
                  end;
               end if;
            elsif Id = "data" then
               if Have_Data then
                  D.Add (Diags, D.Wav_Duplicate_Chunk, D.Warning, "a second data chunk", Long_Long_Integer (Pos));
               else
                  Have_Data := True;
                  Item.Data_Start := Pos + Lead;
                  Data_Size := Size;
               end if;
            elsif Id = "fact" and then Size >= 4 and then Stated = 0 then
               declare
                  Number : Byte_Array (0 .. 3);
               begin
                  Read_Exact (Source.all, Pos + Lead, Number, Got, Diags, Status);
                  if Status /= Ok then
                     return;
                  end if;
                  Stated := Frame_Count (U32_LE (Number, 0));
               end;
            elsif Id = "LIST" and then Size >= 4 then
               declare
                  List_Type : Byte_Array (0 .. 3);
               begin
                  Read_Exact (Source.all, Pos + 8, List_Type, Got, Diags, Status);
                  if Status /= Ok then
                     return;
                  end if;
                  if Four_CC (List_Type, 0) = "INFO" then
                     Read_Info (Pos + 12, Pos + 8 + Size);
                  end if;
               end;
            end if;
            Pos := Pos + Lead + Size;
            Pos := Pos + (Grid - Pos mod Grid) mod Grid;
         end;
      end loop;
      if not Have_Fmt then
         D.Add (Diags, D.Wav_Missing_Format, D.Error, "no fmt chunk");
         Status := Malformed;
         return;
      elsif not Have_Data then
         D.Add (Diags, D.Wav_Missing_Data, D.Error, "no data chunk");
         Status := Malformed;
         return;
      end if;
      Info.Codec := Item.Format.Codec;
      Info.Sample_Rate := Item.Format.Sample_Rate;
      Info.Channels := Item.Format.Channels;
      if Format_Status /= Ok then
         Status := Format_Status;
         return;
      end if;
      if Item.Format.Framed then
         Item.Data_Part.Whole := Source;
         Item.Data_Part.Start := Item.Data_Start;
         Item.Data_Part.Length := Data_Size;
         Free (Item.Framed);
         case Item.Format.Codec is
            when Audiolib.MPEG_Audio => Item.Framed := new Containers.MPEG_Audio.MPEG_Reader;
            when Audiolib.AC3        => Item.Framed := new Containers.AC3.AC3_Reader;
            when Audiolib.DTS        => Item.Framed := new Containers.DTS.DTS_Reader;
            when others              => Item.Framed := new Containers.ADTS.ADTS_Reader;
         end case;
         declare
            Outer : constant Descriptions.Description := Info;
         begin
            Item.Framed.Open (Item.Data_Part'Unchecked_Access, 0, Bounds, Info, Diags, Status);
            Info.Container := Outer.Container;
            Info.Tags := Outer.Tags;
         end;
         return;
      end if;
      Item.Next := 0;
      if Item.Format.Codec = Audiolib.ADPCM then
         Item.Data_Size := Data_Size;
         Item.Held := -1;
         Item.Total := Frame_Count (Data_Size / Byte_Count (Item.Format.Blocks.Block_Bytes))
           * Frame_Count (Item.Format.Blocks.Block_Frames)
           + Frame_Count (Internal.ADPCM.Frames_In
                          (Item.Format.Blocks, Natural (Data_Size mod Byte_Count (Item.Format.Blocks.Block_Bytes))));
         --  The last block is filled up; the fact chunk tells where the sound ends.
         if Stated in 1 .. Item.Total then
            Item.Total := Stated;
         end if;
         Info.Kind := Descriptions.Integer_Samples;
         Info.Bits_Per_Sample := 16;
         Info.Positions := Descriptions.Default_Positions (Info.Channels);
         Info.Total_Known := True;
         Info.Total_Frames := Item.Total;
         Info.Seekable := True;
         Status := Ok;
         return;
      end if;
      Item.Frame_Bytes := Item.Format.Block_Align;
      if Item.Frame_Bytes > Bounds.Max_Packet_Bytes then
         D.Add (Diags, D.Generic_Limit, D.Error, "one frame exceeds Max_Packet_Bytes");
         Status := Over_Limit;
         return;
      end if;
      Item.Max_Block := Positive'Min (Bounds.Max_Block_Frames, Bounds.Max_Packet_Bytes / Item.Frame_Bytes);
      Item.Total := Frame_Count (Data_Size / Byte_Count (Item.Frame_Bytes));
      if Data_Size mod Byte_Count (Item.Frame_Bytes) /= 0 then
         D.Add (Diags, D.Wav_Partial_Frame, D.Warning, "the data chunk ends with a partial frame");
      end if;
      Info.Kind := (if Item.Format.Layout.Kind = Audiolib.PCM_Layouts.IEEE_Float then Descriptions.Float_Samples
                    else Descriptions.Integer_Samples);
      Info.Bits_Per_Sample := Audiolib.PCM_Layouts.Decoded_Bits (Item.Format.Layout);
      Info.Channel_Mask_Known := Item.Format.Mask_Known;
      Info.Channel_Mask := Item.Format.Mask;
      Info.Positions := (if Item.Format.Mask_Known
                         then Descriptions.Positions_Of_Mask (Item.Format.Mask, Info.Channels)
                         else Descriptions.Default_Positions (Info.Channels));
      Info.Total_Known := True;
      Info.Total_Frames := Item.Total;
      Info.Seekable := True;
      Status := Ok;
   end Open;

   --  Read ADPCM: what the current block has left, at most Max_Frames.
   procedure Read_Blocks
     (Item       : in out WAV_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code)
   is
      Blocks : Internal.ADPCM.Block_Format renames Item.Format.Blocks;
      Index  : constant Frame_Count := Item.Next / Frame_Count (Blocks.Block_Frames);
      Inside : constant Natural := Natural (Item.Next mod Frame_Count (Blocks.Block_Frames));
      First  : constant Byte_Count := Byte_Count (Index) * Byte_Count (Blocks.Block_Bytes);
      Count  : Natural;
      Valid  : Boolean;
      Got    : Natural;
   begin
      Into.Clear;
      if Item.Next = Item.Total then
         Status := End_Of_Stream;
         return;
      end if;
      if Item.Held /= Index then
         Item.Held := -1;
         declare
            Data : Byte_Array
              (0 .. Byte_Offset (Byte_Count'Min (Byte_Count (Blocks.Block_Bytes), Item.Data_Size - First)) - 1);
            Frames : constant Natural := Internal.ADPCM.Frames_In (Blocks, Data'Length);
         begin
            Read_Exact (Item.Source.all, Item.Data_Start + First, Data, Got, Diags, Status);
            if Status /= Ok then
               return;
            end if;
            Item.Block.Prepare (Blocks.Channels, Frames, Descriptions.Integer_Samples, 16, Status);
            if Status /= Ok then
               return;
            end if;
            Internal.ADPCM.Decode (Item.Past, Blocks, Data, Item.Block, 0, Valid);
            Item.Block.Set_Frames (Frames);
            if not Valid then
               D.Add (Diags, D.Adpcm_Bad_Block, D.Warning, "a block with an invalid header is silent",
                      Long_Long_Integer (Item.Data_Start + First));
            end if;
         end;
         Item.Held := Index;
      end if;
      Count := Natural (Frame_Count'Min
        (Frame_Count (Natural'Min (Max_Frames, Item.Block.Frames - Inside)), Item.Total - Item.Next));
      Into.Prepare (Blocks.Channels, Count, Descriptions.Integer_Samples, 16, Status);
      if Status /= Ok then
         return;
      end if;
      for C in 1 .. Blocks.Channels loop
         declare
            Samples : Buffers.Integer_Samples (0 .. Count - 1);
         begin
            for N in Samples'Range loop
               Samples (N) := Item.Block.Integer_Sample (C, Inside + N);
            end loop;
            Into.Put (C, 0, Samples);
         end;
      end loop;
      Into.Set_Frames (Count);
      Item.Next := Item.Next + Frame_Count (Count);
   end Read_Blocks;

   overriding procedure Read
     (Item       : in out WAV_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code)
   is
      Kind : constant Descriptions.Sample_Kind :=
        (if Item.Format.Layout.Kind = Audiolib.PCM_Layouts.IEEE_Float then Descriptions.Float_Samples
         else Descriptions.Integer_Samples);
      Count : constant Natural :=
        Natural (Frame_Count'Min (Frame_Count (Natural'Min (Max_Frames, Item.Max_Block)), Item.Total - Item.Next));
   begin
      if Item.Framed /= null then
         Item.Framed.Read (Into, Max_Frames, Diags, Status);
         return;
      elsif Item.Format.Codec = Audiolib.ADPCM then
         Read_Blocks (Item, Into, Max_Frames, Diags, Status);
         return;
      end if;
      Into.Prepare
        (Item.Format.Channels, Count, Kind, Audiolib.PCM_Layouts.Decoded_Bits (Item.Format.Layout), Status);
      if Status /= Ok then
         return;
      end if;
      if Count = 0 then
         Status := End_Of_Stream;
         return;
      end if;
      declare
         Size : constant Byte_Count := Byte_Count (Count * Item.Frame_Bytes);
         Got  : Natural;
         Read_Status : Status_Code;
      begin
         Item.Bytes.Reserve (Size);
         Read_Exact (Item.Source.all, Item.Data_Start + Byte_Count (Item.Next) * Byte_Count (Item.Frame_Bytes),
                     Item.Bytes.Data (0 .. Byte_Offset (Size) - 1), Got, Diags, Read_Status);
         if Read_Status = Io_Error then
            Status := Io_Error;
            return;
         end if;
         declare
            Whole : constant Natural := Got / Item.Frame_Bytes;
         begin
            if Whole = 0 then
               Status := Truncated;
               return;
            end if;
            Internal.PCM.Decode (Item.Format.Layout, Item.Format.Channels,
                                 Item.Bytes.Data (0 .. Byte_Offset (Whole * Item.Frame_Bytes) - 1), Into, 0, Diags);
            Into.Set_Frames (Whole);
            Item.Next := Item.Next + Frame_Count (Whole);
            Status := Ok;
         end;
      exception
         when Storage_Error =>
            Diagnostics.Add (Diags, Diagnostics.Out_Of_Memory_Condition, Diagnostics.Error, "the bytes of a block");
            Status := Out_Of_Memory;
      end;
   end Read;

   overriding procedure Seek
     (Item   : in out WAV_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      if Item.Framed /= null then
         Item.Framed.Seek (Frame, Diags, Status);
         return;
      elsif Frame > Item.Total then
         D.Add (Diags, D.Seek_Out_Of_Range, D.Error, "the target is beyond the end",
                Frame => Long_Long_Integer (Frame));
         Status := Invalid_Argument;
         return;
      end if;
      Item.Next := Frame;
      Status := Ok;
   end Seek;

   overriding function Position (Item : WAV_Reader) return Frame_Count is
     (if Item.Framed /= null then Item.Framed.Position else Item.Next);

end Audiolib.Internal.Containers.WAV;
