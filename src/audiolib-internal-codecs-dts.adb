with Audiolib.Internal.Codecs.AC3;

package body Audiolib.Internal.Codecs.DTS is

   package D renames Audiolib.Diagnostics;
   package T renames Audiolib.Internal.DTS;
   use type T.Problem;
   use type Byte;
   use type Byte_Offset;

   procedure Report_Configuration
     (Problem : Internal.DTS.Problem;
      Diags   : in out Diagnostics.Diagnostic_List;
      Status  : out Status_Code) is
   begin
      if Problem in T.Unsupported_Problem then
         D.Add (Diags, D.Dts_Unsupported, D.Error, T.Image (Problem));
         Status := Unsupported_Feature;
      else
         D.Add (Diags, D.Dts_Bad_Configuration, D.Error, "the first DTS frame is invalid: " & T.Image (Problem));
         Status := (if Problem = T.Truncated then Truncated else Malformed);
      end if;
   end Report_Configuration;

   procedure Report_Frame
     (Problem  : Internal.DTS.Problem;
      Severity : Diagnostics.Severity_Level;
      Diags    : in out Diagnostics.Diagnostic_List;
      Status   : out Status_Code;
      Offset   : Long_Long_Integer := -1) is
   begin
      if Problem in T.Unsupported_Problem then
         D.Add (Diags, D.Dts_Unsupported, Severity, T.Image (Problem), Offset);
         Status := Unsupported_Feature;
      else
         D.Add (Diags, D.Dts_Bad_Frame, Severity, "a DTS frame is damaged: " & T.Image (Problem), Offset);
         Status := (if Problem = T.Truncated then Truncated else Malformed);
      end if;
   end Report_Frame;

   --  The header of the usual frame with this many channels. Streams of seven and eight have a core of 5.1.
   function Usual (Channels : Positive) return T.Frame_Header is
     (Mode          => (case Channels is when 1 => 0, when 2 => 2, when 3 => 5, when 4 => 8, when others => 9),
      Low_Frequency => (if Channels >= 6 then 2 else 0),
      others        => <>);

   procedure Parse_Setup
     (Data        : Byte_Array;
      Sample_Rate : Natural;
      Channels    : Natural;
      Info        : out Stream_Info;
      Diags       : in out Diagnostics.Diagnostic_List;
      Status      : out Status_Code)
   is
      Problem : T.Problem := T.No_Core;
      Header  : T.Frame_Header;

      --  A container may state the rate of the whole DTS-HD stream; its core has a half or a quarter of it.
      Core_Rate : constant Natural :=
        (case Sample_Rate is
            when 64_000 | 128_000 => 32_000,
            when 88_200 | 176_400 => 44_100,
            when 96_000 | 192_000 => 48_000,
            when others => Sample_Rate);
   begin
      Info := (others => <>);
      if Data'Length > 0 then
         T.Parse_Header (Data, Data'First, Header, Problem);
      end if;
      if Problem = T.No_Problem then
         Info.Sample_Rate := Header.Sample_Rate;
         Info.Layout := T.Layout_Of (Header);
         Info.Known := True;
         if (Channels /= 0 and then Channels /= Info.Layout.Count)
           or else (Sample_Rate /= 0 and then Sample_Rate /= Info.Sample_Rate)
         then
            D.Add (Diags, D.Config_Mismatch, D.Warning,
                   "the container describes more than the DTS core, or something else; the core is decoded");
         end if;
      elsif Problem in T.Unsupported_Problem
        or else (Data'Length >= 4 and then Data (Data'First) in 16#7F# | 16#FE# | 16#1F# | 16#FF#
                 and then Problem /= T.No_Core)
      then
         Report_Configuration (Problem, Diags, Status);
         return;
      elsif Core_Rate not in 8_000 | 11_025 | 12_000 | 16_000 | 22_050 | 24_000 | 32_000 | 44_100 | 48_000
        or else Channels not in 1 .. 8
      then
         D.Add (Diags, D.Config_Bad_Private, D.Error,
                "DTS without its first frame needs a rate that it can have and 1 to 8 channels");
         Status := Invalid_Argument;
         return;
      else
         Info.Sample_Rate := Core_Rate;
         Info.Layout := T.Layout_Of (Usual (Channels));
      end if;
      Status := Ok;
   end Parse_Setup;

   procedure Prepare
     (Core   : in out Internal.DTS.Decoder;
      Stream : Stream_Info;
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
      elsif T.Memory > Bounds.Max_Decoder_Memory then
         D.Add (Diags, D.Generic_Limit, D.Error, "the DTS decoder exceeds Max_Decoder_Memory");
         return;
      end if;
      Core.Prepare;
      Info.Sample_Rate := Stream.Sample_Rate;
      Info.Channels := Stream.Layout.Count;
      for C in 1 .. Stream.Layout.Count loop
         Info.Positions (C) := Stream.Layout.Positions (C);
      end loop;
      Info.Kind := Descriptions.Float_Samples;
      Info.Bits_Per_Sample := 0;
      Status := Ok;
   exception
      when Storage_Error =>
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the DTS decoder");
         Status := Out_Of_Memory;
   end Prepare;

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
      Parse_Setup (Config.Data, Config.Sample_Rate, Config.Channels, Item.Stream, Diags, Status);
      if Status = Ok then
         Prepare (Item.Core, Item.Stream, Bounds, Info, Diags, Status);
      end if;
      Item.Max_Packet := Bounds.Max_Packet_Bytes;
      Item.Max_Frames := Bounds.Max_Block_Frames;
   end Configure;

   --  The byte after the frame at From and its extension substreams, or after the data when these are cut off.
   function After_Frame (Packet : Byte_Array; From : Byte_Offset; Header : T.Frame_Header) return Byte_Offset is
      Place : Byte_Offset := From + Byte_Offset (Header.Stored_Bytes);
      Bytes : Natural;
      Known : Boolean;
   begin
      while Place <= Packet'Last loop
         T.Measure_Extension (Packet, Place, Bytes, Known);
         exit when Bytes = 0;
         Place := Place + Byte_Offset (Bytes);
      end loop;
      return Byte_Offset'Min (Place, Packet'Last + 1);
   end After_Frame;

   overriding procedure Decode
     (Item   : in out DTS_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Problem : T.Problem;
      Header  : T.Frame_Header;
      From    : Byte_Offset := Packet'First;
      Frames  : Natural := 0;
      Done    : Natural := 0;
      Routes  : Codecs.AC3.Routing;
      Fits    : Boolean;
   begin
      Into.Clear;
      if not Item.Core.Initialized then
         Status := Invalid_State;
         return;
      elsif Packet'Length > Item.Max_Packet then
         D.Add (Diags, D.Generic_Limit, D.Error, "the packet exceeds Max_Packet_Bytes");
         Status := Over_Limit;
         return;
      end if;

      --  The length of all frames. Bytes after the last one that are no frame are ignored.
      loop
         T.Parse_Header (Packet, From, Header, Problem);
         exit when Problem /= T.No_Problem;
         Frames := Frames + Header.Blocks * T.Block_Length;
         From := After_Frame (Packet, From, Header);
      end loop;
      if From = Packet'First then
         Report_Frame (Problem, D.Warning, Diags, Status);
         Item.Core.Reset;
         return;
      elsif Frames > Item.Max_Frames then
         D.Add (Diags, D.Generic_Limit, D.Error, "the packet exceeds Max_Block_Frames");
         Status := Over_Limit;
         return;
      end if;

      From := Packet'First;
      loop
         Item.Core.Decode_Frame (Packet, From, Header, Problem);
         if Problem = T.No_Problem then
            Codecs.AC3.Route (Item.Stream.Layout, Item.Core.Layout, Routes, Fits);
            if not Fits and then not Item.Stream.Known and then Item.Core.Layout.Count = Item.Stream.Layout.Count then
               --  The channels were guessed from their number; their order is that of the stream.
               Item.Stream.Layout := Item.Core.Layout;
               D.Add (Diags, D.Config_Mismatch, D.Warning,
                      "the channels are not the usual ones of their number, so the positions described are wrong");
               Codecs.AC3.Route (Item.Stream.Layout, Item.Core.Layout, Routes, Fits);
            end if;
            if not Fits or else Header.Sample_Rate /= Item.Stream.Sample_Rate then
               Problem := T.Layout_Change;
            end if;
         end if;
         if Problem /= T.No_Problem then
            Into.Clear;
            Item.Core.Reset;
            Report_Frame (Problem, D.Warning, Diags, Status);
            return;
         end if;
         Item.Stream.Known := True;
         if Done = 0 then
            Into.Prepare (Item.Stream.Layout.Count, Frames, Descriptions.Float_Samples, 0, Status);
            if Status /= Ok then
               D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the output buffer");
               return;
            end if;
         end if;
         declare
            Plane : Buffers.Float_Samples (0 .. Item.Core.Frames - 1);
         begin
            for C in 1 .. Item.Stream.Layout.Count loop
               for K in Plane'Range loop
                  Plane (K) := (if Routes (C) = 0 then 0.0 else Item.Core.Sample (Routes (C), K));
               end loop;
               Into.Put (C, Done, Plane);
            end loop;
            Done := Done + Plane'Length;
         end;
         exit when Done = Frames;
         From := After_Frame (Packet, From, Header);
      end loop;
      Into.Set_Frames (Done);
      Status := Ok;
   end Decode;

   overriding procedure Reset (Item : in out DTS_Decoder) is
   begin
      Item.Core.Reset;
   end Reset;

end Audiolib.Internal.Codecs.DTS;
