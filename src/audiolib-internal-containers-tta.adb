with Interfaces;
with Audiolib.Internal.Codecs.TTA;
with Audiolib.Internal.CRC;
with Audiolib.Internal.End_Tags;
with Audiolib.Internal.Reads;

package body Audiolib.Internal.Containers.TTA is

   use Audiolib.Internal.Reads;
   use type Byte_Offset;
   use type Interfaces.Unsigned_32;

   package D renames Audiolib.Diagnostics;

   --  The most frames a file may have: 1 MiB of sizes, or more than three days of sound.
   Max_Frames : constant := 2 ** 18;

   overriding procedure Open
     (Item   : in out TTA_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Header : Byte_Array (1 .. Codecs.TTA.Header_Bytes);
      Stream : Codecs.TTA.Stream_Info;
      Got    : Natural;
      Frames : Frame_Count;
      Finish : Byte_Count;
      Place  : Byte_Count;
   begin
      Info := (others => <>);
      Restart (Item, Source);
      Item.Bad_Code := D.Tta_Bad_Frame;
      Packet_Files.Check_Source (Source.all, Bounds, Diags, Status);
      if Status = Ok then
         Read_Exact (Source.all, Start, Header, Got, Diags, Status);
      end if;
      if Status = Ok then
         Codecs.TTA.Parse_Header (Header, Bounds, Stream, Diags, Status);
      end if;
      Info.Container := Audiolib.TTA_File;
      Info.Codec := Audiolib.TTA;
      if Status /= Ok then
         return;
      end if;
      Frames := (Stream.Total + Frame_Count (Stream.Frame_Length) - 1) / Frame_Count (Stream.Frame_Length);
      if Frames > Max_Frames then
         D.Add (Diags, D.Generic_Limit, D.Error, "a TTA file of more than 262144 frames");
         Status := Over_Limit;
         return;
      end if;
      Item.Core := new Codecs.TTA.TTA_Decoder;
      Item.Core.Configure
        ((Setup_Length => Header'Length, Codec => Audiolib.TTA, Sample_Rate => 0, Channels => 0, Layout => <>,
          Setup_Given => False, Data => Header), Bounds, Info, Diags, Status);
      Info.Container := Audiolib.TTA_File;
      if Status /= Ok then
         return;
      end if;
      End_Tags.Read (Source.all, Bounds, Info, Finish, Diags);
      Item.Bytes.Reserve (4 * Byte_Count (Frames) + 4);
      declare
         Sizes : Byte_Array renames Item.Bytes.Data (0 .. 4 * Byte_Offset (Frames) + 3);
         Size  : Byte_Count;
      begin
         Read_Exact (Source.all, Start + Header'Length, Sizes, Got, Diags, Status);
         if Status /= Ok then
            return;
         elsif CRC.CRC_32_Reflected (Sizes (0 .. Sizes'Last - 4)) /= U32_LE (Sizes, Sizes'Length - 4) then
            D.Add (Diags, D.Tta_Bad_Header, D.Error, "the checksum of the TTA frame sizes differs");
            Status := Integrity_Error;
            return;
         end if;
         Place := Start + Header'Length + Byte_Count (Sizes'Length);
         for K in 0 .. Natural (Frames) - 1 loop
            Size := Byte_Count (U32_LE (Sizes, 4 * K));
            if Place + Size > Finish or else Size > Byte_Count (Bounds.Max_Packet_Bytes) then
               D.Add (Diags, D.Tta_Bad_Header, D.Warning, "the file ends before its last frame");
               exit;
            end if;
            Item.Places.Append
              (Packet_Files.Packet_Place'
                 (First  => Frame_Count (K) * Frame_Count (Stream.Frame_Length), Offset => Place,
                  Bytes  => Natural (Size)));
            Place := Place + Size;
         end loop;
      end;
      Item.Total := Frame_Count'Min (Stream.Total,
                                     Frame_Count (Item.Places.Length) * Frame_Count (Stream.Frame_Length));
      Info.Total_Known := True;
      Info.Total_Frames := Item.Total;
      Info.Seekable := True;
   exception
      when Storage_Error =>
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the table of TTA frames");
         Status := Out_Of_Memory;
   end Open;

end Audiolib.Internal.Containers.TTA;
