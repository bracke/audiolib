with Ada.Unchecked_Deallocation;
with Interfaces;
with Audiolib.Internal.Reads;

package body Audiolib.Internal.Codecs.Speex is

   use Interfaces;
   use Audiolib.Internal.Reads;
   use type Byte_Offset;
   use type Internal.Speex.Outcome;

   package D renames Audiolib.Diagnostics;

   procedure Free is new Ada.Unchecked_Deallocation (Buffers.Float_Samples, Samples_Access);

   function Is_Header (Data : Byte_Array) return Boolean is
     (Data'Length >= 8 and then Four_CC (Data, 0) = "Spee" and then Four_CC (Data, 4) = "x   ");

   procedure Parse_Header
     (Data   : Byte_Array;
      Bounds : Limits.Limits;
      Info   : out Stream_Info;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      procedure Fail (Code : D.Diagnostic_Code; Because : Status_Code; Detail : String) is
      begin
         D.Add (Diags, Code, D.Error, Detail);
         Status := Because;
      end Fail;

      Rate, Mode, Version, Channels, Frames, Extra : Unsigned_32;
   begin
      Info := (others => <>);
      Status := Ok;
      if not Is_Header (Data) or else Data'Length < Header_Bytes then
         Fail (D.Speex_Bad_Header, Malformed, "not a whole Speex header");
         return;
      end if;
      Rate := U32_LE (Data, 36);
      Mode := U32_LE (Data, 40);
      Version := U32_LE (Data, 44);
      Channels := U32_LE (Data, 48);
      Frames := U32_LE (Data, 64);
      Extra := U32_LE (Data, 68);
      if Version /= 4 then
         Fail (D.Speex_Unsupported, Unsupported_Feature, "a Speex bit stream of version" & Version'Image);
      elsif Mode > 2 or else Rate = 0 or else Channels not in 1 .. 2 or else Frames > Max_Frames or else Extra > 255
      then
         Fail (D.Speex_Bad_Header, Malformed,
               "a Speex mode, rate, channel count or packet length that is not defined");
      elsif Rate > Unsigned_32 (Bounds.Max_Sample_Rate) then
         Fail (D.Generic_Limit, Over_Limit, "the Speex sample rate exceeds Max_Sample_Rate");
      elsif Natural (Channels) > Natural (Bounds.Max_Channels) then
         Fail (D.Generic_Limit, Over_Limit, "the Speex stream has more channels than Max_Channels");
      else
         Info :=
           (Mode              => Internal.Speex.Band_Mode'Val (Mode),
            Sample_Rate       => Natural (Rate),
            Channels          => Channel_Count (Channels),
            Frames_Per_Packet => Natural'Max (1, Natural (Frames)),
            Extra_Headers     => Natural (Extra));
      end if;
   end Parse_Header;

   overriding procedure Finalize (Item : in out Speex_Decoder) is
   begin
      Free (Item.Samples);
      Item.Room := 0;
   end Finalize;

   overriding procedure Configure
     (Item   : in out Speex_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      Info := (others => <>);
      Info.Codec := Audiolib.Speex;
      Finalize (Item);
      if Config.Data'Length > 0 then
         Parse_Header (Config.Data, Bounds, Item.Stream, Diags, Status);
         if Status /= Ok then
            return;
         end if;
      elsif Config.Sample_Rate not in 1 .. Bounds.Max_Sample_Rate
        or else Config.Channels not in 1 .. Channel_Count'Min (2, Bounds.Max_Channels)
      then
         D.Add (Diags, D.Speex_Bad_Header, D.Error, "Speex needs a header, or a sample rate and one or two channels");
         Status := Invalid_Argument;
         return;
      else
         Item.Stream :=
           (Mode        => Mode_Of (Config.Sample_Rate),
            Sample_Rate => Config.Sample_Rate,
            Channels    => Config.Channels,
            others      => 0);
         Status := Ok;
      end if;
      Internal.Speex.Start (Item.State, Item.Stream.Mode);
      Info.Sample_Rate := Item.Stream.Sample_Rate;
      Info.Channels := Item.Stream.Channels;
      Info.Positions := Descriptions.Default_Positions (Info.Channels);
      Info.Kind := Descriptions.Float_Samples;
   end Configure;

   overriding procedure Decode
     (Item   : in out Speex_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Size   : constant Positive := Internal.Speex.Frame_Size (Item.Stream.Mode);
      --  A frame takes at least five bits.
      Most   : constant Natural :=
        (if Item.Stream.Frames_Per_Packet > 0 then Item.Stream.Frames_Per_Packet
         else Natural (Byte_Offset'Min (Max_Frames, Packet'Length * 8 / 5)));
      Place  : Internal.Speex.Cursor;
      Result : Internal.Speex.Outcome := Internal.Speex.No_More;
      Count  : Natural := 0;
      Mono   : Internal.Speex.Signal (0 .. Size - 1);
      Right  : Internal.Speex.Signal (0 .. Size - 1);
   begin
      Into.Clear;
      if Item.Room < Most * Size then
         Finalize (Item);
         Item.Samples := new Buffers.Float_Samples'(0 .. Most * Size * Item.Stream.Channels - 1 => 0.0);
         Item.Room := Most * Size;
      end if;
      while Count < Most loop
         Internal.Speex.Decode (Item.State, Packet, Place, Mono, Result);
         exit when Result /= Internal.Speex.Decoded;
         if Item.Stream.Channels = 2 then
            declare
               Middle : constant Internal.Speex.Signal := Mono;
            begin
               Internal.Speex.To_Stereo (Item.State, Middle, Mono, Right);
            end;
            for K in Right'Range loop
               Item.Samples (Item.Room + Count * Size + K) := Right (K) / 32_768.0;
            end loop;
         end if;
         for K in Mono'Range loop
            Item.Samples (Count * Size + K) := Mono (K) / 32_768.0;
         end loop;
         Count := Count + 1;
      end loop;
      if Result = Internal.Speex.Damaged then
         D.Add (Diags, D.Speex_Bad_Packet, D.Warning,
                "a Speex packet names a mode that does not exist, or ends within a frame");
         Status := Malformed;
         return;
      end if;
      Into.Prepare (Item.Stream.Channels, Count * Size, Descriptions.Float_Samples, 0, Status);
      if Status /= Ok or else Count = 0 then
         return;
      end if;
      for C in 1 .. Item.Stream.Channels loop
         declare
            First : constant Natural := (C - 1) * Item.Room;
         begin
            Into.Put (C, 0, Item.Samples (First .. First + Count * Size - 1));
         end;
      end loop;
      Into.Set_Frames (Count * Size);
   exception
      when Storage_Error =>
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the samples of a Speex packet");
         Status := Out_Of_Memory;
   end Decode;

   overriding procedure Reset (Item : in out Speex_Decoder) is
   begin
      Internal.Speex.Start (Item.State, Item.Stream.Mode);
   end Reset;

   --  Without a header nobody says how many frames a packet has.
   overriding function Frames_Of (Item : Speex_Decoder; Packet : Byte_Array) return Natural is
     (if Packet'Length = 0 then 0
      else Item.Stream.Frames_Per_Packet * Internal.Speex.Frame_Size (Item.Stream.Mode));

end Audiolib.Internal.Codecs.Speex;
