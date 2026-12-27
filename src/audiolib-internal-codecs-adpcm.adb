package body Audiolib.Internal.Codecs.ADPCM is

   use type Byte_Offset;
   use type Internal.ADPCM.Problem;

   package D renames Audiolib.Diagnostics;

   procedure Report
     (Fault  : Internal.ADPCM.Problem;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code;
      Offset : Long_Long_Integer := -1) is
   begin
      case Fault is
         when Internal.ADPCM.No_Problem =>
            Status := Ok;
         when Internal.ADPCM.Bad_Bits =>
            D.Add (Diags, D.Adpcm_Unsupported, D.Error, "ADPCM codes of other than 4 bits", Offset);
            Status := Unsupported_Feature;
         when Internal.ADPCM.Bad_Channels =>
            D.Add (Diags, D.Adpcm_Bad_Configuration, D.Error, "ADPCM with no channels, or Microsoft ADPCM with over 2",
                   Offset);
            Status := Malformed;
         when Internal.ADPCM.Bad_Align =>
            D.Add (Diags, D.Adpcm_Bad_Configuration, D.Error, "ADPCM blocks no longer than their headers", Offset);
            Status := Malformed;
         when Internal.ADPCM.Bad_Coefficients =>
            D.Add (Diags, D.Adpcm_Bad_Configuration, D.Error, "a list of ADPCM coefficients that is cut short", Offset);
            Status := Malformed;
      end case;
   end Report;

   procedure Check_Limits
     (Format : Internal.ADPCM.Block_Format;
      Bounds : Limits.Limits;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      if Format.Block_Frames > Bounds.Max_Block_Frames or else Format.Block_Bytes > Bounds.Max_Packet_Bytes then
         D.Add (Diags, D.Generic_Limit, D.Error, "an ADPCM block exceeds Max_Block_Frames or Max_Packet_Bytes");
         Status := Over_Limit;
      else
         Status := Ok;
      end if;
   end Check_Limits;

   overriding procedure Configure
     (Item   : in out ADPCM_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Fault : Internal.ADPCM.Problem := Internal.ADPCM.No_Problem;
   begin
      Info := (others => <>);
      Info.Codec := Audiolib.ADPCM;
      if Config.Channels = 0 or else Config.Sample_Rate = 0 then
         D.Add (Diags, D.Adpcm_Bad_Configuration, D.Error, "ADPCM needs a sample rate and a channel count");
         Status := Invalid_Argument;
         return;
      elsif Config.Channels > Bounds.Max_Channels or else Config.Sample_Rate > Bounds.Max_Sample_Rate then
         D.Add (Diags, D.Generic_Limit, D.Error, "the channels or the sample rate exceed their limit");
         Status := Over_Limit;
         return;
      elsif Config.Setup_Length in 1 .. 15 then
         D.Add (Diags, D.Config_Bad_Private, D.Error, "a WAVEFORMATEX of fewer than 16 bytes");
         Status := Malformed;
         return;
      elsif Config.Setup_Length = 0 then
         Item.Format := Internal.ADPCM.QuickTime_Format (Config.Channels);
      else
         Internal.ADPCM.Parse (Config.Data, Item.Format, Fault);
      end if;
      Report (Fault, Diags, Status);
      if Status = Ok then
         Check_Limits (Item.Format, Bounds, Diags, Status);
      end if;
      if Status /= Ok then
         return;
      end if;
      Item.Max_Frames := Bounds.Max_Block_Frames;
      Item.Max_Bytes := Bounds.Max_Packet_Bytes;
      Internal.ADPCM.Reset (Item.Past);
      Info.Sample_Rate := Config.Sample_Rate;
      Info.Channels := Item.Format.Channels;
      Info.Kind := Descriptions.Integer_Samples;
      Info.Bits_Per_Sample := 16;
      Info.Positions := Descriptions.Default_Positions (Info.Channels);
   end Configure;

   overriding procedure Decode
     (Item   : in out ADPCM_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Whole : constant Natural := Packet'Length / Item.Format.Block_Bytes;
      Rest  : constant Natural := Packet'Length mod Item.Format.Block_Bytes;
      Short : constant Natural := Internal.ADPCM.Frames_In (Item.Format, Rest);
      Valid : Boolean;
      Bad   : Natural := 0;
   begin
      Into.Clear;
      if Packet'Length > Item.Max_Bytes
        or else Long_Long_Integer (Whole) * Long_Long_Integer (Item.Format.Block_Frames) + Long_Long_Integer (Short)
                > Long_Long_Integer (Item.Max_Frames)
      then
         D.Add (Diags, D.Generic_Limit, D.Error, "the packet exceeds Max_Packet_Bytes or Max_Block_Frames");
         Status := Over_Limit;
         return;
      elsif Whole = 0 and then Short = 0 then
         D.Add (Diags, D.Adpcm_Partial_Block, D.Error, "the packet is shorter than the header of a block");
         Status := Malformed;
         return;
      end if;
      Into.Prepare
        (Item.Format.Channels, Whole * Item.Format.Block_Frames + Short, Descriptions.Integer_Samples, 16, Status);
      if Status /= Ok then
         return;
      end if;
      for K in 0 .. Whole loop
         declare
            First : constant Byte_Offset := Packet'First + Byte_Offset (K * Item.Format.Block_Bytes);
            Last  : constant Byte_Offset :=
              Byte_Offset'Min (Packet'Last, First + Byte_Offset (Item.Format.Block_Bytes) - 1);
         begin
            if K < Whole or else Short > 0 then
               Internal.ADPCM.Decode
                 (Item.Past, Item.Format, Packet (First .. Last), Into, K * Item.Format.Block_Frames, Valid);
               if not Valid then
                  Bad := Bad + 1;
               end if;
            end if;
         end;
      end loop;
      Into.Set_Frames (Whole * Item.Format.Block_Frames + Short);
      if Bad > 0 then
         D.Add (Diags, D.Adpcm_Bad_Block, D.Warning, Bad'Image & " blocks with an invalid header are silent");
      end if;
      if Rest > 0 then
         D.Add (Diags, D.Adpcm_Partial_Block, D.Warning, "the packet ends inside a block");
      end if;
   end Decode;

   overriding procedure Reset (Item : in out ADPCM_Decoder) is
   begin
      Internal.ADPCM.Reset (Item.Past);
   end Reset;

end Audiolib.Internal.Codecs.ADPCM;
