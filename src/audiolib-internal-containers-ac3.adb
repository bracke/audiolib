package body Audiolib.Internal.Containers.AC3 is

   package A renames Audiolib.Internal.AC3;
   package D renames Audiolib.Diagnostics;
   package Codec renames Audiolib.Internal.Codecs.AC3;

   use type A.Problem;
   use type Byte;
   use type A.Substream_Kind;

   --  Make the bytes at Offset available: Index is the place of the first in the cache, Available how many of the
   --  Count wanted there are (fewer only at the end of the source).
   procedure Ensure
     (Item      : in out AC3_Reader;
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

   --  Parse the frame header at Offset. Found says whether there is one; Complete whether the source holds all of
   --  the frame.
   procedure Frame_At
     (Item     : in out AC3_Reader;
      Offset   : Byte_Count;
      Header   : out A.Frame_Header;
      Found    : out Boolean;
      Complete : out Boolean;
      Status   : out Status_Code)
   is
      Index     : Byte_Offset;
      Available : Natural;
      Problem   : A.Problem;
   begin
      Header := (others => <>);
      Found := False;
      Complete := False;
      Ensure (Item, Offset, A.Header_Bytes, Index, Available, Status);
      if Status /= Ok or else Available < A.Header_Bytes then
         return;
      end if;
      A.Parse_Header (Item.Cache (0 .. Byte_Offset (Item.Cached) - 1), Index, Header, Problem);
      Found := Problem = A.No_Problem;
      if Found then
         Ensure (Item, Offset, Header.Frame_Bytes, Index, Available, Status);
         Complete := Available = Header.Frame_Bytes;
      end if;
   end Frame_At;

   --  Find the next access unit of the stream from Offset on, which must be there or, after damage, anywhere behind
   --  it. Status is Ok, End_Of_Stream, or the source's failure. Skipped counts the bytes passed over. After skipping,
   --  only a frame with a right checksum counts. Cut says that the source ends inside the unit.
   procedure Find_Unit
     (Item    : in out AC3_Reader;
      Offset  : Byte_Count;
      Unit    : out Unit_Info;
      Skipped : out Byte_Count;
      Cut     : out Boolean;
      Status  : out Status_Code)
   is
      Place    : Byte_Count := Offset;
      Header   : A.Frame_Header;
      Index    : Byte_Offset;
      Got      : Natural;
      Found    : Boolean;
      Complete : Boolean;
      Ours     : Boolean := True;
      Parts    : Natural := 1;
   begin
      Unit := (others => <>);
      Cut := False;
      loop
         Ensure (Item, Place, A.Header_Bytes, Index, Got, Status);
         if Status /= Ok then
            Skipped := Place - Offset;
            return;
         elsif Got < A.Header_Bytes then
            Skipped := Place - Offset + Byte_Count (Got);
            Status := End_Of_Stream;
            return;
         end if;
         if Item.Cache (Index) = 16#0B# then
            Frame_At (Item, Place, Header, Found, Complete, Status);
            if Status /= Ok then
               Skipped := Place - Offset;
               return;
            end if;
            if Found and then A.Starts_Unit (Header) and then Header.Rate_Code = Item.First.Rate_Code then
               exit when Place = Offset;
               if Complete then
                  Ensure (Item, Place, Header.Frame_Bytes, Index, Got, Status);
                  exit when A.Checksum_Right (Item.Cache (0 .. Byte_Offset (Item.Cached) - 1), Index, Header);
               end if;
            end if;
         end if;
         Place := Place + 1;
      end loop;
      Skipped := Place - Offset;
      Unit := (Offset => Place, Bytes => Header.Frame_Bytes, Length => Byte_Count (Header.Frame_Bytes),
               Frames => Header.Blocks * A.Block_Length);
      while Complete loop
         Frame_At (Item, Place + Unit.Length, Header, Found, Complete, Status);
         exit when Status /= Ok or else not Found or else A.Starts_Unit (Header);
         Ours := Ours and then Header.Kind = A.Dependent and then Parts <= A.Max_Dependents;
         if Ours then
            Parts := Parts + 1;
            Unit.Bytes := Unit.Bytes + Header.Frame_Bytes;
         end if;
         Unit.Length := Unit.Length + Byte_Count (Header.Frame_Bytes);
         Cut := not Complete;
      end loop;
      if Unit.Length = Byte_Count (Header.Frame_Bytes) and then not Complete and then Status = Ok then
         --  Either the only frame is cut off, or nothing follows it.
         Ensure (Item, Place, Unit.Bytes, Index, Got, Status);
         Cut := Got < Unit.Bytes;
      end if;
   end Find_Unit;

   procedure Add_Entry (Item : in out AC3_Reader; Offset : Byte_Count) is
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

   --  Walk over all units: count the frames and fill the index.
   procedure Scan (Item : in out AC3_Reader; Diags : in out Diagnostics.Diagnostic_List; Status : out Status_Code) is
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
            D.Add (Diags, D.Ac3_Lost_Sync, D.Warning, "bytes that are not AC-3 frames are skipped",
                   Long_Long_Integer (Offset));
         end if;
         exit when Status /= Ok;
         if Cut then
            D.Add (Diags, D.Ac3_Truncated_Frame, D.Warning, "the last AC-3 frame is cut off and is ignored",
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

   overriding procedure Open
     (Item   : in out AC3_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Index   : Byte_Offset;
      Got     : Natural;
      Last    : Byte_Offset;
      Problem : A.Problem;
      Kind    : Codec_Id;
   begin
      Info := (others => <>);
      Info.Container := AC3_Stream;
      Info.Codec := Audiolib.AC3;
      Item.Source := Source;
      Item.Start := Start;
      Item.Next_Offset := Start;
      Ensure (Item, Start, Unit_Bytes + A.Header_Bytes, Index, Got, Status);
      if Status /= Ok then
         D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
         return;
      end if;
      A.Describe_Unit
        (Item.Cache (0 .. Byte_Offset (Item.Cached) - 1), Index, Item.First, Item.Stream.Layout, Last, Problem);
      if Problem /= A.No_Problem then
         Codec.Report_Configuration (Problem, Diags, Status);
         return;
      end if;
      Item.Stream.Sample_Rate := A.Sample_Rate (Item.First);
      Item.Stream.Known := True;
      Kind := (if Item.First.Enhanced or else Last >= Index + Byte_Offset (Item.First.Frame_Bytes) then EAC3
               else Audiolib.AC3);
      Codec.Prepare (Item.Core, Kind, Item.Stream, Bounds, Info, Diags, Status);
      Info.Container := AC3_Stream;
      if Status /= Ok then
         return;
      end if;
      Scan (Item, Diags, Status);
      if Status /= Ok then
         D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
         return;
      elsif Item.Total = 0 then
         D.Add (Diags, D.Ac3_Bad_Configuration, D.Error, "the stream has no complete AC-3 frame");
         Status := Truncated;
         return;
      end if;
      Info.Total_Known := True;
      Info.Total_Frames := Item.Total;
      Info.Seekable := True;
   end Open;

   --  Decode the next unit. A damaged unit becomes silence of its length, with a warning, so that the positions of
   --  all others stay exact. A unit that needs an unsupported tool stops the stream.
   procedure Decode_Next (Item : in out AC3_Reader; Diags : in out Diagnostics.Diagnostic_List;
                          Status : out Status_Code)
   is
      Unit    : Unit_Info;
      Skipped : Byte_Count;
      Cut     : Boolean;
      Index   : Byte_Offset;
      Got     : Natural;
      Next    : Byte_Offset;
      Problem : A.Problem;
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
      Item.Core.Decode_Unit (Item.Cache (Index .. Index + Byte_Offset (Unit.Bytes) - 1), Index, Next, Problem);
      if Problem = A.No_Problem then
         Codec.Route (Item.Stream.Layout, Item.Core.Layout, Item.Routes, Fits);
         if not Fits then
            Problem := A.Layout_Change;
         end if;
      end if;
      Item.Silent := Problem /= A.No_Problem;
      if Item.Silent then
         Codec.Report_Frame
           (Problem, (if Problem in A.Unsupported_Problem then D.Error else D.Warning), Diags, Status,
            Long_Long_Integer (Unit.Offset));
         if Problem in A.Unsupported_Problem then
            Item.Failed := Status;
            return;
         end if;
      end if;
      Item.Held := Unit.Frames;
      Status := Ok;
   end Decode_Next;

   overriding procedure Read
     (Item       : in out AC3_Reader;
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
     (Item   : in out AC3_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Low, High  : Natural;
      Middle     : Natural;
      Unit       : Unit_Info;
      Before     : Unit_Info;           --  the unit before Unit, when Has_Before
      Has_Before : Boolean := False;
      Start      : Frame_Count;
      Skipped    : Byte_Count;
      Cut        : Boolean;
      Ignored    : Diagnostics.Diagnostic_List;
   begin
      if Item.Failed /= Ok then
         Status := Item.Failed;
         return;
      elsif Frame > Item.Total then
         D.Add (Diags, D.Seek_Out_Of_Range, D.Error, "the target is beyond the last frame");
         Status := Invalid_Argument;
         return;
      end if;
      --  The last entry whose unit is before the one with the target, or the first entry.
      Low := 0;
      High := Item.Entries - 1;
      while Low < High loop
         Middle := (Low + High + 1) / 2;
         if Item.Index (Middle).Frame + A.Max_Blocks * A.Block_Length <= Frame then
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
      --  Pass over units up to the one with the target; the one before it gives the history.
      loop
         Find_Unit (Item, Item.Next_Offset, Unit, Skipped, Cut, Status);
         exit when Status /= Ok or else Cut or else Start + Frame_Count (Unit.Frames) > Frame;
         Before := Unit;
         Has_Before := True;
         Start := Start + Frame_Count (Unit.Frames);
         Item.Next_Offset := Unit.Offset + Unit.Length;
      end loop;
      if Status = End_Of_Stream then
         Status := Ok;
      elsif Status /= Ok then
         D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
         return;
      end if;
      if Has_Before then
         Item.Next_Offset := Before.Offset;
         Decode_Next (Item, Ignored, Status);
         Item.Held := 0;
         Item.Taken := 0;
      end if;
      if Status = Ok and then Frame > Start then
         Decode_Next (Item, Diags, Status);
         if Status = Ok then
            Item.Taken := Natural (Frame - Start);
         end if;
      end if;
   end Seek;

   overriding function Position (Item : AC3_Reader) return Frame_Count is (Item.Delivered);

end Audiolib.Internal.Containers.AC3;
