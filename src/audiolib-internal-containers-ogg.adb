with Ada.Unchecked_Deallocation;
with Audiolib.Internal.Codecs.FLAC;
with Audiolib.Internal.Codecs.Opus;
with Audiolib.Internal.Codecs.Speex;
with Audiolib.Internal.Codecs.Vorbis;
with Audiolib.Internal.FLAC;
with Audiolib.Internal.Reads;
with Audiolib.Internal.Opus.Multistream;
with Audiolib.Internal.Optional_Formats;
with Audiolib.Internal.Speex;
with Audiolib.Internal.Vorbis;
with Audiolib.Internal.Vorbis_Comments;

package body Audiolib.Internal.Containers.Ogg is

   use type Byte;
   use type Byte_Array;
   use type Byte_Offset;
   use type Codecs.Decoder_Access;
   use type Descriptions.Sample_Kind;

   package D renames Audiolib.Diagnostics;
   package P renames Audiolib.Internal.Ogg;
   package F renames Audiolib.Internal.FLAC;
   use type D.Diagnostic_Code;

   Read_Ahead : constant := 256 * 1024;

   --  The byte span below which bisection gives way to a page walk.
   Search_Window : constant := 64 * 1024;

   --  The most links of a chained stream, and the most bisection steps of one search.
   Max_Links : constant := 4_096;
   Max_Steps : constant := 128;

   --  The most packets between a seek page and its granule anchor.
   Max_Anchor_Packets : constant := 4_096;

   FLAC_Magic   : constant Byte_Array := [16#7F#, 16#46#, 16#4C#, 16#41#, 16#43#];
   FLAC_Marker  : constant Byte_Array := [16#66#, 16#4C#, 16#61#, 16#43#];
   Opus_Magic   : constant Byte_Array := [16#4F#, 16#70#, 16#75#, 16#73#, 16#48#, 16#65#, 16#61#, 16#64#];

   procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Array_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Codecs.Packet_Decoder'Class, Codecs.Decoder_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Buffers.Integer_Samples, Integer_Scratch);
   procedure Free is new Ada.Unchecked_Deallocation (Buffers.Float_Samples, Float_Scratch);

   function Starts_With (Data : Byte_Array; Prefix : Byte_Array) return Boolean is
     (Data'Length >= Prefix'Length and then Data (Data'First .. Data'First + Prefix'Length - 1) = Prefix);

   --  A page's position, or -1 when it has none. No real one comes near 2 ** 62; without such values, adding the
   --  frames of a page or a codec's delay cannot overflow.
   function Granule_Of (Header : P.Page_Header) return Integer_64 is
     (if Header.Granule > 2 ** 62 then -1
      else Integer_64 (Header.Granule));

   overriding procedure Finalize (Item : in out Ogg_Reader) is
   begin
      Free (Item.Cache);
      Free (Item.Page_Body);
      Free (Item.Pending);
      Free (Item.MD5_Bytes);
      Free (Item.Ints);
      Free (Item.Floats);
      Free (Item.Decoder);
      Item.Links.Clear;
   end Finalize;

   ---------------------------------------------------------------------------------------------------------------
   --  Bytes and pages.

   --  Make Need bytes at Offset available in the cache (fewer at the end of the source).
   procedure Ensure
     (Item      : in out Ogg_Reader;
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
         Want : Natural := Natural'Max (Need, Read_Ahead);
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

   --  The page at Offset. Status: Ok (the page starts at Item.Cache (Index)); End_Of_Stream when the source
   --  ends at Offset; the Parse_Page status (Code tells which); or the status of a failed read.
   procedure Page_At
     (Item   : in out Ogg_Reader;
      Offset : Byte_Count;
      Header : out P.Page_Header;
      Index  : out Byte_Offset;
      Code   : out D.Diagnostic_Code;
      Status : out Status_Code)
   is
      Available : Natural;
   begin
      Header := (others => <>);
      Code := D.No_Diagnostic;
      Ensure (Item, Offset, P.Max_Page_Bytes, Index, Available, Status);
      if Status /= Ok then
         return;
      elsif Available = 0 then
         Status := End_Of_Stream;
         return;
      end if;
      P.Parse_Page (Item.Cache (Index .. Index + Byte_Offset (Available) - 1), Index, Header, Code, Status);
   end Page_At;

   function Damage (Status : Status_Code) return Boolean is
     (Status in Malformed | Truncated | Integrity_Error);

   --  The first intact page that starts in From .. Limit - 1. Status: Ok, End_Of_Stream when there is none, or
   --  the status of a failed read.
   procedure Find_Page
     (Item   : in out Ogg_Reader;
      From   : Byte_Count;
      Limit  : Byte_Count;
      Found  : out Byte_Count;
      Header : out P.Page_Header;
      Status : out Status_Code)
   is
      Pos       : Byte_Count := From;
      Index     : Byte_Offset;
      Available : Natural;
      Code      : D.Diagnostic_Code;
      S         : Status_Code;
   begin
      Found := From;
      Header := (others => <>);
      loop
         if Pos >= Limit then
            Status := End_Of_Stream;
            return;
         end if;
         Ensure (Item, Pos, P.Max_Page_Bytes, Index, Available, S);
         if S /= Ok then
            Status := S;
            return;
         elsif Available < 27 then
            Status := End_Of_Stream;
            return;
         end if;
         declare
            Span      : constant Byte_Count := Byte_Count'Min (Byte_Count (Available - 3), Limit - Pos);
            Candidate : Byte_Count := Pos + Span;
         begin
            for K in 0 .. Byte_Offset (Span) - 1 loop
               if P.Is_Capture (Item.Cache.all, Index + K) then
                  Candidate := Pos + Byte_Count (K);
                  exit;
               end if;
            end loop;
            if Candidate = Pos + Span then
               Pos := Pos + Span;
            else
               Page_At (Item, Candidate, Header, Index, Code, S);
               if S = Ok then
                  Found := Candidate;
                  Status := Ok;
                  return;
               elsif not Damage (S) and then S /= End_Of_Stream then
                  Status := S;
                  return;
               end if;
               Pos := Candidate + 1;
            end if;
         end;
      end loop;
   end Find_Page;

   function Member (L : Link; Serial : Unsigned_32) return Boolean is
     (for some K in 1 .. L.Serial_Count => L.Serials (K) = Serial);

   ---------------------------------------------------------------------------------------------------------------
   --  Packets of the decoded stream.

   type Packet_Result is (Got_Packet, Link_Over, Damaged, Failed_Read);

   --  Where the next page is read from: Offset, with packet assembly restarted.
   procedure Restart_At (Item : in out Ogg_Reader; Offset : Byte_Count; Skip_Fragment : Boolean) is
   begin
      Item.Next_Offset := Offset;
      Item.Page_Loaded := False;
      Item.Pending_Length := 0;
      Item.Pending_Active := False;
      Item.Oversize := False;
      Item.Seq_Known := False;
      Item.Skip_Fragment := Skip_Fragment;
      Item.At_End := False;
      Item.Lost := False;
   end Restart_At;

   --  Append Data to the packet being assembled, growing its storage up to Max_Packet_Bytes.
   procedure Append (Item : in out Ogg_Reader; Data : Byte_Array) is
      Need : constant Natural := Item.Pending_Length + Data'Length;
   begin
      if Item.Oversize then
         return;
      elsif Need > Item.Bounds.Max_Packet_Bytes then
         Item.Oversize := True;
         return;
      end if;
      if Item.Pending = null or else Item.Pending'Length < Need then
         declare
            Room  : constant Natural :=
              Natural'Min (Item.Bounds.Max_Packet_Bytes,
                           Natural'Max (Need, (if Item.Pending = null then 65_536 else 2 * Item.Pending'Length)));
            Grown : constant Byte_Array_Access := new Byte_Array (0 .. Byte_Offset (Room) - 1);
         begin
            if Item.Pending /= null then
               Grown (0 .. Byte_Offset (Item.Pending_Length) - 1) :=
                 Item.Pending (0 .. Byte_Offset (Item.Pending_Length) - 1);
               Free (Item.Pending);
            end if;
            Item.Pending := Grown;
         end;
      end if;
      Item.Pending (Byte_Offset (Item.Pending_Length) .. Byte_Offset (Need) - 1) := Data;
      Item.Pending_Length := Need;
   end Append;

   --  The next packet of the decoded stream of L, in Item.Pending (0 .. Item.Pending_Length - 1).
   --  Ends_Page tells whether it is the last packet that ends on its page, whose granule and end-of-stream flag
   --  are Granule and Last. Link_Over: the link has no more pages (Item.Next_Offset is where the next one
   --  starts, Item.At_End when the source ends). Damaged: a damaged page, a lost page or a broken packet was
   --  met and reported; Item.Lost tells that a packet was lost. Failed_Read: Status says why.
   procedure Next_Packet
     (Item      : in out Ogg_Reader;
      L         : Link;
      Result    : out Packet_Result;
      Ends_Page : out Boolean;
      Granule   : out Integer_64;
      Last      : out Boolean;
      Diags     : in out D.Diagnostic_List;
      Status    : out Status_Code)
   is
      Header : P.Page_Header;
      Index  : Byte_Offset;
      Code   : D.Diagnostic_Code;
      S      : Status_Code;
      Limit  : constant Byte_Count :=
        Byte_Count'Min (L.End_At, (if Item.Size_Known then Item.Size else Byte_Count'Last));

      procedure Drop_Pending (Text : String) is
      begin
         if Item.Pending_Active then
            D.Add (Diags, D.Ogg_Bad_Packet, D.Warning, Text, Long_Long_Integer (Item.Next_Offset));
            Item.Lost := True;
         end if;
         Item.Pending_Active := False;
         Item.Pending_Length := 0;
         Item.Oversize := False;
      end Drop_Pending;
   begin
      Result := Damaged;
      Ends_Page := False;
      Granule := -1;
      Last := False;
      Status := Ok;
      if not Item.Pending_Active then
         Item.Pending_Length := 0;
      end if;
      loop
         if not Item.Page_Loaded then
            if Item.Next_Offset >= Limit then
               Drop_Pending ("the link ends inside a packet; the packet is dropped");
               Item.At_End := Item.Size_Known and then Item.Next_Offset >= Item.Size;
               Result := Link_Over;
               return;
            end if;
            Page_At (Item, Item.Next_Offset, Header, Index, Code, S);
            if S = End_Of_Stream then
               Drop_Pending ("the stream ends inside a packet; the packet is dropped");
               Item.At_End := True;
               Result := Link_Over;
               return;
            elsif S = Truncated then
               Drop_Pending ("the stream ends inside a packet; the packet is dropped");
               D.Add (Diags, D.Generic_Truncated, D.Error, "the stream ends inside an Ogg page",
                      Long_Long_Integer (Item.Next_Offset));
               Item.Next_Offset := Limit;
               Item.Lost := True;
               Status := Truncated;
               Result := Damaged;
               return;
            elsif Damage (S) then
               declare
                  Found : Byte_Count;
                  Next  : P.Page_Header;
                  At_Byte : constant Byte_Count := Item.Next_Offset;
               begin
                  Find_Page (Item, At_Byte + 1, Limit, Found, Next, S);
                  if S = Ok then
                     Item.Next_Offset := Found;
                  elsif S = End_Of_Stream then
                     Item.Next_Offset := Limit;
                  else
                     Status := S;
                     Result := Failed_Read;
                     return;
                  end if;
                  D.Add (Diags, Code, D.Warning,
                         (if Code = D.Ogg_Page_Crc then "a page with a wrong CRC is skipped"
                          else "no intact page here") & "; reading continues"
                         & Byte_Count'Image (Item.Next_Offset - At_Byte) & " bytes later",
                         Long_Long_Integer (At_Byte));
                  Status := (if Code = D.Ogg_Page_Crc then Integrity_Error else Malformed);
                  Result := Damaged;
                  return;
               end;
            elsif S /= Ok then
               Status := S;
               Result := Failed_Read;
               return;
            end if;
            if Header.Serial = L.Serial then
               declare
                  Gap : constant Boolean := Item.Seq_Known and then Header.Sequence /= Item.Expect_Seq;
               begin
                  if Gap then
                     Drop_Pending ("a packet loses its continuation");
                     D.Add (Diags, D.Ogg_Missing_Page, D.Warning,
                            "a page of the stream is missing; decoding continues with the next packet",
                            Long_Long_Integer (Item.Next_Offset));
                     Item.Lost := True;
                     Item.Skip_Fragment := True;
                  end if;
                  Item.Expect_Seq := Header.Sequence + 1;
                  Item.Seq_Known := True;
                  if Item.Page_Body = null then
                     Item.Page_Body := new Byte_Array (0 .. 255 * 255 - 1);
                  end if;
                  if Header.Body_Length > 0 then
                     Item.Page_Body (0 .. Byte_Offset (Header.Body_Length) - 1) :=
                       Item.Cache (Index + Byte_Offset (Header.Header_Length)
                                   .. Index + Byte_Offset (P.Page_Length (Header)) - 1);
                  end if;
                  Item.Header := Header;
                  Item.Page_Loaded := True;
                  Item.Segment := 0;
                  Item.Body_Pos := 0;
                  Item.Next_Offset := Item.Next_Offset + Byte_Count (P.Page_Length (Header));
                  Item.Last_Ending := -1;
                  for K in 0 .. Header.Segments - 1 loop
                     if Header.Lacing (K) < 255 then
                        Item.Last_Ending := K;
                     end if;
                  end loop;
                  if Header.Continued and then (Item.Skip_Fragment or else not Item.Pending_Active) then
                     if not Item.Skip_Fragment then
                        D.Add (Diags, D.Ogg_Bad_Packet, D.Warning,
                               "a page continues a packet that was not started; the fragment is skipped",
                               Long_Long_Integer (Item.Next_Offset));
                        Item.Lost := True;
                     end if;
                     while Item.Segment < Header.Segments loop
                        Item.Body_Pos := Item.Body_Pos + Header.Lacing (Item.Segment);
                        Item.Segment := Item.Segment + 1;
                        exit when Header.Lacing (Item.Segment - 1) < 255;
                     end loop;
                     Item.Pending_Active := False;
                     Item.Pending_Length := 0;
                     Item.Oversize := False;
                     --  The fragment fills the page: the next one may continue it too.
                     Item.Skip_Fragment := Item.Segment = Header.Segments
                       and then (Header.Segments = 0 or else Header.Lacing (Header.Segments - 1) = 255);
                  elsif not Header.Continued and then Item.Pending_Active then
                     Drop_Pending ("a packet is not continued on the next page; it is dropped");
                     Item.Skip_Fragment := False;
                  else
                     Item.Skip_Fragment := False;
                  end if;
                  if Gap then
                     Status := Malformed;
                     Result := Damaged;
                     return;
                  end if;
               end;
            elsif Member (L, Header.Serial) then
               Item.Next_Offset := Item.Next_Offset + Byte_Count (P.Page_Length (Header));
            elsif Header.First_Page then
               --  The next link of a chain whose link ends were not found by bisection.
               Drop_Pending ("the link ends inside a packet; the packet is dropped");
               Item.At_End := False;
               Result := Link_Over;
               return;
            else
               D.Add (Diags, D.Ogg_Stream_Ignored, D.Warning,
                      "a page of an undeclared logical stream is skipped", Long_Long_Integer (Item.Next_Offset));
               Item.Next_Offset := Item.Next_Offset + Byte_Count (P.Page_Length (Header));
            end if;
         elsif Item.Segment >= Item.Header.Segments then
            Item.Page_Loaded := False;
         else
            declare
               Length : constant Natural := Item.Header.Lacing (Item.Segment);
               First  : constant Byte_Offset := Byte_Offset (Item.Body_Pos);
            begin
               Append (Item, Item.Page_Body (First .. First + Byte_Offset (Length) - 1));
               Item.Pending_Active := True;
               Item.Body_Pos := Item.Body_Pos + Length;
               Item.Segment := Item.Segment + 1;
               if Length < 255 then
                  Item.Pending_Active := False;
                  if Item.Oversize then
                     Item.Oversize := False;
                     Item.Pending_Length := 0;
                     Item.Lost := True;
                     D.Add (Diags, D.Generic_Limit, D.Warning,
                            "a packet larger than Max_Packet_Bytes is skipped", Long_Long_Integer (Item.Next_Offset));
                     Status := Over_Limit;
                     Result := Damaged;
                     return;
                  end if;
                  Ends_Page := Item.Segment - 1 = Item.Last_Ending;
                  if Ends_Page then
                     Granule := Granule_Of (Item.Header);
                     Last := Item.Header.Last_Page;
                  end if;
                  Result := Got_Packet;
                  return;
               end if;
            end;
         end if;
      end loop;
   exception
      when Storage_Error =>
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "an Ogg packet");
         Status := Out_Of_Memory;
         Result := Failed_Read;
   end Next_Packet;

   function Packet (Item : Ogg_Reader) return Byte_Array is
     (if Item.Pending = null then Byte_Array'(1 .. 0 => 0)
      else Item.Pending (0 .. Byte_Offset (Item.Pending_Length) - 1));

   --  The samples a Vorbis or Opus packet adds: the Vorbis block size (its samples are Previous / 4 + Size / 4)
   --  or the Opus duration; 0 when the packet does not parse. A Speex packet always has the frames the header names.
   function Span (Item : Ogg_Reader; L : Link; Data : Byte_Array) return Natural is
     (if L.Codec = Audiolib.Opus then Codecs.Opus.Opus_Decoder (Item.Decoder.all).Duration (Data)
      elsif L.Codec = Audiolib.Speex then L.Max_Block
      else Codecs.Vorbis.Vorbis_Decoder (Item.Decoder.all).Block_Size (Data));

   --  Add the samples of a packet of Span Size to Sum; Previous is the last Vorbis block size.
   procedure Add_Span (L : Link; Size : Natural; Previous : in out Natural; Sum : in out Integer_64) is
   begin
      if Size = 0 then
         return;
      elsif L.Codec in Audiolib.Opus | Audiolib.Speex then
         Sum := Sum + Integer_64 (Size);
      elsif Previous > 0 then
         Sum := Sum + Integer_64 (Previous / 4 + Size / 4);
      end if;
      Previous := Size;
   end Add_Span;

   ---------------------------------------------------------------------------------------------------------------
   --  Links.

   --  A decoder for L, configured from its setup.
   procedure Configure
     (Item   : in out Ogg_Reader;
      L      : Link;
      Info   : out Descriptions.Description;
      Diags  : in out D.Diagnostic_List;
      Status : out Status_Code)
   is
      Bytes : constant Byte_Array := L.Setup.Element;
   begin
      Free (Item.Decoder);
      if L.Codec = Audiolib.Vorbis then
         Item.Decoder := new Codecs.Vorbis.Vorbis_Decoder;
      elsif L.Codec = Audiolib.Opus then
         Item.Decoder := new Codecs.Opus.Opus_Decoder;
      elsif L.Codec = Audiolib.Speex then
         Item.Decoder := new Codecs.Speex.Speex_Decoder;
      else
         Item.Decoder := new Codecs.FLAC.FLAC_Decoder;
      end if;
      Item.Decoder.Configure
        ((Setup_Length => Bytes'Length, Codec => L.Codec, Sample_Rate => 0, Channels => 0, Layout => <>,
          Setup_Given => False, Data => Bytes),
         Item.Bounds, Info, Diags, Status);
   exception
      when Storage_Error =>
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the decoder");
         Status := Out_Of_Memory;
   end Configure;

   --  The sample number of the first sample of the FLAC frame in Data (-1 when its header does not parse).
   function FLAC_Position (Data : Byte_Array; Max_Block : Natural) return Integer_64 is
      Header : F.Frame_Header;
      Code   : D.Diagnostic_Code;
      S      : Status_Code;
   begin
      if Data'Length < 2 then
         return -1;
      end if;
      F.Parse_Header (Data, Data'First, Header, Code, S);
      if S /= Ok or else Header.Number > Unsigned_64 (Integer_64'Last / Integer_64'Max (1, Integer_64 (Max_Block)))
      then
         return -1;
      end if;
      return (if Header.Variable then Integer_64 (Header.Number)
              else Integer_64 (Header.Number) * Integer_64 (Max_Block));
   end FLAC_Position;

   --  Read the beginning-of-stream pages and the header packets of the link at Offset into L, configure the
   --  decoder, and find the granule of its first sample. Item's traversal is left at L.Audio_Start.
   procedure Open_Link
     (Item   : in out Ogg_Reader;
      Offset : Byte_Count;
      L      : out Link;
      Info   : out Descriptions.Description;
      Diags  : in out D.Diagnostic_List;
      Status : out Status_Code)
   is
      Pos       : Byte_Count := Offset;
      Header    : P.Page_Header;
      Index     : Byte_Offset;
      Code      : D.Diagnostic_Code;
      First     : Byte_Holders.Holder;
      Tags      : Byte_Holders.Holder;
      Saw_Other : Codec_Id := Unknown_Codec;
      Result    : Packet_Result;
      Ends_Page : Boolean;
      Granule   : Integer_64;
      Last      : Boolean;

      procedure Fail (Why : D.Diagnostic_Code; Result : Status_Code; Text : String) is
      begin
         D.Add (Diags, Why, D.Error, Text, Long_Long_Integer (Pos));
         Status := Result;
      end Fail;
   begin
      L := (others => <>);
      Info := (others => <>);
      L.Start := Offset;
      --  The beginning-of-stream pages, one packet each.
      loop
         Page_At (Item, Pos, Header, Index, Code, Status);
         if Status /= Ok then
            if L.Serial_Count > 0 and then (Damage (Status) or else Status = End_Of_Stream) then
               exit;
            elsif Damage (Status) or else Status = End_Of_Stream then
               Fail ((if Code = D.No_Diagnostic then D.Ogg_Bad_Page else Code),
                     (if Status = End_Of_Stream then Truncated else Status), "no intact Ogg page starts the link");
            end if;
            return;
         end if;
         exit when not Header.First_Page;
         if Member (L, Header.Serial) then
            Fail (D.Ogg_Bad_Page, Malformed, "two beginning-of-stream pages share a serial number");
            return;
         elsif L.Serial_Count = Max_Streams then
            Fail (D.Generic_Limit, Over_Limit, "a link multiplexes more than 32 logical streams");
            return;
         end if;
         L.Serial_Count := L.Serial_Count + 1;
         L.Serials (L.Serial_Count) := Header.Serial;
         declare
            Length : Natural := 0;
            Body_At : constant Byte_Offset := Index + Byte_Offset (Header.Header_Length);
         begin
            for K in 0 .. Header.Segments - 1 loop
               Length := Length + Header.Lacing (K);
               exit when Header.Lacing (K) < 255;
            end loop;
            declare
               Packet_Bytes : Byte_Array renames Item.Cache (Body_At .. Body_At + Byte_Offset (Length) - 1);
            begin
               if L.Codec = Unknown_Codec and then Internal.Vorbis.Is_Header (Packet_Bytes, 1) then
                  L.Codec := Audiolib.Vorbis;
               elsif L.Codec = Unknown_Codec and then Starts_With (Packet_Bytes, FLAC_Magic) then
                  L.Codec := Audiolib.FLAC;
               elsif L.Codec = Unknown_Codec and then Starts_With (Packet_Bytes, Opus_Magic)
                 and then not Optional_Formats.Left_Out (Audiolib.Opus)
               then
                  L.Codec := Audiolib.Opus;
               elsif L.Codec = Unknown_Codec and then Codecs.Speex.Is_Header (Packet_Bytes) then
                  L.Codec := Audiolib.Speex;
               else
                  if Starts_With (Packet_Bytes, Opus_Magic) then
                     Saw_Other := Audiolib.Opus;
                  elsif Codecs.Speex.Is_Header (Packet_Bytes) then
                     Saw_Other := Audiolib.Speex;
                  elsif Saw_Other = Unknown_Codec then
                     Saw_Other := Audiolib.Other_Codec;
                  end if;
                  D.Add (Diags, D.Ogg_Stream_Ignored, D.Information,
                         "logical stream" & Unsigned_32'Image (Header.Serial) & " is not decoded",
                         Long_Long_Integer (Pos));
                  Pos := Pos + Byte_Count (P.Page_Length (Header));
                  goto Next_Page;
               end if;
               L.Serial := Header.Serial;
               First := Byte_Holders.To_Holder (Packet_Bytes);
               Item.Expect_Seq := Header.Sequence + 1;
            end;
         end;
         Pos := Pos + Byte_Count (P.Page_Length (Header));
         <<Next_Page>>
      end loop;
      if L.Codec = Unknown_Codec then
         Fail (D.Ogg_No_Audio_Stream, Unsupported_Codec,
               (if Saw_Other = Unknown_Codec then "the link has no logical stream"
                else "the link carries no stream that is decoded (" & Codec_Image (Saw_Other) & ")"));
         return;
      end if;
      --  The header packets of the decoded stream.
      Restart_At (Item, Pos, Skip_Fragment => False);
      Item.Seq_Known := True;
      declare
         Laced  : Byte_Holders.Holder;
         Wanted : Natural;
         Count  : Natural := 0;
         Total  : Natural := 0;
         Head   : constant Byte_Array := First.Element;
         Only_Streaminfo : Boolean := False;
      begin
         if L.Codec = Audiolib.Vorbis then
            Wanted := 2;
         elsif L.Codec = Audiolib.Opus then
            --  The OpusTags packet (RFC 7845 section 5.2).
            Wanted := 1;
            Laced := Byte_Holders.To_Holder (Head);
         elsif L.Codec = Audiolib.Speex then
            --  A packet of comments, and those the header announces.
            declare
               Stream : Codecs.Speex.Stream_Info;
            begin
               Codecs.Speex.Parse_Header (Head, Item.Bounds, Stream, Diags, Status);
               if Status /= Ok then
                  return;
               end if;
               Wanted := 1 + Stream.Extra_Headers;
               Laced := Byte_Holders.To_Holder (Head);
               L.Max_Block := Stream.Frames_Per_Packet * Internal.Speex.Frame_Size (Stream.Mode);
               L.Pre_Skip := Internal.Speex.Decoder_Delay (Stream.Mode);
               L.Encoder_Delay := Internal.Speex.Encoder_Delay (Stream.Mode);
            end;
         else
            if Head'Length < 51 or else Head (Head'First + 5) /= 1
              or else Head (Head'First + 9 .. Head'First + 12) /= FLAC_Marker
            then
               Fail (D.Flac_Missing_Streaminfo, (if Head'Length >= 6 and then Head (Head'First + 5) /= 1
                                                 then Unsupported_Feature else Malformed),
                     "the first Ogg FLAC packet is not a version 1 mapping header with STREAMINFO");
               return;
            end if;
            Wanted := Natural (Head (Head'First + 7)) * 256 + Natural (Head (Head'First + 8));
            --  A STREAMINFO block marked last leaves no other header packet.
            Only_Streaminfo := Head (Head'First + 13) >= 16#80#;
            Laced := Byte_Holders.To_Holder (Head (Head'First + 13 .. Head'First + 50));
            Total := 38;
            --  Its last-block flag is set or cleared below, as the blocks that follow require.
         end if;
         loop
            exit when L.Codec /= Audiolib.FLAC and then Count = Wanted;
            exit when L.Codec = Audiolib.FLAC and then ((Wanted > 0 and then Count = Wanted) or else Only_Streaminfo);
            Next_Packet (Item, L, Result, Ends_Page, Granule, Last, Diags, Status);
            case Result is
               when Got_Packet =>
                  null;
               when Link_Over =>
                  if L.Codec = Audiolib.FLAC and then Wanted = 0 and then Count > 0 then
                     exit;
                  end if;
                  Fail (D.Ogg_Bad_Packet, Truncated, "the link ends inside its header packets");
                  return;
               when Damaged =>
                  Fail (D.Ogg_Bad_Packet, (if Status = Ok then Malformed else Status),
                        "a header packet is damaged");
                  return;
               when Failed_Read =>
                  return;
            end case;
            Count := Count + 1;
            declare
               Bytes : constant Byte_Array := Packet (Item);
            begin
               Total := Total + Bytes'Length;
               if Total > (if L.Codec = Audiolib.Vorbis
                           then Item.Bounds.Max_Setup_Bytes + 2 * Item.Bounds.Max_Metadata_Bytes
                           else Item.Bounds.Max_Metadata_Bytes)
               then
                  Fail (D.Generic_Limit, Over_Limit, "the header packets exceed the metadata limits");
                  return;
               end if;
               if L.Codec = Audiolib.Opus then
                  if not Internal.Opus.Multistream.Is_Tags (Bytes) then
                     Fail (D.Opus_Bad_Header, Malformed, "the second packet of an Ogg Opus stream is not OpusTags");
                     return;
                  end if;
                  Tags := Byte_Holders.To_Holder (Bytes (Bytes'First + 8 .. Bytes'Last));
               elsif L.Codec = Audiolib.Speex then
                  if Count = 1 then
                     Tags := Byte_Holders.To_Holder (Bytes);
                  end if;
               elsif L.Codec = Audiolib.Vorbis then
                  if Count = 1 then
                     Laced := Byte_Holders.To_Holder (Bytes);
                  else
                     declare
                        Comment : constant Byte_Array := Laced.Element;
                        Lace    : Byte_Array (0 .. 2 * (Head'Length / 255 + Comment'Length / 255) + 2);
                        N       : Byte_Offset := 1;
                        procedure Put_Length (Value : Natural) is
                           Rest : Natural := Value;
                        begin
                           while Rest >= 255 loop
                              Lace (N) := 255;
                              N := N + 1;
                              Rest := Rest - 255;
                           end loop;
                           Lace (N) := Byte (Rest);
                           N := N + 1;
                        end Put_Length;
                     begin
                        Lace (0) := 2;
                        Put_Length (Head'Length);
                        Put_Length (Comment'Length);
                        Laced := Byte_Holders.To_Holder (Lace (0 .. N - 1) & Head & Comment & Bytes);
                     end;
                  end if;
               else
                  if Bytes'Length < 4
                    or else Natural (Reads.U24_BE (Bytes, 1)) /= Bytes'Length - 4
                  then
                     Fail (D.Flac_Bad_Metadata, Malformed, "an Ogg FLAC header packet is not one metadata block");
                     return;
                  end if;
                  Laced := Byte_Holders.To_Holder (Laced.Element & Bytes);
                  exit when Wanted = 0 and then Bytes (Bytes'First) >= 16#80#;
               end if;
            end;
         end loop;
         if L.Codec = Audiolib.FLAC then
            --  Exactly the last block carries the last-block flag.
            declare
               Blocks : Byte_Array := Laced.Element;
               At_K   : Byte_Offset := Blocks'First;
            begin
               loop
                  declare
                     Length : constant Byte_Offset :=
                       Byte_Offset (Reads.U24_BE (Blocks, Natural (At_K - Blocks'First) + 1));
                     Final  : constant Boolean := At_K + 4 + Length > Blocks'Last;
                  begin
                     Blocks (At_K) := (Blocks (At_K) and 16#7F#) or (if Final then 16#80# else 0);
                     exit when Final;
                     At_K := At_K + 4 + Length;
                  end;
               end loop;
               Laced := Byte_Holders.To_Holder (Blocks);
            end;
         end if;
         L.Setup := Laced;
      end;
      if Item.Page_Loaded and then Item.Segment < Item.Header.Segments then
         D.Add (Diags, D.Ogg_Bad_Packet, D.Warning,
                "audio packets share the last header page; they are skipped", Long_Long_Integer (Item.Next_Offset));
      end if;
      L.Audio_Start := Item.Next_Offset;
      Configure (Item, L, Info, Diags, Status);
      if Status /= Ok then
         return;
      end if;
      L.Channels := Info.Channels;
      L.Rate := Info.Sample_Rate;
      L.Bits := (if L.Codec = Audiolib.FLAC then Info.Bits_Per_Sample else 0);
      if L.Codec = Audiolib.Vorbis then
         L.Block_1 := Codecs.Vorbis.Vorbis_Decoder (Item.Decoder.all).Ident.Blocksize_1;
      elsif L.Codec in Audiolib.Opus | Audiolib.Speex then
         if L.Codec = Audiolib.Opus then
            L.Pre_Skip := Codecs.Opus.Opus_Decoder (Item.Decoder.all).Head.Pre_Skip;
         end if;
         declare
            Mask_Known : Boolean;
            Mask       : Unsigned_32;
            S          : Status_Code;
         begin
            --  A damaged comment header is not fatal: its comments are dropped.
            Vorbis_Comments.Parse
              (Tags.Element, Item.Bounds, "comment header", Info, Mask_Known, Mask, Diags, S);
            if S /= Ok then
               Info.Tags.Clear;
            end if;
         end;
      else
         declare
            Stream : F.Stream_Info;
            Head   : constant Byte_Array := First.Element;
            Quiet  : D.Diagnostic_List;
         begin
            F.Parse_Streaminfo (Head (Head'First + 17 .. Head'First + 50), Item.Bounds, Stream, Quiet, Status);
            if Status /= Ok then
               return;
            end if;
            L.Max_Block := Stream.Max_Block;
            L.MD5_Known := Stream.MD5_Known;
            L.MD5 := Stream.MD5;
            if Stream.Total > 0 then
               L.Frames_Known := True;
               L.Frames := Stream.Total;
            end if;
         end;
      end if;
      --  The granule of the first sample.
      Restart_At (Item, L.Audio_Start, Skip_Fragment => False);
      declare
         Sum      : Integer_64 := 0;
         Previous : Natural := 0;
         Anchored : Boolean := False;
         Quiet    : D.Diagnostic_List;
      begin
         loop
            Next_Packet (Item, L, Result, Ends_Page, Granule, Last, Quiet, Status);
            exit when Result /= Got_Packet;
            if L.Codec = Audiolib.FLAC then
               L.Origin := FLAC_Position (Packet (Item), L.Max_Block);
               Anchored := L.Origin >= 0;
               exit;
            end if;
            Add_Span (L, Span (Item, L, Packet (Item)), Previous, Sum);
            if Ends_Page and then Granule >= 0 then
               --  A first audio page that is also the last one declares where the stream ends: its samples
               --  start at granule 0 and the end is cut (Vorbis appendix A.2, RFC 7845 section 4.5).
               --  Of Speex it is known what the encoder puts in front.
               L.Origin :=
                 (if Last and then Sum > Granule then Integer_64'Max (Granule - Sum, -Integer_64 (L.Encoder_Delay))
                  else Granule - Sum);
               Anchored := True;
               if L.Codec = Audiolib.Opus and then L.Origin < 0 then
                  Fail (D.Ogg_Bad_Granule, Malformed,
                        "the first Opus audio page has a granule below the samples of its packets");
                  return;
               elsif L.Codec = Audiolib.Opus and then Last and then Granule < Integer_64 (L.Pre_Skip) then
                  Fail (D.Ogg_Bad_Granule, Malformed, "the Opus stream ends before its pre-skip");
                  return;
               end if;
               exit;
            end if;
         end loop;
         if Result = Failed_Read then
            return;
         end if;
         if not Anchored then
            L.Origin := 0;
            if Result /= Link_Over or else Sum > 0 then
               D.Add (Diags, D.Ogg_Bad_Granule, D.Warning,
                      "the granule of the first sample is not found; it is taken as 0", Long_Long_Integer (Offset));
            end if;
         end if;
      end;
      L.Start_Granule := Integer_64'Max (0, L.Origin) + Integer_64 (L.Pre_Skip);
      Restart_At (Item, L.Audio_Start, Skip_Fragment => False);
      Status := Ok;
   end Open_Link;

   --  The offset after the last page of L when the source size is known: bisection on serial membership, since
   --  the pages of a link precede those of the next.
   procedure Find_Link_End (Item : in out Ogg_Reader; L : in out Link; Status : out Status_Code) is
      Low    : Byte_Count := L.Audio_Start;
      High   : Byte_Count := Item.Size;
      Found  : Byte_Count;
      Header : P.Page_Header;
      S      : Status_Code;
      Steps  : Natural := 0;
   begin
      Status := Ok;
      while High - Low > Search_Window and then Steps < Max_Steps loop
         Steps := Steps + 1;
         declare
            Middle : constant Byte_Count := Low + (High - Low) / 2;
         begin
            Find_Page (Item, Middle, High, Found, Header, S);
            if S = End_Of_Stream then
               High := Middle;
            elsif S /= Ok then
               Status := S;
               return;
            elsif Member (L, Header.Serial) then
               Low := Found + Byte_Count (P.Page_Length (Header));
            else
               High := Found;
            end if;
         end;
      end loop;
      loop
         Find_Page (Item, Low, Item.Size, Found, Header, S);
         if S = End_Of_Stream then
            L.End_At := Item.Size;
            return;
         elsif S /= Ok then
            Status := S;
            return;
         elsif Member (L, Header.Serial) or else not Header.First_Page then
            Low := Found + Byte_Count (P.Page_Length (Header));
         else
            L.End_At := Found;
            return;
         end if;
      end loop;
   end Find_Link_End;

   --  The last granule of the decoded stream of L (-1 when none), read backwards in windows from L.End_At.
   procedure Find_Last_Granule (Item : in out Ogg_Reader; L : Link; Granule : out Integer_64;
                                Status : out Status_Code) is
      Window_End : Byte_Count := L.End_At;
      Found      : Byte_Count;
      Header     : P.Page_Header;
      S          : Status_Code;
   begin
      Granule := -1;
      Status := Ok;
      while Window_End > L.Audio_Start loop
         declare
            Window_Start : constant Byte_Count :=
              Byte_Count'Max (L.Audio_Start, Window_End - Byte_Count (Search_Window));
            Pos          : Byte_Count := Window_Start;
         begin
            loop
               Find_Page (Item, Pos, Window_End, Found, Header, S);
               exit when S = End_Of_Stream;
               if S /= Ok then
                  Status := S;
                  return;
               end if;
               if Header.Serial = L.Serial and then Granule_Of (Header) >= 0 then
                  Granule := Granule_Of (Header);
               end if;
               Pos := Found + Byte_Count (P.Page_Length (Header));
            end loop;
            if Granule >= 0 then
               return;
            end if;
            Window_End := Window_Start;
         end;
      end loop;
   end Find_Last_Granule;

   --  The offset after the last page of L whose granule is known and at most Target, and that granule; Found
   --  is False when the first such page is already beyond Target.
   procedure Find_Granule
     (Item    : in out Ogg_Reader;
      L       : Link;
      Target  : Integer_64;
      After   : out Byte_Count;
      Granule : out Integer_64;
      Found   : out Boolean;
      Status  : out Status_Code)
   is
      Low    : Byte_Count := L.Audio_Start;
      High   : Byte_Count := L.End_At;
      At_K   : Byte_Count;
      Header : P.Page_Header;
      S      : Status_Code;
      Steps  : Natural := 0;

      --  The first page of the stream with a granule that starts in From .. Limit - 1.
      procedure Next_Granule_Page (From, Limit : Byte_Count; Result : out Status_Code) is
         Pos : Byte_Count := From;
      begin
         loop
            Find_Page (Item, Pos, Limit, At_K, Header, Result);
            exit when Result /= Ok;
            exit when Header.Serial = L.Serial and then Granule_Of (Header) >= 0;
            Pos := At_K + Byte_Count (P.Page_Length (Header));
         end loop;
      end Next_Granule_Page;
   begin
      After := L.Audio_Start;
      Granule := -1;
      Found := False;
      Status := Ok;
      while High - Low > Search_Window and then Steps < Max_Steps loop
         Steps := Steps + 1;
         declare
            Middle : constant Byte_Count := Low + (High - Low) / 2;
         begin
            Next_Granule_Page (Middle, High, S);
            if S = End_Of_Stream then
               High := Middle;
            elsif S /= Ok then
               Status := S;
               return;
            elsif Granule_Of (Header) <= Target then
               Low := At_K + Byte_Count (P.Page_Length (Header));
               After := Low;
               Granule := Granule_Of (Header);
               Found := True;
            else
               High := Middle;
            end if;
         end;
      end loop;
      loop
         Next_Granule_Page (Low, L.End_At, S);
         if S = End_Of_Stream then
            return;
         elsif S /= Ok then
            Status := S;
            return;
         end if;
         exit when Granule_Of (Header) > Target;
         Low := At_K + Byte_Count (P.Page_Length (Header));
         After := Low;
         Granule := Granule_Of (Header);
         Found := True;
      end loop;
   end Find_Granule;

   function Same_Format (A, B : Link) return Boolean is
     (A.Codec = B.Codec and then A.Channels = B.Channels and then A.Rate = B.Rate and then A.Bits = B.Bits);

   --  Find the length of L (End_At known), its End_Granule and Frames.
   --  A granule of Speex counts what the encoder was given, which the decoder returns later.
   function End_Shift (L : Link) return Natural is (if L.Codec = Audiolib.Speex then L.Pre_Skip else 0);

   procedure Measure (Item : in out Ogg_Reader; L : in out Link; Diags : in out D.Diagnostic_List;
                      Status : out Status_Code) is
      Granule : Integer_64;
   begin
      Find_Last_Granule (Item, L, Granule, Status);
      if Status /= Ok then
         return;
      end if;
      if L.Codec = Audiolib.FLAC and then L.Frames_Known then
         L.End_Granule := L.Start_Granule + Integer_64 (L.Frames);
      elsif Granule < 0 then
         L.End_Granule := L.Start_Granule;
         L.Frames := 0;
         L.Frames_Known := True;
      elsif Granule + Integer_64 (End_Shift (L)) < L.Start_Granule then
         D.Add (Diags, D.Ogg_Bad_Granule, D.Warning, "the last granule precedes the first sample; the link is empty",
                Long_Long_Integer (L.Start));
         L.End_Granule := L.Start_Granule;
         L.Frames := 0;
         L.Frames_Known := True;
      else
         L.End_Granule := Granule + Integer_64 (End_Shift (L));
         L.Frames := Frame_Count (L.End_Granule - L.Start_Granule);
         L.Frames_Known := True;
      end if;
   end Measure;

   --  Make link K current, with its decoder configured and reading at its first audio page.
   procedure Enter_Link (Item : in out Ogg_Reader; K : Natural; Diags : in out D.Diagnostic_List;
                         Status : out Status_Code) is
      L     : constant Link := Item.Links (K);
      Info  : Descriptions.Description;
      Quiet : D.Diagnostic_List;
   begin
      Configure (Item, L, Info, Quiet, Status);
      if Status /= Ok then
         D.Add (Diags, D.Config_Bad_Private, D.Error, "the decoder of a link cannot be configured again");
         return;
      end if;
      Item.Current := K;
      Restart_At (Item, L.Audio_Start, Skip_Fragment => False);
      Item.Next_Granule := L.Origin;
      Item.Need_Anchor := False;
      Item.Staged_From := 0;
      Item.Staged_To := 0;
      Item.MD5 := GNAT.MD5.Initial_Context;
      Item.MD5_Active := L.Codec = Audiolib.FLAC and then L.MD5_Known;
   end Enter_Link;

   overriding procedure Open
     (Item   : in out Ogg_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      L         : Link;
      Link_Info : Descriptions.Description;
      First     : Descriptions.Description;
      Offset    : Byte_Count := Start;
      Seekable  : Boolean;
   begin
      Info := (others => <>);
      Info.Container := Audiolib.Ogg;
      Item.Source := Source;
      Item.Bounds := Bounds;
      Item.Size_Known := Source.Size_Known;
      Item.Size := (if Item.Size_Known then Source.Size else 0);
      Item.Links_Known := Item.Size_Known;
      Item.Links.Clear;
      Open_Link (Item, Offset, L, First, Diags, Status);
      if Status /= Ok then
         return;
      end if;
      if Item.Links_Known then
         --  Every link, its end and its length.
         loop
            Find_Link_End (Item, L, Status);
            if Status = Ok then
               Measure (Item, L, Diags, Status);
            end if;
            if Status /= Ok then
               D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed while the links were measured");
               return;
            end if;
            if not Item.Links.Is_Empty then
               declare
                  Before : constant Link := Item.Links.Last_Element;
               begin
                  L.First_Frame := Before.First_Frame + Before.Frames;
                  L.Changed := Before.Changed or else not Same_Format (Item.Links.First_Element, L);
               end;
            end if;
            Item.Links.Append (L);
            Offset := L.End_At;
            exit when Offset >= Item.Size;
            if Natural (Item.Links.Length) = Max_Links then
               D.Add (Diags, D.Generic_Limit, D.Error, "the stream chains more than 4096 links");
               Status := Over_Limit;
               return;
            end if;
            Open_Link (Item, Offset, L, Link_Info, Diags, Status);
            if Status /= Ok then
               --  A link that cannot be opened ends the stream there.
               D.Add (Diags, D.Ogg_Bad_Page, D.Warning, "the stream ends at a link that cannot be read",
                      Long_Long_Integer (Offset));
               Item.Links.Append (Link'(Start => Offset, Audio_Start => Offset, End_At => Item.Size,
                                        Changed => True, others => <>));
               exit;
            end if;
         end loop;
         Seekable := True;
         Item.Total := 0;
         for X of Item.Links loop
            exit when X.Changed;
            Item.Total := X.First_Frame + X.Frames;
         end loop;
      else
         Item.Links.Append (L);
         Seekable := False;
      end if;
      Enter_Link (Item, 0, Diags, Status);
      if Status /= Ok then
         return;
      end if;
      Item.Info := First;
      Item.Info.Container := Audiolib.Ogg;
      Item.Info.Total_Known := Item.Links_Known;
      Item.Info.Total_Frames := (if Item.Links_Known then Item.Total else 0);
      Item.Info.Seekable := Seekable;
      Item.Info.Signature_Known :=
        Item.Links.First_Element.Codec = Audiolib.FLAC and then Item.Links.First_Element.MD5_Known;
      Item.Position := 0;
      Item.Finished := False;
      Item.Failed := Ok;
      Info := Item.Info;
      Status := Ok;
   end Open;

   ---------------------------------------------------------------------------------------------------------------
   --  Reading.

   --  Check the MD5 of a FLAC link decoded from its start.
   procedure Check_Link (Item : in out Ogg_Reader; Diags : in out D.Diagnostic_List; Status : out Status_Code) is
      L        : constant Link := Item.Links (Item.Current);
      Hex      : constant String := "0123456789abcdef";
      Expected : String (1 .. 32);
   begin
      Status := Ok;
      if L.Codec /= Audiolib.FLAC or else not L.MD5_Known then
         return;
      elsif not Item.MD5_Active then
         D.Add (Diags, D.Flac_Md5_Unchecked, D.Information,
                "the MD5 of an Ogg FLAC link was not checked: the link was not decoded linearly");
         return;
      end if;
      Item.MD5_Active := False;
      for K in 0 .. 15 loop
         Expected (2 * K + 1) := Hex (Natural (L.MD5 (Byte_Offset (K)) / 16) + 1);
         Expected (2 * K + 2) := Hex (Natural (L.MD5 (Byte_Offset (K)) mod 16) + 1);
      end loop;
      if GNAT.MD5.Digest (Item.MD5) /= Expected then
         D.Add (Diags, D.Flac_Md5_Mismatch, D.Error, "the decoded audio does not match the STREAMINFO MD5");
         Status := Integrity_Error;
      end if;
   end Check_Link;

   procedure Update_MD5 (Item : in out Ogg_Reader) is
      Width    : constant Positive := (Buffers.Bits (Item.Staging) + 7) / 8;
      Channels : constant Natural := Buffers.Channels (Item.Staging);
      Frames   : constant Natural := Buffers.Frames (Item.Staging);
      Need     : constant Byte_Offset := Byte_Offset (Frames * Channels * Width);
      Pos      : Byte_Offset := 0;
   begin
      if Need = 0 then
         return;
      end if;
      if Item.MD5_Bytes = null or else Item.MD5_Bytes'Length < Need then
         Free (Item.MD5_Bytes);
         Item.MD5_Bytes := new Byte_Array (0 .. Need - 1);
      end if;
      for N in 0 .. Frames - 1 loop
         for C in 1 .. Channels loop
            declare
               V : Unsigned_32 := Unsigned_32'Mod (Integer_64 (Buffers.Integer_Sample (Item.Staging, C, N)));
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

   --  Speex: the sound lasts longer than the frames that were coded when the encoder did not add one for the last of
   --  it. Those few samples (at most the delay of encoder and decoder) are then silent, so the length is right.
   function Speex_Tail (Item : in out Ogg_Reader) return Boolean is
      L     : Link renames Item.Links (Item.Current);
      Most  : constant Natural := L.Pre_Skip + L.Encoder_Delay;
      Left  : constant Integer_64 := (if L.Frames_Known then L.End_Granule - Item.Next_Granule else 0);
      From  : constant Integer_64 := Integer_64'Max (Item.Next_Granule, L.Start_Granule);
      State : Status_Code;
   begin
      if L.Codec /= Audiolib.Speex or else Item.Need_Anchor or else Left not in 1 .. Integer_64 (Most)
        or else From >= L.End_Granule
      then
         return False;
      end if;
      Item.Staging.Prepare (L.Channels, Natural (Left), Descriptions.Float_Samples, 0, State);
      if State /= Ok then
         return False;
      end if;
      for C in 1 .. L.Channels loop
         Item.Staging.Put (C, 0, Buffers.Float_Samples'(1 .. Natural (Left) => 0.0));
      end loop;
      Item.Staging.Set_Frames (Natural (Left));
      Item.Stage_First := Item.Next_Granule;
      Item.Staged_From := Natural (From - Item.Next_Granule);
      Item.Staged_To := Natural (Left);
      Item.Next_Granule := L.End_Granule;
      return True;
   end Speex_Tail;

   --  Decode packets until samples are staged (Ok), the stream ends (End_Of_Stream), or a damaged page or
   --  packet, a link that changes format or a failure is met (its status).
   procedure Fill (Item : in out Ogg_Reader; Diags : in out D.Diagnostic_List; Status : out Status_Code) is
      Result    : Packet_Result;
      Ends_Page : Boolean;
      Granule   : Integer_64;
      Last      : Boolean;
      S         : Status_Code;
   begin
      Item.Staged_From := 0;
      Item.Staged_To := 0;
      loop
         if Item.Finished then
            Status := End_Of_Stream;
            return;
         end if;
         Next_Packet (Item, Item.Links (Item.Current), Result, Ends_Page, Granule, Last, Diags, Status);
         case Result is
            when Failed_Read =>
               Item.Failed := Status;
               if Status = Io_Error then
                  D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
               end if;
               return;
            when Damaged =>
               if Item.Lost then
                  Item.Lost := False;
                  Item.Decoder.Reset;
                  Item.Need_Anchor := Item.Links (Item.Current).Codec /= Audiolib.FLAC;
                  Item.MD5_Active := False;
               end if;
               return;
            when Link_Over =>
               if Speex_Tail (Item) then
                  Status := Ok;
                  return;
               end if;
               Check_Link (Item, Diags, S);
               if Item.At_End or else (Item.Links_Known and then Item.Current = Natural (Item.Links.Length) - 1)
               then
                  Item.Finished := True;
                  if Item.Links_Known and then Item.Position < Item.Total then
                     D.Add (Diags, D.Generic_Truncated, D.Error,
                            "the stream ends" & Frame_Count'Image (Item.Total - Item.Position)
                            & " frames before its last granule");
                     Status := Truncated;
                  else
                     Status := (if S /= Ok then S else End_Of_Stream);
                  end if;
                  return;
               end if;
               declare
                  Before : constant Link := Item.Links (Item.Current);
                  Next   : Natural := Item.Current + 1;
               begin
                  if not Item.Links_Known then
                     declare
                        L    : Link;
                        Info : Descriptions.Description;
                     begin
                        if Natural (Item.Links.Length) = Max_Links then
                           D.Add (Diags, D.Generic_Limit, D.Error, "the stream chains more than 4096 links");
                           Item.Failed := Over_Limit;
                           Status := Over_Limit;
                           return;
                        end if;
                        Open_Link (Item, Item.Next_Offset, L, Info, Diags, Status);
                        if Status /= Ok then
                           Item.Failed := Status;
                           return;
                        end if;
                        L.First_Frame := Item.Position;
                        L.Changed := not Same_Format (Item.Links.First_Element, L);
                        Item.Links.Append (L);
                        Next := Natural (Item.Links.Length) - 1;
                     end;
                  end if;
                  if Item.Links (Next).Changed then
                     D.Add (Diags, D.Ogg_Link_Change, D.Error,
                            "a chained link changes the codec, channel count, sample rate or bit depth",
                            Long_Long_Integer (Item.Links (Next).Start));
                     Item.Finished := True;
                     Item.Failed := Unsupported_Feature;
                     Status := Unsupported_Feature;
                     return;
                  end if;
                  pragma Unreferenced (Before);
                  Enter_Link (Item, Next, Diags, Status);
                  if Status /= Ok then
                     Item.Failed := Status;
                     return;
                  end if;
                  Item.Position := Item.Links (Next).First_Frame;
               end;
               if S /= Ok then
                  Status := S;
                  return;
               end if;
            when Got_Packet =>
               declare
                  L     : Link renames Item.Links (Item.Current);
                  Bytes : constant Byte_Array := Packet (Item);
                  First : Integer_64;
               begin
                  if L.Codec = Audiolib.FLAC then
                     First := FLAC_Position (Bytes, L.Max_Block);
                  end if;
                  Item.Decoder.Decode (Bytes, Item.Staging, Diags, Status);
                  if Status /= Ok then
                     if Damage (Status) then
                        Item.MD5_Active := False;
                        --  A skipped Opus or Speex packet leaves a gap of its duration; when its duration is unknown,
                        --  the next page's granule places what follows.
                        if L.Codec in Audiolib.Opus | Audiolib.Speex then
                           declare
                              Gap : constant Natural := Span (Item, L, Bytes);
                           begin
                              if Gap > 0 and then not Item.Need_Anchor then
                                 Item.Next_Granule := Item.Next_Granule + Integer_64 (Gap);
                              else
                                 Item.Need_Anchor := True;
                              end if;
                           end;
                        end if;
                        return;
                     end if;
                     Item.Failed := Status;
                     return;
                  end if;
                  declare
                     N    : constant Natural := Buffers.Frames (Item.Staging);
                     Low  : Integer_64;
                     High : Integer_64;
                  begin
                     if L.Codec = Audiolib.FLAC then
                        if First < 0 then
                           First := Item.Next_Granule;
                        end if;
                        if Item.MD5_Active then
                           Update_MD5 (Item);
                        end if;
                     else
                        First := Item.Next_Granule;
                        if Ends_Page and then Granule >= 0 then
                           if Item.Need_Anchor then
                              First := Granule - Integer_64 (N);
                              Item.Need_Anchor := False;
                           end if;
                           if Last and then not L.Frames_Known then
                              L.End_Granule := Integer_64'Max (L.Start_Granule, Granule + Integer_64 (End_Shift (L)));
                              L.Frames := Frame_Count (L.End_Granule - L.Start_Granule);
                              L.Frames_Known := True;
                           end if;
                        end if;
                     end if;
                     Item.Next_Granule := First + Integer_64 (N);
                     Low := Integer_64'Max (First, L.Start_Granule);
                     High := First + Integer_64 (N);
                     if L.Codec /= Audiolib.FLAC and then L.Frames_Known then
                        High := Integer_64'Min (High, L.End_Granule);
                     end if;
                     if High > Low then
                        Item.Stage_First := First;
                        Item.Staged_From := Natural (Low - First);
                        Item.Staged_To := Natural (High - First);
                        Status := Ok;
                        return;
                     end if;
                  end;
               end;
         end case;
      end loop;
   end Fill;

   overriding procedure Read
     (Item       : in out Ogg_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code)
   is
   begin
      Into.Clear;
      if Item.Failed /= Ok then
         Status := Item.Failed;
         return;
      end if;
      if Item.Staged_From >= Item.Staged_To then
         Fill (Item, Diags, Status);
         if Status /= Ok then
            return;
         end if;
      end if;
      declare
         Count    : constant Natural := Natural'Min (Max_Frames, Item.Staged_To - Item.Staged_From);
         Channels : constant Natural := Buffers.Channels (Item.Staging);
         Kind     : constant Descriptions.Sample_Kind := Buffers.Kind (Item.Staging);
      begin
         Into.Prepare (Channels, Count, Kind, Buffers.Bits (Item.Staging), Status);
         if Status /= Ok then
            return;
         end if;
         if Kind = Descriptions.Integer_Samples then
            if Item.Ints = null or else Item.Ints'Length < Count then
               Free (Item.Ints);
               Item.Ints := new Buffers.Integer_Samples (0 .. Natural'Max (Count, 4_096) - 1);
            end if;
            for C in 1 .. Channels loop
               for I in 0 .. Count - 1 loop
                  Item.Ints (I) := Buffers.Integer_Sample (Item.Staging, C, Item.Staged_From + I);
               end loop;
               Into.Put (C, 0, Item.Ints (0 .. Count - 1));
            end loop;
         else
            if Item.Floats = null or else Item.Floats'Length < Count then
               Free (Item.Floats);
               Item.Floats := new Buffers.Float_Samples (0 .. Natural'Max (Count, 4_096) - 1);
            end if;
            for C in 1 .. Channels loop
               for I in 0 .. Count - 1 loop
                  Item.Floats (I) := Buffers.Float_Sample (Item.Staging, C, Item.Staged_From + I);
               end loop;
               Into.Put (C, 0, Item.Floats (0 .. Count - 1));
            end loop;
         end if;
         Into.Set_Frames (Count);
         Item.Staged_From := Item.Staged_From + Count;
         declare
            L : constant Link := Item.Links (Item.Current);
         begin
            Item.Position := L.First_Frame
              + Frame_Count (Item.Stage_First + Integer_64 (Item.Staged_From) - L.Start_Granule);
         end;
      end;
      Status := Ok;
   exception
      when Storage_Error =>
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the output samples");
         Status := Out_Of_Memory;
   end Read;

   overriding procedure Seek
     (Item   : in out Ogg_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      K      : Natural := 0;
      Result : Packet_Result;
      Ends   : Boolean;
      Gran   : Integer_64;
      Last   : Boolean;
      Quiet  : D.Diagnostic_List;
   begin
      if Item.Failed /= Ok and then Item.Failed /= Unsupported_Feature then
         Status := Item.Failed;
         return;
      elsif not Item.Info.Seekable then
         Status := Not_Seekable;
         return;
      elsif Frame > Item.Total then
         D.Add (Diags, D.Seek_Out_Of_Range, D.Error, "the target is beyond the last frame");
         Status := Invalid_Argument;
         return;
      end if;
      Item.Failed := Ok;
      Item.Finished := False;
      --  The link that holds Frame (the last one before a change when Frame is the end).
      for J in 0 .. Natural (Item.Links.Length) - 1 loop
         exit when Item.Links (J).Changed;
         if Item.Links (J).First_Frame <= Frame then
            K := J;
         end if;
         exit when Item.Links (J).First_Frame + Item.Links (J).Frames > Frame;
      end loop;
      Enter_Link (Item, K, Diags, Status);
      if Status /= Ok then
         Item.Failed := Status;
         return;
      end if;
      declare
         L        : constant Link := Item.Links (K);
         Target   : constant Integer_64 := L.Start_Granule + Integer_64 (Frame - L.First_Frame);
         --  Opus decodes at least 80 ms before the target (RFC 7845 section 4.6), and the packet across the
         --  found page boundary, up to 120 ms, is skipped.
         Margin   : constant Integer_64 :=
           (case L.Codec is
               when Audiolib.Vorbis => 3 * Integer_64 (L.Block_1),
               when Audiolib.Opus   => 3_840 + Integer_64 (Internal.Opus.Multistream.Max_Packet_Samples),
               --  Half a second, for the filters and the pitch to settle.
               when Audiolib.Speex  => Integer_64 (L.Rate / 2 + 2 * L.Max_Block),
               when others          => 2 * Integer_64 (L.Max_Block));
         After    : Byte_Count;
         Found    : Boolean := False;
         Page_Granule : Integer_64 := -1;
         Base     : Integer_64 := L.Origin;
         Linear   : Boolean := True;
      begin
         if Target - Margin > L.Start_Granule then
            Find_Granule (Item, L, Target - Margin, After, Page_Granule, Found, Status);
            if Status /= Ok then
               Item.Failed := Status;
               return;
            end if;
         end if;
         if Found and then L.Codec /= Audiolib.FLAC then
            --  The granule of the first packet after the page: block sizes up to the next granule anchor. The
            --  end-of-stream granule may cut the last packet, so it is no anchor: the search then starts a page
            --  earlier.
            for Attempt in 1 .. 8 loop
               declare
                  Count    : Natural := 0;
                  Sum      : Integer_64 := 0;
                  Previous : Natural := 0;
                  Final    : Boolean := False;
               begin
                  Restart_At (Item, After, Skip_Fragment => True);
                  loop
                     Next_Packet (Item, L, Result, Ends, Gran, Last, Quiet, Status);
                     exit when Result /= Got_Packet or else Count = Max_Anchor_Packets;
                     declare
                        Size : constant Natural := Span (Item, L, Packet (Item));
                     begin
                        Add_Span (L, Size, Previous, Sum);
                        if Size > 0 then
                           Count := Count + 1;
                        end if;
                     end;
                     if Ends and then Gran >= 0 and then Count > 0 then
                        Final := Last;
                        Base := Gran - Sum;
                        Linear := Final or else Base > Target;
                        exit;
                     end if;
                  end loop;
                  if Result = Failed_Read then
                     Item.Failed := Status;
                     return;
                  end if;
                  exit when not Final or else Page_Granule <= L.Start_Granule;
                  Find_Granule (Item, L, Page_Granule - 1, After, Page_Granule, Found, Status);
                  if Status /= Ok then
                     Item.Failed := Status;
                     return;
                  end if;
                  Linear := True;
                  exit when not Found;
               end;
            end loop;
         elsif Found then
            Restart_At (Item, After, Skip_Fragment => True);
            loop
               Next_Packet (Item, L, Result, Ends, Gran, Last, Quiet, Status);
               exit when Result /= Got_Packet;
               Base := FLAC_Position (Packet (Item), L.Max_Block);
               exit when Base >= 0;
            end loop;
            if Result = Failed_Read then
               Item.Failed := Status;
               return;
            end if;
            Linear := Result /= Got_Packet or else Base > Target;
         end if;
         if Linear then
            Restart_At (Item, L.Audio_Start, Skip_Fragment => False);
            Base := L.Origin;
         else
            Restart_At (Item, After, Skip_Fragment => True);
         end if;
         Item.Decoder.Reset;
         Item.Next_Granule := Base;
         Item.Need_Anchor := False;
         Item.MD5 := GNAT.MD5.Initial_Context;
         Item.MD5_Active := Linear and then Frame = L.First_Frame and then L.Codec = Audiolib.FLAC and then L.MD5_Known;
         Item.Position := Frame;
         if Frame = L.First_Frame + L.Frames then
            --  The end of the link: the next read moves on.
            Restart_At (Item, L.End_At, Skip_Fragment => False);
            Item.MD5_Active := False;
            Status := Ok;
            return;
         end if;
         --  Decode up to the target.
         loop
            Fill (Item, Diags, Status);
            if Status = Ok then
               declare
                  Staged_End : constant Integer_64 := Item.Stage_First + Integer_64 (Item.Staged_To);
               begin
                  if Staged_End > Target then
                     Item.Staged_From := Natural'Max
                       (Item.Staged_From, Natural (Integer_64'Max (0, Target - Item.Stage_First)));
                     exit;
                  end if;
                  Item.Staged_From := Item.Staged_To;
               end;
            elsif Damage (Status) or else Status = Over_Limit then
               null;
            else
               if Status = End_Of_Stream then
                  Item.Position := Frame;
                  Status := Ok;
               end if;
               return;
            end if;
         end loop;
         Item.Position := Frame;
      end;
      Status := Ok;
   end Seek;

   overriding function Position (Item : Ogg_Reader) return Frame_Count is (Item.Position);

end Audiolib.Internal.Containers.Ogg;
