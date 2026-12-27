with Audiolib.Internal.MSB_Bits;
with Interfaces;

package body Audiolib.Internal.Codecs.AC3 is

   package D renames Audiolib.Diagnostics;
   package A renames Audiolib.Internal.AC3;
   use type A.Problem;
   use type A.Location;
   use type Byte;
   use type Byte_Offset;

   procedure Report_Configuration
     (Problem : Internal.AC3.Problem;
      Diags   : in out Diagnostics.Diagnostic_List;
      Status  : out Status_Code) is
   begin
      if Problem in A.Unsupported_Problem then
         D.Add (Diags, D.Ac3_Unsupported, D.Error, A.Image (Problem));
         Status := Unsupported_Feature;
      else
         D.Add (Diags, D.Ac3_Bad_Configuration, D.Error, "the AC-3 configuration is invalid: " & A.Image (Problem));
         Status := (if Problem = A.Truncated then Truncated else Malformed);
      end if;
   end Report_Configuration;

   procedure Report_Frame
     (Problem  : Internal.AC3.Problem;
      Severity : Diagnostics.Severity_Level;
      Diags    : in out Diagnostics.Diagnostic_List;
      Status   : out Status_Code;
      Offset   : Long_Long_Integer := -1) is
   begin
      if Problem in A.Unsupported_Problem then
         D.Add (Diags, D.Ac3_Unsupported, Severity, A.Image (Problem), Offset);
         Status := Unsupported_Feature;
      else
         D.Add (Diags, D.Ac3_Bad_Frame, Severity, "an AC-3 frame is damaged: " & A.Image (Problem), Offset);
         Status :=
           (case Problem is
               when A.Truncated    => Truncated,
               when A.Bad_Checksum => Integrity_Error,
               when others         => Malformed);
      end if;
   end Report_Frame;

   --  The usual channels of a count.
   function Usual (Channels : Positive) return A.Location_Set is
      Result : A.Location_Set := A.Locations_Of ((if Channels = 4 then 6 else Positive'Min (Channels, 7)), False);
   begin
      case Channels is
         when 5      => Result := A.Locations_Of (7, False);
         when 6 | 8  =>
            Result := A.Locations_Of (7, True);
            if Channels = 8 then
               Result (A.Left_Rear) := True;
               Result (A.Right_Rear) := True;
            end if;
         when others => null;
      end case;
      return Result;
   end Usual;

   --  The dac3 payload (clause F.4): fscod, bsid, bsmod, acmod, lfeon, bit_rate_code.
   procedure Parse_AC3_Box (Data : Byte_Array; Info : in out Stream_Info; Problem : out A.Problem) is
      Value : constant Natural :=
        Natural (Data (Data'First)) * 2 ** 16 + Natural (Data (Data'First + 1)) * 2 ** 8
        + Natural (Data (Data'First + 2));
   begin
      if Value / 2 ** 22 = 3 then
         Problem := A.Reserved_Value;
         return;
      elsif Value / 2 ** 17 mod 32 > 8 then
         Problem := A.Other_Version;
         return;
      end if;
      Info.Sample_Rate := (case Value / 2 ** 22 is when 0 => 48_000, when 1 => 44_100, when others => 32_000);
      Info.Layout := A.Layout_Of
        (A.Locations_Of (Value / 2 ** 11 mod 8, Value / 2 ** 10 mod 2 = 1), Dual => Value / 2 ** 11 mod 8 = 0);
      Info.Known := True;
      Problem := A.No_Problem;
   end Parse_AC3_Box;

   --  The dec3 payload (clause F.6), of which the first independent substream counts.
   procedure Parse_EAC3_Box (Data : Byte_Array; Info : in out Stream_Info; Problem : out A.Problem) is
      Reader     : MSB_Bits.Reader;
      Rate       : Natural;
      Version    : Natural;
      Mode       : Natural;
      Dependents : Natural;
      Set        : A.Location_Set;
      Total      : Natural := 0;

      function Get (Count : Positive) return Natural is
         Value : Interfaces.Unsigned_32;
      begin
         MSB_Bits.Read (Reader, Data, Count, Value);
         return Natural (Value);
      end Get;
   begin
      MSB_Bits.Start (Reader, Data, Data'First);
      Version := Get (16);   --  the data rate and the number of independent substreams
      Rate := Get (2);
      Version := Get (5);
      Mode := Get (5);       --  reserved, asvc and bsmod
      Mode := Get (3);
      Set := A.Locations_Of (Mode, Get (1) = 1);
      Dependents := Get (3);
      Dependents := Get (4);
      if Dependents > 0 then
         for K in reverse 0 .. 8 loop
            if Get (1) = 1 then
               case K is
                  when 0      => Set (A.Left_Centre) := True;
                                 Set (A.Right_Centre) := True;
                  when 1      => Set (A.Left_Rear) := True;
                                 Set (A.Right_Rear) := True;
                  when 2      => Set (A.Centre_Surround) := True;
                  when 3      => Set (A.Top_Surround) := True;
                  when 4      => Set (A.Left_Direct) := True;
                                 Set (A.Right_Direct) := True;
                  when 5      => Set (A.Left_Wide) := True;
                                 Set (A.Right_Wide) := True;
                  when 6      => Set (A.Left_Height) := True;
                                 Set (A.Right_Height) := True;
                  when 7      => Set (A.Centre_Height) := True;
                  when others => Set (A.Second_LFE) := True;
               end case;
            end if;
         end loop;
      end if;
      for L in A.Location loop
         Total := Total + Boolean'Pos (Set (L));
      end loop;
      if MSB_Bits.Overrun (Reader) then
         Problem := A.Truncated;
      elsif Rate = 3 then
         Problem := A.Reduced_Rate;
      elsif Version > 16 or else Version in 9 .. 10 then
         Problem := A.Other_Version;
      elsif Total > A.Max_Channels then
         Problem := A.Bad_Channel_Map;
      else
         Info.Sample_Rate := (case Rate is when 0 => 48_000, when 1 => 44_100, when others => 32_000);
         Info.Layout := A.Layout_Of (Set, Dual => Mode = 0 and then Dependents = 0);
         Info.Known := True;
         Problem := A.No_Problem;
      end if;
   end Parse_EAC3_Box;

   procedure Parse_Setup
     (Codec       : Codec_Id;
      Data        : Byte_Array;
      Sample_Rate : Natural;
      Channels    : Natural;
      Info        : out Stream_Info;
      Diags       : in out Diagnostics.Diagnostic_List;
      Status      : out Status_Code)
   is
      Problem : A.Problem;
      Header  : A.Frame_Header;
      Last    : Byte_Offset;
   begin
      Info := (others => <>);
      if Data'Length = 0 then
         if Sample_Rate not in 32_000 | 44_100 | 48_000 or else Channels not in 1 .. 6 | 8 then
            D.Add (Diags, D.Config_Bad_Private, D.Error,
                   "AC-3 without a configuration needs a rate of 32, 44.1 or 48 kHz and 1 to 6 or 8 channels");
            Status := Invalid_Argument;
            return;
         end if;
         Info.Sample_Rate := Sample_Rate;
         Info.Layout := A.Layout_Of (Usual (Channels));
         Status := Ok;
         return;
      elsif Data'Length >= A.Header_Bytes and then Data (Data'First) = 16#0B# and then Data (Data'First + 1) = 16#77#
      then
         A.Describe_Unit (Data, Data'First, Header, Info.Layout, Last, Problem);
         Info.Sample_Rate := A.Sample_Rate (Header);
         Info.Known := True;
      elsif Data'Length < (if Codec = Audiolib.AC3 then 3 else 5) then
         Problem := A.Truncated;
      elsif Codec = Audiolib.AC3 then
         Parse_AC3_Box (Data, Info, Problem);
      else
         Parse_EAC3_Box (Data, Info, Problem);
      end if;
      if Problem /= A.No_Problem then
         Report_Configuration (Problem, Diags, Status);
         return;
      end if;
      if (Channels /= 0 and then Channels /= Info.Layout.Count)
        or else (Sample_Rate /= 0 and then Sample_Rate /= Info.Sample_Rate)
      then
         D.Add (Diags, D.Config_Mismatch, D.Warning,
                "the AC-3 configuration disagrees with the container; the AC-3 configuration is used");
      end if;
      Status := Ok;
   end Parse_Setup;

   procedure Prepare
     (Core   : in out Internal.AC3.Decoder;
      Codec  : Codec_Id;
      Stream : Stream_Info;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      Info := (others => <>);
      Info.Codec := Codec;
      Status := Over_Limit;
      if Stream.Layout.Count > Bounds.Max_Channels then
         D.Add (Diags, D.Generic_Limit, D.Error, "the AC-3 stream has more channels than Max_Channels");
         return;
      elsif Stream.Sample_Rate > Bounds.Max_Sample_Rate then
         D.Add (Diags, D.Generic_Limit, D.Error, "the AC-3 sample rate exceeds Max_Sample_Rate");
         return;
      elsif A.Max_Blocks * A.Block_Length > Bounds.Max_Block_Frames then
         D.Add (Diags, D.Generic_Limit, D.Error, "an AC-3 frame exceeds Max_Block_Frames");
         return;
      elsif A.Memory > Bounds.Max_Decoder_Memory then
         D.Add (Diags, D.Generic_Limit, D.Error, "the AC-3 decoder exceeds Max_Decoder_Memory");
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
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the AC-3 decoder");
         Status := Out_Of_Memory;
   end Prepare;

   procedure Route
     (Stream, Unit : Internal.AC3.Channel_Layout; Routes : out Routing; Fits : out Boolean)
   is
      Found : Natural := 0;
   begin
      Routes := [others => 0];
      for C in 1 .. Stream.Count loop
         for K in 1 .. Unit.Count loop
            if Unit.Locations (K) = Stream.Locations (C) then
               Routes (C) := K;
               Found := Found + 1;
            end if;
         end loop;
      end loop;
      Fits := Found = Unit.Count;
   end Route;

   overriding procedure Configure
     (Item   : in out AC3_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      Info := (others => <>);
      Info.Codec := Config.Codec;
      Parse_Setup (Config.Codec, Config.Data, Config.Sample_Rate, Config.Channels, Item.Stream, Diags, Status);
      if Status = Ok then
         Prepare (Item.Core, Config.Codec, Item.Stream, Bounds, Info, Diags, Status);
      end if;
      Item.Max_Packet := Bounds.Max_Packet_Bytes;
      Item.Max_Frames := Bounds.Max_Block_Frames;
   end Configure;

   overriding procedure Decode
     (Item   : in out AC3_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Problem : A.Problem;
      Header  : A.Frame_Header;
      Next    : Byte_Offset;
      From    : Byte_Offset := Packet'First;
      Frames  : Natural := 0;
      Done    : Natural := 0;
      Routes  : Routing;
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

      --  The frames of all units. Bytes after the last unit that are no frame are ignored.
      loop
         A.Parse_Header (Packet, From, Header, Problem);
         exit when Problem /= A.No_Problem;
         if A.Starts_Unit (Header) then
            Frames := Frames + Header.Blocks * A.Block_Length;
         end if;
         From := From + Byte_Offset (Header.Frame_Bytes);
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
         Item.Core.Decode_Unit (Packet, From, Next, Problem);
         if Problem = A.No_Problem then
            Route (Item.Stream.Layout, Item.Core.Layout, Routes, Fits);
            if not Fits and then not Item.Stream.Known and then Item.Core.Layout.Count = Item.Stream.Layout.Count then
               --  The channels were guessed from their number; their order is that of the stream.
               Item.Stream.Layout := Item.Core.Layout;
               D.Add (Diags, D.Config_Mismatch, D.Warning,
                      "the channels are not the usual ones of their number, so the positions described are wrong");
               Route (Item.Stream.Layout, Item.Core.Layout, Routes, Fits);
            end if;
            if not Fits or else Item.Core.Sample_Rate /= Item.Stream.Sample_Rate then
               Problem := A.Layout_Change;
            end if;
         end if;
         if Problem /= A.No_Problem then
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
         From := Next;
         exit when Done = Frames;
      end loop;
      Into.Set_Frames (Done);
      Status := Ok;
   end Decode;

   overriding procedure Reset (Item : in out AC3_Decoder) is
   begin
      Item.Core.Reset;
   end Reset;

end Audiolib.Internal.Codecs.AC3;
