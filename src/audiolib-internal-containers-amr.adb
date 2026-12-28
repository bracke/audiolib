with Interfaces;
with Audiolib.Internal.Codecs.AMR;
with Audiolib.Internal.Reads;

package body Audiolib.Internal.Containers.AMR is

   use Audiolib.Internal.Reads;
   use type Byte;
   use type Byte_Offset;
   use type Interfaces.Unsigned_32;

   package Codec renames Audiolib.Internal.Codecs.AMR;
   package D renames Audiolib.Diagnostics;

   --  The longest start of a file: "#!AMR-WB_MC1.0", a line feed and four bytes about the channels.
   Head_Bytes : constant := 19;

   --  The bytes read at a time while the frames are counted.
   Window_Bytes : constant := 32_768;

   --  How many frames must follow each other to go on after damage.
   Run_Length : constant := 4;

   --  The bits of a header byte that say nothing.
   Padding : constant Byte := 16#83#;

   overriding procedure Open
     (Item   : in out AMR_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Head     : Byte_Array (0 .. Head_Bytes - 1) := [others => 0];
      Got      : Natural := 0;
      Wide     : Boolean := False;
      Channels : Channel_Count := 1;
      Place    : Byte_Count := Start;
      Finish   : Byte_Count;
      Filler   : Byte := 0;
      Window   : Byte_Array (0 .. Window_Bytes - 1);
      From     : Byte_Count := 0;   --  the place of Window (0)
      Filled   : Natural := 0;
      Lost     : Boolean := False;

      --  Whether the file starts with a mark.
      function Starts (Text : String) return Boolean is
        (Got > Text'Length and then Head (Byte_Offset (Text'Length)) = 10
         and then (for all K in Text'Range =>
                     Head (Byte_Offset (K - Text'First)) = Character'Pos (Text (K))));

      --  The byte at At_Place, which is within the file.
      procedure Get (At_Place : Byte_Count; Value : out Byte) is
      begin
         Value := 0;
         if At_Place < From or else At_Place - From >= Byte_Count (Filled) then
            Filled := 0;
            From := At_Place;
            declare
               Count : constant Positive := Positive (Byte_Count'Min (Window_Bytes, Finish - At_Place));
            begin
               Read_Exact (Source.all, At_Place, Window (0 .. Byte_Offset (Count) - 1), Got, Diags, Status);
               if Status /= Ok then
                  return;
               end if;
               Filled := Count;
            end;
         end if;
         Value := Window (Byte_Offset (At_Place - From));
      end Get;

      --  The length of the frames of all channels at From_Place, or 0 when there are none; Cut when they are but the
      --  file ends before they do.
      procedure Measure (From_Place : Byte_Count; Bytes : out Natural; Cut : out Boolean) is
         Header : Byte;
         Kind   : Codec.Frame_Kind;
      begin
         Bytes := 0;
         Cut := False;
         for C in 1 .. Channels loop
            if From_Place + Byte_Count (Bytes) >= Finish then
               Cut := True;
               Bytes := 0;
               return;
            end if;
            Get (From_Place + Byte_Count (Bytes), Header);
            if Status /= Ok then
               return;
            end if;
            Kind := Codec.Kind_Of (Header);
            if (Header and Padding) /= Filler or else not Codec.Is_Defined (Wide, Kind) then
               Bytes := 0;
               return;
            end if;
            Bytes := Bytes + Codec.Stored_Bytes (Wide, Kind);
         end loop;
         if Byte_Count (Bytes) > Finish - From_Place then
            Cut := True;
            Bytes := 0;
         end if;
      end Measure;

      --  Move Place behind damage: to the next run of frames, or to the end.
      procedure Search is
         Bytes : Natural;
         Cut   : Boolean;
         Probe : Byte_Count;
         Run   : Natural;
      begin
         loop
            Place := Place + 1;
            exit when Place >= Finish;
            Probe := Place;
            Run := 0;
            while Run < Run_Length and then Probe < Finish loop
               Measure (Probe, Bytes, Cut);
               exit when Status /= Ok or else Bytes = 0;
               Probe := Probe + Byte_Count (Bytes);
               Run := Run + 1;
            end loop;
            exit when Status /= Ok or else Run = Run_Length or else (Run > 0 and then Probe = Finish);
         end loop;
      end Search;

      procedure Fail (Code : D.Diagnostic_Code; Because : Status_Code; Detail : String) is
      begin
         D.Add (Diags, Code, D.Error, Detail);
         Status := Because;
      end Fail;

      Bytes : Natural;
      Cut   : Boolean;
      Size  : Positive;
   begin
      Info := (others => <>);
      Restart (Item, Source);
      Item.Bad_Code := D.Amr_Bad_Packet;
      Item.History := Codec.History;
      Info.Container := AMR_File;
      Packet_Files.Check_Source (Source.all, Bounds, Diags, Status);
      if Status /= Ok then
         return;
      end if;
      Finish := Source.Size;
      declare
         Wanted : constant Natural :=
           (if Start >= Finish then 0 else Natural (Byte_Count'Min (Head_Bytes, Finish - Start)));
      begin
         if Wanted > 0 then
            Read_Exact (Source.all, Start, Head (0 .. Byte_Offset (Wanted) - 1), Got, Diags, Status);
            if Status /= Ok then
               return;
            end if;
            Got := Wanted;
         end if;
      end;
      if Starts (Mark) then
         Place := Start + 6;
      elsif Starts (Mark & "-WB") then
         Wide := True;
         Place := Start + 9;
      elsif Starts (Mark & "_MC1.0") or else Starts (Mark & "-WB_MC1.0") then
         Wide := Head (5) = Character'Pos ('-');
         declare
            Behind : constant Natural := (if Wide then 15 else 12);
         begin
            Place := Start + Byte_Count (Behind) + 4;
            if Got < Behind + 4 then
               Fail (D.Amr_Bad_Header, Truncated, "the file ends within its header");
               return;
            end if;
            --  The upper 28 bits are reserved.
            Channels := Channel_Count (U32_BE (Head, Behind) and 15);
         end;
         if Channels not in 1 .. Codec.Max_Channels then
            Fail (D.Amr_Bad_Header, Malformed, "a number of channels that is not defined");
            return;
         end if;
      else
         Fail (D.Amr_Bad_Header, Malformed, "neither the mark of AMR nor of AMR-WB");
         return;
      end if;
      Item.Core := new Codec.AMR_Decoder;
      Item.Core.Configure
        ((Setup_Length => 0, Codec => (if Wide then AMR_WB else AMR_NB), Sample_Rate => 0, Channels => Channels,
          Layout => <>, Setup_Given => False, Data => [1 .. 0 => 0]), Bounds, Info, Diags, Status);
      Info.Container := AMR_File;
      if Status /= Ok then
         return;
      end if;
      Size := Codec.Frame_Samples (Wide);
      --  Receivers pass over the padding; an encoder that sets it does so everywhere.
      if Place < Finish then
         Get (Place, Filler);
         Filler := Filler and Padding;
      end if;
      while Status = Ok and then Place < Finish loop
         Measure (Place, Bytes, Cut);
         exit when Status /= Ok;
         if Cut then
            D.Add (Diags, D.Amr_Truncated_Frame, D.Warning, "the last AMR frame is cut off and is ignored",
                   Long_Long_Integer (Place));
            exit;
         elsif Bytes = 0 then
            if not Lost then
               Lost := True;
               D.Add (Diags, D.Amr_Lost_Sync, D.Warning, "bytes that are not AMR frames are skipped",
                      Long_Long_Integer (Place));
            end if;
            Search;
         else
            if Long_Long_Integer (Item.Places.Length)
              >= Long_Long_Integer (Bounds.Max_Decoder_Memory) / (Packet_Files.Packet_Place'Size / 8)
            then
               Fail (D.Generic_Limit, Over_Limit, "the table of AMR frames exceeds Max_Decoder_Memory");
               return;
            end if;
            Item.Places.Append
              (Packet_Files.Packet_Place'
                 (First => Frame_Count (Item.Places.Length) * Frame_Count (Size), Offset => Place, Bytes => Bytes));
            Place := Place + Byte_Count (Bytes);
         end if;
      end loop;
      if Status /= Ok then
         return;
      elsif Item.Places.Is_Empty then
         Fail (D.Amr_Bad_Header, Truncated, "the file holds no whole AMR frame");
         return;
      end if;
      Item.Total := Frame_Count (Item.Places.Length) * Frame_Count (Size);
      Info.Total_Known := True;
      Info.Total_Frames := Item.Total;
      Info.Seekable := True;
   exception
      when Storage_Error =>
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the table of AMR frames");
         Status := Out_Of_Memory;
   end Open;

end Audiolib.Internal.Containers.AMR;
