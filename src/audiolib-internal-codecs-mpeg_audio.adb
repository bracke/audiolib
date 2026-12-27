package body Audiolib.Internal.Codecs.MPEG_Audio is

   package D renames Audiolib.Diagnostics;
   package M renames Audiolib.Internal.MPEG_Audio;
   use type M.Problem;
   use type Byte_Offset;

   procedure Report_Frame
     (Problem  : Internal.MPEG_Audio.Problem;
      Severity : Diagnostics.Severity_Level;
      Diags    : in out Diagnostics.Diagnostic_List;
      Status   : out Status_Code;
      Offset   : Long_Long_Integer := -1) is
   begin
      case Problem is
         when M.No_Problem =>
            Status := Ok;
         when M.Missing_Data =>
            D.Add (Diags, D.Mpeg_Missing_Data, D.Warning,
                   "a frame needs data of frames that were not given; it is silent", Offset);
            Status := Ok;
         when M.Cut_Off =>
            D.Add (Diags, D.Mpeg_Bad_Frame, Severity, "an MPEG audio frame ends inside its data", Offset);
            Status := Truncated;
         when M.Bad_Side_Info =>
            D.Add (Diags, D.Mpeg_Bad_Frame, Severity, "an MPEG audio frame uses reserved values", Offset);
            Status := Malformed;
         when M.Bad_Data =>
            D.Add (Diags, D.Mpeg_Bad_Frame, Severity, "the codes of an MPEG audio frame exceed its data", Offset);
            Status := Malformed;
      end case;
   end Report_Frame;

   procedure Describe
     (Sample_Rate : Natural;
      Channels    : Natural;
      Bounds      : Limits.Limits;
      Info        : out Descriptions.Description;
      Diags       : in out Diagnostics.Diagnostic_List;
      Status      : out Status_Code) is
   begin
      Info := (others => <>);
      Info.Codec := Audiolib.MPEG_Audio;
      if Sample_Rate not in 8_000 | 11_025 | 12_000 | 16_000 | 22_050 | 24_000 | 32_000 | 44_100 | 48_000
        or else Channels not in 1 .. 2
      then
         D.Add (Diags, D.Mpeg_Bad_Configuration, D.Error,
                "MPEG audio needs one of its nine sampling rates and 1 or 2 channels");
         Status := Invalid_Argument;
         return;
      end if;
      Status := Over_Limit;
      if Channels > Bounds.Max_Channels then
         D.Add (Diags, D.Generic_Limit, D.Error, "the MPEG audio stream has more channels than Max_Channels");
      elsif Sample_Rate > Bounds.Max_Sample_Rate then
         D.Add (Diags, D.Generic_Limit, D.Error, "the MPEG audio sampling rate exceeds Max_Sample_Rate");
      elsif M.Max_Samples > Bounds.Max_Block_Frames then
         D.Add (Diags, D.Generic_Limit, D.Error, "an MPEG audio frame exceeds Max_Block_Frames");
      elsif Byte_Count (M.Decoder'Max_Size_In_Storage_Elements) > Bounds.Max_Decoder_Memory then
         D.Add (Diags, D.Generic_Limit, D.Error, "the MPEG audio decoder exceeds Max_Decoder_Memory");
      else
         Info.Sample_Rate := Sample_Rate;
         Info.Channels := Channels;
         if Channels = 1 then
            Info.Positions (1) := Descriptions.Front_Center;
         else
            Info.Positions (1) := Descriptions.Front_Left;
            Info.Positions (2) := Descriptions.Front_Right;
         end if;
         Info.Kind := Descriptions.Float_Samples;
         Info.Bits_Per_Sample := 0;
         Status := Ok;
      end if;
   end Describe;

   overriding procedure Configure
     (Item   : in out MPEG_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      Describe (Config.Sample_Rate, Config.Channels, Bounds, Info, Diags, Status);
      Item.Ready := Status = Ok;
      if Item.Ready then
         Item.Sample_Rate := Config.Sample_Rate;
         Item.Channels := Config.Channels;
         Item.Max_Packet := Bounds.Max_Packet_Bytes;
         Item.Max_Frames := Bounds.Max_Block_Frames;
         Item.Core.Reset;
      end if;
   end Configure;

   overriding procedure Decode
     (Item   : in out MPEG_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      From    : Byte_Offset := Packet'First;
      Header  : M.Frame_Header;
      Valid   : Boolean;
      Total   : Natural := 0;
      Done    : Natural := 0;
      Problem : M.Problem;

      --  The last byte of the frame at From: a free-format frame takes the rest of the packet.
      function Last_Byte return Byte_Offset is
        (if Header.Frame_Bytes = 0 then Packet'Last
         else Byte_Offset'Min (Packet'Last, From + Byte_Offset (Header.Frame_Bytes) - 1));
   begin
      Into.Clear;
      if not Item.Ready then
         Status := Invalid_State;
         return;
      elsif Packet'Length > Item.Max_Packet then
         D.Add (Diags, D.Generic_Limit, D.Error, "the packet exceeds Max_Packet_Bytes");
         Status := Over_Limit;
         return;
      end if;

      --  The samples of all frames. Bytes after the last frame that are no frame are ignored.
      loop
         M.Parse_Header (Packet, From, Header, Valid);
         exit when not Valid;
         if Header.Sample_Rate /= Item.Sample_Rate then
            D.Add (Diags, D.Mpeg_Unsupported, D.Error, "an MPEG audio frame has another sampling rate than its stream");
            Status := Unsupported_Feature;
            return;
         elsif Last_Byte - From >= M.Max_Frame + 4 then
            D.Add (Diags, D.Mpeg_Bad_Frame, D.Warning, "a free-format MPEG audio frame is too long");
            Status := Malformed;
            return;
         end if;
         Total := Total + Header.Samples;
         if Total > Item.Max_Frames then
            D.Add (Diags, D.Generic_Limit, D.Error, "the packet exceeds Max_Block_Frames");
            Status := Over_Limit;
            return;
         end if;
         From := Last_Byte + 1;
      end loop;
      if Total = 0 then
         D.Add (Diags, D.Mpeg_Bad_Frame, D.Warning, "the packet does not start with an MPEG audio frame");
         Status := (if Packet'Length < M.Header_Bytes then Truncated else Malformed);
         return;
      end if;

      Into.Prepare (Item.Channels, Total, Descriptions.Float_Samples, 0, Status);
      if Status /= Ok then
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the output buffer");
         return;
      end if;
      From := Packet'First;
      while Done < Total loop
         M.Parse_Header (Packet, From, Header, Valid);
         Item.Core.Decode_Frame (Packet (From .. Last_Byte), Header, Problem);
         Report_Frame (Problem, D.Warning, Diags, Status);
         if Status /= Ok then
            Into.Clear;
            return;
         end if;
         declare
            Plane : Buffers.Float_Samples (0 .. Header.Samples - 1);
         begin
            for C in 1 .. Item.Channels loop
               for K in Plane'Range loop
                  Plane (K) := Sample (Item.Core, Header, Item.Channels, C, K);
               end loop;
               Into.Put (C, Done, Plane);
            end loop;
         end;
         Done := Done + Header.Samples;
         From := Last_Byte + 1;
      end loop;
      Into.Set_Frames (Total);
      Status := Ok;
   end Decode;

   overriding procedure Reset (Item : in out MPEG_Decoder) is
   begin
      Item.Core.Reset;
   end Reset;

end Audiolib.Internal.Codecs.MPEG_Audio;
