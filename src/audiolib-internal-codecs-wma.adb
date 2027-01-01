with Ada.Unchecked_Deallocation;
with Audiolib.Internal.MDCT;
with Audiolib.Internal.Optional_Formats;
with Audiolib.Internal.Reads;
with Audiolib.Internal.WMA_Extended;
with Audiolib.Internal.WMA_Standard;
with Interfaces;

package body Audiolib.Internal.Codecs.WMA is

   use type Byte_Offset;
   use Audiolib.Internal.Sound_Sinks;
   use all type WMA_Sound.Problem;
   use all type WMA_Sound.Version_Kind;

   package D renames Audiolib.Diagnostics;

   procedure Free is new Ada.Unchecked_Deallocation (WMA_Sound.Core'Class, WMA_Sound.Core_Access);

   --  Frames copied at a time.
   Piece : constant := 4_096;

   procedure Parse (Data : Byte_Array; Result : out WMA_Sound.Format; Known : out Boolean) is
      Tag   : Natural;
      Count : Byte_Offset;
      Rate  : Interfaces.Unsigned_32;
      Speed : Interfaces.Unsigned_32;
      Stated : Natural;
      use type Interfaces.Unsigned_32;
   begin
      Result := (others => <>);
      Known := False;
      if Data'Length < 18 then
         return;
      end if;
      Tag := Natural (Reads.U16_LE (Data, 0));
      Rate := Reads.U32_LE (Data, 4);
      Speed := Reads.U32_LE (Data, 8);
      if Tag not in 16#0160# .. 16#0163# | 16#000A# or else Reads.U16_LE (Data, 2) not in 1 .. 255
        or else Rate not in 1 .. 2 ** 24 or else Speed > 2 ** 30
      then
         return;
      end if;
      Result.Version :=
        (case Tag is
            when 16#0160# => Version_1,
            when 16#0161# => Version_2,
            when 16#0162# => Pro,
            when 16#0163# => Lossless,
            when others   => Voice);
      Result.Channels := Channel_Index (Reads.U16_LE (Data, 2));
      Result.Sample_Rate := Positive (Rate);
      Result.Bytes_Per_Second := Natural (Speed);
      Result.Block_Align := Natural (Reads.U16_LE (Data, 12));
      Result.Bits := Natural (Reads.U16_LE (Data, 14));
      Count := Byte_Offset'Min
        (Byte_Offset (Reads.U16_LE (Data, 16)),
         Byte_Offset'Min (Data'Length - 18, WMA_Sound.Extra_Bytes'Length));
      Result.Extra (0 .. Count - 1) := Data (Data'First + 18 .. Data'First + 17 + Count);
      Result.Extra_Count := Natural (Count);
      case Result.Version is
         when Version_1 =>
            if Count >= 4 then
               Result.Flags := Reads.U16_LE (Result.Extra, 2);
            end if;
         when Version_2 =>
            if Count >= 6 then
               Result.Flags := Reads.U16_LE (Result.Extra, 4);
            end if;
         when Pro | Lossless =>
            if Count < 18 then
               return;
            end if;
            Result.Bits := Natural (Reads.U16_LE (Result.Extra, 0));
            Result.Mask := Reads.U32_LE (Result.Extra, 2);
            Result.Flags := Reads.U16_LE (Result.Extra, 14);
            if Result.Mask /= 0 then
               --  The mask knows best how many channels there are.
               Stated := 0;
               for Bit in 0 .. 31 loop
                  Stated := Stated + Natural (Interfaces.Shift_Right (Result.Mask, Bit) and 1);
               end loop;
               if Stated > Result.Channels then
                  return;
               end if;
               Result.Channels := Stated;
            end if;
         when Voice =>
            null;
      end case;
      Known := True;
   end Parse;

   overriding procedure Configure
     (Item   : in out WMA_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      use type Interfaces.Unsigned_32;
      use type WMA_Sound.Core_Access;
      Stream : WMA_Sound.Format;
      Known  : Boolean;
      Fault  : WMA_Sound.Problem;
   begin
      Info := (others => <>);
      Info.Codec := Config.Codec;
      Free (Item.Core);
      Parse (Config.Data, Stream, Known);
      if not Known then
         D.Add (Diags, D.Wma_Bad_Configuration, D.Error, "Windows Media Audio needs a complete WAVEFORMATEX");
         Status := Malformed;
         return;
      elsif Stream.Sample_Rate > Bounds.Max_Sample_Rate then
         D.Add (Diags, D.Generic_Limit, D.Error, "the sample rate exceeds Max_Sample_Rate");
         Status := Over_Limit;
         return;
      elsif Stream.Channels > Bounds.Max_Channels then
         D.Add (Diags, D.Generic_Limit, D.Error, "the channels exceed Max_Channels");
         Status := Over_Limit;
         return;
      end if;
      case Stream.Version is
         when Version_1 | Version_2 =>
            Item.Core := new WMA_Standard.Standard_Core;
         when Pro | Lossless | Voice =>
            Item.Core := WMA_Extended.New_Core (Stream.Version);
      end case;
      if Item.Core = null then
         Optional_Formats.Refuse (Config.Codec, Diags, Status);
         return;
      end if;
      Item.Core.Configure (Stream, Fault);
      if Fault /= No_Problem then
         Free (Item.Core);
         if Fault = Unknown_Feature then
            D.Add (Diags, D.Wma_Unsupported, D.Error, "the stream uses a feature of Windows Media Audio not known");
            Status := Unsupported_Feature;
         else
            D.Add (Diags, D.Wma_Bad_Configuration, D.Error, "the WAVEFORMATEX is not one of Windows Media Audio");
            Status := Malformed;
         end if;
         return;
      end if;
      Item.Channels := Stream.Channels;
      Item.Align := Stream.Block_Align;
      Item.Bits := (if Stream.Version = Lossless then Stream.Bits else 0);
      Item.Max_Frames := Bounds.Max_Block_Frames;
      Item.Max_Bytes := Bounds.Max_Packet_Bytes;
      Item.Where := (others => <>);
      Info.Sample_Rate := Stream.Sample_Rate;
      Info.Channels := Stream.Channels;
      Info.Kind := (if Item.Bits = 0 then Descriptions.Float_Samples else Descriptions.Integer_Samples);
      Info.Bits_Per_Sample := (if Item.Bits = 0 then 32 else Item.Bits);
      if Stream.Mask /= 0 then
         Info.Channel_Mask_Known := True;
         Info.Channel_Mask := Stream.Mask;
         Info.Positions := Descriptions.Positions_Of_Mask (Stream.Mask, Info.Channels);
      else
         Info.Positions := Descriptions.Default_Positions (Info.Channels);
      end if;
      Status := Ok;
   end Configure;

   --  Hand over what was collected.
   procedure Give (Item : in out WMA_Decoder; Into : in out Buffers.Buffer; Status : in out Status_Code) is
      Count : constant Natural := Frames (Item.Sound);
      First : Natural := 0;
   begin
      Into.Prepare
        (Item.Channels, Integer'Max (Count, 1),
         (if Item.Bits = 0 then Descriptions.Float_Samples else Descriptions.Integer_Samples),
         (if Item.Bits = 0 then 32 else Item.Bits), Status);
      if Status /= Ok then
         return;
      end if;
      while First < Count loop
         declare
            Some_Frames : constant Positive := Integer'Min (Piece, Count - First);
            Values      : MDCT.Real_Array (0 .. Some_Frames - 1);
         begin
            for C in 1 .. Item.Channels loop
               Get (Item.Sound, C, First, Values);
               if Item.Bits = 0 then
                  declare
                     Ready : Buffers.Float_Samples (0 .. Some_Frames - 1);
                  begin
                     --  Damaged gains can be far beyond any sound.
                     for K in Ready'Range loop
                        Ready (K) := Long_Float'Max (-16.0, Long_Float'Min (16.0, Values (K)));
                     end loop;
                     Into.Put (C, First, Ready);
                  end;
               else
                  declare
                     Ready : Buffers.Integer_Samples (0 .. Some_Frames - 1);
                  begin
                     for K in Ready'Range loop
                        Ready (K) := Interfaces.Integer_32 (Values (K));
                     end loop;
                     Into.Put (C, First, Ready);
                  end;
               end if;
            end loop;
            First := First + Some_Frames;
         end;
      end loop;
      Into.Set_Frames (Count);
   end Give;

   overriding procedure Decode
     (Item   : in out WMA_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Fault : WMA_Sound.Problem;
   begin
      Into.Clear;
      Status := Ok;
      if Packet'Length > Item.Max_Bytes then
         D.Add (Diags, D.Generic_Limit, D.Error, "the packet exceeds Max_Packet_Bytes");
         Status := Over_Limit;
         return;
      end if;
      Open (Item.Sound, Item.Channels, Item.Max_Frames);
      if Item.Align = 0 or else Packet'Length < 2 * Item.Align then
         Item.Core.Decode (Packet, Item.Sound, Item.Where, Fault);
      else
         --  Several packets in one.
         Item.Where := (others => <>);
         for K in 0 .. Packet'Length / Item.Align - 1 loop
            declare
               First : constant Byte_Offset := Packet'First + Byte_Offset (K * Item.Align);
               Given : constant Natural := Frames (Item.Sound);
               Where : WMA_Sound.Place;
               Now   : WMA_Sound.Problem;
            begin
               Item.Core.Decode (Packet (First .. First + Byte_Offset (Item.Align) - 1), Item.Sound, Where, Now);
               if Where.Known and then not Item.Where.Known then
                  Item.Where := (Where with delta Early => Where.Early + Given);
               end if;
               if K = 0 or else Now /= No_Problem then
                  Fault := Now;
               end if;
               exit when Now in WMA_Sound.Failure;
            end;
         end loop;
      end if;
      case Fault is
         when No_Problem =>
            null;
         when Gap =>
            D.Add (Diags, D.Wma_Missing_Packet, D.Warning, "packets are missing before this one");
         when Short =>
            D.Add (Diags, D.Wma_Bad_Packet, D.Error, "a packet of Windows Media Audio is cut off");
            Status := Truncated;
            return;
         when Damaged =>
            D.Add (Diags, D.Wma_Bad_Packet, D.Error, "a packet of Windows Media Audio is damaged");
            Status := Malformed;
            return;
         when Unknown_Feature =>
            D.Add (Diags, D.Wma_Unsupported, D.Error, "a packet uses a feature of Windows Media Audio not known");
            Status := Unsupported_Feature;
            return;
         when Too_Much =>
            D.Add (Diags, D.Generic_Limit, D.Error, "the packet exceeds Max_Block_Frames");
            Status := Over_Limit;
            return;
      end case;
      Give (Item, Into, Status);
   end Decode;

   overriding procedure Reset (Item : in out WMA_Decoder) is
   begin
      Item.Core.Reset;
   end Reset;

   overriding procedure Drain
     (Item : in out WMA_Decoder; Into : in out Buffers.Buffer; Status : in out Status_Code) is
   begin
      Open (Item.Sound, Item.Channels, Item.Max_Frames);
      Item.Core.Drain (Item.Sound);
      Give (Item, Into, Status);
   end Drain;

   overriding function Place (Item : WMA_Decoder) return Output_Place is
     (Timed => Item.Where.Known, Early => Item.Where.Early, Strays => Item.Where.Strays, others => <>);

   overriding procedure Finalize (Item : in out WMA_Decoder) is
   begin
      Free (Item.Core);
   end Finalize;

end Audiolib.Internal.Codecs.WMA;
