with Audiolib.Internal.Optional_Formats;

package body Audiolib.Internal.Codecs.MLP is

   package D renames Audiolib.Diagnostics;
   package M renames Audiolib.Internal.MLP;
   use type M.Failure;
   use type Byte_Offset;
   use type Descriptions.Position_Array;

   function Status_Of (Problem : M.Failure) return Status_Code is
     (case Problem is
         when M.Nothing | M.Waiting => Ok,
         when M.Cut_Off             => Truncated,
         when M.Damaged             => Malformed,
         when M.Unsupported         => Unsupported_Feature);

   procedure Report_Configuration
     (Problem : Internal.MLP.Failure; Diags : in out Diagnostics.Diagnostic_List; Status : out Status_Code) is
   begin
      if Problem = M.Unsupported then
         D.Add (Diags, D.Mlp_Unsupported, D.Error,
                "the MLP or TrueHD stream has a rate, a kind of samples or channels that are not supported");
      else
         D.Add (Diags, D.Mlp_Bad_Configuration, D.Error, "the first major sync of the MLP or TrueHD stream is invalid");
      end if;
      Status := (if Problem = M.Waiting then Malformed else Status_Of (Problem));
   end Report_Configuration;

   procedure Report_Unit
     (Problem : Internal.MLP.Failure;
      Text    : String;
      Diags   : in out Diagnostics.Diagnostic_List;
      Status  : out Status_Code;
      Offset  : Long_Long_Integer := -1) is
   begin
      if Problem = M.Unsupported then
         D.Add (Diags, D.Mlp_Unsupported, D.Warning, Text, Offset);
      else
         D.Add (Diags, D.Mlp_Bad_Unit, D.Warning, "an MLP or TrueHD unit is damaged: " & Text, Offset);
      end if;
      Status := Status_Of (Problem);
   end Report_Unit;

   procedure Report_Check (Diags : in out Diagnostics.Diagnostic_List; Offset : Long_Long_Integer := -1) is
   begin
      D.Add (Diags, D.Mlp_Check_Failed, D.Warning,
             "the sound before this unit differs from what the encoder's checksum says", Offset);
   end Report_Check;

   function Same_Output (Left, Right : Stream_Info) return Boolean is
     (Left.Sample_Rate = Right.Sample_Rate and then Left.Bits = Right.Bits and then Left.Channels = Right.Channels
      and then Left.Unit_Frames = Right.Unit_Frames);

   --  The usual loudspeakers of this many channels.
   function Usual (Channels : Positive) return Descriptions.Position_Array is
      use Descriptions;
   begin
      return
        (case Channels is
            when 1      => [Mono, others => Unassigned],
            when 2      => [Front_Left, Front_Right, others => Unassigned],
            when 3      => [Front_Left, Front_Right, Front_Center, others => Unassigned],
            when 4      => [Front_Left, Front_Right, Side_Left, Side_Right, others => Unassigned],
            when 5      => [Front_Left, Front_Right, Front_Center, Side_Left, Side_Right, others => Unassigned],
            when 6      => [Front_Left, Front_Right, Front_Center, Low_Frequency, Side_Left, Side_Right,
                            others => Unassigned],
            when 7      => [Front_Left, Front_Right, Front_Center, Low_Frequency, Back_Center, Side_Left, Side_Right,
                            others => Unassigned],
            when others => [Front_Left, Front_Right, Front_Center, Low_Frequency, Back_Left, Back_Right, Side_Left,
                            Side_Right, others => Unassigned]);
   end Usual;

   procedure Parse_Setup
     (Data        : Byte_Array;
      TrueHD      : Boolean;
      Sample_Rate : Natural;
      Channels    : Natural;
      Bits        : Natural;
      Compare     : Boolean;
      Info        : out Stream_Info;
      Diags       : in out Diagnostics.Diagnostic_List;
      Status      : out Status_Code)
   is
      Problem : M.Failure;
      Bytes   : Natural;
      Length  : Natural;
      Major   : Boolean := False;
   begin
      Info := (others => <>);
      Status := Ok;
      if Data'Length > 0 then
         M.Measure (Data, Data'First, Length, Major);
      end if;
      if Major then
         M.Read_Sync (Data, Data'First, Info, Bytes, Problem);
         if Problem /= M.Nothing then
            Report_Configuration (Problem, Diags, Status);
         elsif Compare
           and then ((Channels /= 0 and then Channels /= Info.Channels)
                     or else (Sample_Rate /= 0 and then Sample_Rate /= Info.Sample_Rate))
         then
            D.Add (Diags, D.Config_Mismatch, D.Warning,
                   "the container describes the channels or the rate of the stream differently");
         end if;
      elsif Sample_Rate not in 44_100 | 48_000 | 88_200 | 96_000 | 176_400 | 192_000
        or else Channels not in 1 .. M.Max_Channels
      then
         D.Add (Diags, D.Config_Bad_Private, D.Error,
                "MLP and TrueHD without their first unit need a rate that they can have and 1 to 8 channels");
         Status := Invalid_Argument;
      else
         Info.TrueHD := TrueHD;
         Info.Sample_Rate := Sample_Rate;
         Info.Bits := (if TrueHD or else Bits not in 16 | 20 then 24 else Bits);
         Info.Channels := Channels;
         Info.Positions := Usual (Channels);
         Info.Unit_Frames := (if Sample_Rate <= 48_000 then 40 elsif Sample_Rate <= 96_000 then 80 else 160);
      end if;
   end Parse_Setup;

   procedure Describe
     (Stream : Stream_Info;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      Info := (others => <>);
      Info.Codec := (if Stream.TrueHD then TrueHD else Audiolib.MLP);
      if Optional_Formats.Left_Out (Info.Codec) then
         Optional_Formats.Refuse (Info.Codec, Diags, Status);
         return;
      end if;
      Status := Over_Limit;
      if Stream.Channels > Bounds.Max_Channels then
         D.Add (Diags, D.Generic_Limit, D.Error, "the stream has more channels than Max_Channels");
         return;
      elsif Stream.Sample_Rate > Bounds.Max_Sample_Rate then
         D.Add (Diags, D.Generic_Limit, D.Error, "the sample rate exceeds Max_Sample_Rate");
         return;
      elsif M.Decoder'Size / 8 > Bounds.Max_Decoder_Memory then
         D.Add (Diags, D.Generic_Limit, D.Error, "the MLP and TrueHD decoder exceeds Max_Decoder_Memory");
         return;
      end if;
      Info.Sample_Rate := Stream.Sample_Rate;
      Info.Channels := Stream.Channels;
      Info.Positions := Stream.Positions;
      Info.Kind := Descriptions.Integer_Samples;
      Info.Bits_Per_Sample := Stream.Bits;
      Status := Ok;
   end Describe;

   overriding procedure Configure
     (Item   : in out MLP_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      Info := (others => <>);
      Info.Codec := Config.Codec;
      Parse_Setup
        (Config.Data, Config.Codec = TrueHD, Config.Sample_Rate, Config.Channels, Config.Layout.Valid_Bits, False,
         Item.Stream, Diags, Status);
      if Status = Ok then
         Describe (Item.Stream, Bounds, Info, Diags, Status);
      end if;
      Item.Guessed := Item.Stream.Substreams = 0;
      Item.Assumed := Item.Guessed and then Item.Stream.Bits = 24;
      Item.Units.Reset;
      Item.Max_Packet := Bounds.Max_Packet_Bytes;
      Item.Max_Frames := Bounds.Max_Block_Frames;
      Item.Ready := Status = Ok;
   end Configure;

   overriding procedure Decode
     (Item   : in out MLP_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      From    : Byte_Offset := Packet'First;
      Length  : Natural;
      Major   : Boolean;
      Units   : Natural := 0;
      Done    : Natural := 0;
      Problem : M.Failure;

      --  Whether the decoder can give a stream as it was described.
      function Fits (Info : Stream_Info) return Boolean is
        (Same_Output (Info, Item.Stream)
         or else (Item.Assumed and then Info.Bits in 16 | 20
                  and then Same_Output ((Info with delta Bits => Item.Stream.Bits), Item.Stream)));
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

      --  Count the units. Bytes after the last one that are none are ignored.
      while From <= Packet'Last loop
         M.Measure (Packet, From, Length, Major);
         exit when Length = 0 or else Byte_Offset (Length) > Packet'Last - From + 1;
         Units := Units + 1;
         From := From + Byte_Offset (Length);
      end loop;
      if Units = 0 then
         Report_Unit
           ((if Length = 0 and then Packet'Length >= M.Header_Bytes then M.Damaged else M.Cut_Off),
            "the packet has no whole unit", Diags, Status);
         Item.Units.Reset;
         return;
      elsif Units * Item.Stream.Unit_Frames > Item.Max_Frames then
         D.Add (Diags, D.Generic_Limit, D.Error, "the packet exceeds Max_Block_Frames");
         Status := Over_Limit;
         return;
      end if;
      Into.Prepare
        (Item.Stream.Channels, Units * Item.Stream.Unit_Frames, Descriptions.Integer_Samples, Item.Stream.Bits, Status);
      if Status /= Ok then
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the output buffer");
         return;
      end if;

      From := Packet'First;
      for K in 1 .. Units loop
         M.Measure (Packet, From, Length, Major);
         Item.Units.Decode (Packet (From .. From + Byte_Offset (Length) - 1), Problem);
         if Problem = M.Nothing and then not Fits (Item.Units.Info) then
            Problem := M.Unsupported;
            Report_Unit (Problem, "the rate, the bits or the channels differ from those described", Diags, Status);
         elsif Problem not in M.Nothing | M.Waiting then
            Report_Unit (Problem, Item.Units.Reason, Diags, Status);
         end if;
         if Problem not in M.Nothing | M.Waiting then
            Into.Clear;
            Item.Units.Reset;
            return;
         elsif Item.Units.Check_Failed then
            Report_Check (Diags);
         end if;
         if Problem = M.Nothing and then Item.Guessed then
            Item.Guessed := False;
            if Item.Units.Info.Positions /= Item.Stream.Positions then
               D.Add (Diags, D.Config_Mismatch, D.Warning,
                      "the channels are not the usual ones of their number, so the positions described are wrong");
            end if;
         end if;
         declare
            --  Up to the first major sync after a seek there is silence, which keeps the times of what follows.
            Count : constant Natural :=
              (if Problem = M.Waiting then Item.Stream.Unit_Frames else Item.Units.Frames);
            Plane : Buffers.Integer_Samples (0 .. Count - 1) := [others => 0];
            --  Samples with fewer bits than assumed are the upper ones of those described.
            Scale : constant Positive :=
              (if Problem = M.Nothing then 2 ** (Item.Stream.Bits - Item.Units.Info.Bits) else 1);
         begin
            for C in 1 .. Item.Stream.Channels loop
               if Problem = M.Nothing then
                  for F in Plane'Range loop
                     Plane (F) := Buffers.Sample_32 (Item.Units.Sample (C, F) * Scale);
                  end loop;
               end if;
               Into.Put (C, Done, Plane);
            end loop;
            Done := Done + Count;
         end;
         From := From + Byte_Offset (Length);
      end loop;
      Into.Set_Frames (Done);
      Status := Ok;
   end Decode;

   overriding procedure Reset (Item : in out MLP_Decoder) is
   begin
      Item.Units.Reset;
   end Reset;

end Audiolib.Internal.Codecs.MLP;
