with Audiolib.Internal.Build_Options;
with Audiolib.Internal.DTS;
with Audiolib.Internal.DTS_Speakers;

package body Audiolib.Internal.Codecs.DTS is

   package D renames Audiolib.Diagnostics;
   package F renames Audiolib.Internal.DTS_Frames;
   package Core renames Audiolib.Internal.DTS;
   package Speakers renames Audiolib.Internal.DTS_Speakers;
   use type Core.Problem;
   use type F.Failure;
   use type Byte;
   use type Byte_Offset;

   function Status_Of (Problem : F.Failure) return Status_Code is
     (case Problem is
         when F.Nothing     => Ok,
         when F.Cut_Off     => Truncated,
         when F.Damaged     => Malformed,
         when F.Unsupported => Unsupported_Feature,
         when F.Too_Large   => Over_Limit);

   procedure Report_Configuration
     (Problem : Internal.DTS_Frames.Failure;
      Text    : String;
      Diags   : in out Diagnostics.Diagnostic_List;
      Status  : out Status_Code) is
   begin
      case Problem is
         when F.Unsupported => D.Add (Diags, D.Dts_Unsupported, D.Error, Text);
         when F.Too_Large   => D.Add (Diags, D.Generic_Limit, D.Error, Text);
         when others        =>
            D.Add (Diags, D.Dts_Bad_Configuration, D.Error, "the first DTS frame is invalid: " & Text);
      end case;
      Status := Status_Of (Problem);
   end Report_Configuration;

   procedure Report_Frame
     (Problem  : Internal.DTS_Frames.Failure;
      Text     : String;
      Severity : Diagnostics.Severity_Level;
      Diags    : in out Diagnostics.Diagnostic_List;
      Status   : out Status_Code;
      Offset   : Long_Long_Integer := -1) is
   begin
      case Problem is
         when F.Unsupported => D.Add (Diags, D.Dts_Unsupported, Severity, Text, Offset);
         when F.Too_Large   => D.Add (Diags, D.Generic_Limit, Severity, Text, Offset);
         when others        =>
            D.Add (Diags, D.Dts_Bad_Frame, Severity, "a DTS frame is damaged: " & Text, Offset);
      end case;
      Status := Status_Of (Problem);
   end Report_Frame;

   procedure Report_Loss
     (Text : String; Diags : in out Diagnostics.Diagnostic_List; Offset : Long_Long_Integer := -1) is
   begin
      if Text /= "" then
         D.Add (Diags, D.Dts_Bad_Frame, D.Warning, "a DTS frame plays in part: " & Text, Offset);
      end if;
   end Report_Loss;

   --  The usual loudspeakers of this many channels.
   function Usual (Channels : Positive) return Speakers.Channel_Layout is
      use Speakers;
      Set : Speaker_Set := Nobody;
   begin
      Set (Centre) := Channels in 1 | 3 | 5 .. 8;
      Set (Left .. Right) := [others => Channels > 1];
      Set (Left_Surround .. Right_Surround) := [others => Channels in 4 .. 7];
      Set (Low) := Channels >= 6;
      Set (Centre_Surround) := Channels = 7;
      Set (Left_Rear .. Right_Side) := [others => Channels = 8];
      return Layout_Of (Set);
   end Usual;

   procedure Parse_Setup
     (Data        : Byte_Array;
      Sample_Rate : Natural;
      Channels    : Natural;
      Bounds      : Limits.Limits;
      Compare     : Boolean;
      Info        : out Stream_Info;
      Diags       : in out Diagnostics.Diagnostic_List;
      Status      : out Status_Code)
   is
      Header  : Core.Frame_Header;
      Start   : Core.Problem := Core.No_Core;
      Decoder : F.Decoder;
      Problem : F.Failure;
      Later   : Boolean;
   begin
      Info := (others => <>);
      Status := Ok;
      if Data'Length > 0 then
         Core.Parse_Header (Data, Data'First, Header, Start);
         if Start = Core.No_Core and then F.Is_Substream (Data, Data'First) then
            Start := Core.No_Problem;
         end if;
      end if;
      if Start = Core.No_Problem then
         Allocate (Decoder, Bounds, Diags, Status);
         if Status /= Ok then
            return;
         end if;
         Decoder.Learn (Data, Data'First, Bounds.Max_Channels, Bounds.Max_Sample_Rate, Info, Later, Problem);
         if Problem /= F.Nothing then
            Report_Configuration (Problem, Decoder.Reason, Diags, Status);
         elsif Compare
           and then ((Channels /= 0 and then Channels /= Info.Layout.Count)
                     or else (Sample_Rate /= 0 and then Sample_Rate /= Info.Sample_Rate))
         then
            D.Add (Diags, D.Config_Mismatch, D.Warning,
                   "the container describes the channels or the rate of the DTS stream differently");
         end if;
      elsif Start in Core.Unsupported_Problem
        or else (Data'Length >= 4 and then Data (Data'First) in 16#7F# | 16#FE# | 16#1F# | 16#FF#
                 and then Start /= Core.No_Core)
      then
         Report_Configuration
           ((if Start in Core.Unsupported_Problem then F.Unsupported
             elsif Start = Core.Truncated then F.Cut_Off
             else F.Damaged), Core.Image (Start), Diags, Status);
      elsif Sample_Rate not in 8_000 | 11_025 | 12_000 | 16_000 | 22_050 | 24_000 | 32_000 | 44_100 | 48_000 | 64_000
                               | 88_200 | 96_000 | 128_000 | 176_400 | 192_000 | 352_800 | 384_000
        or else Channels not in 1 .. 8
      then
         D.Add (Diags, D.Config_Bad_Private, D.Error,
                "DTS without its first frame needs a rate that it can have and 1 to 8 channels");
         Status := Invalid_Argument;
      else
         Info.Sample_Rate := Sample_Rate;
         --  Eight channels are those of DTS-HD, whose core has six.
         Info.Layout := Usual (if Channels = 8 and then not Build_Options.Patented_Formats then 6 else Channels);
      end if;
   end Parse_Setup;

   procedure Allocate
     (Frames : in out Internal.DTS_Frames.Decoder;
      Bounds : Limits.Limits;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      if F.Memory > Bounds.Max_Decoder_Memory then
         D.Add (Diags, D.Generic_Limit, D.Error, "the DTS decoder exceeds Max_Decoder_Memory");
         Status := Over_Limit;
         return;
      end if;
      Frames.Prepare (Bounds.Max_Decoder_Memory);
      Status := Ok;
   exception
      when Storage_Error =>
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the DTS decoder");
         Status := Out_Of_Memory;
   end Allocate;

   procedure Describe
     (Stream : Stream_Info;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      Info := (others => <>);
      Info.Codec := Audiolib.DTS;
      Status := Over_Limit;
      if Stream.Layout.Count > Bounds.Max_Channels then
         D.Add (Diags, D.Generic_Limit, D.Error, "the DTS stream has more channels than Max_Channels");
         return;
      elsif Stream.Sample_Rate > Bounds.Max_Sample_Rate then
         D.Add (Diags, D.Generic_Limit, D.Error, "the DTS sample rate exceeds Max_Sample_Rate");
         return;
      end if;
      Info.Sample_Rate := Stream.Sample_Rate;
      Info.Channels := Stream.Layout.Count;
      for C in 1 .. Stream.Layout.Count loop
         Info.Positions (C) := Stream.Layout.Positions (C);
      end loop;
      Info.Kind := (if Stream.Bits > 0 then Descriptions.Integer_Samples else Descriptions.Float_Samples);
      Info.Bits_Per_Sample := Stream.Bits;
      Status := Ok;
   end Describe;

   overriding procedure Configure
     (Item   : in out DTS_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      Info := (others => <>);
      Info.Codec := Config.Codec;
      Parse_Setup (Config.Data, Config.Sample_Rate, Config.Channels, Bounds, False, Item.Stream, Diags, Status);
      if Status = Ok then
         Describe (Item.Stream, Bounds, Info, Diags, Status);
      end if;
      if Status = Ok then
         Allocate (Item.Frames, Bounds, Diags, Status);
      end if;
      Item.Max_Packet := Bounds.Max_Packet_Bytes;
      Item.Max_Frames := Bounds.Max_Block_Frames;
   end Configure;

   overriding procedure Decode
     (Item   : in out DTS_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Start   : Core.Problem;
      Where   : F.Unit;
      Problem : F.Failure;
      Adopted : Boolean;
      From    : Byte_Offset := Packet'First;
      Frames  : Natural := 0;
      Units   : Natural := 0;
      Done    : Natural := 0;
      Unknown : Boolean := False;
   begin
      Into.Clear;
      if not Item.Frames.Initialized then
         Status := Invalid_State;
         return;
      elsif Packet'Length > Item.Max_Packet then
         D.Add (Diags, D.Generic_Limit, D.Error, "the packet exceeds Max_Packet_Bytes");
         Status := Over_Limit;
         return;
      end if;

      --  The length of all frames. Bytes after the last one that are no frame are ignored.
      loop
         F.Measure (Packet, From, Where, Start);
         exit when Start /= Core.No_Problem;
         Unknown := Unknown or else F.Frames_Of (Where, Item.Stream) = 0;
         Frames := Frames + F.Frames_Of (Where, Item.Stream);
         Units := Units + 1;
         From := Where.Behind;
         exit when From > Packet'Last or else Frames > Item.Max_Frames;
      end loop;
      if Units = 0 then
         Report_Frame
           ((if Start = Core.Truncated then F.Cut_Off
             elsif Start in Core.Unsupported_Problem then F.Unsupported
             else F.Damaged), Core.Image (Start), D.Warning, Diags, Status);
         Item.Frames.Reset;
         return;
      elsif Frames > Item.Max_Frames then
         D.Add (Diags, D.Generic_Limit, D.Error, "the packet exceeds Max_Block_Frames");
         Status := Over_Limit;
         return;
      elsif Unknown and then Units > 1 then
         --  Only a frame without a core has a length that its decoding tells; packets hold one of these.
         Units := 1;
      end if;

      From := Packet'First;
      for K in 1 .. Units loop
         Item.Frames.Decode (Packet, From, Item.Stream, Adopted, Problem);
         if Problem /= F.Nothing then
            Into.Clear;
            Report_Frame (Problem, Item.Frames.Reason, D.Warning, Diags, Status);
            Item.Frames.Reset;
            return;
         end if;
         Report_Loss (Item.Frames.Reason, Diags);
         if Adopted then
            --  The channels were guessed from their number; their order is that of the stream.
            D.Add (Diags, D.Config_Mismatch, D.Warning,
                   "the channels are not the usual ones of their number, so the positions described are wrong");
         end if;
         if K = 1 then
            if Unknown then
               Frames := Item.Frames.Frames;
               if Frames > Item.Max_Frames then
                  Into.Clear;
                  D.Add (Diags, D.Generic_Limit, D.Error, "the packet exceeds Max_Block_Frames");
                  Status := Over_Limit;
                  return;
               end if;
            end if;
            Into.Prepare
              (Item.Stream.Layout.Count, Frames,
               (if Item.Stream.Bits > 0 then Descriptions.Integer_Samples else Descriptions.Float_Samples),
               Item.Stream.Bits, Status);
            if Status /= Ok then
               D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the output buffer");
               return;
            end if;
         end if;
         for C in 1 .. Item.Stream.Layout.Count loop
            declare
               Portion : constant := 512;   --  so that long frames need no room on the stack
               First   : Natural := 0;
               Count   : Natural;
            begin
               while First < Item.Frames.Frames loop
                  Count := Natural'Min (Portion, Item.Frames.Frames - First);
                  if Item.Stream.Bits > 0 then
                     declare
                        Plane : Buffers.Integer_Samples (0 .. Count - 1);
                     begin
                        Item.Frames.Get (C, First, Item.Stream.Bits, Plane);
                        Into.Put (C, Done + First, Plane);
                     end;
                  else
                     declare
                        Plane : Buffers.Float_Samples (0 .. Count - 1);
                     begin
                        Item.Frames.Get (C, First, Plane);
                        Into.Put (C, Done + First, Plane);
                     end;
                  end if;
                  First := First + Count;
               end loop;
            end;
         end loop;
         Done := Done + Item.Frames.Frames;
         F.Measure (Packet, From, Where, Start);
         From := Where.Behind;
      end loop;
      Into.Set_Frames (Done);
      Status := Ok;
   end Decode;

   procedure Learn_Length (Item : in out DTS_Decoder; Data : Byte_Array; From : Byte_Offset) is
      Found   : Stream_Info;
      Later   : Boolean;
      Problem : F.Failure;
   begin
      if Item.Stream.Unit_Frames = 0 then
         Item.Frames.Learn (Data, From, Natural'Last, Natural'Last, Found, Later, Problem);
         if Problem = F.Nothing and then Found.Sample_Rate = Item.Stream.Sample_Rate then
            Item.Stream.Unit_Frames := Found.Unit_Frames;
         end if;
      end if;
   end Learn_Length;

   overriding procedure Reset (Item : in out DTS_Decoder) is
   begin
      if Item.Frames.Initialized then
         Item.Frames.Reset;
      end if;
   end Reset;

end Audiolib.Internal.Codecs.DTS;
