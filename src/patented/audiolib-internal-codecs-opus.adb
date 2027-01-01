with Ada.Numerics.Long_Elementary_Functions;
with Ada.Unchecked_Deallocation;
with Audiolib.Internal.Codecs.Vorbis;
with Audiolib.Internal.Opus.Packets;

package body Audiolib.Internal.Codecs.Opus is

   package D renames Audiolib.Diagnostics;
   package M renames Audiolib.Internal.Opus.Multistream;
   use type M.Head_Problem;
   use type M.Decode_Status;
   use type Byte;
   use type Byte_Offset;
   use type Byte_Array;

   procedure Free is new Ada.Unchecked_Deallocation (M.Float_Array, Float_Access);

   overriding procedure Finalize (Item : in out Opus_Decoder) is
   begin
      Free (Item.PCM);
   end Finalize;

   function Head_Of_Box (Data : Byte_Array) return Byte_Array is
      F : constant Byte_Offset := Data'First;
   begin
      if Data'Length < 11 or else Data (F) /= 0 then
         return [1 .. 0 => 0];
      end if;
      return Byte_Array'
        [16#4F#, 16#70#, 16#75#, 16#73#, 16#48#, 16#65#, 16#61#, 16#64#, 1, Data (F + 1),
         Data (F + 3), Data (F + 2), Data (F + 7), Data (F + 6), Data (F + 5), Data (F + 4),
         Data (F + 9), Data (F + 8)]
        & Data (F + 10 .. Data'Last);
   end Head_Of_Box;

   procedure Check_Head
     (Data   : Byte_Array;
      Bounds : Limits.Limits;
      Head   : out M.Head_Info;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Problem : M.Head_Problem;
   begin
      M.Parse_Head (Data, Head, Problem);
      Status := Malformed;
      case Problem is
         when M.No_Problem =>
            if Head.Channels > Bounds.Max_Channels then
               D.Add (Diags, D.Generic_Limit, D.Error, "the Opus stream has more channels than Max_Channels");
               Status := Over_Limit;
            elsif M.Memory (Head) > Bounds.Max_Decoder_Memory then
               D.Add (Diags, D.Generic_Limit, D.Error,
                      "the" & Natural'Image (Head.Streams) & " Opus streams exceed Max_Decoder_Memory");
               Status := Over_Limit;
            else
               Status := Ok;
            end if;
         when M.Bad_Signature =>
            D.Add (Diags, D.Opus_Bad_Header, D.Error, "the codec setup is not an OpusHead packet");
         when M.Too_Short =>
            D.Add (Diags, D.Opus_Bad_Header, D.Error, "the OpusHead packet ends before its channel mapping");
         when M.Unsupported_Version =>
            D.Add (Diags, D.Opus_Bad_Header, D.Error,
                   "OpusHead version" & Natural'Image (Head.Version) & " has an unknown major version");
            Status := Unsupported_Feature;
         when M.No_Channels =>
            D.Add (Diags, D.Opus_Bad_Mapping, D.Error, "the OpusHead output channel count is 0");
         when M.Bad_Family_Channels =>
            D.Add (Diags, D.Opus_Bad_Mapping, D.Error,
                   Natural'Image (Head.Channels) & " channels are not allowed in mapping family"
                   & Natural'Image (Head.Family));
         when M.No_Streams =>
            D.Add (Diags, D.Opus_Bad_Mapping, D.Error, "the OpusHead stream count is 0");
         when M.Bad_Coupled =>
            D.Add (Diags, D.Opus_Bad_Mapping, D.Error, "more coupled streams than streams");
         when M.Too_Many_Decoded =>
            D.Add (Diags, D.Opus_Bad_Mapping, D.Error, "streams and coupled streams exceed 255 decoded channels");
         when M.Bad_Mapping =>
            D.Add (Diags, D.Opus_Bad_Mapping, D.Error, "a channel mapping names a decoded channel that does not exist");
      end case;
   end Check_Head;

   overriding procedure Configure
     (Item   : in out Opus_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      use Ada.Numerics.Long_Elementary_Functions;
      Head : M.Head_Info;
   begin
      Info := (others => <>);
      Info.Codec := Audiolib.Opus;
      Check_Head (Config.Data, Bounds, Head, Diags, Status);
      if Status /= Ok then
         return;
      end if;
      Free (Item.PCM);
      Item.PCM := new M.Float_Array (0 .. M.Max_Packet_Samples * Head.Channels - 1);
      Item.Head := Head;
      M.Initialize (Item.Core, Head);
      Item.Scale := (if Head.Gain = 0 then 1.0 else 10.0 ** (Long_Float (Head.Gain) / (20.0 * 256.0)));
      Info.Sample_Rate := 48_000;
      Info.Channels := Head.Channels;
      Info.Kind := Descriptions.Float_Samples;
      Info.Bits_Per_Sample := 0;
      Info.Positions := (if Head.Family in 0 | 1 then Vorbis.Positions (Head.Channels)
                         else [others => Descriptions.Unassigned]);
      if Config.Channels /= 0 and then Config.Channels /= Head.Channels then
         D.Add (Diags, D.Config_Mismatch, D.Warning,
                "the OpusHead disagrees with the container's channel count; the header is used");
      end if;
      Status := Ok;
   exception
      when Storage_Error =>
         Free (Item.PCM);
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the Opus decoder");
         Status := Out_Of_Memory;
   end Configure;

   function Rule_Text (Problem : Internal.Opus.Packets.Violation) return String is
     (case Problem is
         when Internal.Opus.Packets.None => "a frame cannot be decoded",
         when Internal.Opus.Packets.R1_Empty => "a packet or stream is empty (R1)",
         when Internal.Opus.Packets.R2_Frame_Too_Long => "a frame is longer than 1275 bytes (R2)",
         when Internal.Opus.Packets.R3_Odd_Code_1 => "a code 1 packet has an odd payload (R3)",
         when Internal.Opus.Packets.R4_Code_2_Length => "a code 2 frame length leaves the packet (R4)",
         when Internal.Opus.Packets.R5_Over_120_ms => "a code 3 packet has no frames or exceeds 120 ms (R5)",
         when Internal.Opus.Packets.R6_CBR_Length => "a CBR code 3 payload is not a multiple of its count (R6)",
         when Internal.Opus.Packets.R7_VBR_Lengths => "VBR code 3 frame lengths leave the packet (R7)",
         when Internal.Opus.Packets.Padding_Overflow => "the padding leaves the packet");

   overriding procedure Decode
     (Item   : in out Opus_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Samples  : Natural;
      Result   : M.Decode_Status;
      Problem  : Internal.Opus.Packets.Violation;
      Channels : constant Natural := Item.Head.Channels;
   begin
      if not M.Initialized (Item.Core) then
         Into.Clear;
         Status := Invalid_State;
         return;
      end if;
      if Packet'Length = 0 then
         Into.Clear;
         D.Add (Diags, D.Opus_Bad_Packet, D.Warning, "an empty Opus packet is skipped (R1)");
         Status := Malformed;
         return;
      end if;
      M.Decode (Item.Core, Packet, Item.PCM.all, Samples, Result, Problem);
      if Result /= M.OK then
         Into.Clear;
         D.Add (Diags, D.Opus_Bad_Packet, D.Warning,
                (case Result is
                    when M.Duration_Mismatch => "the streams of a packet differ in duration",
                    when M.Too_Long => "a packet exceeds 120 ms",
                    when others => Rule_Text (Problem)) & "; the packet is skipped");
         Status := Malformed;
         return;
      end if;
      Into.Prepare (Channels, Samples, Descriptions.Float_Samples, 0, Status);
      if Status /= Ok then
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the output buffer");
         return;
      end if;
      declare
         Plane : Buffers.Float_Samples (0 .. Samples - 1);
      begin
         for C in 1 .. Channels loop
            for I in 0 .. Samples - 1 loop
               Plane (I) := Item.Scale * Long_Float (Item.PCM (I * Channels + C - 1));
            end loop;
            Into.Put (C, 0, Plane);
         end loop;
      end;
      Into.Set_Frames (Samples);
      Status := Ok;
   end Decode;

   overriding procedure Reset (Item : in out Opus_Decoder) is
   begin
      M.Reset (Item.Core);
   end Reset;

   function Head (Item : Opus_Decoder) return M.Head_Info is (Item.Head);

   function Duration (Item : Opus_Decoder; Packet : Byte_Array) return Natural is
     (M.Duration (Item.Head, Packet));

end Audiolib.Internal.Codecs.Opus;
