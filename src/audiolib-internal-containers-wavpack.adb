with Audiolib.Internal.Codecs.WavPack;
with Audiolib.Internal.End_Tags;
with Audiolib.Internal.Reads;
with Audiolib.Internal.WavPack;
with Audiolib.PCM_Layouts;

package body Audiolib.Internal.Containers.WavPack is

   use Audiolib.Internal.Reads;
   use type Byte;
   use type Byte_Offset;
   use type Descriptions.Sample_Kind;

   package D renames Audiolib.Diagnostics;
   package W renames Audiolib.Internal.WavPack;
   use type W.Problem;

   --  The most frames a file may have.
   Max_Frames : constant := 2 ** 22;

   overriding procedure Open
     (Item   : in out WavPack_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Finish  : Byte_Count;
      Place   : Byte_Count := Start;
      Header  : W.Block_Header;
      Result  : W.Problem;
      Raw     : Byte_Array (0 .. W.Header_Bytes - 1);
      Got     : Natural;
      Next    : Packet_Files.Packet_Place;  --  the frame whose blocks are being gathered
      Inside  : Boolean := False;
      Samples : Natural := 0;
      Lost    : Boolean := False;
      Tags    : Descriptions.Description;
      Stream  : W.Stream_Info;
      Stated  : Frame_Count := 0;
      Is_Stated : Boolean := False;

      --  Bytes read ahead while looking for a signature, from Ahead_At on, up to Ahead (Last). They are kept, so a file
      --  full of false signatures is still read once.
      Ahead    : Byte_Array (0 .. 65_535);
      Ahead_At : Byte_Count := 0;
      Last     : Byte_Offset := -1;

      --  Go to the next block signature from Place on, or to the end.
      procedure Resume is
      begin
         while Finish - Place >= W.Header_Bytes loop
            if Place < Ahead_At or else Place - Ahead_At + 3 > Byte_Count'Base (Last) then
               Ahead_At := Place;
               Source.Read_At (Place, Ahead, Last, Status);
               if Status /= Ok or else Last < 3 then
                  Last := -1;
                  exit;
               end if;
            end if;
            for K in Byte_Offset (Place - Ahead_At) .. Last - 3 loop
               if Ahead (K) = Character'Pos ('w') and then Four_CC (Ahead, Natural (K)) = "wvpk" then
                  Place := Ahead_At + Byte_Count (K);
                  return;
               end if;
            end loop;
            Place := Ahead_At + Byte_Count (Last) - 2;
         end loop;
         Place := Finish;
      end Resume;
   begin
      Info := (others => <>);
      Info.Container := Audiolib.WavPack_File;
      Info.Codec := Audiolib.WavPack;
      Restart (Item, Source);
      Item.Bad_Code := D.Wavpack_Bad_Block;
      Packet_Files.Check_Source (Source.all, Bounds, Diags, Status);
      if Status /= Ok then
         return;
      end if;
      End_Tags.Read (Source.all, Bounds, Tags, Finish, Diags);
      --  Every block tells its size; those of a frame, one for each pair of channels, follow each other.
      while Finish - Place >= W.Header_Bytes loop
         Read_Exact (Source.all, Place, Raw, Got, Diags, Status);
         if Status /= Ok then
            return;
         end if;
         W.Parse_Header (Raw, 0, Header, Result);
         if Result /= W.No_Problem then
            Lost := True;
            Inside := False;
            Place := Place + 1;
            Resume;
            if Status /= Ok then
               return;
            end if;
         elsif Header.Bytes > Finish - Place then
            D.Add (Diags, D.Wavpack_Truncated, D.Warning, "the file ends inside a block", Long_Long_Integer (Place));
            exit;
         else
            if Header.Samples > 0 then
               if W.Is_First (Header.Flags) or else (Item.Places.Is_Empty and then not Inside) then
                  if Item.Places.Is_Empty and then not Inside then
                     Is_Stated := Header.Total_Known and then Header.First = 0;
                     Stated := Header.Total;
                  end if;
                  Next := (First => Item.Total, Offset => Place, Bytes => 0);
                  Samples := Header.Samples;
                  Inside := True;
               end if;
               if Inside and then W.Is_Last (Header.Flags) then
                  Inside := False;
                  if Place + Header.Bytes - Next.Offset > Byte_Count (Bounds.Max_Packet_Bytes) then
                     D.Add (Diags, D.Generic_Limit, D.Error, "a WavPack frame exceeds Max_Packet_Bytes");
                     Status := Over_Limit;
                     return;
                  elsif Item.Places.Last_Index >= Max_Frames then
                     D.Add (Diags, D.Generic_Limit, D.Error, "too many WavPack frames");
                     Status := Over_Limit;
                     return;
                  end if;
                  Next.Bytes := Natural (Place + Header.Bytes - Next.Offset);
                  Item.Places.Append (Next);
                  Item.Total := Item.Total + Frame_Count (Samples);
               end if;
            end if;
            Place := Place + Header.Bytes;
         end if;
      end loop;
      if Lost then
         D.Add (Diags, D.Wavpack_Lost_Sync, D.Warning, "bytes between WavPack blocks were skipped");
      end if;
      if Item.Places.Is_Empty then
         D.Add (Diags, D.Wavpack_Bad_Block, D.Error, "no whole WavPack block with sound");
         Status := (if Finish < Source.Size or else Lost then Malformed else Truncated);
         return;
      elsif Is_Stated and then Stated /= Item.Total then
         D.Add (Diags, D.Wavpack_Truncated, D.Warning, "the file states another length than its blocks have");
      end if;
      declare
         Stop : constant Byte_Offset := Byte_Offset (Item.Places (0).Bytes) - 1;
      begin
         Item.Bytes.Reserve (Byte_Count (Item.Places (0).Bytes));
         Read_Exact (Source.all, Item.Places (0).Offset, Item.Bytes.Data (0 .. Stop), Got, Diags, Status);
         if Status /= Ok then
            return;
         end if;
         Codecs.WavPack.Examine (Item.Bytes.Data (0 .. Stop), Samples, Stream, Result);
      end;
      if Result /= W.No_Problem then
         Codecs.WavPack.Report (Result, True, Diags, Status);
         return;
      elsif Stream.Channels > Natural (Bounds.Max_Channels) then
         D.Add (Diags, D.Generic_Limit, D.Error, "the WavPack file has more channels than Max_Channels");
         Status := Over_Limit;
         return;
      end if;
      Item.Core := new Codecs.WavPack.WavPack_Decoder;
      Item.Core.Configure
        ((Setup_Length => 0, Codec => Audiolib.WavPack, Sample_Rate => Stream.Sample_Rate,
          Channels    => Stream.Channels,
          Layout      => (Kind           => (if Stream.Kind = Descriptions.Float_Samples
                                             then Audiolib.PCM_Layouts.IEEE_Float
                                             else Audiolib.PCM_Layouts.Signed_Integer),
                          Container_Bits => Stream.Bits, Valid_Bits => Stream.Bits, others => <>),
          Setup_Given => False, Data => [1 .. 0 => 0]), Bounds, Info, Diags, Status);
      Info.Container := Audiolib.WavPack_File;
      if Status /= Ok then
         return;
      end if;
      if Stream.Mask_Known then
         Info.Channel_Mask_Known := True;
         Info.Channel_Mask := Stream.Mask;
         Info.Positions := Descriptions.Positions_Of_Mask (Stream.Mask, Info.Channels);
      end if;
      Info.Tags := Tags.Tags;
      Info.Total_Known := True;
      Info.Total_Frames := Item.Total;
      Info.Seekable := True;
   exception
      when Storage_Error =>
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the table of WavPack frames");
         Status := Out_Of_Memory;
   end Open;

end Audiolib.Internal.Containers.WavPack;
