with Ada.Unchecked_Deallocation;
with Audiolib.Internal.Reads;
with Audiolib.Internal.Vorbis_Comments;

package body Audiolib.Internal.Containers.FLAC is

   use Interfaces;
   use type Byte;
   use type Byte_Offset;
   use type Byte_Array;
   use type Diagnostics.Diagnostic_Code;
   package D renames Audiolib.Diagnostics;
   package F renames Audiolib.Internal.FLAC;

   procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Array_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Buffers.Integer_Samples, Samples_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Seek_Points, Seek_Points_Access);

   --  The bytes read ahead of a frame at least, so that the cache is not refilled for every frame.
   Read_Ahead : constant := 256 * 1024;

   --  The most seek points kept: a larger table is thinned evenly.
   Max_Seek_Points : constant := 65_536;

   function Default_Positions (Channels : Channel_Count) return Descriptions.Position_Array is
      use Descriptions;
      Result : Position_Array := [others => Unassigned];
      Order  : constant array (3 .. 8) of Position_Array :=
        [3 => [Front_Left, Front_Right, Front_Center, others => Unassigned],
         4 => [Front_Left, Front_Right, Back_Left, Back_Right, others => Unassigned],
         5 => [Front_Left, Front_Right, Front_Center, Back_Left, Back_Right, others => Unassigned],
         6 => [Front_Left, Front_Right, Front_Center, Low_Frequency, Back_Left, Back_Right, others => Unassigned],
         7 => [Front_Left, Front_Right, Front_Center, Low_Frequency, Back_Center, Side_Left, Side_Right,
               others => Unassigned],
         8 => [Front_Left, Front_Right, Front_Center, Low_Frequency, Back_Left, Back_Right, Side_Left, Side_Right,
               others => Unassigned]];
   begin
      case Channels is
         when 1 => Result (1) := Mono;
         when 2 => Result (1 .. 2) := [Front_Left, Front_Right];
         when 3 .. 8 => Result := Order (Channels);
         when others => null;
      end case;
      return Result;
   end Default_Positions;

   --  The largest frame of the stream, by its verbatim coding: the bytes requested before decoding a frame.
   function Frame_Bound (Item : FLAC_Reader) return Positive is
      Verbatim : constant Long_Long_Integer :=
        8 * (Long_Long_Integer (Item.Stream.Max_Block) * 33 / 8 + 16) + 32;
      Bound    : Long_Long_Integer := Verbatim;
   begin
      if Item.Stream.Max_Frame > 0 then
         Bound := Long_Long_Integer'Min (Bound, Long_Long_Integer (Item.Stream.Max_Frame) + 16);
      end if;
      return Positive (Long_Long_Integer'Min (Bound, Long_Long_Integer (Item.Bounds.Max_Packet_Bytes)));
   end Frame_Bound;

   --  Make the cache hold the source bytes from Offset on, at least Need of them where the source has them.
   --  Index is the cache index of Offset; Available the cached bytes from there.
   procedure Ensure
     (Item      : in out FLAC_Reader;
      Offset    : Byte_Count;
      Need      : Positive;
      Index     : out Byte_Offset;
      Available : out Natural;
      Status    : out Status_Code)
   is
      Cached_End : constant Byte_Count := Item.Cache_Start + Byte_Count (Item.Cache_Length);
   begin
      Status := Ok;
      if Item.Cache /= null and then Offset >= Item.Cache_Start
        and then (Offset + Byte_Count (Need) <= Cached_End
                  or else (Item.Size_Known and then Cached_End >= Item.Size))
      then
         Index := Byte_Offset (Offset - Item.Cache_Start);
         Available := Natural (Byte_Count'Max (0, Cached_End - Offset));
         return;
      end if;
      declare
         --  Twice the need, so that a refill serves several frames even when Need is a frame bound.
         Want : Natural := Natural'Max (Natural'Min (2 * Need, Natural'Last / 2), Read_Ahead);
         Last : Byte_Offset;
      begin
         if Item.Size_Known then
            Want := Natural (Byte_Count'Min (Byte_Count (Want), Byte_Count'Max (0, Item.Size - Offset)));
         end if;
         if Item.Cache = null or else Item.Cache'Length < Want then
            Free (Item.Cache);
            Item.Cache_Length := 0;
            Item.Cache := new Byte_Array (0 .. Byte_Offset (Natural'Max (Want, Read_Ahead)) - 1);
         end if;
         Item.Cache_Start := Offset;
         Item.Cache_Length := 0;
         if Want > 0 then
            Item.Source.Read_At (Offset, Item.Cache (0 .. Byte_Offset (Want) - 1), Last, Status);
            if Status /= Ok then
               return;
            end if;
            Item.Cache_Length := Natural (Last + 1);
            if Item.Cache_Length < Want then
               --  A short read marks the end of the source.
               Item.Size := Offset + Byte_Count (Item.Cache_Length);
               Item.Size_Known := True;
            end if;
         end if;
         Index := 0;
         Available := Item.Cache_Length;
      end;
   exception
      when Storage_Error =>
         Item.Cache_Length := 0;
         Index := 0;
         Available := 0;
         Status := Out_Of_Memory;
   end Ensure;

   --  Whether the cache reaches the end of the source.
   function Cache_At_End (Item : FLAC_Reader) return Boolean is
     (Item.Size_Known and then Item.Cache_Start + Byte_Count (Item.Cache_Length) >= Item.Size);

   --  Whether a parsed header matches the stream's fixed properties.
   function Matches (Item : FLAC_Reader; Header : F.Frame_Header) return Boolean is
     (Header.Channels = Item.Stream.Channels
      and then (Header.Bits = 0 or else Header.Bits = Item.Stream.Bits)
      and then (Header.Sample_Rate = 0 or else Header.Sample_Rate = Item.Stream.Sample_Rate));

   --  The position a frame header codes, or -1 when it cannot be the position of this stream.
   function Coded_Position (Item : FLAC_Reader; Header : F.Frame_Header) return Long_Long_Integer is
   begin
      if Header.Number < Item.Base_Number then
         return -1;
      end if;
      declare
         Number : constant Long_Long_Integer := Long_Long_Integer (Header.Number - Item.Base_Number);
      begin
         --  A variable block size stream codes sample numbers; so did old ones without the blocking bit, whose
         --  STREAMINFO block sizes differ (RFC 9639 Appendix B.1).
         if Header.Variable or else Item.Stream.Min_Block /= Item.Stream.Max_Block then
            return Number;
         else
            return Number * Long_Long_Integer (Item.Stream.Max_Block);
         end if;
      end;
   end Coded_Position;

   --  Search from Offset for the next frame header that parses, passes its CRC-8 and matches the stream.
   --  Found is its offset, or the end of the source.
   procedure Find_Frame
     (Item   : in out FLAC_Reader;
      Offset : Byte_Count;
      Limit  : Byte_Count;
      Found  : out Byte_Count;
      Header : out F.Frame_Header;
      Status : out Status_Code)
   is
      Pos       : Byte_Count := Offset;
      Index     : Byte_Offset;
      Available : Natural;
      Code      : D.Diagnostic_Code;
      S         : Status_Code;
   begin
      Header := (others => <>);
      Found := Limit;
      Status := Ok;
      while Pos + 1 < Limit loop
         Ensure (Item, Pos, 64 * 1024, Index, Available, Status);
         if Status /= Ok then
            return;
         end if;
         exit when Available < 2;
         declare
            Data   : Byte_Array renames Item.Cache (0 .. Byte_Offset (Item.Cache_Length) - 1);
            At_End : constant Boolean := Cache_At_End (Item);
            Stop   : constant Byte_Offset :=
              Index + Byte_Offset (Long_Long_Integer'Min (Long_Long_Integer (Available),
                                                         Long_Long_Integer (Limit - Pos))) - 2;
            K      : Byte_Offset := Index;
         begin
            while K <= Stop loop
               if F.Is_Sync (Data, K) then
                  --  A header is at most 16 bytes: near the end of the cache, refill from the sync code.
                  exit when Data'Last - K < 16 and then not At_End and then K > Index;
                  F.Parse_Header (Data, K, Header, Code, S);
                  if S = Ok and then Matches (Item, Header) then
                     Found := Pos + Byte_Count (K - Index);
                     return;
                  end if;
               end if;
               K := K + 1;
            end loop;
            Pos := Pos + Byte_Count'Max (1, Byte_Count (K - Index));
         end;
      end loop;
      Found := Limit;
   end Find_Frame;

   --  Feed the block in Work to the MD5 of the stream (RFC 9639 §8.2: interleaved, signed little-endian, each
   --  sample in whole bytes).
   procedure Update_MD5 (Item : in out FLAC_Reader) is
      Width : constant Positive := (Item.Stream.Bits + 7) / 8;
      Pos   : Byte_Offset := 0;
   begin
      for N in 0 .. Item.Block - 1 loop
         for C in 1 .. Item.Stream.Channels loop
            declare
               V : Unsigned_32 := Unsigned_32'Mod (Integer_64 (F.Sample (Item.Work, C, N)));
            begin
               for K in 1 .. Width loop
                  Item.MD5_Bytes (Pos) := Byte (V and 16#FF#);
                  V := Shift_Right (V, 8);
                  Pos := Pos + 1;
               end loop;
            end;
         end loop;
      end loop;
      GNAT.MD5.Update (Item.MD5, Item.MD5_Bytes (0 .. Pos - 1));
   end Update_MD5;

   --  Resynchronise after a damaged frame at Offset: continue at the next frame header.
   procedure Resync (Item : in out FLAC_Reader; Offset : Byte_Count; Diags : in out D.Diagnostic_List) is
      Found  : Byte_Count;
      Header : F.Frame_Header;
      S      : Status_Code;
   begin
      Item.MD5_Active := False;
      Find_Frame (Item, Offset + 1, (if Item.Size_Known then Item.Size else Byte_Count'Last), Found, Header, S);
      if S /= Ok then
         Found := (if Item.Size_Known then Item.Size else Offset + 1);
      end if;
      D.Add (Diags, D.Flac_Lost_Sync, D.Warning,
             "decoding continues" & Byte_Count'Image (Found - Offset) & " bytes later", Long_Long_Integer (Found));
      Item.Next_Offset := Found;
   end Resync;

   --  Decode the next frame into Work. Ok, End_Of_Stream, or the status of a damaged frame (decoding then
   --  continues at the next frame) or of a condition that ends the stream (Item.Failed).
   procedure Decode_Next
     (Item   : in out FLAC_Reader;
      Diags  : in out D.Diagnostic_List;
      Header : out F.Frame_Header;
      Status : out Status_Code)
   is
      Off       : constant Byte_Count := Item.Next_Offset;
      Need      : Positive := Frame_Bound (Item);
      Index     : Byte_Offset;
      Available : Natural;
      Code      : D.Diagnostic_Code;
      Next      : Byte_Offset;

      procedure Stop (Why : D.Diagnostic_Code; Result : Status_Code; Text : String) is
      begin
         D.Add (Diags, Why, D.Error, Text, Long_Long_Integer (Off));
         Item.Failed := Result;
         Item.MD5_Active := False;
         Status := Result;
      end Stop;
   begin
      Header := (others => <>);
      if Item.Failed /= Ok then
         Status := Item.Failed;
         return;
      end if;
      --  The previous block is consumed.
      Item.Decoded := Item.Decoded + Frame_Count (Item.Block);
      Item.Block := 0;
      Item.Taken := 0;
      if Item.Size_Known and then Off >= Item.Size then
         Status := End_Of_Stream;
         return;
      end if;
      loop
         Ensure (Item, Off, Need, Index, Available, Status);
         if Status /= Ok then
            D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed", Long_Long_Integer (Off));
            return;
         elsif Available = 0 then
            Status := End_Of_Stream;
            return;
         end if;
         declare
            Data   : Byte_Array renames Item.Cache (0 .. Byte_Offset (Item.Cache_Length) - 1);
            At_End : constant Boolean := Cache_At_End (Item);
         begin
            F.Parse_Header (Data, Index, Header, Code, Status);
            if Status = Truncated and then At_End then
               D.Add (Diags, D.Generic_Truncated, D.Error, "the stream ends inside a frame header",
                      Long_Long_Integer (Off));
               Item.Next_Offset := Item.Size;
               Item.MD5_Active := False;
               return;
            elsif Status /= Ok then
               D.Add (Diags, Code, D.Error, "a damaged frame header", Long_Long_Integer (Off));
               Resync (Item, Off, Diags);
               return;
            end if;
            if not Matches (Item, Header) then
               Stop (D.Flac_Property_Change, Unsupported_Feature,
                     "the channels, bit depth or sample rate change within the stream");
               return;
            elsif Header.Block_Size > Item.Stream.Max_Block then
               Stop (D.Flac_Block_Size, Malformed,
                     "a block of" & Header.Block_Size'Image & " samples exceeds the STREAMINFO maximum");
               return;
            elsif Item.Last_Small then
               Stop (D.Flac_Block_Size, Malformed, "a block of fewer than 16 samples before the last frame");
               return;
            end if;
            F.Decode_Frame (Data, Index, Header, Item.Stream.Bits, Item.Work, Next, Code, Status);
            if Status = Truncated and then not At_End then
               if Need >= Item.Bounds.Max_Packet_Bytes then
                  Stop (D.Flac_Frame_Size, Over_Limit, "a frame larger than Max_Packet_Bytes");
                  return;
               end if;
               Need := Natural'Min (Item.Bounds.Max_Packet_Bytes, 2 * Need);
            elsif Status = Truncated then
               D.Add (Diags, D.Generic_Truncated, D.Error, "the stream ends inside a frame", Long_Long_Integer (Off));
               Item.Next_Offset := Item.Size;
               Item.MD5_Active := False;
               return;
            elsif Status = Over_Limit then
               Stop (Code, Over_Limit, "the block exceeds the decoder's room");
               return;
            elsif Status /= Ok then
               D.Add (Diags, Code, D.Error, (if Status = Integrity_Error then "the frame CRC-16 differs"
                                             else "a damaged frame"), Long_Long_Integer (Off));
               Resync (Item, Off, Diags);
               return;
            else
               declare
                  Length : constant Byte_Count := Byte_Count (Next - Index);
               begin
                  if Item.Stream.Max_Frame > 0 and then Length > Byte_Count (Item.Stream.Max_Frame) then
                     Stop (D.Flac_Frame_Size, Malformed,
                           "a frame of" & Length'Image & " bytes exceeds the STREAMINFO maximum");
                     return;
                  end if;
                  if Item.Stream.Total > 0
                    and then Item.Decoded + Frame_Count (Header.Block_Size) > Item.Stream.Total
                  then
                     Stop (D.Flac_Total_Mismatch, Malformed, "the frames hold more samples than STREAMINFO states");
                     return;
                  end if;
                  Item.Next_Offset := Off + Length;
               end;
               exit;
            end if;
         end;
      end loop;
      Item.Block := Header.Block_Size;
      Item.Last_Small := Header.Block_Size < 16;
      if Item.MD5_Active then
         Update_MD5 (Item);
      end if;
      Status := Ok;
   end Decode_Next;

   overriding procedure Open
     (Item   : in out FLAC_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Head       : Byte_Array (0 .. 3);
      Got        : Natural;
      Pos        : Byte_Count;
      Mask_Known : Boolean := False;
      Mask       : Unsigned_32 := 0;

      procedure Fail (Why : D.Diagnostic_Code; Result : Status_Code; Text : String; At_Byte : Byte_Count) is
      begin
         D.Add (Diags, Why, D.Error, Text, Long_Long_Integer (At_Byte));
         Status := Result;
      end Fail;

      --  Read a seek table of Length bytes at At_Byte, thinned to Max_Seek_Points.
      procedure Read_Table (At_Byte : Byte_Count; Length : Byte_Count) is
         Count : constant Natural := Natural (Length / 18);
         Step  : constant Positive := Natural'Max (1, (Count + Max_Seek_Points - 1) / Max_Seek_Points);
         Table : Seek_Points (1 .. (Count + Step - 1) / Step);
         Kept  : Natural := 0;
         Point : Byte_Array (0 .. 17);
         S     : Status_Code;
      begin
         for K in 0 .. Count - 1 loop
            if K mod Step = 0 then
               Reads.Read_Exact (Source.all, At_Byte + Byte_Count (K) * 18, Point, Got, Diags, S);
               exit when S /= Ok;
               declare
                  Sample : constant Unsigned_64 := Reads.U64_BE (Point, 0);
                  Offset : constant Unsigned_64 := Reads.U64_BE (Point, 8);
               begin
                  exit when Sample = Unsigned_64'Last;  --  placeholders end the table
                  if Sample >= 2 ** 62 or else Offset >= 2 ** 62
                    or else (Kept > 0 and then Frame_Count (Sample) <= Table (Kept).Sample)
                  then
                     D.Add (Diags, D.Flac_Bad_Seek_Table, D.Warning, "the seek table is not ascending; it is ignored",
                            Long_Long_Integer (At_Byte));
                     return;
                  end if;
                  Kept := Kept + 1;
                  Table (Kept) := (Frame_Count (Sample), Byte_Count (Offset));
               end;
            end if;
         end loop;
         if Kept > 0 then
            Item.Table := new Seek_Points'(Table (1 .. Kept));
         end if;
      end Read_Table;
   begin
      Info := (others => <>);
      Info.Container := FLAC_Stream;
      Info.Codec := Audiolib.FLAC;
      Item.Source := Source;
      Item.Bounds := Bounds;
      Item.Size_Known := Source.Size_Known;
      Item.Size := (if Item.Size_Known then Source.Size else 0);
      Reads.Read_Exact (Source.all, Start, Head, Got, Diags, Status);
      if Status /= Ok then
         return;
      end if;
      if Head = [Character'Pos ('f'), Character'Pos ('L'), Character'Pos ('a'), Character'Pos ('C')] then
         Pos := Start + 4;
         declare
            First        : Boolean := True;
            Have_Comment : Boolean := False;
            Have_Table   : Boolean := False;
            Block_Head   : Byte_Array (0 .. 3);
         begin
            loop
               Reads.Read_Exact (Source.all, Pos, Block_Head, Got, Diags, Status);
               if Status /= Ok then
                  return;
               end if;
               declare
                  Last   : constant Boolean := Block_Head (0) >= 16#80#;
                  Kind   : constant Natural := Natural (Block_Head (0) mod 16#80#);
                  Length : constant Byte_Count := Byte_Count (Reads.U24_BE (Block_Head, 1));
                  Body_At : constant Byte_Count := Pos + 4;
               begin
                  if Item.Size_Known and then Body_At + Length > Item.Size then
                     Fail (D.Flac_Bad_Metadata, Malformed, "a metadata block leaves the file", Pos);
                     return;
                  elsif First and then Kind /= 0 then
                     Fail (D.Flac_Missing_Streaminfo, Malformed, "the first metadata block is not STREAMINFO", Pos);
                     return;
                  end if;
                  case Kind is
                     when 0 =>
                        if not First then
                           Fail (D.Flac_Bad_Metadata, Malformed, "a second STREAMINFO block", Pos);
                           return;
                        elsif Length /= F.Streaminfo_Bytes then
                           Fail (D.Flac_Bad_Streaminfo, Malformed, "a STREAMINFO block of" & Length'Image & " bytes",
                                 Pos);
                           return;
                        end if;
                        declare
                           Body_Bytes : Byte_Array (0 .. F.Streaminfo_Bytes - 1);
                        begin
                           Reads.Read_Exact (Source.all, Body_At, Body_Bytes, Got, Diags, Status);
                           if Status /= Ok then
                              return;
                           end if;
                           F.Parse_Streaminfo (Body_Bytes, Bounds, Item.Stream, Diags, Status);
                           if Status /= Ok then
                              return;
                           end if;
                        end;
                     when 3 =>
                        if Have_Table then
                           D.Add (Diags, D.Flac_Bad_Seek_Table, D.Warning, "a second seek table is ignored",
                                  Long_Long_Integer (Pos));
                        elsif Length mod 18 /= 0 then
                           D.Add (Diags, D.Flac_Bad_Seek_Table, D.Warning,
                                  "a seek table whose length is not a multiple of 18 is ignored",
                                  Long_Long_Integer (Pos));
                        else
                           Read_Table (Body_At, Length);
                        end if;
                        Have_Table := True;
                     when 4 =>
                        if Have_Comment then
                           D.Add (Diags, D.Flac_Bad_Metadata, D.Warning, "a further Vorbis comment block is ignored",
                                  Long_Long_Integer (Pos));
                        elsif Length > Byte_Count (Bounds.Max_Metadata_Bytes) then
                           D.Add (Diags, D.Tag_Limit, D.Warning,
                                  "the Vorbis comment block exceeds Max_Metadata_Bytes; it is skipped",
                                  Long_Long_Integer (Pos));
                        else
                           declare
                              Comment : Byte_Array_Access;
                           begin
                              begin
                                 Comment := new Byte_Array (0 .. Byte_Offset (Length) - 1);
                              exception
                                 when Storage_Error =>
                                    Fail (D.Out_Of_Memory_Condition, Out_Of_Memory, "the Vorbis comment block", Pos);
                                    return;
                              end;
                              Reads.Read_Exact (Source.all, Body_At, Comment.all, Got, Diags, Status);
                              if Status = Ok then
                                 Vorbis_Comments.Parse
                                   (Comment.all, Bounds, "Vorbis comment", Info, Mask_Known, Mask, Diags, Status);
                              end if;
                              Free (Comment);
                              if Status /= Ok then
                                 return;
                              end if;
                           end;
                        end if;
                        Have_Comment := True;
                     when 127 =>
                        Fail (D.Flac_Bad_Metadata, Malformed, "the forbidden metadata block type 127", Pos);
                        return;
                     when others =>
                        null;  --  padding, application, cuesheet, picture, reserved: skipped
                  end case;
                  First := False;
                  Pos := Body_At + Length;
                  exit when Last;
               end;
            end loop;
         end;
         Item.Audio_Start := Pos;
      else
         --  A stream that starts at a frame header (RFC 9639 §9: multicast); detection found the header.
         declare
            Index     : Byte_Offset;
            Available : Natural;
            Header    : F.Frame_Header;
            Code      : D.Diagnostic_Code;
         begin
            Item.Raw_Frames := True;
            Item.Audio_Start := Start;
            Ensure (Item, Start, 64, Index, Available, Status);
            if Status /= Ok then
               return;
            end if;
            F.Parse_Header (Item.Cache (0 .. Byte_Offset (Item.Cache_Length) - 1), Index, Header, Code, Status);
            if Status /= Ok then
               Fail ((if Code = D.No_Diagnostic then D.Flac_Bad_Frame_Header else Code), Malformed,
                     "neither fLaC nor a frame header", Start);
               return;
            elsif Header.Bits = 0 or else Header.Sample_Rate = 0 then
               Fail (D.Flac_Missing_Streaminfo, Malformed,
                     "a stream without STREAMINFO whose frames do not state the bit depth and rate", Start);
               return;
            elsif Header.Channels > Bounds.Max_Channels or else Header.Sample_Rate > Bounds.Max_Sample_Rate then
               Fail (D.Generic_Limit, Over_Limit, "the channels or the sample rate exceed the limits", Start);
               return;
            end if;
            Item.Stream :=
              (Min_Block   => Natural'Min (Header.Block_Size, Bounds.Max_Block_Frames),
               Max_Block   => Natural'Min (65_535, Bounds.Max_Block_Frames),
               Min_Frame   => 0,
               Max_Frame   => 0,
               Sample_Rate => Header.Sample_Rate,
               Channels    => Header.Channels,
               Bits        => Header.Bits,
               Total       => 0,
               MD5         => [others => 0],
               MD5_Known   => False);
            --  A fixed block size stream has the block size of its first frame; a variable one any up to 65535.
            if not Header.Variable then
               Item.Stream.Max_Block := Item.Stream.Min_Block;
            end if;
            Item.Base_Number := Header.Number;
            D.Add (Diags, D.Flac_Missing_Streaminfo, D.Warning,
                   "the stream starts at a frame header; it has no STREAMINFO and no MD5", Long_Long_Integer (Start));
            if Start > 0 then
               D.Add (Diags, D.Flac_Lost_Sync, D.Warning,
                      Byte_Count'Image (Start) & " bytes before the first frame were skipped", 0);
            end if;
         end;
      end if;
      --  Memory: the decoding room for eight channels, the delivery scratch and the MD5 bytes.
      declare
         Room   : constant Long_Long_Integer := Long_Long_Integer (Item.Stream.Max_Block);
         Memory : constant Long_Long_Integer := Room * (8 * 8 + 4 + 8 * 4) + Long_Long_Integer (Frame_Bound (Item));
      begin
         if Memory > Long_Long_Integer (Bounds.Max_Decoder_Memory) then
            Fail (D.Generic_Limit, Over_Limit, "the decoder would need more than Max_Decoder_Memory", Start);
            return;
         end if;
         F.Allocate (Item.Work, Item.Stream.Channels, Positive (Room), Status);
         if Status /= Ok then
            D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the decoding room");
            return;
         end if;
         Item.Scratch := new Buffers.Integer_Samples (0 .. Natural (Room) - 1);
         Item.MD5_Bytes := new Byte_Array (0 .. Byte_Offset (Room * 8 * 4) - 1);
      exception
         when Storage_Error =>
            D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the decoding buffers");
            Status := Out_Of_Memory;
            return;
      end;
      Item.Next_Offset := Item.Audio_Start;
      Item.Decoded := 0;
      Item.Block := 0;
      Item.Taken := 0;
      Item.MD5 := GNAT.MD5.Initial_Context;
      Item.MD5_Active := Item.Stream.MD5_Known;
      Info.Sample_Rate := Item.Stream.Sample_Rate;
      Info.Channels := Item.Stream.Channels;
      Info.Kind := Descriptions.Integer_Samples;
      Info.Bits_Per_Sample := Item.Stream.Bits;
      Info.Total_Known := Item.Stream.Total > 0;
      Info.Total_Frames := Item.Stream.Total;
      Info.Seekable := Item.Size_Known;
      Info.Signature_Known := Item.Stream.MD5_Known;
      Info.Channel_Mask_Known := Mask_Known;
      Info.Channel_Mask := Mask;
      Info.Positions := (if Mask_Known then Descriptions.Positions_Of_Mask (Mask, Info.Channels)
                         else Default_Positions (Info.Channels));
      Status := Ok;
   end Open;

   --  The checks at the end of the stream: the total of STREAMINFO and the MD5.
   procedure Finish (Item : in out FLAC_Reader; Diags : in out D.Diagnostic_List; Status : out Status_Code) is
      Hex : constant String := "0123456789abcdef";
      Expected : String (1 .. 32);
   begin
      Status := End_Of_Stream;
      if Item.Finished then
         return;
      end if;
      Item.Finished := True;
      if Item.Stream.Total > 0 and then Item.Decoded < Item.Stream.Total then
         D.Add (Diags, D.Flac_Total_Mismatch, D.Error,
                "the stream ends" & Frame_Count'Image (Item.Stream.Total - Item.Decoded)
                & " samples before the STREAMINFO total");
         Status := Truncated;
         return;
      end if;
      if Item.Stream.MD5_Known and then Item.MD5_Active then
         for K in 0 .. 15 loop
            Expected (2 * K + 1) := Hex (Natural (Item.Stream.MD5 (Byte_Offset (K)) / 16) + 1);
            Expected (2 * K + 2) := Hex (Natural (Item.Stream.MD5 (Byte_Offset (K)) mod 16) + 1);
         end loop;
         if GNAT.MD5.Digest (Item.MD5) /= Expected then
            D.Add (Diags, D.Flac_Md5_Mismatch, D.Error, "the decoded audio does not match the STREAMINFO MD5");
            Status := Integrity_Error;
         end if;
      else
         D.Add (Diags, D.Flac_Md5_Unchecked, D.Information,
                (if Item.Stream.MD5_Known then "the MD5 was not checked: the stream was not decoded linearly"
                 else "the stream has no MD5"));
      end if;
   end Finish;

   overriding procedure Read
     (Item       : in out FLAC_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code)
   is
      Header : F.Frame_Header;
   begin
      Into.Clear;
      if Item.Taken = Item.Block then
         Decode_Next (Item, Diags, Header, Status);
         if Status = End_Of_Stream then
            Finish (Item, Diags, Status);
            return;
         elsif Status /= Ok then
            return;
         end if;
      end if;
      declare
         Count : constant Natural :=
           Natural'Min (Natural'Min (Max_Frames, Item.Bounds.Max_Block_Frames), Item.Block - Item.Taken);
      begin
         Into.Prepare (Item.Stream.Channels, Count, Descriptions.Integer_Samples, Item.Stream.Bits, Status);
         if Status /= Ok then
            return;
         end if;
         for C in 1 .. Item.Stream.Channels loop
            F.Copy_Out (Item.Work, C, Item.Taken, Item.Scratch (0 .. Count - 1));
            Into.Put (C, 0, Item.Scratch (0 .. Count - 1));
         end loop;
         Into.Set_Frames (Count);
         Item.Taken := Item.Taken + Count;
      end;
      Status := Ok;
   end Read;

   overriding procedure Seek
     (Item   : in out FLAC_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Limit   : constant Byte_Count := (if Item.Size_Known then Item.Size else Byte_Count'Last);
      Low_At  : Byte_Count := Item.Audio_Start;
      Low     : Frame_Count := 0;
      Trusted : Boolean := True;
      Header  : F.Frame_Header;

      --  Whether a frame header at Offset parses, matches and codes position Sample.
      function Frame_At (Offset : Byte_Count; Sample : out Long_Long_Integer) return Boolean is
         Index     : Byte_Offset;
         Available : Natural;
         Code      : D.Diagnostic_Code;
         S         : Status_Code;
      begin
         Sample := -1;
         Ensure (Item, Offset, Frame_Bound (Item), Index, Available, S);
         if S /= Ok or else Available < 2 then
            return False;
         end if;
         F.Parse_Header (Item.Cache (0 .. Byte_Offset (Item.Cache_Length) - 1), Index, Header, Code, S);
         if S /= Ok or else not Matches (Item, Header) then
            return False;
         end if;
         Sample := Coded_Position (Item, Header);
         return Sample >= 0;
      end Frame_At;

      --  Restart linear decoding at Offset, which holds the frame starting at Sample.
      procedure Restart (Offset : Byte_Count; Sample : Frame_Count) is
      begin
         Item.Next_Offset := Offset;
         Item.Decoded := Sample;
         Item.Block := 0;
         Item.Taken := 0;
         Item.Last_Small := False;
         Item.Finished := False;
         Item.MD5_Active := Item.Stream.MD5_Known and then Offset = Item.Audio_Start and then Sample = 0;
         if Item.MD5_Active then
            Item.MD5 := GNAT.MD5.Initial_Context;
         end if;
      end Restart;
   begin
      if Item.Failed /= Ok then
         Status := Item.Failed;
         return;
      elsif Item.Stream.Total > 0 and then Frame > Item.Stream.Total then
         D.Add (Diags, D.Seek_Out_Of_Range, D.Error, "the target is beyond the last frame");
         Status := Invalid_Argument;
         return;
      end if;
      --  The nearest seek point at or before the target.
      if Item.Table /= null then
         for P of Item.Table.all loop
            exit when P.Sample > Frame;
            declare
               Sample : Long_Long_Integer;
            begin
               if Item.Audio_Start + P.Offset < Limit and then P.Sample > Low
                 and then Frame_At (Item.Audio_Start + P.Offset, Sample)
                 and then Sample = Long_Long_Integer (P.Sample)
               then
                  Low := P.Sample;
                  Low_At := Item.Audio_Start + P.Offset;
               end if;
            end;
         end loop;
      end if;
      --  Bisection on the coded frame positions between the anchor and the end of the source.
      if Item.Size_Known then
         declare
            High : Byte_Count := Limit;
         begin
            for Step in 1 .. 64 loop
               exit when High - Low_At <= 2 * Byte_Count (Frame_Bound (Item));
               declare
                  Middle    : constant Byte_Count := Low_At + (High - Low_At) / 2;
                  Candidate : Byte_Count;
                  Sample    : Long_Long_Integer;
                  S         : Status_Code;
               begin
                  Find_Frame (Item, Middle, High, Candidate, Header, S);
                  exit when S /= Ok;
                  if Candidate >= High or else not Frame_At (Candidate, Sample) then
                     High := Middle;
                  elsif Sample <= Long_Long_Integer (Frame) and then Sample >= Long_Long_Integer (Low) then
                     Low := Frame_Count (Sample);
                     Low_At := Candidate;
                  else
                     High := Candidate;
                  end if;
               end;
            end loop;
         end;
      end if;
      loop
         Restart (Low_At, Low);
         loop
            if Item.Decoded + Frame_Count (Item.Block) > Frame then
               Item.Taken := Natural (Frame - Item.Decoded);
               Status := Ok;
               return;
            end if;
            Decode_Next (Item, Diags, Header, Status);
            if Status = End_Of_Stream then
               if Item.Decoded = Frame then
                  Status := Ok;
               else
                  D.Add (Diags, D.Seek_Out_Of_Range, D.Error, "the target is beyond the last frame");
                  Status := Invalid_Argument;
               end if;
               return;
            elsif Status /= Ok then
               return;
            end if;
            --  A coded position that disagrees with the count from the anchor: do not trust the anchor.
            if Low_At /= Item.Audio_Start and then Coded_Position (Item, Header) /= Long_Long_Integer (Item.Decoded)
            then
               Trusted := False;
               exit;
            end if;
         end loop;
         exit when Trusted;
         Low_At := Item.Audio_Start;
         Low := 0;
         Trusted := True;
      end loop;
   end Seek;

   overriding function Position (Item : FLAC_Reader) return Frame_Count is
     (Item.Decoded + Frame_Count (Item.Taken));

   overriding procedure Finalize (Item : in out FLAC_Reader) is
   begin
      Free (Item.Cache);
      Free (Item.Scratch);
      Free (Item.MD5_Bytes);
      Free (Item.Table);
   end Finalize;

end Audiolib.Internal.Containers.FLAC;
