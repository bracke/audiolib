with Ada.Unchecked_Deallocation;
with Audiolib.Container_Tags;
with Interfaces;
with Audiolib.Internal.Codecs.AAC;
with Audiolib.Internal.Optional_Formats;
with Audiolib.Internal.Codecs.AMR;
with Audiolib.Internal.Reads;
with Audiolib.Internal.USAC;

package body Audiolib.Internal.Containers.MP4 is

   use Interfaces;
   use Audiolib.Internal.Reads;
   use type Byte;
   use type Byte_Offset;
   use type Internal.AAC.Problem;
   use type Codecs.Decoder_Access;

   package A renames Audiolib.Internal.AAC;

   --  How many packets a seek looks back for one that decoding can start at.
   Max_Search : constant := 4_096;
   package D renames Audiolib.Diagnostics;
   package Codec renames Audiolib.Internal.Codecs.AAC;

   --  The most boxes at the top of a file; a longer list is treated as damage.
   Max_Boxes : constant := 65_536;

   --  Times and counts read from a file above this are not believed: they would overflow on the way to frames.
   Huge : constant := 2 ** 40;

   --  The bytes of each packet's place in the list, for Max_Decoder_Memory.
   Place_Bytes : constant := 16;

   procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Bytes_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Codecs.Packet_Decoder'Class, Codecs.Decoder_Access);

   overriding procedure Finalize (Item : in out MP4_Reader) is
   begin
      Free (Item.Bytes);
      Free (Item.Speech);
   end Finalize;

   --  The payload of a box in the bytes of the movie box, or none.
   type Span is record
      Found : Boolean := False;
      First : Long_Long_Integer := 0;
      Last  : Long_Long_Integer := -1;
   end record;

   function Length (Item : Span) return Long_Long_Integer is (Item.Last - Item.First + 1);

   function U32 (Data : Byte_Array; At_Byte : Long_Long_Integer) return Long_Long_Integer is
     (Long_Long_Integer (U32_BE (Data, Natural (At_Byte))));

   --  The payload of the first box Name in Within. Bad when a box there does not fit in Within.
   procedure Find (Data : Byte_Array; Within : Span; Name : String; Result : out Span; Bad : in out Boolean) is
      Pos  : Long_Long_Integer := Within.First;
      Size : Long_Long_Integer;
      Head : Long_Long_Integer;
   begin
      Result := (others => <>);
      if not Within.Found then
         return;
      end if;
      while Within.Last + 1 - Pos >= 8 loop
         Size := U32 (Data, Pos);
         Head := 8;
         if Size = 1 then
            if Within.Last + 1 - Pos < 16 then
               Bad := True;
               return;
            end if;
            declare
               Wide : constant Unsigned_64 := U64_BE (Data, Natural (Pos + 8));
            begin
               Size := (if Wide > Unsigned_64 (Within.Last + 1 - Pos) then Within.Last + 2 - Pos
                        else Long_Long_Integer (Wide));
            end;
            Head := 16;
         elsif Size = 0 then
            Size := Within.Last + 1 - Pos;
         end if;
         if Size < Head or else Size > Within.Last + 1 - Pos then
            Bad := True;
            return;
         end if;
         if Four_CC (Data, Natural (Pos + 4)) = Name then
            Result := (True, Pos + Head, Pos + Size - 1);
            return;
         end if;
         Pos := Pos + Size;
      end loop;
   end Find;

   overriding procedure Open
     (Item   : in out MP4_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      pragma Unreferenced (Start);  --  Detection finds a file type box only at the start of the source.

      File_Size   : Byte_Count := 0;
      Pos         : Byte_Count := 0;
      Movie_First : Byte_Count := 0;
      Movie_Size  : Byte_Count := 0;
      Have_Movie  : Boolean := False;

      procedure Fail (Code : D.Diagnostic_Code; With_Status : Status_Code; Detail : String) is
      begin
         D.Add (Diags, Code, D.Error, Detail, Long_Long_Integer (Pos));
         Status := With_Status;
      end Fail;

      --  The boxes at the top of the file: where the movie box is.
      procedure Walk is
         Head  : Byte_Array (0 .. 15) := [others => 0];
         Got   : Natural;
         Boxes : Natural := 0;
         Size  : Byte_Count;
         Header : Byte_Count;
      begin
         while File_Size - Pos >= 8 loop
            Boxes := Boxes + 1;
            if Boxes > Max_Boxes then
               Fail (D.Generic_Limit, Over_Limit, "more than 65536 boxes");
               return;
            end if;
            Read_Exact (Source.all, Pos, Head (0 .. Byte_Offset (Byte_Count'Min (16, File_Size - Pos)) - 1), Got,
                        Diags, Status);
            if Status /= Ok then
               return;
            end if;
            Size := Byte_Count (U32_BE (Head, 0));
            Header := 8;
            if Size = 1 then
               if File_Size - Pos < 16 then
                  Fail (D.Generic_Malformed, Malformed, "a box header is cut off");
                  return;
               end if;
               declare
                  Wide : constant Unsigned_64 := U64_BE (Head, 8);
               begin
                  Size := (if Wide > Unsigned_64 (File_Size - Pos) then File_Size - Pos + 1 else Byte_Count (Wide));
               end;
               Header := 16;
            elsif Size = 0 then
               Size := File_Size - Pos;
            end if;
            if Size < Header then
               Fail (D.Generic_Malformed, Malformed, "a box smaller than its header");
               return;
            elsif Size > File_Size - Pos then
               if Four_CC (Head, 4) /= "mdat" then
                  Fail (D.Generic_Malformed, Malformed, "a box beyond the end of the file");
                  return;
               end if;
               --  A cut file: the packets beyond its end are left out below.
               D.Add (Diags, D.Generic_Truncated, D.Warning, "the media data goes beyond the end of the file",
                      Long_Long_Integer (Pos));
               Size := File_Size - Pos;
            end if;
            if Four_CC (Head, 4) = "moov" and then not Have_Movie then
               Have_Movie := True;
               Movie_First := Pos + Header;
               Movie_Size := Size - Header;
            end if;
            Pos := Pos + Size;
         end loop;
         Status := Ok;
      end Walk;

      --  The movie box's bytes: its first sound track, its sample table and edit list.
      procedure Parse_Movie (Data : Byte_Array) is
         Bad   : Boolean := False;
         Whole : constant Span := (True, 0, Data'Length - 1);
         Track, Media, Handler, Header, Media_Info, Table, Entries, Stream, Extends : Span;
         Movie_Scale : Long_Long_Integer := 0;
         Media_Scale : Long_Long_Integer := 0;
         Config      : A.Configuration;
         Problem     : A.Problem;
         Largest     : Natural := 0;
         Speech      : Codec_Id := Unknown_Codec;   --  AMR_NB or AMR_WB when the track is one of them

         procedure Damaged (Detail : String) is
         begin
            Fail (D.Generic_Malformed, Malformed, Detail);
         end Damaged;

         --  The time scale of a movie or media header: at 12, or at 20 in version 1.
         function Scale (Box : Span) return Long_Long_Integer is
           (if not Box.Found or else Length (Box) < 20 then 0
            elsif Data (Byte_Offset (Box.First)) = 1 then (if Length (Box) >= 32 then U32 (Data, Box.First + 20) else 0)
            else U32 (Data, Box.First + 12));

         --  The AudioSpecificConfig in the esds box: Status Ok and its place, or a failure.
         procedure Read_Descriptors (First, Last : out Long_Long_Integer) is
            P : Long_Long_Integer := Stream.First + 4;

            function Inside (Count : Long_Long_Integer) return Boolean is (P + Count - 1 <= Stream.Last);

            --  Move over the tag and length of descriptor Tag at P; Size its length.
            procedure Descriptor (Tag : Byte; Size : out Long_Long_Integer; Found : out Boolean) is
            begin
               Size := 0;
               Found := Inside (2) and then Data (Byte_Offset (P)) = Tag;
               if not Found then
                  return;
               end if;
               P := P + 1;
               for K in 1 .. 4 loop
                  if not Inside (1) then
                     Found := False;
                     return;
                  end if;
                  Size := Size * 128 + Long_Long_Integer (Data (Byte_Offset (P)) mod 128);
                  P := P + 1;
                  exit when Data (Byte_Offset (P - 1)) < 128;
               end loop;
            end Descriptor;

            Size  : Long_Long_Integer;
            Found : Boolean;
            Flags : Byte;
            Kind  : Byte;
         begin
            First := 0;
            Last := -1;
            Descriptor (3, Size, Found);
            if not Found or else not Inside (3) then
               Damaged ("no elementary stream descriptor in the esds box");
               return;
            end if;
            Flags := Data (Byte_Offset (P + 2));
            P := P + 3;
            if (Flags and 16#80#) /= 0 then
               P := P + 2;
            end if;
            if (Flags and 16#40#) /= 0 then
               if not Inside (1) then
                  Damaged ("the esds box is cut off");
                  return;
               end if;
               P := P + 1 + Long_Long_Integer (Data (Byte_Offset (P)));
            end if;
            if (Flags and 16#20#) /= 0 then
               P := P + 2;
            end if;
            Descriptor (4, Size, Found);
            if not Found or else not Inside (13) then
               Damaged ("no decoder configuration in the esds box");
               return;
            end if;
            Kind := Data (Byte_Offset (P));
            if Kind not in 16#40# | 16#66# | 16#67# | 16#68# then
               Fail (D.Generic_Unsupported, Unsupported_Codec,
                     "the mp4a track is not AAC: object type" & Byte'Image (Kind));
               return;
            end if;
            P := P + 13;
            Descriptor (5, Size, Found);
            if not Found or else Size = 0 or else not Inside (Size) then
               Damaged ("no AudioSpecificConfig in the esds box");
               return;
            elsif Size > Long_Long_Integer (Bounds.Max_Setup_Bytes) then
               Fail (D.Generic_Limit, Over_Limit, "the AudioSpecificConfig exceeds Max_Setup_Bytes");
               return;
            end if;
            First := P;
            Last := P + Size - 1;
            Status := Ok;
         end Read_Descriptors;

         --  Start the decoder of an AMR track. Its first packet tells how many frames each holds.
         procedure Start_Speech is
            Wide   : constant Boolean := Speech = AMR_WB;
            First  : constant Packet_Place := Item.Packets (0);
            Got    : Natural;
            Blocks : Natural;
         begin
            Item.Speech := new Codecs.AMR.AMR_Decoder;
            Item.Speech.Configure
              ((Setup_Length => 0, Codec => Speech, Sample_Rate => 0, Channels => 1, Layout => <>,
                Setup_Given => False, Data => [1 .. 0 => 0]), Bounds, Info, Diags, Status);
            Info.Container := Audiolib.MP4_File;
            if Status /= Ok then
               return;
            end if;
            Read_Exact (Source.all, First.Offset, Item.Bytes (0 .. Byte_Offset (First.Size) - 1), Got, Diags, Status);
            if Status /= Ok then
               return;
            end if;
            Blocks := Codecs.AMR.Blocks_Of (Item.Bytes (0 .. Byte_Offset (First.Size) - 1), Wide, 1);
            Item.Block := Natural'Max (1, Blocks) * Codecs.AMR.Frame_Samples (Wide);
            Item.Channels := 1;
            Item.History := Codecs.AMR.History;
         end Start_Speech;

         --  The sample entry of the track and its AudioSpecificConfig.
         procedure Read_Entry is
            Sample_Entry : Span;
            Entry_Size   : Long_Long_Integer;
            Children     : Long_Long_Integer;
            Wave         : Span;
         begin
            Find (Data, Table, "stsd", Entries, Bad);
            if not Entries.Found or else Length (Entries) < 16 or else U32 (Data, Entries.First + 4) = 0 then
               Damaged ("no sample description");
               return;
            end if;
            Entry_Size := U32 (Data, Entries.First + 8);
            if Entry_Size < 36 or else Entry_Size > Length (Entries) - 8 then
               Damaged ("a sample description that does not fit");
               return;
            end if;
            Sample_Entry := (True, Entries.First + 16, Entries.First + 8 + Entry_Size - 1);
            declare
               Format : constant String := Four_CC (Data, Natural (Entries.First + 12));
            begin
               if Format = "enca" then
                  Fail (D.Generic_Unsupported, Unsupported_Feature, "the sound is encrypted");
                  return;
               elsif Format in "samr" | "sawb" then
                  Speech := (if Format = "sawb" then AMR_WB else AMR_NB);
                  Status := Ok;
                  return;
               elsif Format = "mp4a" and then Optional_Formats.Left_Out (Audiolib.AAC) then
                  Optional_Formats.Refuse (Audiolib.AAC, Diags, Status);
                  return;
               elsif Format /= "mp4a" then
                  Fail (D.Generic_Unsupported, Unsupported_Codec, "only AAC and AMR are read from MP4 files, not "
                        & Format);
                  return;
               end if;
            end;
            --  The boxes follow the 28 bytes of a version 0 audio sample entry, 16 more in QuickTime's version 1
            --  and 36 more in its version 2.
            case U16_BE (Data, Natural (Sample_Entry.First + 8)) is
               when 0 => Children := 28;
               when 1 => Children := 44;
               when 2 => Children := 64;
               when others =>
                  Fail (D.Generic_Unsupported, Unsupported_Feature, "a sound description of an unknown version");
                  return;
            end case;
            if Children > Length (Sample_Entry) then
               Damaged ("a sound description that is cut off");
               return;
            end if;
            Sample_Entry.First := Sample_Entry.First + Children;
            Find (Data, Sample_Entry, "esds", Stream, Bad);
            if not Stream.Found then
               Find (Data, Sample_Entry, "wave", Wave, Bad);
               Find (Data, Wave, "esds", Stream, Bad);
            end if;
            if Bad then
               Damaged ("a box does not fit in the box that holds it");
            elsif not Stream.Found or else Length (Stream) < 6 then
               Damaged ("no esds box in the sample description");
            else
               declare
                  First, Last : Long_Long_Integer;
               begin
                  Read_Descriptors (First, Last);
                  if Status = Ok then
                     A.Parse_Configuration (Data (Byte_Offset (First) .. Byte_Offset (Last)), Config, Problem);
                     if Problem /= A.No_Problem then
                        Codec.Report_Configuration (Problem, Diags, Status);
                     end if;
                  end if;
               end;
            end if;
         end Read_Entry;

         --  The packets: sizes, chunks and the samples of each chunk.
         procedure Read_Packets is
            Sizes, Runs, Offsets : Span;
            Wide   : Boolean := False;
            Fixed, Count, Run_Count, Chunks : Long_Long_Integer;
            Sample : Long_Long_Integer := 0;
            Run    : Long_Long_Integer := 0;
            Cut    : Boolean := False;
         begin
            Find (Data, Table, "stsz", Sizes, Bad);
            Find (Data, Table, "stsc", Runs, Bad);
            Find (Data, Table, "stco", Offsets, Bad);
            if not Offsets.Found then
               Find (Data, Table, "co64", Offsets, Bad);
               Wide := True;
            end if;
            if not Sizes.Found then
               declare
                  Compact : Span;
               begin
                  Find (Data, Table, "stz2", Compact, Bad);
                  if Compact.Found then
                     Fail (D.Generic_Unsupported, Unsupported_Feature, "compact sample sizes (stz2)");
                  else
                     Damaged ("no sample sizes");
                  end if;
               end;
               return;
            elsif Bad or else not Runs.Found or else not Offsets.Found or else Length (Sizes) < 12
              or else Length (Runs) < 8 or else Length (Offsets) < 8
            then
               Damaged ("no sample table");
               return;
            end if;
            Fixed := U32 (Data, Sizes.First + 4);
            Count := U32 (Data, Sizes.First + 8);
            Run_Count := U32 (Data, Runs.First + 4);
            Chunks := U32 (Data, Offsets.First + 4);
            if Count = 0 then
               Damaged ("the track has no samples");
               return;
            elsif (Fixed = 0 and then Length (Sizes) < 12 + 4 * Count) or else Run_Count = 0
              or else Length (Runs) < 8 + 12 * Run_Count or else Length (Offsets) < 8 + (if Wide then 8 else 4) * Chunks
            then
               Damaged ("a sample table box is cut off");
               return;
            elsif U32 (Data, Runs.First + 8) /= 1 then
               Damaged ("the first sample-to-chunk entry is not for the first chunk");
               return;
            elsif Count > Long_Long_Integer (Bounds.Max_Decoder_Memory) / Place_Bytes then
               Fail (D.Generic_Limit, Over_Limit, "the sample table exceeds Max_Decoder_Memory");
               return;
            end if;
            for K in 1 .. Run_Count - 1 loop
               if U32 (Data, Runs.First + 8 + 12 * K) <= U32 (Data, Runs.First + 8 + 12 * (K - 1)) then
                  Damaged ("the sample-to-chunk entries are not in order");
                  return;
               end if;
            end loop;
            Item.Packets.Reserve_Capacity (Ada.Containers.Count_Type (Count));
            for Chunk in 1 .. Chunks loop
               while Run + 1 < Run_Count and then U32 (Data, Runs.First + 8 + 12 * (Run + 1)) <= Chunk loop
                  Run := Run + 1;
               end loop;
               if U32 (Data, Runs.First + 8 + 12 * Run + 8) /= 1 then
                  Fail (D.Generic_Unsupported, Unsupported_Feature, "a second sample description");
                  return;
               end if;
               declare
                  Place : Unsigned_64 :=
                    (if Wide then U64_BE (Data, Natural (Offsets.First + 8 + 8 * (Chunk - 1)))
                     else Unsigned_64 (U32 (Data, Offsets.First + 8 + 4 * (Chunk - 1))));
                  Size  : Long_Long_Integer;
               begin
                  for K in 1 .. U32 (Data, Runs.First + 8 + 12 * Run + 4) loop
                     exit when Sample = Count;
                     Size := (if Fixed > 0 then Fixed else U32 (Data, Sizes.First + 12 + 4 * Sample));
                     if Size > Long_Long_Integer (Bounds.Max_Packet_Bytes) then
                        Fail (D.Generic_Limit, Over_Limit, "a packet above Max_Packet_Bytes");
                        return;
                     elsif Place > Unsigned_64 (File_Size) or else Unsigned_64 (Size) > Unsigned_64 (File_Size) - Place
                     then
                        Cut := True;
                        exit;
                     end if;
                     Item.Packets.Append (Packet_Place'(Byte_Count (Place), Natural (Size)));
                     Largest := Natural'Max (Largest, Natural (Size));
                     Place := Place + Unsigned_64 (Size);
                     Sample := Sample + 1;
                  end loop;
               end;
               exit when Sample = Count or else Cut;
            end loop;
            if Cut then
               D.Add (Diags, D.Generic_Truncated, D.Warning, "the packets beyond the end of the file are left out",
                      Frame => Sample * Long_Long_Integer (Item.Block));
            elsif Sample < Count then
               D.Add (Diags, D.Generic_Malformed, D.Warning, "the chunks hold fewer packets than the sample sizes");
            end if;
            if Item.Packets.Is_Empty then
               Fail (D.Generic_Truncated, Truncated, "no packet lies within the file");
               return;
            end if;
            Status := Ok;
         end Read_Packets;

         --  The frames presented: the time-to-sample table's length, and the first edit with media.
         procedure Set_Up_Frames is
            Rate   : constant Long_Long_Integer := Long_Long_Integer (Info.Sample_Rate);
            Total  : Long_Long_Integer := Long_Long_Integer (Item.Packets.Length) * Long_Long_Integer (Item.Block);
            Times  : Span;
            Edits, List : Span;
         begin
            Find (Data, Table, "stts", Times, Bad);
            if Times.Found and then Length (Times) >= 8 and then Length (Times) >= 8 + 8 * U32 (Data, Times.First + 4)
            then
               declare
                  Sum : Long_Long_Integer := 0;
                  Count, Each : Long_Long_Integer;
               begin
                  for K in 0 .. U32 (Data, Times.First + 4) - 1 loop
                     Count := U32 (Data, Times.First + 8 + 8 * K);
                     Each := U32 (Data, Times.First + 12 + 8 * K);
                     --  The product of two such numbers may be beyond 2 ** 63.
                     Sum := (if Each > 0 and then Count > Huge / Each then Huge + 1 else Sum + Count * Each);
                     exit when Sum > Huge;
                  end loop;
                  if Sum in 1 .. Huge then
                     Total := Long_Long_Integer'Min (Total, Sum * Rate / Media_Scale);
                  end if;
               end;
            end if;
            --  The first frames decoded belong before the first block.
            if Total > Long_Long_Integer (Item.Latency) then
               Total := Total - Long_Long_Integer (Item.Latency);
               Item.Skipped := Frame_Count (Item.Latency);
            end if;
            Find (Data, Track, "edts", Edits, Bad);
            Find (Data, Edits, "elst", List, Bad);
            if List.Found and then Length (List) >= 8 then
               declare
                  Version : constant Byte := Data (Byte_Offset (List.First));
                  Bytes   : constant Long_Long_Integer := (if Version = 1 then 20 else 12);
                  Edits_Count : constant Long_Long_Integer := U32 (Data, List.First + 4);
                  Applied, Delayed, More : Boolean := False;
                  Skip, Present : Long_Long_Integer := 0;
               begin
                  if Length (List) < 8 + Bytes * Edits_Count then
                     D.Add (Diags, D.Generic_Malformed, D.Warning, "the edit list is cut off; it is not applied");
                  else
                     for K in 0 .. Edits_Count - 1 loop
                        declare
                           At_Byte  : constant Long_Long_Integer := List.First + 8 + Bytes * K;
                           Segment  : Unsigned_64;
                           Raw_Time : Unsigned_64;
                           Time     : Long_Long_Integer;
                        begin
                           if Version = 1 then
                              Segment := U64_BE (Data, Natural (At_Byte));
                              Raw_Time := U64_BE (Data, Natural (At_Byte + 8));
                              Time := (if Raw_Time >= 2 ** 63 then -1
                                       elsif Raw_Time > Huge then Huge + 1 else Long_Long_Integer (Raw_Time));
                           else
                              Segment := Unsigned_64 (U32 (Data, At_Byte));
                              Raw_Time := Unsigned_64 (U32 (Data, At_Byte + 4));
                              Time := (if Raw_Time >= 2 ** 31 then -1 else Long_Long_Integer (Raw_Time));
                           end if;
                           if Time < 0 then
                              Delayed := True;
                           elsif Applied then
                              More := True;
                           else
                              Applied := True;
                              Skip := (if Time > Huge then Total else Time * Rate / Media_Scale);
                              Present := (if Segment > Huge or else Movie_Scale = 0 then 0
                                          else Long_Long_Integer (Segment) * Rate / Movie_Scale);
                           end if;
                        end;
                     end loop;
                     if Delayed then
                        D.Add (Diags, D.Generic_Unsupported, D.Warning,
                               "the edit list delays the sound; the delay is not applied");
                     end if;
                     if More then
                        D.Add (Diags, D.Generic_Unsupported, D.Warning,
                               "only the first edit with media of the edit list is applied");
                     end if;
                     if Applied and then Skip >= Total then
                        D.Add (Diags, D.Generic_Malformed, D.Warning,
                               "the edit list starts beyond the sound; it is not applied");
                     elsif Applied then
                        Item.Skipped := Item.Skipped + Frame_Count (Skip);
                        Total := Total - Skip;
                        if Present > 0 then
                           Total := Long_Long_Integer'Min (Total, Present);
                        end if;
                     end if;
                  end if;
               end;
            end if;
            Item.Total := Frame_Count (Total);
         end Set_Up_Frames;

      begin
         Find (Data, Whole, "mvex", Extends, Bad);
         if Extends.Found then
            Fail (D.Generic_Unsupported, Unsupported_Feature, "movie fragments are not read");
            return;
         end if;
         Find (Data, Whole, "mvhd", Header, Bad);
         Movie_Scale := Scale (Header);
         --  The first sound track.
         declare
            Rest : Span := Whole;
         begin
            loop
               Find (Data, Rest, "trak", Track, Bad);
               exit when not Track.Found or else Bad;
               Find (Data, Track, "mdia", Media, Bad);
               Find (Data, Media, "hdlr", Handler, Bad);
               exit when Handler.Found and then Length (Handler) >= 12
                 and then Four_CC (Data, Natural (Handler.First + 8)) = "soun";
               Rest := (True, Track.Last + 1, Whole.Last);
            end loop;
         end;
         if Bad then
            Damaged ("a box does not fit in the box that holds it");
            return;
         elsif not Track.Found then
            Fail (D.Generic_Unsupported, Unsupported_Codec, "the file has no sound track");
            return;
         end if;
         Find (Data, Media, "mdhd", Header, Bad);
         Media_Scale := Scale (Header);
         Find (Data, Media, "minf", Media_Info, Bad);
         Find (Data, Media_Info, "stbl", Table, Bad);
         if Media_Scale = 0 then
            Damaged ("no media time scale");
            return;
         elsif not Table.Found then
            Damaged ("no sample table");
            return;
         end if;
         Read_Entry;
         if Status /= Ok then
            return;
         end if;
         Read_Packets;
         if Status /= Ok then
            return;
         end if;
         Item.Bytes := new Byte_Array (0 .. Byte_Offset (Natural'Max (1, Largest)) - 1);
         if Speech /= Unknown_Codec then
            Start_Speech;
            if Status = Ok then
               Set_Up_Frames;
            end if;
            return;
         end if;
         --  A layout the configuration leaves to the stream comes from the first packet, and often only the packets
         --  tell of band replication.
         if Item.Packets (0).Size > 0 then
            declare
               First : constant Packet_Place := Item.Packets (0);
               Got   : Natural;
            begin
               Read_Exact (Source.all, First.Offset, Item.Bytes (0 .. Byte_Offset (First.Size) - 1), Got, Diags,
                           Status);
               if Status /= Ok then
                  return;
               end if;
               if not Config.Layout_Known then
                  A.Adopt_Layout (Item.Bytes (0 .. Byte_Offset (First.Size) - 1), 0, Config, Problem);
               end if;
               if Problem = A.No_Problem then
                  --  Examining decodes, so the limits come first.
                  Codec.Check (Config, Bounds, Diags, Status);
                  if Status /= Ok then
                     return;
                  end if;
                  A.Examine (Config, Item.Bytes (0 .. Byte_Offset (First.Size) - 1), 0);
               end if;
            end;
         elsif not Config.Layout_Known then
            Problem := A.Truncated;
         end if;
         if Problem /= A.No_Problem then
            Codec.Report_Configuration (Problem, Diags, Status);
            return;
         end if;
         Item.Block := A.Output_Length (Config);
         Codec.Prepare (Item.Core, Config, Bounds, Info, Diags, Status);
         Info.Container := Audiolib.MP4_File;
         if Status /= Ok then
            return;
         end if;
         Item.Channels := Info.Channels;
         Item.History := A.History (Config);
         Item.Alignment := A.Alignment (Config);
         Item.Unified := Config.Unified;
         Item.Latency := A.Latency (Config);
         Set_Up_Frames;
      end Parse_Movie;

   begin
      Info := (others => <>);
      Info.Container := Audiolib.MP4_File;
      Info.Codec := Audiolib.AAC;
      Item.Source := Source;
      if not Source.Size_Known then
         Fail (D.Generic_Unsupported, Unsupported_Feature, "a source of unknown size");
         return;
      end if;
      File_Size := Source.Size;
      Walk;
      if Status /= Ok then
         return;
      elsif not Have_Movie then
         Pos := 0;
         Fail (D.Generic_Malformed, Malformed, "no movie box");
         return;
      elsif Movie_Size > Byte_Count (Bounds.Max_Metadata_Bytes) then
         Pos := Movie_First;
         Fail (D.Generic_Limit, Over_Limit, "the movie box exceeds Max_Metadata_Bytes");
         return;
      end if;
      Pos := Movie_First;
      declare
         Movie : Bytes_Access := new Byte_Array (0 .. Byte_Offset (Movie_Size) - 1);
         Got   : Natural;
      begin
         Read_Exact (Source.all, Movie_First, Movie.all, Got, Diags, Status);
         if Status = Ok then
            Status := Malformed;
            Parse_Movie (Movie.all);
            if Status = Ok then
               Container_Tags.Read_Movie (Movie.all, Bounds, Info.Tags, Diags);
            end if;
         end if;
         Free (Movie);
      exception
         when others =>
            Free (Movie);
            raise;
      end;
      if Status /= Ok then
         return;
      end if;
      Info.Total_Known := True;
      Info.Total_Frames := Item.Total;
      Info.Seekable := True;
   exception
      when Storage_Error =>
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the sample table or the decoder");
         Status := Out_Of_Memory;
   end Open;

   --  Decode packet Index into the decoder. A damaged packet becomes silence of its length, with a warning, so that
   --  the positions of all others stay exact; a packet that needs an unsupported tool stops the stream.
   procedure Decode
     (Item   : in out MP4_Reader;
      Index  : Natural;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Place   : constant Packet_Place := Item.Packets (Index);
      Got     : Natural;
      Next    : Byte_Offset;
      Problem : A.Problem := A.Truncated;
   begin
      Item.Held := -1;
      Read_Exact (Item.Source.all, Place.Offset, Item.Bytes (0 .. Byte_Offset (Place.Size) - 1), Got, Diags, Status);
      if Status /= Ok then
         return;
      end if;
      if Item.Speech /= null then
         Item.Speech.Decode (Item.Bytes (0 .. Byte_Offset (Place.Size) - 1), Item.Voice, Diags, Status);
         Item.Held := Index;
         Item.Silent := Status /= Ok;
         if Status /= Out_Of_Memory then
            Status := Ok;
         end if;
         return;
      end if;
      if Place.Size > 0 then
         Item.Core.Decode_Block (Item.Bytes (0 .. Byte_Offset (Place.Size) - 1), 0, Next, Problem);
      end if;
      Item.Held := Index;
      Item.Silent := Problem /= A.No_Problem;
      if Item.Silent then
         Codec.Report_Block
           (Problem, (if Problem in A.Unsupported_Problem then D.Error else D.Warning), Diags, Status,
            Long_Long_Integer (Place.Offset));
         if Problem in A.Unsupported_Problem then
            Item.Failed := Status;
            return;
         end if;
         Item.Core.Reset;
      end if;
      if Item.Core.Band_Replication_Seen and then not Item.Told then
         Item.Told := True;
         Codec.Report_Band_Replication (Diags);
      end if;
      Status := Ok;
   end Decode;

   overriding procedure Read
     (Item       : in out MP4_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code)
   is
      Left : constant Frame_Count := Item.Total - Item.Next;

      --  The packet to start at for one that Index is near enough to: the last one there that needs none before it.
      --  How far back that is searched is bounded; from there on the sound is silent until one comes.
      function First_Of (Index : Natural) return Natural is
         First   : Byte_Array (0 .. 0);
         Got     : Natural;
         Ignored : Diagnostics.Diagnostic_List;
         Result  : Status_Code;
      begin
         if not Item.Unified then
            return Index;
         end if;
         for K in reverse Integer'Max (0, Index - Max_Search) .. Index loop
            if Item.Packets (K).Size > 0 then
               Read_Exact (Item.Source.all, Item.Packets (K).Offset, First, Got, Ignored, Result);
               if Result /= Ok or else Internal.USAC.Independent (First (0)) then
                  return K;
               end if;
            end if;
         end loop;
         return Index;
      end First_Of;
   begin
      Into.Clear;
      if Item.Failed /= Ok then
         Status := Item.Failed;
         return;
      elsif Left = 0 then
         Status := End_Of_Stream;
         return;
      end if;
      declare
         Place  : constant Frame_Count := Item.Skipped + Item.Next;
         Index  : constant Natural := Natural (Place / Frame_Count (Item.Block));
         Inside : constant Natural := Natural (Place mod Frame_Count (Item.Block));
         Count  : constant Positive := Positive
           (Frame_Count'Min (Left, Frame_Count (Positive'Min (Max_Frames, Item.Block - Inside))));
         Early   : constant Natural :=
           (if Item.Held in Index - 1 .. Index and then Item.Held >= 0 then Index
            else First_Of (Integer'Max (0, Index - Item.History)));
         Ignored : Diagnostics.Diagnostic_List;
      begin
         if Item.Held /= Index then
            --  Away from the packet before: start the decoder afresh, with the blocks this one needs before it.
            if Item.Held /= Index - 1 then
               if Item.Speech = null then
                  Item.Core.Reset;
               else
                  Item.Speech.Reset;
                  Item.Speech.Pass (Frame_Count (Early - Early mod Item.Alignment) * Frame_Count (Item.Block));
               end if;
               for K in Early - Early mod Item.Alignment .. Index - 1 loop
                  Decode (Item, K, Ignored, Status);
                  if Status /= Ok then
                     if Item.Failed = Ok then
                        D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
                     end if;
                     return;
                  end if;
               end loop;
            end if;
            Decode (Item, Index, Diags, Status);
            if Status /= Ok then
               return;
            end if;
         end if;
         if Item.Speech = null then
            Into.Prepare (Item.Channels, Count, Descriptions.Float_Samples, 0, Status);
         else
            Into.Prepare (Item.Channels, Count, Descriptions.Integer_Samples, 16, Status);
         end if;
         if Status /= Ok then
            D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the output buffer");
            return;
         end if;
         if Item.Speech /= null then
            --  A packet with fewer frames than the first ends in silence.
            declare
               Plane : Buffers.Integer_Samples (0 .. Count - 1);
            begin
               for K in Plane'Range loop
                  Plane (K) :=
                    (if Item.Silent or else Inside + K >= Item.Voice.Frames then 0
                     else Item.Voice.Integer_Sample (1, Inside + K));
               end loop;
               Into.Put (1, 0, Plane);
            end;
            Into.Set_Frames (Count);
            Item.Next := Item.Next + Frame_Count (Count);
            return;
         end if;
         declare
            Plane : Buffers.Float_Samples (0 .. Count - 1);
         begin
            for C in 1 .. Item.Channels loop
               for K in Plane'Range loop
                  Plane (K) := (if Item.Silent then 0.0 else Item.Core.Sample (C, Inside + K));
               end loop;
               Into.Put (C, 0, Plane);
            end loop;
         end;
         Into.Set_Frames (Count);
         Item.Next := Item.Next + Frame_Count (Count);
         Status := Ok;
      end;
   end Read;

   overriding procedure Seek
     (Item   : in out MP4_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      if Item.Failed /= Ok then
         Status := Item.Failed;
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

   overriding function Position (Item : MP4_Reader) return Frame_Count is (Item.Next);

end Audiolib.Internal.Containers.MP4;
