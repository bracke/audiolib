with Interfaces;
with Audiolib.Internal.Reads;

package body Audiolib.Internal.Codecs.WavPack is

   use Audiolib.Internal.Reads;
   use type Interfaces.Unsigned_32;
   use type Byte_Offset;
   use type Audiolib.PCM_Layouts.Encoding;

   package D renames Audiolib.Diagnostics;
   package W renames Audiolib.Internal.WavPack;
   use type W.Problem;

   --  A walk over the blocks of a packet.
   type Walk is record
      Whole  : Boolean := False;   --  the blocks have full headers
      Place  : Byte_Offset := 0;   --  of the next block
      Header : W.Block_Header;
      First, Last : Byte_Offset := 0;  --  the parts of the current block
   end record;

   procedure Start (Packet : Byte_Array; Item : out Walk) is
   begin
      Item := (Place => Packet'First, others => <>);
      Item.Whole := Packet'Length >= 4 and then Four_CC (Packet, 0) = "wvpk";
      if not Item.Whole and then Packet'Length >= 4 and then U32_LE (Packet, 0) <= W.Max_Samples then
         Item.Header.Samples := Natural (U32_LE (Packet, 0));
         Item.Place := Item.Place + 4;
      end if;
   end Start;

   --  Go to the next block; Done is True behind the last.
   procedure Next (Packet : Byte_Array; Item : in out Walk; Done : out Boolean; Result : out W.Problem) is
      Size : Byte_Offset;

      function Word (At_Byte : Byte_Offset) return Interfaces.Unsigned_32 is
        (U32_LE (Packet, Natural (At_Byte - Packet'First)));
   begin
      Result := W.No_Problem;
      Done := Item.Place > Packet'Last;
      if Done then
         return;
      elsif Item.Whole then
         W.Parse_Header (Packet, Item.Place, Item.Header, Result);
         if Result = W.No_Problem and then Item.Header.Bytes > Byte_Count (Packet'Last - Item.Place + 1) then
            Result := W.Bad_Data;
         end if;
         if Result = W.No_Problem then
            Item.First := Item.Place + W.Header_Bytes;
            Item.Last := Item.Place + Byte_Offset (Item.Header.Bytes) - 1;
         end if;
      elsif Item.Header.Samples = 0 or else Packet'Last - Item.Place < 11 then
         Result := W.Bad_Header;
      else
         Item.Header.Flags := Word (Item.Place);
         Item.Header.Checksum := Word (Item.Place + 4);
         Item.First := Item.Place + 8;
         Item.Last := Packet'Last;
         if not (W.Is_First (Item.Header.Flags) and then W.Is_Last (Item.Header.Flags)) then
            --  One of several blocks says how long it is.
            Size := Byte_Offset (Word (Item.Place + 8));
            Item.First := Item.First + 4;
            if Size > Packet'Last - Item.First + 1 then
               Result := W.Bad_Data;
            else
               Item.Last := Item.First + Size - 1;
            end if;
         end if;
      end if;
      Item.Place := Item.Last + 1;
   end Next;

   procedure Examine
     (Packet  : Byte_Array;
      Samples : out Natural;
      Info    : out Internal.WavPack.Stream_Info;
      Result  : out Internal.WavPack.Problem)
   is
      Blocks : Walk;
      Done   : Boolean;
   begin
      Info := (others => <>);
      Samples := 0;
      Start (Packet, Blocks);
      Next (Packet, Blocks, Done, Result);
      if Done then
         Result := W.Bad_Header;
      elsif Result = W.No_Problem then
         Samples := Blocks.Header.Samples;
         W.Describe (Blocks.Header, Packet (Blocks.First .. Blocks.Last), Info, Result);
      end if;
   end Examine;

   procedure Report
     (Problem : Internal.WavPack.Problem;
      Fatal   : Boolean;
      Diags   : in out Diagnostics.Diagnostic_List;
      Status  : out Status_Code)
   is
      Severity : constant D.Severity_Level := (if Fatal then D.Error else D.Warning);
   begin
      case Problem is
         when W.No_Problem =>
            Status := Ok;
         when W.Bad_Header =>
            D.Add (Diags, D.Wavpack_Bad_Block, Severity, "not a WavPack block");
            Status := Malformed;
         when W.Unsupported_DSD =>
            D.Add (Diags, D.Wavpack_Unsupported, D.Error, "WavPack with one-bit sound (DSD)");
            Status := Unsupported_Feature;
         when W.Bad_Data =>
            D.Add (Diags, D.Wavpack_Bad_Block, Severity, "a damaged WavPack block");
            Status := Malformed;
         when W.Bad_Checksum =>
            D.Add (Diags, D.Wavpack_Bad_Block, Severity, "the checksum of a WavPack block differs");
            Status := Integrity_Error;
      end case;
   end Report;

   overriding procedure Configure
     (Item   : in out WavPack_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      Info := (others => <>);
      Info.Codec := Audiolib.WavPack;
      if Config.Channels = 0 or else Config.Sample_Rate = 0 then
         D.Add (Diags, D.Config_Mismatch, D.Error, "WavPack needs a sample rate and a channel count");
         Status := Invalid_Argument;
         return;
      elsif Config.Channels > Bounds.Max_Channels then
         D.Add (Diags, D.Generic_Limit, D.Error, "the WavPack stream has more channels than Max_Channels");
         Status := Over_Limit;
         return;
      elsif Config.Sample_Rate > Bounds.Max_Sample_Rate then
         D.Add (Diags, D.Generic_Limit, D.Error, "the WavPack sample rate exceeds Max_Sample_Rate");
         Status := Over_Limit;
         return;
      end if;
      Item.Bounds := Bounds;
      Item.Channels := Config.Channels;
      Info.Sample_Rate := Config.Sample_Rate;
      Info.Channels := Config.Channels;
      Info.Positions := Descriptions.Default_Positions (Config.Channels);
      if Config.Layout.Kind = Audiolib.PCM_Layouts.IEEE_Float then
         Info.Kind := Descriptions.Float_Samples;
         Info.Bits_Per_Sample := 32;
      else
         Info.Kind := Descriptions.Integer_Samples;
         Info.Bits_Per_Sample := Config.Layout.Container_Bits;
      end if;
      Status := Ok;
   end Configure;

   overriding procedure Decode
     (Item   : in out WavPack_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Blocks : Walk;
      Done   : Boolean;
      Result : W.Problem;
      Placed : Natural := 0;  --  the channels decoded so far
      Frames : Natural := 0;
      Flags  : Interfaces.Unsigned_32 := 0;
   begin
      Into.Clear;
      Start (Packet, Blocks);
      loop
         Next (Packet, Blocks, Done, Result);
         exit when Done or else Result /= W.No_Problem;
         if Blocks.Header.Samples > 0 then
            if Placed = 0 then
               Frames := Blocks.Header.Samples;
               Flags := Blocks.Header.Flags;
               if Frames > Item.Bounds.Max_Block_Frames then
                  D.Add (Diags, D.Generic_Limit, D.Error, "a WavPack block exceeds Max_Block_Frames");
                  Status := Over_Limit;
                  return;
               end if;
               Into.Prepare
                 (Item.Channels, Frames,
                  (if W.Is_Float (Flags) then Descriptions.Float_Samples else Descriptions.Integer_Samples),
                  W.Sample_Bits (Flags), Status);
               if Status /= Ok then
                  return;
               end if;
            end if;
            if Blocks.Header.Samples /= Frames
              or else W.Is_Float (Blocks.Header.Flags) /= W.Is_Float (Flags)
              or else W.Sample_Bits (Blocks.Header.Flags) /= W.Sample_Bits (Flags)
              or else Placed + (if W.Is_Mono (Blocks.Header.Flags) then 1 else 2) > Item.Channels
            then
               Result := W.Bad_Data;
               exit;
            end if;
            W.Decode (Blocks.Header, Packet (Blocks.First .. Blocks.Last), Into, Placed + 1, Result);
            exit when Result /= W.No_Problem;
            Placed := Placed + (if W.Is_Mono (Blocks.Header.Flags) then 1 else 2);
         end if;
      end loop;
      if Result = W.No_Problem and then Placed not in 0 | Item.Channels then
         Result := W.Bad_Data;
      end if;
      if Result /= W.No_Problem then
         Into.Clear;
      else
         Into.Set_Frames (Frames);
      end if;
      Report (Result, False, Diags, Status);
   end Decode;

   overriding procedure Reset (Item : in out WavPack_Decoder) is
      pragma Unreferenced (Item);
   begin
      null;  --  every block starts afresh
   end Reset;

end Audiolib.Internal.Codecs.WavPack;
