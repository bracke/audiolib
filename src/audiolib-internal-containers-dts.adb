package body Audiolib.Internal.Containers.DTS is

   package T renames Audiolib.Internal.DTS;
   package D renames Audiolib.Diagnostics;
   package Codec renames Audiolib.Internal.Codecs.DTS;

   use type T.Problem;
   use type T.Storage;
   use type Byte;

   --  The samples before a target that are decoded for the filters, which remember 512, and for the predictors, whose
   --  memory fades.
   Lead_In : constant := 16_384;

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

      --  Add the extension substreams behind the core to Unit, and leave Index and Got at what follows.
      procedure Extend is
      begin
         loop
            Ensure (Item, Place + Unit.Length, T.Header_Bytes, Index, Got, Status);
            exit when Status /= Ok or else Got = 0;
            T.Measure_Extension (Item.Cache (0 .. Index + Byte_Offset (Got) - 1), Index, Bytes, Known);
            exit when Bytes = 0;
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
         if Item.Cache (Index) in 16#7F# | 16#FE# | 16#1F# | 16#FF# then
            T.Parse_Header (Item.Cache (0 .. Byte_Offset (Item.Cached) - 1), Index, Header, Problem);
            if Problem = T.No_Problem and then Header.Sample_Rate = Item.First.Sample_Rate then
               Unit := (Offset => Place, Bytes => Header.Stored_Bytes, Length => Byte_Count (Header.Stored_Bytes),
                        Frames => Header.Blocks * T.Block_Length);
               Ensure (Item, Place, Unit.Bytes, Index, Got, Status);
               if Status /= Ok then
                  Skipped := Place - Offset;
                  return;
               end if;
               Cut := Got < Unit.Bytes;
               if not Cut then
                  Extend;
                  if Status /= Ok then
                     Skipped := Place - Offset;
                     return;
                  end if;
               end if;
               exit when Place = Offset;
               if not Cut and then Header.Mode = Item.First.Mode and then Header.Stored_As = Item.First.Stored_As then
                  exit when Got < T.Header_Bytes;
                  T.Parse_Header (Item.Cache (0 .. Byte_Offset (Item.Cached) - 1), Index, Next, Problem);
                  exit when Problem = T.No_Problem and then Next.Sample_Rate = Header.Sample_Rate;
               end if;
               Unit := (others => <>);
               Cut := False;
            end if;
         end if;
         Place := Place + 1;
      end loop;
      Skipped := Place - Offset;
   end Find_Unit;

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

   --  Find the chunk STRMDATA of a DTS-HD file, whose chunks have a name of eight bytes and a size of eight.
   procedure Find_Chunk (Item : in out DTS_Reader; Found : out Boolean; Status : out Status_Code) is
      Place : Byte_Count := Item.Start;
      Index : Byte_Offset;
      Got   : Natural;
      Size  : Byte_Count;
      Name  : String (1 .. 8);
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
         Place := Place + Size;
      end loop;
   end Find_Chunk;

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
      if Problem /= T.No_Problem then
         Codec.Report_Configuration (Problem, Diags, Status);
         return;
      end if;
      Item.Stream := (Sample_Rate => Item.First.Sample_Rate, Layout => T.Layout_Of (Item.First), Known => True);
      Codec.Prepare (Item.Core, Item.Stream, Bounds, Info, Diags, Status);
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
      Info.Total_Known := True;
      Info.Total_Frames := Item.Total;
      Info.Seekable := True;
   end Open;

   --  Decode the next frame. A damaged frame becomes silence of its length, with a warning, so that the positions of
   --  all others stay exact. A frame that needs an unsupported tool stops the stream.
   procedure Decode_Next (Item : in out DTS_Reader; Diags : in out Diagnostics.Diagnostic_List;
                          Status : out Status_Code)
   is
      Unit    : Unit_Info;
      Skipped : Byte_Count;
      Cut     : Boolean;
      Index   : Byte_Offset;
      Got     : Natural;
      Header  : T.Frame_Header;
      Problem : T.Problem;
      Fits    : Boolean;
   begin
      Item.Held := 0;
      Item.Taken := 0;
      Find_Unit (Item, Item.Next_Offset, Unit, Skipped, Cut, Status);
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
      Item.Next_Offset := Unit.Offset + Unit.Length;
      Item.Core.Decode_Frame (Item.Cache (0 .. Byte_Offset (Item.Cached) - 1), Index, Header, Problem);
      if Problem = T.No_Problem then
         Codecs.AC3.Route (Item.Stream.Layout, Item.Core.Layout, Item.Routes, Fits);
         if not Fits then
            Problem := T.Layout_Change;
         end if;
      end if;
      Item.Silent := Problem /= T.No_Problem;
      if Item.Silent then
         Codec.Report_Frame
           (Problem, (if Problem in T.Unsupported_Problem then D.Error else D.Warning), Diags, Status,
            Long_Long_Integer (Unit.Offset));
         if Problem in T.Unsupported_Problem then
            Item.Failed := Status;
            return;
         end if;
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
      elsif Item.Taken = Item.Held then
         Decode_Next (Item, Diags, Status);
         if Status /= Ok then
            return;
         end if;
      end if;
      declare
         Count : constant Positive := Natural'Min (Max_Frames, Item.Held - Item.Taken);
         Plane : Buffers.Float_Samples (0 .. Count - 1);
      begin
         Into.Prepare (Item.Stream.Layout.Count, Count, Descriptions.Float_Samples, 0, Status);
         if Status /= Ok then
            D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the output buffer");
            return;
         end if;
         for C in 1 .. Item.Stream.Layout.Count loop
            for K in Plane'Range loop
               Plane (K) := (if Item.Silent or else Item.Routes (C) = 0 then 0.0
                             else Item.Core.Sample (Item.Routes (C), Item.Taken + K));
            end loop;
            Into.Put (C, 0, Plane);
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
      Early     : constant Frame_Count := Frame_Count'Max (0, Frame - Lead_In);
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
      Item.Core.Reset;
      Item.Held := 0;
      Item.Taken := 0;
      Item.Delivered := Frame;
      Item.Next_Offset := Item.Index (Low).Offset;
      Start := Item.Index (Low).Frame;
      --  Pass over the frames before the lead-in, decode those of the lead-in and stop in the one with the target.
      loop
         Find_Unit (Item, Item.Next_Offset, Unit, Skipped, Cut, Status);
         exit when Status /= Ok or else Cut or else Start + Frame_Count (Unit.Frames) > Frame;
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
      if Frame > Start then
         Decode_Next (Item, Diags, Status);
         if Status = Ok then
            Item.Taken := Natural (Frame - Start);
         end if;
      end if;
   end Seek;

   overriding function Position (Item : DTS_Reader) return Frame_Count is (Item.Delivered);

end Audiolib.Internal.Containers.DTS;
