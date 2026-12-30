with Audiolib.ID3_Tags;
with Audiolib.Internal.Codecs.MPEG_Audio;

package body Audiolib.Internal.Containers.MPEG_Audio is

   package D renames Audiolib.Diagnostics;
   package Codec renames Audiolib.Internal.Codecs.MPEG_Audio;

   use type M.Problem;
   use type Byte;

   --  Decoders and the filters of encoders add this delay to the one that the LAME extension states.
   Decoder_Delay : constant := 529;

   --  Make the bytes at Offset available: Index is the place of the first in the cache, Available how many of the
   --  Count wanted there are (fewer only at the end of the source).
   procedure Ensure
     (Item      : in out MPEG_Reader;
      Offset    : Byte_Count;
      Count     : Positive;
      Index     : out Byte_Offset;
      Available : out Natural;
      Status    : out Status_Code)
     with Pre => Count <= Cache_Bytes
   is
      Last : Byte_Offset;
   begin
      Status := Ok;
      if Offset < Item.Cache_Start or else Offset - Item.Cache_Start + Byte_Count (Count) > Byte_Count (Item.Cached)
      then
         Item.Cached := 0;
         Item.Cache_Start := Offset;
         Item.Source.Read_At (Offset, Item.Cache, Last, Status);
         if Status /= Ok then
            Index := 0;
            Available := 0;
            return;
         end if;
         Item.Cached := Natural (Last - Item.Cache'First + 1);
      end if;
      Index := Byte_Offset (Offset - Item.Cache_Start);
      Available := Natural'Min (Count, Item.Cached - Natural (Index));
   end Ensure;

   --  The header at Offset, when there is one.
   procedure Header_At
     (Item : in out MPEG_Reader; Offset : Byte_Count; Header : out M.Frame_Header; Found : out Boolean;
      Status : out Status_Code)
   is
      Index : Byte_Offset;
      Got   : Natural;
   begin
      Header := (others => <>);
      Found := False;
      Ensure (Item, Offset, M.Header_Bytes, Index, Got, Status);
      if Status = Ok and then Got = M.Header_Bytes then
         M.Parse_Header (Item.Cache, Index, Header, Found);
      end if;
   end Header_At;

   --  The size of a frame of the stream, or 0 when it is not known.
   function Size_Of (Item : MPEG_Reader; Header : M.Frame_Header) return Natural is
     (if Header.Frame_Bytes > 0 then Header.Frame_Bytes
      elsif Item.Free_Bytes > 0 then Item.Free_Bytes + Header.Padding
      else 0);

   --  Whether a tag that ends files starts at Offset: ID3v1 in the last 128 bytes, APE, or Lyrics3.
   procedure Find_Tag (Item : in out MPEG_Reader; Offset : Byte_Count; Found : out Boolean; Status : out Status_Code)
   is
      Index : Byte_Offset;
      Got   : Natural;
      Text  : String (1 .. 8) := [others => ' '];
   begin
      Ensure (Item, Offset, 129, Index, Got, Status);
      for K in 1 .. Natural'Min (Got, 8) loop
         Text (K) := Character'Val (Item.Cache (Index + Byte_Offset (K) - 1));
      end loop;
      Found := (Got = 128 and then Text (1 .. 3) = "TAG") or else Text in "APETAGEX" | "LYRICSBE";
   end Find_Tag;

   --  Whether the frame Header of Size bytes at Offset is followed by another one of the stream, by a tag, or by
   --  the end of the source. A frame that the source cuts off does not count.
   procedure Confirm
     (Item : in out MPEG_Reader; Offset : Byte_Count; Header : M.Frame_Header; Size : Positive; Right : out Boolean;
      Status : out Status_Code)
   is
      Index : Byte_Offset;
      Got   : Natural;
      Next  : M.Frame_Header;
   begin
      Ensure (Item, Offset, Size + 1, Index, Got, Status);
      Right := Status = Ok and then Got = Size;
      if Status = Ok and then Got > Size then
         Header_At (Item, Offset + Byte_Count (Size), Next, Right, Status);
         Right := Right and then M.Same_Stream (Header, Next);
         if Status = Ok and then not Right then
            Find_Tag (Item, Offset + Byte_Count (Size), Right, Status);
         end if;
      end if;
   end Confirm;

   --  Find the size of the free-format frames from the one at Offset: the next header of the stream that has a third
   --  one at the same distance.
   procedure Measure_Free
     (Item : in out MPEG_Reader; Offset : Byte_Count; Header : M.Frame_Header; Status : out Status_Code)
   is
      Next  : M.Frame_Header;
      Found : Boolean;
      Right : Boolean;
   begin
      Item.Free_Bytes := 0;
      for Distance in M.Header_Bytes + 1 .. M.Max_Frame loop
         Header_At (Item, Offset + Byte_Count (Distance), Next, Found, Status);
         exit when Status /= Ok;
         if Found and then M.Same_Stream (Header, Next) then
            Item.Free_Bytes := Distance - Header.Padding;
            Confirm (Item, Offset + Byte_Count (Distance), Next, Size_Of (Item, Next), Right, Status);
            exit when Status /= Ok or else Right;
            Item.Free_Bytes := 0;
         end if;
      end loop;
   end Measure_Free;

   --  Whether a frame of the stream that another one confirms starts within the frame Unit at Offset.
   procedure Find_Within
     (Item : in out MPEG_Reader; Unit : Unit_Info; Offset : Byte_Count; Found : out Boolean; Status : out Status_Code)
   is
      Next : M.Frame_Header;
   begin
      Found := False;
      Status := Ok;
      for Place in Offset + M.Header_Bytes .. Offset + Byte_Count (Unit.Bytes) - 1 loop
         Header_At (Item, Place, Next, Found, Status);
         exit when Status /= Ok;
         Found := Found and then M.Same_Stream (Item.First, Next) and then Size_Of (Item, Next) > 0;
         if Found then
            Confirm (Item, Place, Next, Size_Of (Item, Next), Found, Status);
            exit when Found or else Status /= Ok;
         end if;
      end loop;
   end Find_Within;

   --  Find the next frame of the stream from Offset on. It is there or, after damage, at the first place behind that
   --  another frame confirms. Status is Ok, End_Of_Stream, or the source's failure. Passed counts the bytes passed
   --  over. Cut says that the source ends inside the frame.
   procedure Find_Unit
     (Item   : in out MPEG_Reader;
      Offset : Byte_Count;
      Unit   : out Unit_Info;
      Passed : out Byte_Count;
      Cut    : out Boolean;
      Status : out Status_Code)
   is
      Place : Byte_Count := Offset;
      Index : Byte_Offset;
      Got   : Natural;
      Found : Boolean;
   begin
      Unit := (others => <>);
      Cut := False;
      loop
         Ensure (Item, Place, M.Header_Bytes, Index, Got, Status);
         Passed := Place - Offset;
         if Status /= Ok then
            return;
         elsif Got < M.Header_Bytes then
            Passed := Passed + Byte_Count (Got);
            Status := End_Of_Stream;
            return;
         end if;
         if Item.Cache (Index) = 16#FF# then
            M.Parse_Header (Item.Cache, Index, Unit.Header, Found);
            Unit.Bytes := (if Found and then M.Same_Stream (Item.First, Unit.Header) then Size_Of (Item, Unit.Header)
                           else 0);
            if Unit.Bytes > 0 then
               Confirm (Item, Place, Unit.Header, Unit.Bytes, Found, Status);
               exit when Status /= Ok or else Found;
               if Place = Offset then
                  --  In its place, a frame counts unless a confirmed one starts within it.
                  Find_Within (Item, Unit, Place, Found, Status);
                  exit when Status /= Ok or else not Found;
               end if;
            end if;
         elsif Item.Cache (Index) in Character'Pos ('T') | Character'Pos ('A') | Character'Pos ('L') then
            Find_Tag (Item, Place, Found, Status);
            if Found or else Status /= Ok then
               if Status = Ok then
                  Status := End_Of_Stream;
               end if;
               return;
            end if;
         end if;
         Place := Place + 1;
      end loop;
      if Status = Ok then
         Unit.Offset := Place;
         Ensure (Item, Place, Unit.Bytes, Index, Got, Status);
         Cut := Got < Unit.Bytes;
      end if;
   end Find_Unit;

   --  Read the header that some encoders put into the first frame, Unit. Present says whether there is one; First and
   --  Last are the samples it says to leave out at the ends.
   procedure Read_Info
     (Item : in out MPEG_Reader; Unit : Unit_Info; Present : out Boolean; First, Last : out Natural;
      Status : out Status_Code)
   is
      Index : Byte_Offset;
      Got   : Natural;
      Place : Byte_Offset;

      function Text return String is
        [for K in 1 .. 4 => Character'Val (Item.Cache (Place + Byte_Offset (K) - 1))];

      function Value (At_Byte : Byte_Offset) return Natural is (Natural (Item.Cache (Place + At_Byte)));
   begin
      Present := False;
      First := 0;
      Last := 0;
      Ensure (Item, Unit.Offset, Unit.Bytes, Index, Got, Status);
      Place := Index + M.Header_Bytes + Byte_Offset (M.Side_Bytes (Unit.Header));
      if Status /= Ok or else Got < Unit.Bytes or else Unit.Header.Layer /= 3
        or else Place + 8 > Index + Byte_Offset (Unit.Bytes) or else Text not in "Xing" | "Info"
      then
         return;
      end if;
      Present := True;
      --  Behind the flags: the frames, the bytes, a table of 100 entries, the quality; each when its flag is set.
      declare
         Flags : constant Natural := Value (7);
      begin
         Place := Place + 8
           + Byte_Offset (4 * (Flags mod 2) + 4 * (Flags / 2 mod 2) + 100 * (Flags / 4 mod 2) + 4 * (Flags / 8 mod 2));
      end;
      --  The extension: 9 characters that name the encoder, 12 bytes, then two numbers of 12 bits.
      if Place + 24 <= Index + Byte_Offset (Unit.Bytes) and then Value (0) /= 0 then
         First := Value (21) * 16 + Value (22) / 16 + Decoder_Delay;
         Last := Natural'Max (0, (Value (22) mod 16) * 256 + Value (23) - Decoder_Delay);
      end if;
   end Read_Info;

   --  Walk over all frames from Offset: count them and fill the index.
   procedure Scan
     (Item : in out MPEG_Reader; From : Byte_Count; Diags : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Offset : Byte_Count := From;
      Unit   : Unit_Info;
      Passed : Byte_Count;
      Cut    : Boolean;
      Lost   : Boolean := False;
   begin
      loop
         Find_Unit (Item, Offset, Unit, Passed, Cut, Status);
         if Passed > 0 and then not Lost then
            Lost := True;
            D.Add (Diags, D.Mpeg_Lost_Sync, D.Warning, "bytes that are not MPEG audio frames are skipped",
                   Long_Long_Integer (Offset));
         end if;
         exit when Status /= Ok;
         if Cut then
            D.Add (Diags, D.Mpeg_Truncated_Frame, D.Warning, "the last MPEG audio frame is cut off and is ignored",
                   Long_Long_Integer (Unit.Offset));
            exit;
         end if;
         if Item.Units mod Item.Step = 0 then
            if Item.Entries = Item.Index'Length then
               for K in 0 .. Item.Entries / 2 - 1 loop
                  Item.Index (K) := Item.Index (2 * K);
               end loop;
               Item.Entries := Item.Entries / 2;
               Item.Step := 2 * Item.Step;
            end if;
            Item.Index (Item.Entries) := Unit.Offset;
            Item.Entries := Item.Entries + 1;
         end if;
         if Unit.Header.Layer = 3 then
            Item.Least_Data := Natural'Min
              (Item.Least_Data, Integer'Max (1, Unit.Bytes - M.Header_Bytes - 2 - M.Side_Bytes (Unit.Header)));
         end if;
         Item.Units := Item.Units + 1;
         Offset := Unit.Offset + Byte_Count (Unit.Bytes);
      end loop;
      if Status = End_Of_Stream then
         Status := Ok;
      end if;
   end Scan;

   overriding procedure Open
     (Item   : in out MPEG_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Place   : Byte_Count := Start;
      Index   : Byte_Offset;
      Got     : Natural;
      Found   : Boolean := False;
      Unit    : Unit_Info;
      Passed  : Byte_Count;
      Cut     : Boolean;
      Tagged_Frame : Boolean;
      First, Last  : Natural;

      procedure Failed_Source is
      begin
         D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
      end Failed_Source;
   begin
      Info := (others => <>);
      Info.Container := MP3_Stream;
      Info.Codec := Audiolib.MPEG_Audio;
      Item.Source := Source;

      --  The first frame that another one, a tag or the end of the source confirms.
      loop
         Ensure (Item, Place, M.Header_Bytes, Index, Got, Status);
         exit when Status /= Ok or else Got < M.Header_Bytes;
         if Item.Cache (Index) = 16#FF# then
            M.Parse_Header (Item.Cache, Index, Item.First, Found);
            if Found then
               if Item.First.Kbps = 0 then
                  Measure_Free (Item, Place, Item.First, Status);
               end if;
               Found := False;
               if Status = Ok and then Size_Of (Item, Item.First) > 0 then
                  Confirm (Item, Place, Item.First, Size_Of (Item, Item.First), Found, Status);
               end if;
               exit when Found or else Status /= Ok;
            end if;
         end if;
         Place := Place + 1;
      end loop;
      if Status /= Ok then
         Failed_Source;
         return;
      elsif not Found then
         D.Add (Diags, D.Mpeg_Bad_Configuration, D.Error, "the stream has no complete MPEG audio frame");
         Status := Truncated;
         return;
      end if;
      if Place > Start then
         D.Add (Diags, D.Mpeg_Lost_Sync, D.Warning, "bytes before the first MPEG audio frame are skipped",
                Long_Long_Integer (Start));
      end if;

      Codec.Describe (Item.First.Sample_Rate, Item.First.Channels, Bounds, Info, Diags, Status);
      Info.Container := MP3_Stream;
      if Status /= Ok then
         return;
      end if;
      Item.Channels := Item.First.Channels;
      Find_Unit (Item, Place, Unit, Passed, Cut, Status);
      if Status = Ok then
         Read_Info (Item, Unit, Tagged_Frame, First, Last, Status);
         if Tagged_Frame then
            Place := Unit.Offset + Byte_Count (Unit.Bytes);
         end if;
      end if;
      if Status = Ok then
         Scan (Item, Place, Diags, Status);
      end if;
      if Status /= Ok then
         Failed_Source;
         return;
      end if;
      declare
         Samples : constant Frame_Count := Item.Units * Frame_Count (Item.First.Samples);
      begin
         Item.Skipped := Frame_Count'Min (Samples, Frame_Count (First));
         Item.Total := Samples - Item.Skipped - Frame_Count'Min (Samples - Item.Skipped, Frame_Count (Last));
      end;
      Info.Total_Known := True;
      Info.Total_Frames := Item.Total;
      if Start > 0 then
         ID3_Tags.Read (Source.all, Start, Bounds, Info.Tags, Diags);
      end if;
      Info.Seekable := True;
      Seek (Item, 0, Diags, Status);
   end Open;

   --  Decode the next frame. A damaged one becomes silence of its length, with a warning, so that the positions of all
   --  others stay exact.
   procedure Decode_Next (Item : in out MPEG_Reader; Diags : in out Diagnostics.Diagnostic_List;
                          Status : out Status_Code)
   is
      Unit    : Unit_Info;
      Passed  : Byte_Count;
      Cut     : Boolean;
      Index   : Byte_Offset;
      Got     : Natural;
      Problem : M.Problem;
   begin
      Item.Held := 0;
      Item.Taken := 0;
      Find_Unit (Item, Item.Next_Offset, Unit, Passed, Cut, Status);
      if Status = Ok and then Cut then
         Status := End_Of_Stream;
      elsif Status = Ok then
         Ensure (Item, Unit.Offset, Unit.Bytes, Index, Got, Status);
      end if;
      if Status not in Ok | End_Of_Stream then
         D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
      end if;
      if Status /= Ok then
         return;
      end if;
      Item.Next_Offset := Unit.Offset + Byte_Count (Unit.Bytes);
      Item.Core.Decode_Frame (Item.Cache (Index .. Index + Byte_Offset (Unit.Bytes) - 1), Unit.Header, Problem);
      if Problem /= M.No_Problem then
         Codec.Report_Frame (Problem, D.Warning, Diags, Status, Long_Long_Integer (Unit.Offset));
      end if;
      Item.Silent := Problem in M.Damage;
      Item.Current := Unit.Header;
      Item.Held := Unit.Header.Samples;
      Status := Ok;
   end Decode_Next;

   overriding procedure Read
     (Item       : in out MPEG_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code) is
   begin
      Into.Clear;
      if Item.Delivered = Item.Total then
         Status := End_Of_Stream;
         return;
      elsif Item.Taken = Item.Held then
         Decode_Next (Item, Diags, Status);
         if Status /= Ok then
            return;
         end if;
      end if;
      declare
         Count : constant Positive := Natural
           (Frame_Count'Min (Frame_Count (Natural'Min (Max_Frames, Item.Held - Item.Taken)),
                             Item.Total - Item.Delivered));
         Plane : Buffers.Float_Samples (0 .. Count - 1);
      begin
         Into.Prepare (Item.Channels, Count, Descriptions.Float_Samples, 0, Status);
         if Status /= Ok then
            D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the output buffer");
            return;
         end if;
         for C in 1 .. Item.Channels loop
            for K in Plane'Range loop
               Plane (K) := (if Item.Silent then 0.0
                             else Codec.Sample (Item.Core, Item.Current, Item.Channels, C, Item.Taken + K));
            end loop;
            Into.Put (C, 0, Plane);
         end loop;
         Into.Set_Frames (Count);
         Item.Taken := Item.Taken + Count;
         Item.Delivered := Item.Delivered + Frame_Count (Count);
      end;
   end Read;

   overriding procedure Seek
     (Item   : in out MPEG_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Samples : constant Frame_Count := Frame_Count (Item.First.Samples);
      Target  : Frame_Count;      --  the frame of the stream with the sample
      Lead    : Frame_Count;      --  frames decoded before it
      From    : Frame_Count;
      Unit    : Unit_Info;
      Passed  : Byte_Count;
      Cut     : Boolean;
      Ignored : Diagnostics.Diagnostic_List;
   begin
      Status := Ok;
      if Frame > Item.Total then
         D.Add (Diags, D.Seek_Out_Of_Range, D.Error, "the target is beyond the last frame");
         Status := Invalid_Argument;
         return;
      end if;
      Item.Core.Reset;
      Item.Held := 0;
      Item.Taken := 0;
      Item.Delivered := Frame;
      if Frame = Item.Total then
         return;
      end if;
      Target := (Frame + Item.Skipped) / Samples;
      --  The filter remembers 15 samples of each subband, which two frames of any layer give, and in Layer III the
      --  first of them needs the overlap of a third. That one may take its data from the frames before.
      Lead := (if Item.First.Layer < 3 then 2
               else 3 + (M.Reservoir_Bytes + Frame_Count (Item.Least_Data) - 1) / Frame_Count (Item.Least_Data));
      Lead := Frame_Count'Min (Lead, Target);
      From := (Target - Lead) / Item.Step * Item.Step;
      Item.Next_Offset := Item.Index (Natural (From / Item.Step));
      while From < Target - Lead loop
         Find_Unit (Item, Item.Next_Offset, Unit, Passed, Cut, Status);
         exit when Status /= Ok;
         Item.Next_Offset := Unit.Offset + Byte_Count (Unit.Bytes);
         From := From + 1;
      end loop;
      while Status = Ok and then From < Target loop
         Decode_Next (Item, Ignored, Status);
         From := From + 1;
      end loop;
      if Status = Ok then
         Decode_Next (Item, Diags, Status);
         if Status = Ok then
            Item.Taken := Natural ((Frame + Item.Skipped) mod Samples);
         end if;
      elsif Status /= End_Of_Stream then
         D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
      end if;
   end Seek;

   overriding function Position (Item : MPEG_Reader) return Frame_Count is (Item.Delivered);

end Audiolib.Internal.Containers.MPEG_Audio;
