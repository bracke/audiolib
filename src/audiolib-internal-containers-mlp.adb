with Audiolib.Internal.Codecs.MLP;

package body Audiolib.Internal.Containers.MLP is

   package D renames Audiolib.Diagnostics;
   package M renames Audiolib.Internal.MLP;
   package Codec renames Audiolib.Internal.Codecs.MLP;

   use type M.Failure;

   --  Make the bytes at Offset available: Index is the place of the first in the cache, Available how many of the
   --  Count wanted there are (fewer only at the end of the source).
   procedure Ensure
     (Item      : in out MLP_Reader;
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
      Available := Natural'Min (Count, Natural'Max (0, Item.Cached - Natural (Index)));
   end Ensure;

   --  What is looked at to judge a unit: it, and the header of the next one.
   Reach : constant := M.Max_Unit_Bytes + M.Plausible_Bytes;

   --  Find the next unit at or after Offset; Skipped bytes before it are none. A unit with a damaged header counts
   --  when a sound one follows it. Elsewhere only a major sync is trusted. Cut says that the source ends inside the
   --  unit.
   procedure Find_Unit
     (Item    : in out MLP_Reader;
      Offset  : Byte_Count;
      Unit    : out Unit_Info;
      Skipped : out Byte_Count;
      Cut     : out Boolean;
      Status  : out Status_Code)
   is
      Place  : Byte_Count := Offset;
      Index  : Byte_Offset;
      Got    : Natural;
      Behind : Byte_Offset;
      Length : Natural;
      Next   : Natural;
      Major  : Boolean;
      Then_Major : Boolean;
      Sound  : Boolean;
   begin
      Unit := (others => <>);
      Cut := False;
      loop
         Ensure (Item, Place, Reach, Index, Got, Status);
         Skipped := Place - Offset;
         if Status /= Ok then
            return;
         elsif Got < M.Header_Bytes then
            Skipped := Skipped + Byte_Count (Got);
            Status := End_Of_Stream;
            return;
         end if;
         declare
            Data : Byte_Array renames Item.Cache (0 .. Index + Byte_Offset (Got) - 1);
         begin
            M.Measure (Data, Index, Length, Major);
            if Length > 0 and then (Major or else Place = Offset) then
               Sound := M.Plausible (Data, Index, Item.Stream);
               Behind := Index + Byte_Offset (Length);
               Next := 0;
               Then_Major := False;
               if Behind <= Data'Last then
                  M.Measure (Data, Behind, Next, Then_Major);
               end if;
               if not Sound and then Place = Offset and then Next > 0 then
                  Sound := M.Plausible (Data, Behind, Item.Stream);
               end if;
               if Sound then
                  Unit := (Offset => Place, Length => Length, Major => Major, Last => False);
                  Cut := Length > Got;
                  Unit.Last := not Cut
                    and then (Next = 0
                              or else (Then_Major
                                       and then M.May_End_Stream (Data (Index .. Behind - 1), Item.Stream)));
                  return;
               end if;
            end if;
         end;
         Place := Place + 1;
      end loop;
   end Find_Unit;

   --  Decode Unit, which was just found.
   procedure Decode_Unit (Item : in out MLP_Reader; Unit : Unit_Info; Problem : out M.Failure; Status : out Status_Code)
   is
      Index : Byte_Offset;
      Got   : Natural;
   begin
      Ensure (Item, Unit.Offset, Unit.Length, Index, Got, Status);
      Problem := M.Cut_Off;
      if Status = Ok then
         Item.Units.Decode (Item.Cache (Index .. Index + Byte_Offset (Got) - 1), Problem);
         if Problem = M.Nothing and then not Codec.Same_Output (Item.Units.Info, Item.Stream) then
            Problem := M.Unsupported;
         end if;
      end if;
   end Decode_Unit;

   procedure Add_Entry (Item : in out MLP_Reader; Offset : Byte_Count) is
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

   --  Decode from the major sync at From up to the unit at Final, and tell the samples of that one.
   procedure Learn_Length
     (Item : in out MLP_Reader; From, Final : Byte_Count; Frames : out Natural; Status : out Status_Code)
   is
      Place   : Byte_Count := From;
      Unit    : Unit_Info;
      Skipped : Byte_Count;
      Cut     : Boolean;
      Problem : M.Failure;
   begin
      Frames := Item.Stream.Unit_Frames;
      Item.Units.Reset;
      loop
         Find_Unit (Item, Place, Unit, Skipped, Cut, Status);
         exit when Status /= Ok or else Cut;
         Decode_Unit (Item, Unit, Problem, Status);
         exit when Status /= Ok;
         if Unit.Offset >= Final then
            if Problem = M.Nothing then
               Frames := Item.Units.Frames;
            end if;
            exit;
         end if;
         Place := Unit.Offset + Byte_Count (Unit.Length);
      end loop;
      Item.Units.Reset;
      if Status = End_Of_Stream then
         Status := Ok;
      end if;
   end Learn_Length;

   --  Walk over all units: count the samples and fill the index.
   procedure Scan (Item : in out MLP_Reader; Diags : in out Diagnostics.Diagnostic_List; Status : out Status_Code) is
      Offset  : Byte_Count := Item.Start;
      Sync    : Byte_Count := Item.Start;
      Unit    : Unit_Info;
      Skipped : Byte_Count;
      Cut     : Boolean;
      Majors  : Frame_Count := 0;
      Frames  : Natural;
      Lost    : Boolean := False;
   begin
      loop
         Find_Unit (Item, Offset, Unit, Skipped, Cut, Status);
         if Skipped > 0 and then not Lost then
            Lost := True;
            D.Add (Diags, D.Mlp_Lost_Sync, D.Warning, "bytes that are not MLP or TrueHD units are skipped",
                   Long_Long_Integer (Offset));
         end if;
         exit when Status /= Ok;
         if Cut then
            D.Add (Diags, D.Mlp_Truncated_Unit, D.Warning, "the last MLP or TrueHD unit is cut off and is ignored",
                   Long_Long_Integer (Unit.Offset));
            exit;
         end if;
         if Unit.Major then
            Sync := Unit.Offset;
            if Majors mod Frame_Count (Item.Step) = 0 then
               Add_Entry (Item, Unit.Offset);
            end if;
            Majors := Majors + 1;
         end if;
         Frames := Item.Stream.Unit_Frames;
         if Unit.Last then
            Learn_Length (Item, Sync, Unit.Offset, Frames, Status);
            exit when Status /= Ok;
         end if;
         Item.Total := Item.Total + Frame_Count (Frames);
         Offset := Unit.Offset + Byte_Count (Unit.Length);
      end loop;
      if Status = End_Of_Stream then
         Status := Ok;
      end if;
   end Scan;

   overriding procedure Open
     (Item   : in out MLP_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Index   : Byte_Offset;
      Got     : Natural;
      Bytes   : Natural;
      Problem : M.Failure;
   begin
      Info := (others => <>);
      Info.Container := MLP_Stream;
      Item.Source := Source;
      Item.Start := Start;
      Item.Next_Offset := Start;
      Ensure (Item, Start, M.Plausible_Bytes, Index, Got, Status);
      if Status /= Ok then
         D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
         return;
      end if;
      M.Read_Sync (Item.Cache (0 .. Index + Byte_Offset (Got) - 1), Index, Item.Stream, Bytes, Problem);
      if Problem /= M.Nothing then
         Info.Codec := (if Item.Stream.TrueHD then TrueHD else Audiolib.MLP);
         Codec.Report_Configuration (Problem, Diags, Status);
         return;
      end if;
      Codec.Describe (Item.Stream, Bounds, Info, Diags, Status);
      Info.Container := MLP_Stream;
      if Status /= Ok then
         return;
      end if;
      Scan (Item, Diags, Status);
      if Status /= Ok then
         D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
         return;
      elsif Item.Total = 0 then
         D.Add (Diags, D.Mlp_Bad_Configuration, D.Error, "the stream has no complete unit");
         Status := Truncated;
         return;
      end if;
      Info.Total_Known := True;
      Info.Total_Frames := Item.Total;
      Info.Seekable := True;
   end Open;

   --  Decode the next unit. A damaged unit and those behind it up to the next major sync become silence of their
   --  length, with one warning, so that the positions of all others stay exact.
   procedure Decode_Next (Item : in out MLP_Reader; Diags : in out Diagnostics.Diagnostic_List;
                          Status : out Status_Code)
   is
      Unit    : Unit_Info;
      Skipped : Byte_Count;
      Cut     : Boolean;
      Problem : M.Failure;
      Ignored : Status_Code;
   begin
      Item.Held := 0;
      Item.Filled := 0;
      Item.Taken := 0;
      Find_Unit (Item, Item.Next_Offset, Unit, Skipped, Cut, Status);
      if Status = Ok and then Cut then
         Status := End_Of_Stream;
      elsif Status = Ok then
         Decode_Unit (Item, Unit, Problem, Status);
      end if;
      if Status /= Ok then
         if Status /= End_Of_Stream then
            D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
         end if;
         return;
      end if;
      Item.Next_Offset := Unit.Offset + Byte_Count (Unit.Length);
      Item.Held := Item.Stream.Unit_Frames;
      case Problem is
         when M.Nothing =>
            Item.Filled := Item.Units.Frames;
            if Unit.Last then
               Item.Held := Item.Filled;
            end if;
            if Item.Units.Check_Failed then
               Codec.Report_Check (Diags, Long_Long_Integer (Unit.Offset));
            end if;
         when M.Waiting =>
            null;
         when M.Unsupported =>
            --  A stream of another kind begins here; what follows cannot be given out.
            Codec.Report_Unit
              (Problem, "the rate, the bits or the channels change within the stream", Diags, Item.Failed,
               Long_Long_Integer (Unit.Offset));
            Item.Held := 0;
            Status := Item.Failed;
         when others =>
            Codec.Report_Unit (Problem, Item.Units.Reason, Diags, Ignored, Long_Long_Integer (Unit.Offset));
      end case;
   end Decode_Next;

   overriding procedure Read
     (Item       : in out MLP_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code) is
   begin
      Into.Clear;
      Status := Item.Failed;
      while Status = Ok and then Item.Taken = Item.Held loop
         if Item.Delivered >= Item.Total then
            Status := End_Of_Stream;
         else
            --  A unit may have no samples left when the stream ends in it.
            Decode_Next (Item, Diags, Status);
         end if;
      end loop;
      if Status /= Ok then
         return;
      end if;
      declare
         Count : constant Positive :=
           Positive (Frame_Count'Min (Frame_Count (Natural'Min (Max_Frames, Item.Held - Item.Taken)),
                                      Item.Total - Item.Delivered));
         Plane : Buffers.Integer_Samples (0 .. Count - 1);
      begin
         Into.Prepare (Item.Stream.Channels, Count, Descriptions.Integer_Samples, Item.Stream.Bits, Status);
         if Status /= Ok then
            D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the output buffer");
            return;
         end if;
         for C in 1 .. Item.Stream.Channels loop
            for F in Plane'Range loop
               Plane (F) :=
                 (if Item.Taken + F < Item.Filled then Buffers.Sample_32 (Item.Units.Sample (C, Item.Taken + F))
                  else 0);
            end loop;
            Into.Put (C, 0, Plane);
         end loop;
         Into.Set_Frames (Count);
         Item.Taken := Item.Taken + Count;
         Item.Delivered := Item.Delivered + Frame_Count (Count);
      end;
   end Read;

   overriding procedure Seek
     (Item   : in out MLP_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Low        : Natural := 0;
      High       : Natural := Item.Entries;
      Unit       : Unit_Info;
      Start      : Frame_Count;
      Sync       : Index_Entry;
      Offset     : Byte_Count;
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
      --  The last entry at or before the target.
      while High - Low > 1 loop
         if Item.Index ((Low + High) / 2).Frame <= Frame then
            Low := (Low + High) / 2;
         else
            High := (Low + High) / 2;
         end if;
      end loop;
      Item.Units.Reset;
      Item.Held := 0;
      Item.Filled := 0;
      Item.Taken := 0;
      Item.Delivered := Frame;
      --  The last major sync at or before it. Units that may be short are taken as long as others here, so a major sync
      --  behind one is only used when it is an entry.
      Sync := (if Item.Entries = 0 then (Item.Start, 0) else Item.Index (Low));
      Offset := Sync.Offset;
      Start := Sync.Frame;
      loop
         Find_Unit (Item, Offset, Unit, Skipped, Cut, Status);
         exit when Status /= Ok or else Cut or else Start > Frame;
         if Unit.Major then
            Sync := (Unit.Offset, Start);
         end if;
         exit when Unit.Last;
         Start := Start + Frame_Count (Item.Stream.Unit_Frames);
         Offset := Unit.Offset + Byte_Count (Unit.Length);
      end loop;
      if Status in Ok | End_Of_Stream then
         Status := Ok;
         Item.Next_Offset := Sync.Offset;
         Start := Sync.Frame;
         while Status = Ok loop
            Decode_Next (Item, Ignored, Status);
            exit when Status /= Ok or else Start + Frame_Count (Item.Held) > Frame;
            Start := Start + Frame_Count (Item.Held);
         end loop;
         if Status = Ok then
            Item.Taken := Natural (Frame - Start);
         elsif Status = End_Of_Stream or else Item.Failed /= Ok then
            Item.Held := 0;
            Item.Taken := 0;
            Status := Ok;
         end if;
      end if;
      if Status /= Ok then
         D.Add (Diags, D.Source_Read_Failed, D.Error, "the source failed");
      end if;
   end Seek;

   overriding function Position (Item : MLP_Reader) return Frame_Count is (Item.Delivered);

end Audiolib.Internal.Containers.MLP;
