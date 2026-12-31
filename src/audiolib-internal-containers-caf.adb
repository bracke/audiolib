with Ada.Unchecked_Conversion;
with Ada.Unchecked_Deallocation;
with Interfaces;
with Audiolib.Internal.Codecs.ADPCM;
with Audiolib.Internal.Codecs.ALAC;
with Audiolib.Internal.PCM;
with Audiolib.Internal.Text;

package body Audiolib.Internal.Containers.CAF is

   use Interfaces;
   use Audiolib.Internal.Reads;
   use type Byte;
   use type Byte_Offset;
   use type Audiolib.PCM_Layouts.Encoding;
   use type Codecs.Decoder_Access;

   package D renames Audiolib.Diagnostics;

   --  The most chunks one file may have; a longer list is treated as damage.
   Max_Chunks : constant := 65_536;

   --  The bytes of a file header and of a chunk header.
   File_Header  : constant := 8;
   Chunk_Header : constant := 12;

   --  The bytes of the packet table before the packet sizes.
   Table_Header : constant := 24;

   --  Channel layout tags: a WAVE channel mask instead of a tag, and the one tag above stereo in WAVE order.
   Tag_Bitmap  : constant := 16#0001_0000#;
   Tag_5_1_A   : constant := 16#0079_0006#;

   function To_Float is new Ada.Unchecked_Conversion (Unsigned_64, IEEE_Float_64);

   procedure Free is new Ada.Unchecked_Deallocation (Codecs.Packet_Decoder'Class, Codecs.Decoder_Access);

   overriding procedure Finalize (Item : in out CAF_Reader) is
   begin
      Free (Item.Core);
   end Finalize;

   procedure Restart (Item : in out CAF_Reader'Class; Source : not null Sources.Source_Access) is
   begin
      Item.Source := Source;
      Item.Skipped := 0;
      Item.Total := 0;
      Item.Next := 0;
      Item.Ends.Clear;
      Item.Held := -1;
      Item.Packet_Bytes := 0;
      Free (Item.Core);
   end Restart;

   procedure Set_Up_Samples
     (Item   : in out CAF_Reader'Class;
      Layout : Audiolib.PCM_Layouts.Layout;
      Size   : Byte_Count;
      Bounds : Limits.Limits;
      Info   : in out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      Info.Codec := Audiolib.PCM;
      Item.Layout := Layout;
      Item.Frame_Bytes := Audiolib.PCM_Layouts.Sample_Bytes (Layout) * Positive (Info.Channels);
      if Item.Frame_Bytes > Bounds.Max_Packet_Bytes then
         D.Add (Diags, D.Generic_Limit, D.Error, "one frame exceeds Max_Packet_Bytes");
         Status := Over_Limit;
         return;
      end if;
      Status := Ok;
      Item.Max_Block := Positive'Min (Bounds.Max_Block_Frames, Bounds.Max_Packet_Bytes / Item.Frame_Bytes);
      Info.Kind := (if Layout.Kind = Audiolib.PCM_Layouts.IEEE_Float then Descriptions.Float_Samples
                    else Descriptions.Integer_Samples);
      Info.Bits_Per_Sample := Audiolib.PCM_Layouts.Decoded_Bits (Layout);
      Info.Positions := Descriptions.Default_Positions (Info.Channels);
      Item.Total := Frame_Count (Size / Byte_Count (Item.Frame_Bytes));
      if Size mod Byte_Count (Item.Frame_Bytes) /= 0 then
         D.Add (Diags, D.Caf_Partial_Frame, D.Warning, "the audio data ends with a partial frame");
      end if;
   end Set_Up_Samples;

   procedure Set_Up_ADPCM
     (Item   : in out CAF_Reader'Class;
      Size   : Byte_Count;
      Bounds : Limits.Limits;
      Info   : in out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Bytes     : constant Positive := 34 * Positive (Info.Channels);
      Setup     : constant Codecs.Setup :=
        (Setup_Length => 0, Codec => Audiolib.ADPCM, Sample_Rate => Info.Sample_Rate, Channels => Info.Channels,
         Layout => <>, Setup_Given => False, Data => [others => 0]);
      Described : Descriptions.Description;
   begin
      Info.Codec := Audiolib.ADPCM;
      Item.Core := new Codecs.ADPCM.ADPCM_Decoder;
      Item.Core.Configure (Setup, Bounds, Described, Diags, Status);
      if Status /= Ok then
         return;
      elsif Size / Byte_Count (Bytes) > Byte_Count (Integer'Last) then
         D.Add (Diags, D.Generic_Limit, D.Error, "too many packets");
         Status := Over_Limit;
         return;
      end if;
      Info.Kind := Described.Kind;
      Info.Bits_Per_Sample := Described.Bits_Per_Sample;
      Info.Positions := Described.Positions;
      Item.Packet_Frames := 64;
      Item.Packet_Bytes := Bytes;
      Item.Total := Frame_Count (Size / Byte_Count (Bytes)) * 64;
      if Size mod Byte_Count (Bytes) /= 0 then
         D.Add (Diags, D.Caf_Partial_Frame, D.Warning, "the audio data ends with a partial packet");
      end if;
   end Set_Up_ADPCM;

   procedure Finish_Opening (Item : in out CAF_Reader'Class; Info : in out Descriptions.Description) is
   begin
      Item.Channels := Info.Channels;
      Item.Bits := Info.Bits_Per_Sample;
      Info.Total_Known := True;
      Info.Total_Frames := Item.Total;
      Info.Seekable := True;
   end Finish_Opening;

   --  Decode packet Index into Item.Block.
   procedure Hold
     (Item   : in out CAF_Reader;
      Index  : Natural;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      First : constant Byte_Count :=
        (if Item.Packet_Bytes > 0 then Byte_Count (Index) * Byte_Count (Item.Packet_Bytes)
         elsif Index = 0 then 0
         else Item.Ends (Index - 1));
      Size  : constant Byte_Count :=
        (if Item.Packet_Bytes > 0 then Byte_Count (Item.Packet_Bytes) else Item.Ends (Index) - First);
      Stop  : constant Byte_Offset := Byte_Offset (Size) - 1;
      Got   : Natural;
   begin
      if Item.Held < 0 or else Item.Held /= Index - 1 then
         Item.Core.Reset;
      end if;
      Item.Held := -1;
      Item.Bytes.Reserve (Size);
      Read_Exact (Item.Source.all, Item.Data_Start + First, Item.Bytes.Data (0 .. Stop), Got, Diags, Status);
      if Status /= Ok then
         return;
      end if;
      Item.Core.Decode (Item.Bytes.Data (0 .. Stop), Item.Block, Diags, Status);
      if Status = Ok then
         Item.Held := Index;
      end if;
   exception
      when Storage_Error =>
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the bytes of a packet");
         Status := Out_Of_Memory;
   end Hold;

   overriding procedure Open
     (Item   : in out CAF_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      pragma Unreferenced (Start);  --  Detection finds CAF only at the start of the source.

      --  A chunk's place, or none.
      type Extent is record
         Known : Boolean := False;
         First : Byte_Count := 0;
         Size  : Byte_Count := 0;
      end record;

      Got       : Natural;
      Pos       : Byte_Count := File_Header;
      Chunks    : Natural := 0;
      Finish    : Byte_Count := 0;
      Data, Cookie, Table, Speakers, Strings : Extent;

      --  The "desc" chunk.
      Format          : String (1 .. 4) := "    ";
      Flags           : Unsigned_32 := 0;
      Packet_Bytes    : Unsigned_32 := 0;
      Packet_Frames   : Unsigned_32 := 0;
      Channel_Number  : Unsigned_32 := 0;
      Sample_Bits     : Unsigned_32 := 0;

      --  The packet table's header.
      Packets   : Byte_Count := 0;
      Valid     : Frame_Count := 0;

      procedure Fail (Code : D.Diagnostic_Code; With_Status : Status_Code; Detail : String) is
      begin
         D.Add (Diags, Code, D.Error, Detail, Long_Long_Integer (Pos));
         Status := With_Status;
      end Fail;

      procedure Read_Description (Size : Byte_Count) is
         Bytes : Byte_Array (0 .. 31);
         Rate  : IEEE_Float_64;
      begin
         if Size < Bytes'Length then
            Fail (D.Caf_Bad_Format, Malformed, "a desc chunk of fewer than 32 bytes");
            return;
         end if;
         Read_Exact (Source.all, Pos + Chunk_Header, Bytes, Got, Diags, Status);
         if Status /= Ok then
            return;
         end if;
         Format := Four_CC (Bytes, 8);
         Flags := U32_BE (Bytes, 12);
         Packet_Bytes := U32_BE (Bytes, 16);
         Packet_Frames := U32_BE (Bytes, 20);
         Channel_Number := U32_BE (Bytes, 24);
         Sample_Bits := U32_BE (Bytes, 28);
         declare
            Pattern  : constant Unsigned_64 := U64_BE (Bytes, 0);
            Exponent : constant Unsigned_64 := Shift_Right (Pattern, 52);
         begin
            --  A positive rate of 1 to below 2 ** 31; this also leaves out infinities and what is not a number.
            if Exponent not in 1_023 .. 1_023 + 30 then
               Fail (D.Caf_Bad_Format, Malformed, "the sample rate is not usable");
               return;
            end if;
            Rate := To_Float (Pattern);
         end;
         Info.Sample_Rate := Natural (IEEE_Float_64'Floor (Rate));
         if IEEE_Float_64 (Info.Sample_Rate) /= Rate then
            Fail (D.Caf_Unsupported_Format, Unsupported_Feature, "a sample rate that is not a whole number");
         elsif Channel_Number = 0 then
            Fail (D.Caf_Bad_Format, Malformed, "no channels");
         elsif Channel_Number > Unsigned_32 (Bounds.Max_Channels) then
            Fail (D.Generic_Limit, Over_Limit, "more channels than Max_Channels");
         elsif Info.Sample_Rate > Bounds.Max_Sample_Rate then
            Fail (D.Generic_Limit, Over_Limit, "a sample rate above Max_Sample_Rate");
         else
            Info.Channels := Channel_Count (Channel_Number);
         end if;
      end Read_Description;

      --  The chunk list: Status Ok when desc and data were found.
      procedure Read_Chunks is
         Head : Byte_Array (0 .. Chunk_Header - 1);
         Size : Byte_Count;
         Raw  : Unsigned_64;
         Rest : Byte_Count;
      begin
         while Finish - Pos >= Chunk_Header loop
            Chunks := Chunks + 1;
            if Chunks > Max_Chunks then
               Fail (D.Generic_Limit, Over_Limit, "more than 65536 chunks");
               return;
            end if;
            Read_Exact (Source.all, Pos, Head, Got, Diags, Status);
            if Status /= Ok then
               return;
            end if;
            Rest := Finish - Pos - Chunk_Header;
            Raw := U64_BE (Head, 4);
            declare
               Id     : constant String := Four_CC (Head, 0);
               To_End : constant Boolean := Id = "data" and then Raw = Unsigned_64'Last;
            begin
               if Chunks = 1 and then Id /= "desc" then
                  Fail (D.Caf_Bad_Chunk, Malformed, "the first chunk is not desc");
                  return;
               elsif To_End then
                  --  A size of -1: the data runs to the end of the file.
                  Size := Rest;
               elsif Raw > Unsigned_64 (Rest) then
                  if Id = "data" and then not Data.Known then
                     D.Add (Diags, D.Caf_Chunk_Overflow, D.Warning, "the data chunk was cut at the end of the file",
                            Long_Long_Integer (Pos));
                     Size := Rest;
                  elsif Data.Known then
                     D.Add (Diags, D.Caf_Chunk_Overflow, D.Warning, "a chunk extends beyond the file",
                            Long_Long_Integer (Pos));
                     return;
                  else
                     Fail (D.Caf_Chunk_Overflow, Malformed, "a chunk extends beyond the file");
                     return;
                  end if;
               else
                  Size := Byte_Count (Raw);
               end if;
               declare
                  Place : constant Extent := (True, Pos + Chunk_Header, Size);
               begin
                  if Id = "desc" then
                     if Chunks = 1 then
                        Read_Description (Size);
                        if Status /= Ok then
                           return;
                        end if;
                     end if;
                  elsif Id = "data" then
                     if not Data.Known then
                        if Size < 4 then
                           Fail (D.Caf_Bad_Chunk, Malformed, "a data chunk without its edit count");
                           return;
                        end if;
                        Data := (True, Place.First + 4, Size - 4);
                     end if;
                  elsif Id = "kuki" and then not Cookie.Known then
                     Cookie := Place;
                  elsif Id = "pakt" and then not Table.Known then
                     Table := Place;
                  elsif Id = "chan" and then not Speakers.Known then
                     Speakers := Place;
                  elsif Id = "info" and then not Strings.Known then
                     Strings := Place;
                  end if;
               end;
               Pos := Pos + Chunk_Header + Size;
            end;
         end loop;
         if Chunks = 0 then
            Fail (D.Caf_Bad_Chunk, Malformed, "no desc chunk");
         elsif not Data.Known then
            Fail (D.Caf_Bad_Chunk, Malformed, "no data chunk");
         end if;
      end Read_Chunks;

      --  The fixed part of the packet table: the packets, and which frames are presented.
      procedure Read_Table_Header is
         Bytes : Byte_Array (0 .. Table_Header - 1);
         Priming : Unsigned_32;
      begin
         if Table.Size < Table_Header then
            Fail (D.Caf_Bad_Packet_Table, Malformed, "a packet table of fewer than 24 bytes");
            return;
         end if;
         Read_Exact (Source.all, Table.First, Bytes, Got, Diags, Status);
         if Status /= Ok then
            return;
         end if;
         Priming := U32_BE (Bytes, 16);
         if U64_BE (Bytes, 0) > Unsigned_64 (Byte_Count'Last) or else U64_BE (Bytes, 8) >= 2 ** 62
           or else Priming >= 2 ** 31
         then
            Fail (D.Caf_Bad_Packet_Table, Malformed, "a negative or huge number in the packet table");
            return;
         end if;
         Packets := Byte_Count (U64_BE (Bytes, 0));
         Valid := Frame_Count (U64_BE (Bytes, 8));
         Item.Skipped := Frame_Count (Priming);
      end Read_Table_Header;

      --  The size of every packet: numbers of 7 bits per byte, the most significant first.
      procedure Read_Packet_Sizes is
         At_Byte : Byte_Count := Table.First + Table_Header;
         Stop    : constant Byte_Count := Table.First + Table.Size;
         Total   : Byte_Count := 0;
         Size    : Byte_Count := 0;
         Digit_Count : Natural := 0;
         Window  : Byte_Array (0 .. 4_095);
      begin
         if Packets > Table.Size - Table_Header then
            Fail (D.Caf_Bad_Packet_Table, Malformed, "the packet table is too short for its packets");
            return;
         elsif Packets > Bounds.Max_Decoder_Memory / 8 or else Packets > Byte_Count (Integer'Last) then
            Fail (D.Generic_Limit, Over_Limit, "the packet table exceeds Max_Decoder_Memory");
            return;
         end if;
         Item.Ends.Reserve_Capacity (Ada.Containers.Count_Type (Packets));
         Sizes : while Byte_Count (Item.Ends.Length) < Packets loop
            if At_Byte = Stop then
               Fail (D.Caf_Bad_Packet_Table, Malformed, "the packet table is too short for its packets");
               return;
            end if;
            declare
               Part : constant Byte_Offset := Byte_Offset (Byte_Count'Min (Window'Length, Stop - At_Byte));
            begin
               Read_Exact (Source.all, At_Byte, Window (0 .. Part - 1), Got, Diags, Status);
               if Status /= Ok then
                  return;
               end if;
               for B of Window (0 .. Part - 1) loop
                  Size := Size * 128 + Byte_Count (B and 16#7F#);
                  Digit_Count := Digit_Count + 1;
                  if (B and 16#80#) = 0 then
                     if Size > Data.Size - Total then
                        --  The file was cut: what is left holds the packets before.
                        D.Add (Diags, D.Caf_Bad_Packet_Table, D.Warning, "packets beyond the data chunk are left out",
                               Long_Long_Integer (At_Byte));
                        exit Sizes;
                     elsif Size > Byte_Count (Bounds.Max_Packet_Bytes) then
                        Fail (D.Generic_Limit, Over_Limit, "a packet exceeds Max_Packet_Bytes");
                        return;
                     end if;
                     Total := Total + Size;
                     Item.Ends.Append (Total);
                     exit Sizes when Byte_Count (Item.Ends.Length) = Packets;
                     Size := 0;
                     Digit_Count := 0;
                  elsif Digit_Count = 5 then
                     Fail (D.Caf_Bad_Packet_Table, Malformed, "a packet size of more than 5 bytes");
                     return;
                  end if;
               end loop;
               At_Byte := At_Byte + Byte_Count (Part);
            end;
         end loop Sizes;
      end Read_Packet_Sizes;

      --  The rest of Set_Up_PCM and Set_Up_Companded, once Item.Layout is known.
      procedure Set_Up_Frames is
      begin
         Set_Up_Samples (Item, Item.Layout, Data.Size, Bounds, Info, Diags, Status);
      end Set_Up_Frames;

      --  alaw and ulaw: one byte for each sample.
      procedure Set_Up_Companded is
      begin
         Info.Codec := Audiolib.PCM;
         if Packet_Frames /= 1 or else Packet_Bytes /= Channel_Number or else Sample_Bits /= 8 then
            Fail (D.Caf_Bad_Format, Malformed, "A-law or mu-law packets that are not one byte for each channel");
            return;
         end if;
         Item.Layout := (Kind => (if Format = "alaw" then Audiolib.PCM_Layouts.A_Law else Audiolib.PCM_Layouts.Mu_Law),
                         Container_Bits => 8, Valid_Bits => 8, Order => Audiolib.PCM_Layouts.Big_Endian);
         Set_Up_Frames;
      end Set_Up_Companded;

      procedure Set_Up_PCM is
         Width : constant Natural := Natural (Unsigned_32'Min (Sample_Bits, 65));
         Bytes : Natural;
      begin
         Info.Codec := Audiolib.PCM;
         if Packet_Frames /= 1 or else Packet_Bytes = 0 or else Packet_Bytes mod Channel_Number /= 0 or else Width = 0
         then
            Fail (D.Caf_Bad_Format, Malformed, "PCM packets that are not one frame of whole samples");
            return;
         elsif Packet_Bytes / Channel_Number > 8 or else Width > 64
           or else ((Flags and 1) = 0 and then (Packet_Bytes / Channel_Number > 4 or else Width > 32))
           or else ((Flags and 1) /= 0 and then Width not in 32 | 64)
         then
            Fail (D.Caf_Unsupported_Format, Unsupported_Feature, "a PCM sample size that is not supported");
            return;
         end if;
         Bytes := Natural (Packet_Bytes / Channel_Number);
         if Width > 8 * Bytes or else ((Flags and 1) /= 0 and then Width /= 8 * Bytes) then
            Fail (D.Caf_Bad_Format, Malformed, "more bits than a PCM sample holds");
            return;
         elsif (Width + 7) / 8 /= Bytes then
            Fail (D.Caf_Unsupported_Format, Unsupported_Feature, "PCM samples with whole bytes of padding");
            return;
         end if;
         Item.Layout :=
           (Kind           => (if (Flags and 1) /= 0 then Audiolib.PCM_Layouts.IEEE_Float
                               else Audiolib.PCM_Layouts.Signed_Integer),
            Container_Bits => 8 * Bytes,
            Valid_Bits     => Width,
            Order          => (if (Flags and 2) /= 0 then Audiolib.PCM_Layouts.Little_Endian
                               else Audiolib.PCM_Layouts.Big_Endian));
         Set_Up_Frames;
      end Set_Up_PCM;

      --  Take the length from the last packet, which may be short: FFmpeg's packet table counts it as a full one.
      procedure Find_End is
         Unused : D.Diagnostic_List;
         Result : Status_Code;
      begin
         Hold (Item, Item.Ends.Last_Index, Unused, Result);
         if Result = Ok then
            Item.Total := Item.Total
              - Frame_Count (Item.Packet_Frames - Natural'Min (Item.Block.Frames, Item.Packet_Frames));
            Valid := Frame_Count'Min (Valid, (if Item.Skipped < Item.Total then Item.Total - Item.Skipped else 0));
         elsif Result in Io_Error | Out_Of_Memory then
            Status := Result;
         end if;
      end Find_End;

      --  ima4: packets of 64 frames, 34 bytes for each channel.
      procedure Set_Up_IMA is
      begin
         Info.Codec := Audiolib.ADPCM;
         if Packet_Frames /= 64 then
            Fail (D.Caf_Bad_Format, Malformed, "ima4 packets that are not of 64 frames");
            return;
         elsif Packet_Bytes /= Unsigned_32 (34 * Info.Channels) then
            --  FFmpeg states 0 or 1. The codec knows no other size.
            D.Add (Diags, D.Caf_Bad_Format, D.Warning, "ima4 packets not of 34 bytes a channel; 34 is used");
         end if;
         Set_Up_ADPCM (Item, Data.Size, Bounds, Info, Diags, Status);
      end Set_Up_IMA;

      procedure Set_Up_ALAC is
         Described : Descriptions.Description;
      begin
         Info.Codec := Audiolib.ALAC;
         if not Cookie.Known then
            Fail (D.Caf_Bad_Format, Malformed, "ALAC without a kuki chunk");
            return;
         elsif not Table.Known then
            Fail (D.Caf_Bad_Packet_Table, Malformed, "ALAC without a packet table");
            return;
         elsif Packet_Frames = 0 then
            Fail (D.Caf_Unsupported_Format, Unsupported_Feature, "packets of varying length");
            return;
         elsif Packet_Frames > Unsigned_32 (Bounds.Max_Block_Frames) then
            Fail (D.Generic_Limit, Over_Limit, "a packet exceeds Max_Block_Frames");
            return;
         elsif Cookie.Size > Byte_Count (Bounds.Max_Setup_Bytes) then
            Fail (D.Generic_Limit, Over_Limit, "the kuki chunk exceeds Max_Setup_Bytes");
            return;
         end if;
         Item.Packet_Frames := Positive (Packet_Frames);
         declare
            Setup : Codecs.Setup :=
              (Setup_Length => Byte_Offset (Cookie.Size), Codec => Audiolib.ALAC, Sample_Rate => Info.Sample_Rate,
               Channels => Info.Channels, Layout => <>, Setup_Given => False, Data => [others => 0]);
         begin
            Read_Exact (Source.all, Cookie.First, Setup.Data, Got, Diags, Status);
            if Status /= Ok then
               return;
            end if;
            Item.Core := new Codecs.ALAC.ALAC_Decoder;
            Item.Core.Configure (Setup, Bounds, Described, Diags, Status);
            if Status /= Ok then
               return;
            end if;
         end;
         if Described.Sample_Rate /= Info.Sample_Rate or else Described.Channels /= Info.Channels then
            D.Add (Diags, D.Config_Mismatch, D.Warning,
                   "the ALAC configuration disagrees with the desc chunk; the ALAC configuration is used");
         end if;
         Info.Sample_Rate := Described.Sample_Rate;
         Info.Channels := Described.Channels;
         Info.Positions := Described.Positions;
         Info.Kind := Described.Kind;
         Info.Bits_Per_Sample := Described.Bits_Per_Sample;
         Read_Packet_Sizes;
         Item.Total := Frame_Count (Item.Ends.Length) * Frame_Count (Item.Packet_Frames);
         if Status = Ok and then not Item.Ends.Is_Empty then
            Find_End;
         end if;
      end Set_Up_ALAC;

      --  Channel positions of PCM; ALAC has its own.
      procedure Read_Speakers is
         Bytes : Byte_Array (0 .. 7);
         Tag   : Unsigned_32;
      begin
         if Speakers.Size < Bytes'Length then
            return;
         end if;
         Read_Exact (Source.all, Speakers.First, Bytes, Got, Diags, Status);
         if Status /= Ok then
            return;
         end if;
         Tag := U32_BE (Bytes, 0);
         if Tag = Tag_Bitmap then
            Info.Channel_Mask_Known := True;
            Info.Channel_Mask := U32_BE (Bytes, 4);
            Info.Positions := Descriptions.Positions_Of_Mask (Info.Channel_Mask, Info.Channels);
         elsif Info.Channels > 2 and then Tag /= Tag_5_1_A then
            --  Another order, which is not read.
            Info.Positions := [others => Descriptions.Unassigned];
         end if;
      end Read_Speakers;

      --  The "info" chunk: a count, then pairs of zero-terminated strings.
      procedure Read_Strings is
         Length : constant Byte_Count := Byte_Count'Min (Strings.Size, Byte_Count (Bounds.Max_Metadata_Bytes));
         Left   : Unsigned_32;
      begin
         if Length < 4 then
            return;
         elsif Length > 2 ** 20 then
            D.Add (Diags, D.Tag_Limit, D.Warning, "an info chunk above 1 MiB was skipped");
            return;
         end if;
         declare
            Bytes : Byte_Array (0 .. Byte_Offset (Length) - 1);
            First : Byte_Offset := 4;

            --  The end of the string at From: its zero, or one behind the bytes.
            function Stop_Of (From : Byte_Offset) return Byte_Offset is
               Place : Byte_Offset := From;
            begin
               while Place <= Bytes'Last and then Bytes (Place) /= 0 loop
                  Place := Place + 1;
               end loop;
               return Place;
            end Stop_Of;
         begin
            Read_Exact (Source.all, Strings.First, Bytes, Got, Diags, Status);
            if Status /= Ok then
               return;
            end if;
            Left := U32_BE (Bytes, 0);
            while Left > 0 and then First <= Bytes'Last loop
               declare
                  Name_Stop  : constant Byte_Offset := Stop_Of (First);
                  Value_Stop : constant Byte_Offset := (if Name_Stop < Bytes'Last then Stop_Of (Name_Stop + 1) else 0);
                  Changed, Cut, Name_Changed, Name_Cut : Boolean;
               begin
                  exit when Value_Stop = 0;
                  if Natural (Info.Tags.Length) >= Bounds.Max_Tags then
                     D.Add (Diags, D.Tag_Limit, D.Warning, "further info strings were skipped");
                     exit;
                  end if;
                  declare
                     Name  : constant String := Text.Sanitise
                       (Bytes (First .. Name_Stop - 1), Bounds.Max_Tag_Bytes, Name_Changed, Name_Cut);
                     Value : constant String := Text.Sanitise
                       (Bytes (Name_Stop + 1 .. Value_Stop - 1), Bounds.Max_Tag_Bytes, Changed, Cut);
                  begin
                     if Changed or else Name_Changed then
                        D.Add (Diags, D.Invalid_Utf8_Replaced, D.Warning, "an info string");
                     end if;
                     if Cut or else Name_Cut then
                        D.Add (Diags, D.Field_Truncated, D.Warning, "an info string");
                     end if;
                     if Name'Length > 0 then
                        Info.Tags.Append (Descriptions.Make_Tag (Name, Value));
                     end if;
                  end;
                  First := Value_Stop + 1;
                  Left := Left - 1;
               end;
            end loop;
         end;
      end Read_Strings;

      Header : Byte_Array (0 .. File_Header - 1);
   begin
      Info := (others => <>);
      Info.Container := Audiolib.CAF;
      Restart (Item, Source);
      Read_Exact (Source.all, 0, Header, Got, Diags, Status);
      if Status /= Ok then
         return;
      elsif Four_CC (Header, 0) /= "caff" then
         Fail (D.Caf_Bad_Chunk, Malformed, "not a Core Audio file");
         return;
      elsif U16_BE (Header, 4) /= 1 then
         Fail (D.Caf_Unsupported_Format, Unsupported_Feature, "a file version other than 1");
         return;
      elsif not Source.Size_Known then
         Fail (D.Caf_Unsupported_Format, Unsupported_Feature, "a Core Audio file from a source of unknown size");
         return;
      elsif Source.Size > Bounds.Max_Input_Bytes then
         Fail (D.Source_Too_Large, Over_Limit, "the source exceeds Max_Input_Bytes");
         return;
      end if;
      Finish := Source.Size;
      Read_Chunks;
      if Status /= Ok then
         return;
      end if;
      Item.Data_Start := Data.First;
      if Table.Known then
         Read_Table_Header;
         if Status /= Ok then
            return;
         end if;
      end if;
      if Format in "lpcm" | "alaw" | "ulaw" | "ima4" then
         if Format = "lpcm" then
            Set_Up_PCM;
         elsif Format = "ima4" then
            Set_Up_IMA;
         else
            Set_Up_Companded;
         end if;
         if Status = Ok and then Speakers.Known then
            Read_Speakers;
         end if;
      elsif Format = "alac" then
         Set_Up_ALAC;
      else
         Info.Codec := Audiolib.Other_Codec;
         Fail (D.Caf_Unsupported_Format, Unsupported_Codec, "a Core Audio codec other than PCM, IMA ADPCM and ALAC");
      end if;
      if Status = Ok and then Strings.Known then
         Read_Strings;
      end if;
      if Status /= Ok then
         return;
      end if;
      if Table.Known then
         if Item.Skipped > Item.Total or else Valid > Item.Total - Item.Skipped then
            D.Add (Diags, D.Caf_Bad_Packet_Table, D.Warning, "the packet table states more frames than there are");
            Item.Skipped := Frame_Count'Min (Item.Skipped, Item.Total);
            Item.Total := Item.Total - Item.Skipped;
         else
            Item.Total := Valid;
         end if;
      end if;
      Finish_Opening (Item, Info);
   exception
      when Storage_Error =>
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the packet table or the decoder");
         Status := Out_Of_Memory;
   end Open;

   procedure Read_PCM
     (Item   : in out CAF_Reader;
      Into   : in out Buffers.Buffer;
      Count  : Positive;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Size  : constant Byte_Count := Byte_Count (Count * Item.Frame_Bytes);
      Got   : Natural;
      Whole : Natural;
   begin
      Item.Bytes.Reserve (Size);
      Into.Prepare
        (Item.Channels, Count,
         (if Item.Layout.Kind = Audiolib.PCM_Layouts.IEEE_Float then Descriptions.Float_Samples
          else Descriptions.Integer_Samples),
         Audiolib.PCM_Layouts.Decoded_Bits (Item.Layout), Status);
      if Status /= Ok then
         return;
      end if;
      Read_Exact (Item.Source.all,
                  Item.Data_Start + Byte_Count (Item.Skipped + Item.Next) * Byte_Count (Item.Frame_Bytes),
                  Item.Bytes.Data (0 .. Byte_Offset (Size) - 1), Got, Diags, Status);
      if Status = Io_Error then
         return;
      end if;
      Whole := Got / Item.Frame_Bytes;
      if Whole = 0 then
         Status := Truncated;
         return;
      end if;
      Internal.PCM.Decode (Item.Layout, Item.Channels,
                           Item.Bytes.Data (0 .. Byte_Offset (Whole * Item.Frame_Bytes) - 1), Into, 0, Diags);
      Into.Set_Frames (Whole);
      Item.Next := Item.Next + Frame_Count (Whole);
      Status := Ok;
   exception
      when Storage_Error =>
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the bytes of a block");
         Status := Out_Of_Memory;
   end Read_PCM;

   overriding procedure Read
     (Item       : in out CAF_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code)
   is
      Left : constant Frame_Count := Item.Total - Item.Next;
   begin
      if Left = 0 then
         Into.Clear;
         Status := End_Of_Stream;
         return;
      elsif Item.Core = null then
         Read_PCM
           (Item, Into, Positive (Frame_Count'Min (Frame_Count (Positive'Min (Max_Frames, Item.Max_Block)), Left)),
            Diags, Status);
         return;
      end if;
      declare
         Place : constant Frame_Count := Item.Skipped + Item.Next;
         Index : constant Natural := Natural (Place / Frame_Count (Item.Packet_Frames));
         Inside : constant Natural := Natural (Place mod Frame_Count (Item.Packet_Frames));
         Count : constant Positive := Positive
           (Frame_Count'Min (Left, Frame_Count (Positive'Min (Max_Frames, Item.Packet_Frames - Inside))));
         Failed : Status_Code := Ok;
      begin
         if Item.Held /= Index then
            Hold (Item, Index, Diags, Failed);
         end if;
         if Failed in Io_Error | Out_Of_Memory then
            Status := Failed;
            return;
         end if;
         Into.Prepare (Item.Channels, Count, Descriptions.Integer_Samples, Item.Bits, Status);
         if Status /= Ok then
            return;
         end if;
         --  A damaged packet, or one with fewer frames than it should have, costs its own frames; the time after it is
         --  kept.
         if Failed /= Ok or else Item.Block.Frames < Inside + Count then
            if Failed = Ok then
               D.Add (Diags, D.Caf_Bad_Packet_Table, D.Warning, "a packet holds fewer frames than the file states",
                      Frame => Long_Long_Integer (Item.Next));
            end if;
            Item.Next := Item.Next + Frame_Count (Item.Packet_Frames - Inside);
            Item.Next := Frame_Count'Min (Item.Next, Item.Total);
            Into.Set_Frames (0);
            Status := (if Failed = Ok then Malformed else Failed);
            return;
         end if;
         for Channel in 1 .. Item.Channels loop
            declare
               Samples : Buffers.Integer_Samples (0 .. Count - 1);
            begin
               for N in Samples'Range loop
                  Samples (N) := Item.Block.Integer_Sample (Channel, Inside + N);
               end loop;
               Into.Put (Channel, 0, Samples);
            end;
         end loop;
         Into.Set_Frames (Count);
         Item.Next := Item.Next + Frame_Count (Count);
         Status := Ok;
      end;
   end Read;

   overriding procedure Seek
     (Item   : in out CAF_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      if Frame > Item.Total then
         D.Add (Diags, D.Seek_Out_Of_Range, D.Error, "the target is beyond the end",
                Frame => Long_Long_Integer (Frame));
         Status := Invalid_Argument;
         return;
      end if;
      Item.Next := Frame;
      Status := Ok;
   end Seek;

   overriding function Position (Item : CAF_Reader) return Frame_Count is (Item.Next);

end Audiolib.Internal.Containers.CAF;
