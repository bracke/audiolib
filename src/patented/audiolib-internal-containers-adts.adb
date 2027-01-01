with Audiolib.Internal.Codecs.AAC;
with Audiolib.ID3_Tags;

package body Audiolib.Internal.Containers.ADTS is

   package A renames Audiolib.Internal.AAC;
   package D renames Audiolib.Diagnostics;
   package Codec renames Audiolib.Internal.Codecs.AAC;

   use type A.Problem;

   --  Make the bytes at Offset available: Index is the place of the first in the cache, Available how many of the
   --  Count wanted there are (fewer only at the end of the source).
   procedure Ensure
     (Item      : in out ADTS_Reader;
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

   --  Find the next frame of the stream from Offset on, which must be there or, after damage, anywhere behind it.
   --  Status is Ok, End_Of_Stream, or the source's failure. Skipped counts the bytes passed over. A frame found
   --  after skipping must be followed by another one or end the source.
   procedure Find_Frame
     (Item    : in out ADTS_Reader;
      Offset  : in out Byte_Count;
      Header  : out A.ADTS_Header;
      Skipped : out Byte_Count;
      Status  : out Status_Code)
   is
      Index     : Byte_Offset;
      Available : Natural;
      Valid     : Boolean;
      Follower  : A.ADTS_Header;
   begin
      Skipped := 0;
      loop
         Ensure (Item, Offset, A.ADTS_Header_Bytes, Index, Available, Status);
         if Status /= Ok then
            Header := (others => <>);
            return;
         elsif Available < A.ADTS_Header_Bytes then
            Header := (others => <>);
            Skipped := Skipped + Byte_Count (Available);
            Status := End_Of_Stream;
            return;
         end if;
         A.Parse_ADTS (Item.Cache, Index, Header, Valid);
         if Valid and then A.Same_Stream (Header, Item.First) then
            exit when Skipped = 0;
            Ensure (Item, Offset + Byte_Count (Header.Frame_Bytes), A.ADTS_Header_Bytes, Index, Available, Status);
            if Status /= Ok then
               return;
            end if;
            if Available = A.ADTS_Header_Bytes then
               A.Parse_ADTS (Item.Cache, Index, Follower, Valid);
               exit when Valid and then A.Same_Stream (Follower, Item.First);
            else
               exit when Available = 0;
            end if;
         end if;
         Offset := Offset + 1;
         Skipped := Skipped + 1;
      end loop;
      Status := Ok;
   end Find_Frame;

   --  Whether the byte before the end of a frame exists.
   procedure Check_Complete
     (Item : in out ADTS_Reader; Offset : Byte_Count; Header : A.ADTS_Header; Complete : out Boolean;
      Status : out Status_Code)
   is
      Index     : Byte_Offset;
      Available : Natural;
   begin
      Ensure (Item, Offset, Header.Frame_Bytes, Index, Available, Status);
      Complete := Available = Header.Frame_Bytes;
   end Check_Complete;

   procedure Add_Entry (Item : in out ADTS_Reader; Offset : Byte_Count) is
   begin
      if Item.Entries = Item.Index'Length then
         for K in 0 .. Item.Entries / 2 - 1 loop
            Item.Index (K) := Item.Index (2 * K);
         end loop;
         Item.Entries := Item.Entries / 2;
         Item.Step := 2 * Item.Step;
      end if;
      Item.Index (Item.Entries) := (Offset => Offset, Block => Item.Total);
      Item.Entries := Item.Entries + 1;
   end Add_Entry;

   --  Walk over all frames: count the blocks and fill the index.
   procedure Scan (Item : in out ADTS_Reader; Diags : in out Diagnostics.Diagnostic_List; Status : out Status_Code)
   is
      Offset   : Byte_Count := Item.Start;
      Header   : A.ADTS_Header;
      Skipped  : Byte_Count;
      Complete : Boolean;
      Frames   : Frame_Count := 0;
      Lost     : Boolean := False;
   begin
      loop
         Find_Frame (Item, Offset, Header, Skipped, Status);
         if Skipped > 0 and then not Lost then
            Lost := True;
            D.Add (Diags, D.Adts_Lost_Sync, D.Warning, "bytes that are not ADTS frames are skipped",
                   Long_Long_Integer (Offset - Byte_Count'Min (Offset, Skipped)));
         end if;
         exit when Status /= Ok;
         Check_Complete (Item, Offset, Header, Complete, Status);
         exit when Status /= Ok;
         if not Complete then
            D.Add (Diags, D.Adts_Truncated_Frame, D.Warning, "the last ADTS frame is cut off and is ignored",
                   Long_Long_Integer (Offset));
            exit;
         end if;
         if Frames mod Frame_Count (Item.Step) = 0 then
            Add_Entry (Item, Offset);
         end if;
         Frames := Frames + 1;
         Item.Total := Item.Total + Block_Number (Header.Blocks);
         Offset := Offset + Byte_Count (Header.Frame_Bytes);
      end loop;
      if Status = End_Of_Stream then
         Status := Ok;
      end if;
   end Scan;

   overriding procedure Open
     (Item   : in out ADTS_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Index     : Byte_Offset;
      Available : Natural;
      Valid     : Boolean;
      Config    : A.Configuration;
      Problem   : A.Problem;
   begin
      Info := (others => <>);
      Info.Container := Audiolib.ADTS;
      Info.Codec := Audiolib.AAC;
      Item.Source := Source;
      Item.Bounds := Bounds;
      Item.Start := Start;
      Item.Next_Offset := Start;
      Ensure (Item, Start, A.Max_ADTS_Frame, Index, Available, Status);
      if Status /= Ok then
         D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
         return;
      end if;
      A.Parse_ADTS (Item.Cache (0 .. Byte_Offset (Item.Cached) - 1), Index, Item.First, Valid);
      if not Valid then
         D.Add (Diags, D.Aac_Bad_Configuration, D.Error, "no valid ADTS frame header");
         Status := Malformed;
         return;
      end if;
      A.Configuration_Of (Item.First, Config, Problem);
      if Problem = A.No_Problem and then not Config.Layout_Known then
         if Available < Item.First.Frame_Bytes then
            Problem := A.Truncated;
         else
            A.Adopt_Layout
              (Item.Cache (0 .. Index + Byte_Offset (Item.First.Frame_Bytes) - 1),
               Index + Byte_Offset (Item.First.Header_Bytes), Config, Problem);
         end if;
      end if;
      if Problem /= A.No_Problem then
         Codec.Report_Configuration (Problem, Diags, Status);
         return;
      end if;
      --  Only the blocks tell whether there is band replication.
      if Available >= Item.First.Frame_Bytes then
         --  Examining decodes, so the limits come first.
         Codec.Check (Config, Bounds, Diags, Status);
         if Status /= Ok then
            return;
         end if;
         A.Examine
           (Config, Item.Cache (0 .. Index + Byte_Offset (Item.First.Frame_Bytes) - 1),
            Index + Byte_Offset (Item.First.Header_Bytes));
      end if;
      Codec.Prepare (Item.Core, Config, Bounds, Info, Diags, Status);
      Info.Container := Audiolib.ADTS;
      if Status /= Ok then
         return;
      end if;
      Item.Channels := Info.Channels;
      Item.Block := A.Output_Length (Config);
      Item.History := A.History (Config);
      Item.Alignment := A.Alignment (Config);
      Scan (Item, Diags, Status);
      if Status /= Ok then
         D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
         return;
      elsif Item.Total = 0 then
         D.Add (Diags, D.Aac_Bad_Configuration, D.Error, "the stream has no complete ADTS frame");
         Status := Truncated;
         return;
      end if;
      Info.Total_Known := True;
      Info.Total_Frames := Item.Total * Frame_Count (Item.Block);
      Info.Seekable := True;
      if Start > 0 then
         ID3_Tags.Read (Source.all, Start, Bounds, Info.Tags, Diags);
      end if;
   exception
      when Storage_Error =>
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the AAC decoder");
         Status := Out_Of_Memory;
   end Open;

   --  Load the next ADTS frame into Item.Data.
   procedure Load_Frame (Item : in out ADTS_Reader; Diags : in out Diagnostics.Diagnostic_List;
                         Status : out Status_Code) is
      Skipped  : Byte_Count;
      Complete : Boolean;
      Index    : Byte_Offset;
      Count    : Natural;
   begin
      Find_Frame (Item, Item.Next_Offset, Item.Frame, Skipped, Status);
      if Status = Ok then
         Check_Complete (Item, Item.Next_Offset, Item.Frame, Complete, Status);
         if Status = Ok and then not Complete then
            Status := End_Of_Stream;
         end if;
      end if;
      if Status = Ok then
         Ensure (Item, Item.Next_Offset, Item.Frame.Frame_Bytes, Index, Count, Status);
      end if;
      if Status in Ok | End_Of_Stream then
         null;
      else
         D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
      end if;
      if Status /= Ok then
         return;
      end if;
      Item.Data (0 .. Byte_Offset (Count) - 1) := Item.Cache (Index .. Index + Byte_Offset (Count) - 1);
      Item.Frame_Offset := Item.Next_Offset;
      Item.Next_Offset := Item.Next_Offset + Byte_Count (Item.Frame.Frame_Bytes);
      Item.Data_Next := Byte_Offset (Item.Frame.Header_Bytes);
      Item.Blocks_Left := Item.Frame.Blocks;
      Item.Lost := False;
   end Load_Frame;

   --  Decode the next block. A damaged block becomes silence of its length, with a warning, so that the positions
   --  of all others stay exact. A block that needs an unsupported tool stops the stream.
   procedure Decode_Next (Item : in out ADTS_Reader; Diags : in out Diagnostics.Diagnostic_List;
                          Status : out Status_Code) is
      Problem : A.Problem := A.Truncated;
      Next    : Byte_Offset;
   begin
      Item.Holding := False;
      if Item.Blocks_Left = 0 then
         Load_Frame (Item, Diags, Status);
         if Status /= Ok then
            return;
         end if;
      end if;
      Item.Blocks_Left := Item.Blocks_Left - 1;
      Item.Next_Block := Item.Next_Block + 1;
      if Item.Lost then
         Item.Silent := True;
         Item.Core.Reset;
      else
         if Item.Data_Next < Byte_Offset (Item.Frame.Frame_Bytes) then
            Item.Core.Decode_Block
              (Item.Data (0 .. Byte_Offset (Item.Frame.Frame_Bytes) - 1), Item.Data_Next, Next, Problem);
         end if;
         Item.Silent := Problem /= A.No_Problem;
         if Item.Silent then
            Item.Lost := True;
            Codec.Report_Block
              (Problem, (if Problem in A.Unsupported_Problem then D.Error else D.Warning), Diags, Status,
               Long_Long_Integer (Item.Frame_Offset));
            if Problem in A.Unsupported_Problem then
               Item.Failed := Status;
               return;
            end if;
         else
            --  In a protected frame of several blocks, a checksum follows each.
            Item.Data_Next := Next + (if Item.Frame.Protected_Frame and then Item.Frame.Blocks > 1 then 2 else 0);
         end if;
      end if;
      if Item.Core.Band_Replication_Seen and then not Item.Told then
         Item.Told := True;
         Codec.Report_Band_Replication (Diags);
      end if;
      Item.Holding := True;
      Item.Taken := 0;
      Status := Ok;
   end Decode_Next;

   overriding procedure Read
     (Item       : in out ADTS_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code) is
   begin
      Into.Clear;
      if Item.Failed /= Ok then
         Status := Item.Failed;
         return;
      elsif not Item.Holding or else Item.Taken = Item.Block then
         Decode_Next (Item, Diags, Status);
         if Status /= Ok then
            return;
         end if;
      end if;
      declare
         Count : constant Positive := Natural'Min (Max_Frames, Item.Block - Item.Taken);
         Plane : Buffers.Float_Samples (0 .. Count - 1);
      begin
         Into.Prepare (Item.Channels, Count, Descriptions.Float_Samples, 0, Status);
         if Status /= Ok then
            D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the output buffer");
            return;
         end if;
         for C in 1 .. Item.Channels loop
            for K in Plane'Range loop
               Plane (K) := (if Item.Silent then 0.0 else Item.Core.Sample (C, Item.Taken + K));
            end loop;
            Into.Put (C, 0, Plane);
         end loop;
         Into.Set_Frames (Count);
         Item.Taken := Item.Taken + Count;
         Item.Delivered := Item.Delivered + Frame_Count (Count);
      end;
   end Read;

   overriding procedure Seek
     (Item   : in out ADTS_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Target  : constant Block_Number := Frame / Frame_Count (Item.Block);
      Early   : constant Block_Number := Block_Number'Max (0, Target - Block_Number (Item.History));
      From    : constant Block_Number := Early - Early mod Block_Number (Item.Alignment);
      Found   : Natural := 0;
      Ignored : Diagnostics.Diagnostic_List;
      Header  : A.ADTS_Header;
      Skipped : Byte_Count;
   begin
      if Item.Failed /= Ok then
         Status := Item.Failed;
         return;
      elsif Frame > Item.Total * Frame_Count (Item.Block) then
         D.Add (Diags, D.Seek_Out_Of_Range, D.Error, "the target is beyond the last frame");
         Status := Invalid_Argument;
         return;
      end if;
      for K in 1 .. Item.Entries - 1 loop
         exit when Item.Index (K).Block > From;
         Found := K;
      end loop;
      Item.Core.Reset;
      Item.Holding := False;
      Item.Blocks_Left := 0;
      Item.Next_Offset := Item.Index (Found).Offset;
      Item.Next_Block := Item.Index (Found).Block;
      Item.Delivered := Frame;
      --  Pass over whole frames, then decode up to the target.
      loop
         Find_Frame (Item, Item.Next_Offset, Header, Skipped, Status);
         exit when Status /= Ok or else Item.Next_Block + Block_Number (Header.Blocks) > From;
         Item.Next_Offset := Item.Next_Offset + Byte_Count (Header.Frame_Bytes);
         Item.Next_Block := Item.Next_Block + Block_Number (Header.Blocks);
      end loop;
      while Status = Ok and then Item.Next_Block < Target loop
         Decode_Next (Item, Ignored, Status);
      end loop;
      if Status = Ok and then Frame mod Frame_Count (Item.Block) > 0 then
         Decode_Next (Item, Diags, Status);
         Item.Taken := Natural (Frame mod Frame_Count (Item.Block));
      else
         Item.Holding := False;
      end if;
      if Status = End_Of_Stream then
         --  The end of the stream is a valid position.
         Item.Holding := False;
         Status := Ok;
      end if;
   end Seek;

   overriding function Position (Item : ADTS_Reader) return Frame_Count is (Item.Delivered);

end Audiolib.Internal.Containers.ADTS;
