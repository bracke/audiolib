with Audiolib.Internal.Build_Options;
with Ada.Unchecked_Deallocation;

package body Audiolib.Internal.Containers.DTS is

   package T renames Audiolib.Internal.DTS;
   package D renames Audiolib.Diagnostics;
   package Codec renames Audiolib.Internal.Codecs.DTS;
   package F renames Audiolib.Internal.DTS_Frames;

   use type T.Problem;
   use type T.Storage;
   use type F.Failure;
   use type Byte;

   --  The samples of the core before a target that are decoded for the filters, which remember 512, for the predictors,
   --  whose memory fades, and for lossless data that are spread over several frames.
   Lead_In : constant := 16_384;

   overriding procedure Finalize (Item : in out DTS_Reader) is
      procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Bytes_Access);
   begin
      Free (Item.Bytes);
   end Finalize;

   --  Make the bytes at Offset available: Index is the place of the first in the cache, Available how many of the
   --  Count wanted there are (fewer only at the end of the source).
   procedure Ensure
     (Item      : in out DTS_Reader;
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
         Item.Cached :=
           Natural (Byte_Count'Min (Byte_Count (Last - Item.Cache'First + 1),
                                    Byte_Count'Max (0, Item.Finish - Item.Cache_Start)));
      end if;
      Index := Byte_Offset (Offset - Item.Cache_Start);
      Available := Natural'Min (Count, Natural'Max (0, Item.Cached - Natural (Index)));
   end Ensure;

   --  Find the next frame at or after Offset; Skipped bytes before it are not DTS. Away from Offset, where any bytes
   --  may look like a header, only a frame like the first one counts, with another or the end behind it. Cut says that
   --  the source ends inside the frame.
   procedure Find_Unit
     (Item    : in out DTS_Reader;
      Offset  : Byte_Count;
      Unit    : out Unit_Info;
      Skipped : out Byte_Count;
      Cut     : out Boolean;
      Status  : out Status_Code)
   is
      Place   : Byte_Count := Offset;
      Header  : T.Frame_Header;
      Next    : T.Frame_Header;
      Problem : T.Problem;
      Index   : Byte_Offset;
      Got     : Natural;
      Bytes   : Natural;
      Known   : Boolean;
      Number  : Integer;
      Like    : Boolean;

      --  Whether another frame starts at Index, where Got bytes were found.
      function Another return Boolean is
      begin
         if not Item.Has_Core then
            return F.Is_Substream (Item.Cache (0 .. Index + Byte_Offset (Got) - 1), Index);
         end if;
         T.Parse_Header (Item.Cache (0 .. Byte_Offset (Item.Cached) - 1), Index, Next, Problem);
         return Problem = T.No_Problem and then Next.Sample_Rate = Header.Sample_Rate;
      end Another;

      --  Add the substreams from Unit.Length on, and leave Index and Got at what follows. Of a frame without a core,
      --  only substreams of rising numbers belong together.
      procedure Extend is
         Last : Byte_Offset;
      begin
         Number := -1;
         loop
            Ensure (Item, Place + Unit.Length, T.Header_Bytes, Index, Got, Status);
            exit when Status /= Ok or else Got = 0;
            Last := Index + Byte_Offset (Got) - 1;
            Bytes := T.Padding (Item.Cache (0 .. Last), Index);
            if Bytes > 0 then
               Unit.Length := Unit.Length + Byte_Count (Bytes);
               Index := Index + Byte_Offset (Bytes);
               Got := Got - Bytes;
            end if;
            T.Measure_Extension (Item.Cache (0 .. Last), Index, Bytes, Known);
            if Got < T.Extension_Header_Bytes then
               --  The source ends within a header; a frame without a core is nothing without it.
               Cut := Cut or else (Number < 0 and then not Item.Has_Core);
               exit;
            end if;
            exit when Bytes = 0
              or else (not Item.Has_Core and then F.Substream_Number (Item.Cache (0 .. Last), Index) <= Number);
            Number := F.Substream_Number (Item.Cache (0 .. Last), Index);
            Unit.Length := Unit.Length + Byte_Count (Bytes);
         end loop;
      end Extend;
   begin
      Unit := (others => <>);
      Cut := False;
      loop
         Ensure (Item, Place, T.Header_Bytes, Index, Got, Status);
         if Status /= Ok then
            Skipped := Place - Offset;
            return;
         elsif Got < T.Header_Bytes then
            Skipped := Place - Offset + Byte_Count (Got);
            Status := End_Of_Stream;
            return;
         end if;
         Like := False;
         if Item.Has_Core and then Item.Cache (Index) in 16#7F# | 16#FE# | 16#1F# | 16#FF# then
            T.Parse_Header (Item.Cache (0 .. Byte_Offset (Item.Cached) - 1), Index, Header, Problem);
            Like := Problem = T.No_Problem and then Header.Sample_Rate = Item.First.Sample_Rate;
         elsif not Item.Has_Core and then Item.Cache (Index) = 16#64# then
            Like := F.Is_Substream (Item.Cache (0 .. Byte_Offset (Item.Cached) - 1), Index);
         end if;
         if Like then
            Unit := (Offset => Place, others => <>);
            if Item.Has_Core then
               Unit.Length := Byte_Count (Header.Stored_Bytes);
               Unit.Frames := F.Frames_Of ((True, Header, 0), Item.Stream);
               Ensure (Item, Place, Header.Stored_Bytes, Index, Got, Status);
               if Status /= Ok then
                  Skipped := Place - Offset;
                  return;
               end if;
               Cut := Got < Header.Stored_Bytes;
            else
               Unit.Frames := Item.Stream.Unit_Frames;
            end if;
            if not Cut then
               Extend;
               if Status /= Ok then
                  Skipped := Place - Offset;
                  return;
               end if;
               if not Cut and then not Item.Has_Core and then Got = 0 then
                  --  The last substream may end behind the source.
                  Ensure (Item, Place + Unit.Length - 1, 1, Index, Got, Status);
                  if Status /= Ok then
                     Skipped := Place - Offset;
                     return;
                  end if;
                  Cut := Got = 0;
                  Got := 0;
               end if;
            end if;
            exit when Place = Offset;
            if not Cut
              and then (not Item.Has_Core
                        or else (Header.Mode = Item.First.Mode and then Header.Stored_As = Item.First.Stored_As))
            then
               exit when Got < T.Header_Bytes or else Another;
            end if;
            Unit := (others => <>);
            Cut := False;
         end if;
         Place := Place + 1;
      end loop;
      Skipped := Place - Offset;
   end Find_Unit;

   --  Bring the frame Unit into Item.Bytes; those of its substreams that the source does not hold any more are left
   --  out. Last is the last byte.
   procedure Load
     (Item : in out DTS_Reader; Unit : Unit_Info; Last : out Byte_Offset; Diags : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Length : constant Byte_Count := Byte_Count'Min (Unit.Length, Item.Finish - Unit.Offset);
   begin
      Last := -1;
      if Length > Byte_Count (Item.Longest) then
         D.Add (Diags, D.Generic_Limit, D.Error, "a DTS frame exceeds Max_Packet_Bytes",
                Long_Long_Integer (Unit.Offset));
         Status := Over_Limit;
         return;
      end if;
      if Item.Bytes = null or else Item.Bytes'Length < Length then
         Finalize (Item);
         Item.Bytes := new Byte_Array (0 .. Byte_Offset (Length) + Byte_Offset (Length) / 4);
      end if;
      Item.Source.Read_At (Unit.Offset, Item.Bytes (0 .. Byte_Offset (Length) - 1), Last, Status);
      if Status /= Ok then
         D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
      end if;
   exception
      when Storage_Error =>
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "a DTS frame");
         Status := Out_Of_Memory;
   end Load;

   procedure Add_Entry (Item : in out DTS_Reader; Offset : Byte_Count) is
   begin
      if Item.Entries = Item.Index'Length then
         for K in 0 .. Item.Entries / 2 - 1 loop
            Item.Index (K) := Item.Index (2 * K);
         end loop;
         Item.Entries := Item.Entries / 2;
         Item.Step := 2 * Item.Step;
      end if;
      Item.Index (Item.Entries) := (Offset => Offset, Frame => Item.Total);
      Item.Entries := Item.Entries + 1;
   end Add_Entry;

   --  Walk over all frames: count the samples and fill the index.
   procedure Scan (Item : in out DTS_Reader; Diags : in out Diagnostics.Diagnostic_List; Status : out Status_Code) is
      Offset  : Byte_Count := Item.Start;
      Unit    : Unit_Info;
      Skipped : Byte_Count;
      Cut     : Boolean;
      Units   : Frame_Count := 0;
      Lost    : Boolean := False;
   begin
      loop
         Find_Unit (Item, Offset, Unit, Skipped, Cut, Status);
         if Skipped > 0 and then not Lost then
            Lost := True;
            D.Add (Diags, D.Dts_Lost_Sync, D.Warning, "bytes that are not DTS frames are skipped",
                   Long_Long_Integer (Offset));
         end if;
         exit when Status /= Ok;
         if Cut then
            D.Add (Diags, D.Dts_Truncated_Frame, D.Warning, "the last DTS frame is cut off and is ignored",
                   Long_Long_Integer (Unit.Offset));
            exit;
         end if;
         if Units mod Frame_Count (Item.Step) = 0 then
            Add_Entry (Item, Unit.Offset);
         end if;
         Units := Units + 1;
         Item.Total := Item.Total + Frame_Count (Unit.Frames);
         Offset := Unit.Offset + Unit.Length;
      end loop;
      if Status = End_Of_Stream then
         Status := Ok;
      end if;
   end Scan;

   --  Find the chunk STRMDATA of a DTS-HD file, whose chunks have a name of eight bytes and a size of eight. AUPR-HDR
   --  before it tells the length of the sound and the delay of the encoder.
   procedure Find_Chunk (Item : in out DTS_Reader; Found : out Boolean; Status : out Status_Code) is
      Place : Byte_Count := Item.Start;
      Index : Byte_Offset;
      Got   : Natural;
      Size  : Byte_Count;
      Name  : String (1 .. 8);

      --  The number in Count bytes from Index + From on.
      function Number (From, Count : Byte_Offset) return Byte_Count is
         Result : Byte_Count := 0;
      begin
         for K in Index + From .. Index + From + Count - 1 loop
            Result := Result * 256 + Byte_Count (Item.Cache (K));
         end loop;
         return Result;
      end Number;
   begin
      Found := False;
      loop
         Ensure (Item, Place, 16, Index, Got, Status);
         exit when Status /= Ok or else Got < 16;
         for K in Name'Range loop
            Name (K) := Character'Val (Item.Cache (Index + Byte_Offset (K) - 1));
         end loop;
         Size := 0;
         for K in Byte_Offset range 8 .. 15 loop
            exit when Size > Byte_Count'Last / 1_024;
            Size := Size * 256 + Byte_Count (Item.Cache (Index + K));
         end loop;
         Place := Place + 16;
         exit when Size > Byte_Count'Last / 1_024;
         if Name = "STRMDATA" then
            Found := True;
            Item.Start := Place;
            Item.Finish := Place + Size;
            Item.Cached := 0;
            exit;
         end if;
         if Name = "AUPR-HDR" and then Size in 21 .. 4_096 then
            Ensure (Item, Place, 21, Index, Got, Status);
            exit when Status /= Ok or else Got < 21;
            Item.Length_Rate := Natural (Number (3, 3));
            Item.Length := Frame_Count (Number (12, 5));
            Item.Skip := Frame_Count (Number (19, 2));
         end if;
         Place := Place + Size;
      end loop;
   end Find_Chunk;

   --  Find out from the first frame what the stream gives, or from the next ones where the lossless sound of the first
   --  ones is not there.
   procedure Learn_Stream
     (Item : in out DTS_Reader; Bounds : Limits.Limits; Diags : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Attempts : constant := 32;
      Offset   : Byte_Count := Item.Start;
      Unit     : Unit_Info;
      Skipped  : Byte_Count;
      Cut      : Boolean;
      Last     : Byte_Offset;
      Later    : Boolean;
      Stream   : F.Stream_Info;
      Problem  : F.Failure := F.Nothing;
      First    : F.Failure := F.Nothing;
      Learnt   : Boolean := False;
   begin
      for K in 1 .. Attempts loop
         Find_Unit (Item, Offset, Unit, Skipped, Cut, Status);
         if Status not in Ok | End_Of_Stream then
            D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
            return;
         elsif K = 1 and then (Status = End_Of_Stream or else Cut) then
            D.Add (Diags, D.Dts_Bad_Configuration, D.Error, "the stream has no complete DTS frame");
            Status := Truncated;
            return;
         end if;
         exit when Status = End_Of_Stream or else Cut;
         Load (Item, Unit, Last, Diags, Status);
         if Status /= Ok then
            return;
         end if;
         Item.Frames.Learn
           (Item.Bytes (0 .. Last), 0, Bounds.Max_Channels, Bounds.Max_Sample_Rate, Stream, Later, Problem);
         if Problem = F.Nothing and then (not Learnt or else not Later) then
            Item.Stream := Stream;
            Learnt := True;
         elsif K = 1 then
            First := Problem;
         end if;
         exit when Learnt and then not Later;
         Offset := Unit.Offset + Unit.Length;
      end loop;
      if Learnt then
         Status := Ok;
      else
         Codec.Report_Configuration (First, Item.Frames.Reason, Diags, Status);
      end if;
   end Learn_Stream;

   overriding procedure Open
     (Item   : in out DTS_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Index   : Byte_Offset;
      Got     : Natural;
      Problem : T.Problem;
      Found   : Boolean;
   begin
      Info := (others => <>);
      Info.Container := DTS_Stream;
      Info.Codec := Audiolib.DTS;
      Item.Source := Source;
      Item.Start := Start;
      Ensure (Item, Start, T.Header_Bytes, Index, Got, Status);
      if Status = Ok and then Got >= 8 and then Item.Cache (Index) = Character'Pos ('D') then
         Find_Chunk (Item, Found, Status);
         if Status = Ok and then not Found then
            D.Add (Diags, D.Dts_Bad_Configuration, D.Error, "the DTS-HD file has no chunk STRMDATA");
            Status := Malformed;
            return;
         elsif Status = Ok then
            Ensure (Item, Item.Start, T.Header_Bytes, Index, Got, Status);
         end if;
      end if;
      Item.Next_Offset := Item.Start;
      if Status /= Ok then
         D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
         return;
      end if;
      T.Parse_Header (Item.Cache (0 .. Byte_Offset (Item.Cached) - 1), Index, Item.First, Problem);
      Item.Has_Core := Problem /= T.No_Core;
      if Problem /= T.No_Problem
        and then (Item.Has_Core
                  or else not F.Is_Substream (Item.Cache (0 .. Byte_Offset (Item.Cached) - 1), Index))
      then
         Codec.Report_Configuration
           ((if Problem in T.Unsupported_Problem then F.Unsupported
             elsif Problem = T.Truncated then F.Cut_Off
             else F.Damaged), T.Image (Problem), Diags, Status);
         return;
      end if;
      Codec.Allocate (Item.Frames, Bounds, Diags, Status);
      if Status /= Ok then
         return;
      end if;
      Item.Longest := Bounds.Max_Packet_Bytes;
      Learn_Stream (Item, Bounds, Diags, Status);
      if Status /= Ok then
         return;
      end if;
      Codec.Describe (Item.Stream, Bounds, Info, Diags, Status);
      Info.Container := DTS_Stream;
      if Status /= Ok then
         return;
      end if;
      Scan (Item, Diags, Status);
      if Status /= Ok then
         D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
         return;
      elsif Item.Total = 0 then
         D.Add (Diags, D.Dts_Bad_Configuration, D.Error, "the stream has no complete DTS frame");
         Status := Truncated;
         return;
      end if;
      --  The file counts at the rate of all its sound, of which the core may have a part.
      if not Build_Options.Patented_Formats and then Item.Length_Rate > Item.Stream.Sample_Rate
        and then Item.Length_Rate mod Item.Stream.Sample_Rate = 0
      then
         declare
            Times : constant Frame_Count := Frame_Count (Item.Length_Rate / Item.Stream.Sample_Rate);
         begin
            Item.Skip := Item.Skip / Times;
            Item.Length := (Item.Length + Times - 1) / Times;
            Item.Length_Rate := Item.Stream.Sample_Rate;
         end;
      end if;
      if Item.Length_Rate = Item.Stream.Sample_Rate and then Item.Skip < Item.Total then
         Item.Total := Item.Total - Item.Skip;
         if Item.Length > 0 then
            Item.Total := Frame_Count'Min (Item.Total, Item.Length);
         end if;
      else
         Item.Skip := 0;
      end if;
      Info.Total_Known := True;
      Info.Total_Frames := Item.Total;
      Info.Seekable := True;
      if Item.Skip > 0 then
         Seek (Item, 0, Diags, Status);
      end if;
   end Open;

   --  Decode the next frame. A damaged frame becomes silence of its length, with a warning, so that the positions of
   --  all others stay exact. A frame that needs an unsupported tool stops the stream.
   procedure Decode_Next (Item : in out DTS_Reader; Diags : in out Diagnostics.Diagnostic_List;
                          Status : out Status_Code)
   is
      Unit    : Unit_Info;
      Skipped : Byte_Count;
      Cut     : Boolean;
      Last    : Byte_Offset;
      Problem : F.Failure;
      Adopted : Boolean;
   begin
      Item.Held := 0;
      Item.Taken := 0;
      Find_Unit (Item, Item.Next_Offset, Unit, Skipped, Cut, Status);
      if Status = Ok and then Cut then
         Status := End_Of_Stream;
      elsif Status = Ok then
         Load (Item, Unit, Last, Diags, Status);
         if Status /= Ok then
            return;
         end if;
      elsif Status /= End_Of_Stream then
         D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
      end if;
      if Status /= Ok then
         return;
      end if;
      Item.Next_Offset := Unit.Offset + Unit.Length;
      Item.Frames.Decode (Item.Bytes (0 .. Last), 0, Item.Stream, Adopted, Problem);
      Item.Silent := Problem /= F.Nothing;
      if Item.Silent then
         Codec.Report_Frame
           (Problem, Item.Frames.Reason, (if Problem in F.Unsupported | F.Too_Large then D.Error else D.Warning),
            Diags, Status, Long_Long_Integer (Unit.Offset));
         if Problem in F.Unsupported | F.Too_Large then
            Item.Failed := Status;
            return;
         end if;
      else
         Codec.Report_Loss (Item.Frames.Reason, Diags, Long_Long_Integer (Unit.Offset));
      end if;
      Item.Held := Unit.Frames;
      Status := Ok;
   end Decode_Next;

   overriding procedure Read
     (Item       : in out DTS_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code) is
   begin
      Into.Clear;
      if Item.Failed /= Ok then
         Status := Item.Failed;
         return;
      elsif Item.Delivered >= Item.Total then
         Status := End_Of_Stream;
         return;
      elsif Item.Taken = Item.Held then
         Decode_Next (Item, Diags, Status);
         if Status /= Ok then
            return;
         end if;
      end if;
      declare
         Count : constant Positive :=
           Positive (Frame_Count'Min (Frame_Count (Natural'Min (Max_Frames, Item.Held - Item.Taken)),
                                      Item.Total - Item.Delivered));
         Bits  : constant Natural := Item.Stream.Bits;
      begin
         Into.Prepare
           (Item.Stream.Layout.Count, Count,
            (if Bits > 0 then Descriptions.Integer_Samples else Descriptions.Float_Samples), Bits, Status);
         if Status /= Ok then
            D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the output buffer");
            return;
         end if;
         for C in 1 .. Item.Stream.Layout.Count loop
            if Bits > 0 then
               declare
                  Plane : Buffers.Integer_Samples (0 .. Count - 1) := [others => 0];
               begin
                  if not Item.Silent then
                     Item.Frames.Get (C, Item.Taken, Bits, Plane);
                  end if;
                  Into.Put (C, 0, Plane);
               end;
            else
               declare
                  Plane : Buffers.Float_Samples (0 .. Count - 1) := [others => 0.0];
               begin
                  if not Item.Silent then
                     Item.Frames.Get (C, Item.Taken, Plane);
                  end if;
                  Into.Put (C, 0, Plane);
               end;
            end if;
         end loop;
         Into.Set_Frames (Count);
         Item.Taken := Item.Taken + Count;
         Item.Delivered := Item.Delivered + Frame_Count (Count);
      end;
   end Read;

   overriding procedure Seek
     (Item   : in out DTS_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Target    : constant Frame_Count := Frame + Item.Skip;
      Early     : constant Frame_Count :=
        Frame_Count'Max
          (0, Target - Lead_In * (if Item.Has_Core then Frame_Count (Item.Stream.Sample_Rate / Item.First.Sample_Rate)
                                 else 1));
      Low, High : Natural;
      Middle    : Natural;
      Unit      : Unit_Info;
      Start     : Frame_Count;
      Skipped   : Byte_Count;
      Cut       : Boolean;
      Ignored   : Diagnostics.Diagnostic_List;
   begin
      if Item.Failed /= Ok then
         Status := Item.Failed;
         return;
      elsif Frame > Item.Total then
         D.Add (Diags, D.Seek_Out_Of_Range, D.Error, "the target is beyond the last frame");
         Status := Invalid_Argument;
         return;
      end if;
      --  The last entry at or before the lead-in.
      Low := 0;
      High := Item.Entries - 1;
      while Low < High loop
         Middle := (Low + High + 1) / 2;
         if Item.Index (Middle).Frame <= Early then
            Low := Middle;
         else
            High := Middle - 1;
         end if;
      end loop;
      Item.Frames.Reset;
      Item.Held := 0;
      Item.Taken := 0;
      Item.Delivered := Frame;
      Item.Next_Offset := Item.Index (Low).Offset;
      Start := Item.Index (Low).Frame;
      --  Pass over the frames before the lead-in, decode those of the lead-in and stop in the one with the target.
      loop
         Find_Unit (Item, Item.Next_Offset, Unit, Skipped, Cut, Status);
         exit when Status /= Ok or else Cut or else Start + Frame_Count (Unit.Frames) > Target;
         if Start + Frame_Count (Unit.Frames) > Early then
            Decode_Next (Item, Ignored, Status);
            exit when Status /= Ok;
         else
            Item.Next_Offset := Unit.Offset + Unit.Length;
         end if;
         Start := Start + Frame_Count (Unit.Frames);
      end loop;
      Item.Held := 0;
      Item.Taken := 0;
      if Status = End_Of_Stream then
         Status := Ok;
      elsif Status /= Ok then
         D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
         return;
      end if;
      if Target > Start then
         Decode_Next (Item, Diags, Status);
         if Status = Ok then
            Item.Taken := Natural (Target - Start);
         end if;
      end if;
   end Seek;

   overriding function Position (Item : DTS_Reader) return Frame_Count is (Item.Delivered);

end Audiolib.Internal.Containers.DTS;
