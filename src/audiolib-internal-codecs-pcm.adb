with Audiolib.Internal.PCM;

package body Audiolib.Internal.Codecs.PCM is


   use type Audiolib.PCM_Layouts.Encoding;

   package D renames Audiolib.Diagnostics;

   overriding procedure Configure
     (Item   : in out PCM_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      Info := (others => <>);
      Info.Codec := Audiolib.PCM;
      Info.Sample_Rate := Config.Sample_Rate;
      Info.Channels := Config.Channels;
      if not Audiolib.PCM_Layouts.Valid (Config.Layout) then
         D.Add (Diags, D.Pcm_Bad_Layout, D.Error, "the PCM layout is not one audiolib decodes");
         Status := Unsupported_Feature;
         return;
      elsif Config.Channels = 0 or else Config.Sample_Rate = 0 then
         D.Add (Diags, D.Pcm_Bad_Layout, D.Error, "zero channels or a sample rate of zero");
         Status := Invalid_Argument;
         return;
      elsif Config.Channels > Bounds.Max_Channels or else Config.Sample_Rate > Bounds.Max_Sample_Rate then
         D.Add (Diags, D.Generic_Limit, D.Error, "the channels or the sample rate exceed their limit");
         Status := Over_Limit;
         return;
      end if;
      Item.Layout := Config.Layout;
      Item.Channels := Config.Channels;
      Item.Frame_Bytes := Config.Channels * Audiolib.PCM_Layouts.Sample_Bytes (Config.Layout);
      Item.Max_Frames := Bounds.Max_Block_Frames;
      Item.Max_Bytes := Bounds.Max_Packet_Bytes;
      Info.Kind := (if Config.Layout.Kind = Audiolib.PCM_Layouts.IEEE_Float then Descriptions.Float_Samples
                    else Descriptions.Integer_Samples);
      Info.Bits_Per_Sample := Audiolib.PCM_Layouts.Decoded_Bits (Config.Layout);
      Info.Positions := Descriptions.Default_Positions (Config.Channels);
      Status := Ok;
   end Configure;

   overriding procedure Decode
     (Item   : in out PCM_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Kind : constant Descriptions.Sample_Kind :=
        (if Item.Layout.Kind = Audiolib.PCM_Layouts.IEEE_Float then Descriptions.Float_Samples
         else Descriptions.Integer_Samples);
      Frames : constant Natural := Packet'Length / Item.Frame_Bytes;
   begin
      Into.Clear;
      if Packet'Length > Item.Max_Bytes then
         D.Add (Diags, D.Generic_Limit, D.Error, "the packet exceeds Max_Packet_Bytes");
         Status := Over_Limit;
         return;
      elsif Packet'Length mod Item.Frame_Bytes /= 0 then
         D.Add (Diags, D.Pcm_Partial_Frame, D.Error, "the packet is not a whole number of frames");
         Status := Malformed;
         return;
      elsif Frames > Item.Max_Frames then
         D.Add (Diags, D.Generic_Limit, D.Error, "the packet holds more than Max_Block_Frames frames");
         Status := Over_Limit;
         return;
      end if;
      Into.Prepare (Item.Channels, Frames, Kind, Audiolib.PCM_Layouts.Decoded_Bits (Item.Layout), Status);
      if Status /= Ok then
         return;
      end if;
      Internal.PCM.Decode (Item.Layout, Item.Channels, Packet, Into, 0, Diags);
      Into.Set_Frames (Frames);
   end Decode;

end Audiolib.Internal.Codecs.PCM;
