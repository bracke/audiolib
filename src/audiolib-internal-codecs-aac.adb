package body Audiolib.Internal.Codecs.AAC is

   use type Byte_Offset;

   package D renames Audiolib.Diagnostics;
   package A renames Audiolib.Internal.AAC;
   use type A.Presence;
   use type A.Problem;

   procedure Report_Configuration
     (Problem : Internal.AAC.Problem;
      Diags   : in out Diagnostics.Diagnostic_List;
      Status  : out Status_Code) is
   begin
      if Problem in A.Unsupported_Problem then
         D.Add (Diags, D.Aac_Unsupported, D.Error, A.Image (Problem));
         Status := Unsupported_Feature;
      else
         D.Add (Diags, D.Aac_Bad_Configuration, D.Error, "the AAC configuration is invalid: " & A.Image (Problem));
         Status := Malformed;
      end if;
   end Report_Configuration;

   procedure Report_Block
     (Problem  : Internal.AAC.Problem;
      Severity : Diagnostics.Severity_Level;
      Diags    : in out Diagnostics.Diagnostic_List;
      Status   : out Status_Code;
      Offset   : Long_Long_Integer := -1) is
   begin
      if Problem in A.Unsupported_Problem then
         D.Add (Diags, D.Aac_Unsupported, Severity, A.Image (Problem), Offset);
         Status := Unsupported_Feature;
      else
         D.Add (Diags, D.Aac_Bad_Block, Severity, "an AAC block is damaged: " & A.Image (Problem), Offset);
         Status := (if Problem = A.Truncated then Truncated else Malformed);
      end if;
   end Report_Block;

   procedure Report_Band_Replication (Diags : in out Diagnostics.Diagnostic_List) is
   begin
      D.Add (Diags, D.Aac_Band_Replication, D.Warning,
             "band replication begins in a stream that did not announce it: the upper frequencies are left out");
   end Report_Band_Replication;

   function Plain_Setup (Profile : Internal.AAC.Profile_Kind; Sample_Rate : Positive; Channel_Configuration : Positive)
                         return Byte_Array is
      --  The object type (5 bits), rate index 15 (4), the rate (24), the channel configuration (4), three zero flags.
      Rate : constant Natural := Sample_Rate;
   begin
      return
        [(case Profile is
             when Internal.AAC.Main           => 16#0F#,
             when Internal.AAC.Low_Complexity => 16#17#,
             when Internal.AAC.Scalable_Rate  => 16#1F#,
             when Internal.AAC.Long_Term      => 16#27#),
         Byte (128 + Rate / 2 ** 17),
         Byte (Rate / 2 ** 9 mod 256),
         Byte (Rate / 2 mod 256),
         Byte ((if Rate mod 2 = 1 then 128 else 0) + Channel_Configuration * 8)];
   end Plain_Setup;

   procedure Check
     (Config : Internal.AAC.Configuration;
      Bounds : Limits.Limits;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      Status := Over_Limit;
      if A.Output_Channels (Config) > Bounds.Max_Channels then
         D.Add (Diags, D.Generic_Limit, D.Error, "the AAC stream has more channels than Max_Channels");
         return;
      elsif A.Output_Rate (Config) > Bounds.Max_Sample_Rate then
         D.Add (Diags, D.Generic_Limit, D.Error, "the AAC sample rate exceeds Max_Sample_Rate");
         return;
      elsif A.Output_Length (Config) > Bounds.Max_Block_Frames then
         D.Add (Diags, D.Generic_Limit, D.Error, "an AAC block exceeds Max_Block_Frames");
         return;
      elsif A.Memory (Config) > Bounds.Max_Decoder_Memory then
         D.Add (Diags, D.Generic_Limit, D.Error, "the AAC decoder exceeds Max_Decoder_Memory");
         return;
      end if;
      Status := Ok;
   end Check;

   procedure Prepare
     (Core   : in out Internal.AAC.Decoder;
      Config : Internal.AAC.Configuration;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      Info := (others => <>);
      Info.Codec := Audiolib.AAC;
      Check (Config, Bounds, Diags, Status);
      if Status /= Ok then
         return;
      end if;
      Core.Initialize_For (Config);
      Info.Sample_Rate := A.Output_Rate (Config);
      Info.Channels := A.Output_Channels (Config);
      Info.Positions := A.Output_Positions (Config);
      Info.Kind := Descriptions.Float_Samples;
      Info.Bits_Per_Sample := 0;
      Status := Ok;
   exception
      when Storage_Error =>
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the AAC decoder");
         Status := Out_Of_Memory;
   end Prepare;

   overriding procedure Configure
     (Item   : in out AAC_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Parsed  : A.Configuration;
      Problem : A.Problem;
   begin
      Info := (others => <>);
      Info.Codec := Audiolib.AAC;
      A.Parse_Configuration (Config.Data, Parsed, Problem);
      if Problem /= A.No_Problem then
         Report_Configuration (Problem, Diags, Status);
         return;
      end if;
      A.Adopt_Rate (Parsed, Config.Sample_Rate);
      if A.Widened (Parsed) and then Config.Channels = 1 and then Parsed.Parametric_Stereo = A.Unknown then
         --  Examine found that there is no parametric stereo, or the container states so.
         Parsed.Parametric_Stereo := A.Absent;
      end if;
      Prepare (Item.Core, Parsed, Bounds, Info, Diags, Status);
      if Status /= Ok then
         return;
      end if;
      Item.Config := Parsed;
      Item.Bounds := Bounds;
      Item.Told := False;
      if Config.Channels not in 0 | Parsed.Channels | A.Output_Channels (Parsed)
        or else Config.Sample_Rate not in 0 | Parsed.Sample_Rate | A.Output_Rate (Parsed)
      then
         D.Add (Diags, D.Config_Mismatch, D.Warning,
                "the AAC configuration disagrees with the container; the AAC configuration is used");
      end if;
   end Configure;

   overriding procedure Decode
     (Item   : in out AAC_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Problem : A.Problem;
      Next    : Byte_Offset;
      Plane   : Buffers.Float_Samples (0 .. A.Max_Output_Length - 1);
      Length  : Positive;
   begin
      Into.Clear;
      if not Item.Core.Initialized then
         Status := Invalid_State;
         return;
      elsif Packet'Length > Item.Bounds.Max_Packet_Bytes then
         D.Add (Diags, D.Generic_Limit, D.Error, "the packet exceeds Max_Packet_Bytes");
         Status := Over_Limit;
         return;
      elsif Packet'Length = 0 then
         Report_Block (A.Truncated, D.Warning, Diags, Status);
         return;
      end if;
      Item.Core.Decode_Block (Packet, Packet'First, Next, Problem);
      if Problem /= A.No_Problem then
         Report_Block (Problem, D.Warning, Diags, Status);
         return;
      end if;
      if Item.Core.Band_Replication_Seen and then not Item.Told then
         Item.Told := True;
         Report_Band_Replication (Diags);
      end if;
      Length := Item.Core.Block_Length;
      Into.Prepare (A.Output_Channels (Item.Config), Length, Descriptions.Float_Samples, 0, Status);
      if Status /= Ok then
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the output buffer");
         return;
      end if;
      for C in 1 .. A.Output_Channels (Item.Config) loop
         for K in 0 .. Length - 1 loop
            Plane (K) := Item.Core.Sample (C, K);
         end loop;
         Into.Put (C, 0, Plane (0 .. Length - 1));
      end loop;
      Into.Set_Frames (Length);
   end Decode;

   function Block_Length (Item : AAC_Decoder) return Positive is (A.Output_Length (Item.Config));

   function ADTS_Block_Length (Item : AAC_Decoder; Header : Internal.AAC.ADTS_Header) return Positive is
      Stream  : A.Configuration;
      Problem : A.Problem;
   begin
      if Item.Config.Band_Replication = A.Unknown then
         A.Configuration_Of (Header, Stream, Problem);
         if Problem = A.No_Problem and then 2 * Stream.Sample_Rate = Item.Config.Sample_Rate then
            return 2 * A.Frame_Length;
         end if;
      end if;
      return A.Output_Length (Item.Config);
   end ADTS_Block_Length;

   procedure Decode_ADTS
     (Item   : in out AAC_Decoder;
      Frame  : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Header  : A.ADTS_Header;
      Valid   : Boolean;
      Stream  : A.Configuration;
      Problem : A.Problem;
      From    : Byte_Offset;
      Next    : Byte_Offset;
      Plane   : Buffers.Float_Samples (0 .. A.Max_Output_Length - 1);
      Length  : Positive;
   begin
      Into.Clear;
      A.Parse_ADTS (Frame, Frame'First, Header, Valid);
      if not Valid or else Frame'Length /= Header.Frame_Bytes then
         Report_Block (A.Truncated, D.Warning, Diags, Status);
         return;
      end if;
      A.Configuration_Of (Header, Stream, Problem);
      if Problem /= A.No_Problem then
         Report_Configuration (Problem, Diags, Status);
         return;
      elsif Item.Config.Band_Replication = A.Unknown and then 2 * Stream.Sample_Rate = Item.Config.Sample_Rate
        and then Stream.Layout_Known
      then
         --  The configuration was made from a container's rate, which is that of band replication.
         A.Adopt_Rate (Stream, Item.Config.Sample_Rate);
         if Stream.Channels = 1 and then Item.Config.Channels = 1 then
            Stream.Parametric_Stereo := A.Absent;
         end if;
         if A.Output_Channels (Stream) = Item.Config.Channels then
            declare
               Info : Descriptions.Description;
            begin
               Prepare (Item.Core, Stream, Item.Bounds, Info, Diags, Status);
               if Status /= Ok then
                  return;
               end if;
               Item.Config := Stream;
            end;
         end if;
      end if;
      if Stream.Sample_Rate /= Item.Config.Sample_Rate
        or else (Stream.Layout_Known and then Stream.Channels /= Item.Config.Channels)
      then
         D.Add (Diags, D.Aac_Unsupported, D.Error, "an ADTS frame has another rate or other channels than its stream");
         Status := Unsupported_Feature;
         return;
      end if;
      Length := Item.Core.Block_Length;
      Into.Prepare (A.Output_Channels (Item.Config), Header.Blocks * Length, Descriptions.Float_Samples, 0, Status);
      if Status /= Ok then
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the output buffer");
         return;
      end if;
      From := Frame'First + Byte_Offset (Header.Header_Bytes);
      for Block in 0 .. Header.Blocks - 1 loop
         Problem := A.Truncated;
         if From <= Frame'Last then
            Item.Core.Decode_Block (Frame, From, Next, Problem);
         end if;
         if Problem /= A.No_Problem then
            Into.Clear;
            Report_Block (Problem, D.Warning, Diags, Status);
            return;
         end if;
         --  In a protected frame of several blocks, a checksum follows each.
         From := Next + (if Header.Protected_Frame and then Header.Blocks > 1 then 2 else 0);
         for C in 1 .. A.Output_Channels (Item.Config) loop
            for K in 0 .. Length - 1 loop
               Plane (K) := Item.Core.Sample (C, K);
            end loop;
            Into.Put (C, Block * Length, Plane (0 .. Length - 1));
         end loop;
      end loop;
      if Item.Core.Band_Replication_Seen and then not Item.Told then
         Item.Told := True;
         Report_Band_Replication (Diags);
      end if;
      Into.Set_Frames (Header.Blocks * Length);
      Status := Ok;
   end Decode_ADTS;

   overriding procedure Reset (Item : in out AAC_Decoder) is
   begin
      Item.Core.Reset;
   end Reset;

end Audiolib.Internal.Codecs.AAC;
