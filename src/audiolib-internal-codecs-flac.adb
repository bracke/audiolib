with Ada.Unchecked_Deallocation;
with Interfaces;
with Audiolib.Internal.Containers.FLAC;
with Audiolib.Internal.Reads;
with Audiolib.Internal.Vorbis_Comments;

package body Audiolib.Internal.Codecs.FLAC is

   use type Byte;
   use type Byte_Offset;
   package D renames Audiolib.Diagnostics;
   package F renames Audiolib.Internal.FLAC;

   procedure Free is new Ada.Unchecked_Deallocation (Buffers.Integer_Samples, Samples_Access);

   procedure Find_Streaminfo
     (Blocks         : Byte_Array;
      Bounds         : Limits.Limits;
      Info           : out Internal.FLAC.Stream_Info;
      Comment_At     : out Byte_Offset;
      Comment_Length : out Natural;
      Diags          : in out Diagnostics.Diagnostic_List;
      Status         : out Status_Code)
   is
      Pos   : Byte_Offset := Blocks'First;
      First : Boolean := True;
   begin
      Info := (others => <>);
      Comment_At := Blocks'First;
      Comment_Length := 0;
      loop
         if Blocks'Last - Pos + 1 < 4 then
            D.Add (Diags, (if First then D.Flac_Missing_Streaminfo else D.Flac_Bad_Metadata), D.Error,
                   "the configuration bytes end inside the metadata blocks");
            Status := Malformed;
            return;
         end if;
         declare
            Last   : constant Boolean := Blocks (Pos) >= 16#80#;
            Kind   : constant Natural := Natural (Blocks (Pos) mod 16#80#);
            Length : constant Byte_Offset :=
              Byte_Offset (Reads.U24_BE (Blocks, Natural (Pos - Blocks'First) + 1));
            Body_At : constant Byte_Offset := Pos + 4;
         begin
            if Length > Blocks'Last - Body_At + 1 then
               D.Add (Diags, D.Flac_Bad_Metadata, D.Error, "a metadata block leaves the configuration bytes");
               Status := Malformed;
               return;
            elsif First and then (Kind /= 0 or else Length /= F.Streaminfo_Bytes) then
               D.Add (Diags, D.Flac_Missing_Streaminfo, D.Error, "the first metadata block is not STREAMINFO");
               Status := Malformed;
               return;
            end if;
            if First then
               F.Parse_Streaminfo (Blocks (Body_At .. Body_At + Length - 1), Bounds, Info, Diags, Status);
               if Status /= Ok then
                  return;
               end if;
            elsif Kind = 4 and then Comment_Length = 0 then
               Comment_At := Body_At;
               Comment_Length := Natural (Length);
            end if;
            First := False;
            Pos := Body_At + Length;
            exit when Last or else Pos > Blocks'Last;
         end;
      end loop;
      Status := Ok;
   end Find_Streaminfo;

   overriding procedure Configure
     (Item   : in out FLAC_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Comment_At     : Byte_Offset;
      Comment_Length : Natural;
      Mask_Known     : Boolean := False;
      Mask           : Interfaces.Unsigned_32 := 0;
   begin
      Info := (others => <>);
      Info.Codec := Audiolib.FLAC;
      Item.Bounds := Bounds;
      Find_Streaminfo (Config.Data, Bounds, Item.Stream, Comment_At, Comment_Length, Diags, Status);
      if Status /= Ok then
         return;
      end if;
      if Comment_Length > 0 then
         Vorbis_Comments.Parse
           (Config.Data (Comment_At .. Comment_At + Byte_Offset (Comment_Length) - 1), Bounds, "Vorbis comment",
            Info, Mask_Known, Mask, Diags, Status);
         if Status /= Ok then
            return;
         end if;
      end if;
      if Long_Long_Integer (Item.Stream.Max_Block) * (8 * 8 + 4) > Long_Long_Integer (Bounds.Max_Decoder_Memory) then
         D.Add (Diags, D.Generic_Limit, D.Error, "the decoder would need more than Max_Decoder_Memory");
         Status := Over_Limit;
         return;
      end if;
      F.Allocate (Item.Work, Item.Stream.Channels, Item.Stream.Max_Block, Status);
      if Status /= Ok then
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the decoding room");
         return;
      end if;
      Free (Item.Scratch);
      Item.Scratch := new Buffers.Integer_Samples (0 .. Item.Stream.Max_Block - 1);
      Info.Sample_Rate := Item.Stream.Sample_Rate;
      Info.Channels := Item.Stream.Channels;
      Info.Kind := Descriptions.Integer_Samples;
      Info.Bits_Per_Sample := Item.Stream.Bits;
      Info.Total_Known := Item.Stream.Total > 0;
      Info.Total_Frames := Item.Stream.Total;
      Info.Signature_Known := Item.Stream.MD5_Known;
      Info.Channel_Mask_Known := Mask_Known;
      Info.Channel_Mask := Mask;
      Info.Positions := (if Mask_Known then Descriptions.Positions_Of_Mask (Mask, Info.Channels)
                         else Internal.Containers.FLAC.Default_Positions (Info.Channels));
      if (Config.Sample_Rate /= 0 and then Config.Sample_Rate /= Item.Stream.Sample_Rate)
        or else (Config.Channels /= 0 and then Config.Channels /= Item.Stream.Channels)
      then
         D.Add (Diags, D.Config_Mismatch, D.Warning,
                "STREAMINFO disagrees with the container; STREAMINFO is used");
      end if;
      Status := Ok;
   exception
      when Storage_Error =>
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the decoding buffers");
         Status := Out_Of_Memory;
   end Configure;

   overriding procedure Decode
     (Item   : in out FLAC_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Header : F.Frame_Header;
      Code   : D.Diagnostic_Code;
      Next   : Byte_Offset;
   begin
      Into.Clear;
      if Packet'Length > Item.Bounds.Max_Packet_Bytes then
         D.Add (Diags, D.Generic_Limit, D.Error, "the packet exceeds Max_Packet_Bytes");
         Status := Over_Limit;
         return;
      end if;
      F.Parse_Header (Packet, Packet'First, Header, Code, Status);
      if Status /= Ok then
         D.Add (Diags, Code, D.Error, "the packet does not start with a valid frame header");
         Status := (if Status = Truncated then Malformed else Status);
         return;
      elsif Header.Channels /= Item.Stream.Channels
        or else (Header.Bits /= 0 and then Header.Bits /= Item.Stream.Bits)
        or else (Header.Sample_Rate /= 0 and then Header.Sample_Rate /= Item.Stream.Sample_Rate)
      then
         D.Add (Diags, D.Flac_Property_Change, D.Error,
                "the frame's channels, bit depth or rate differ from STREAMINFO");
         Status := Unsupported_Feature;
         return;
      elsif Header.Block_Size > Item.Stream.Max_Block then
         D.Add (Diags, D.Flac_Block_Size, D.Error, "the block exceeds the STREAMINFO maximum");
         Status := Malformed;
         return;
      end if;
      F.Decode_Frame (Packet, Packet'First, Header, Item.Stream.Bits, Item.Work, Next, Code, Status);
      if Status /= Ok then
         D.Add (Diags, Code, D.Error,
                (if Status = Integrity_Error then "the frame CRC-16 differs" else "a damaged frame"));
         Status := (if Status = Truncated then Malformed else Status);
         return;
      end if;
      if Next <= Packet'Last then
         D.Add (Diags, D.Flac_Bad_Frame_Header, D.Warning, "bytes after the frame in the packet were ignored");
      end if;
      Into.Prepare (Item.Stream.Channels, Header.Block_Size, Descriptions.Integer_Samples, Item.Stream.Bits, Status);
      if Status /= Ok then
         return;
      end if;
      for C in 1 .. Item.Stream.Channels loop
         F.Copy_Out (Item.Work, C, 0, Item.Scratch (0 .. Header.Block_Size - 1));
         Into.Put (C, 0, Item.Scratch (0 .. Header.Block_Size - 1));
      end loop;
      Into.Set_Frames (Header.Block_Size);
      Status := Ok;
   end Decode;

   overriding procedure Reset (Item : in out FLAC_Decoder) is
   begin
      null;  --  FLAC frames are independent.
   end Reset;

   overriding function Frames_Of (Item : FLAC_Decoder; Packet : Byte_Array) return Natural is
      pragma Unreferenced (Item);
      Header : F.Frame_Header;
      Code   : D.Diagnostic_Code;
      Status : Status_Code;
   begin
      if Packet'Length = 0 then
         return 0;
      end if;
      F.Parse_Header (Packet, Packet'First, Header, Code, Status);
      return (if Status = Ok then Header.Block_Size else 0);
   end Frames_Of;

   overriding procedure Finalize (Item : in out FLAC_Decoder) is
   begin
      Free (Item.Scratch);
   end Finalize;

end Audiolib.Internal.Codecs.FLAC;
