with Interfaces;

package body Audiolib.Internal.Codecs.Flash is

   use type Byte_Offset;

   package D renames Audiolib.Diagnostics;

   overriding procedure Configure
     (Item   : in out Flash_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      Info := (others => <>);
      Info.Codec := Config.Codec;
      Item.Nellymoser := Config.Codec = Audiolib.Nellymoser;
      if Config.Sample_Rate = 0 or else (Config.Channels not in 1 .. 2 and then not Item.Nellymoser) then
         D.Add (Diags, D.Flash_Bad_Configuration, D.Error, "Flash sound needs a sample rate and one or two channels");
         Status := Invalid_Argument;
         return;
      elsif Config.Sample_Rate > Bounds.Max_Sample_Rate then
         D.Add (Diags, D.Generic_Limit, D.Error, "the sample rate exceeds Max_Sample_Rate");
         Status := Over_Limit;
         return;
      end if;
      --  Nellymoser has one channel, whatever is said beside it.
      Item.Channels := (if Item.Nellymoser then 1 else Config.Channels);
      if Item.Channels > Bounds.Max_Channels then
         D.Add (Diags, D.Generic_Limit, D.Error, "the channels exceed Max_Channels");
         Status := Over_Limit;
         return;
      end if;
      Item.Max_Frames := Bounds.Max_Block_Frames;
      Item.Max_Bytes := Bounds.Max_Packet_Bytes;
      Flash_Sound.Reset (Item.Past);
      Info.Sample_Rate := Config.Sample_Rate;
      Info.Channels := Item.Channels;
      Info.Kind := (if Item.Nellymoser then Descriptions.Float_Samples else Descriptions.Integer_Samples);
      Info.Bits_Per_Sample := (if Item.Nellymoser then 32 else 16);
      Info.Positions := Descriptions.Default_Positions (Info.Channels);
      Status := Ok;
   end Configure;

   overriding procedure Decode
     (Item   : in out Flash_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Blocks : constant Natural := Packet'Length / Flash_Sound.Nellymoser_Bytes;
      Frames : Natural := 0;
   begin
      Into.Clear;
      if Packet'Length = 0 then
         D.Add (Diags, D.Flash_Bad_Packet, D.Error, "an empty packet of Flash sound");
         Status := Malformed;
         return;
      elsif Packet'Length > Item.Max_Bytes then
         D.Add (Diags, D.Generic_Limit, D.Error, "the packet exceeds Max_Packet_Bytes");
         Status := Over_Limit;
         return;
      end if;
      Frames :=
        (if Item.Nellymoser then Blocks * Flash_Sound.Nellymoser_Frames
         else Flash_Sound.ADPCM_Frames (Packet'Length, Flash_Sound.Code_Bits (Packet), Item.Channels));
      if Frames = 0 then
         D.Add (Diags, D.Flash_Bad_Packet, D.Error, "a packet of Flash sound without a sample");
         Status := Malformed;
         return;
      elsif Frames > Item.Max_Frames then
         D.Add (Diags, D.Generic_Limit, D.Error, "the packet exceeds Max_Block_Frames");
         Status := Over_Limit;
         return;
      end if;
      Into.Prepare
        (Item.Channels, Frames,
         (if Item.Nellymoser then Descriptions.Float_Samples else Descriptions.Integer_Samples),
         (if Item.Nellymoser then 32 else 16), Status);
      if Status /= Ok then
         return;
      end if;
      if Item.Nellymoser then
         for K in 0 .. Blocks - 1 loop
            declare
               First : constant Byte_Offset := Packet'First + Byte_Offset (K * Flash_Sound.Nellymoser_Bytes);
               Sound : Flash_Sound.Nellymoser_Samples;
               Ready : Buffers.Float_Samples (Sound'Range);
            begin
               Flash_Sound.Decode (Item.Past, Packet (First .. First + Flash_Sound.Nellymoser_Bytes - 1), Sound);
               --  Damaged energies can be far beyond any sound.
               for I in Sound'Range loop
                  Ready (I) := Long_Float'Max (-16.0, Long_Float'Min (16.0, Sound (I)));
               end loop;
               Into.Put (1, K * Flash_Sound.Nellymoser_Frames, Ready);
            end;
         end loop;
         if Packet'Length mod Flash_Sound.Nellymoser_Bytes /= 0 then
            D.Add (Diags, D.Flash_Bad_Packet, D.Warning, "the packet ends inside a block");
         end if;
      else
         declare
            Sound : Flash_Sound.Sample_Array (0 .. Item.Channels * Frames - 1);
            Ready : Buffers.Integer_Samples (0 .. Frames - 1);
         begin
            Flash_Sound.Decode_ADPCM (Packet, Item.Channels, Sound);
            for C in 1 .. Item.Channels loop
               for I in Ready'Range loop
                  Ready (I) := Interfaces.Integer_32 (Sound ((C - 1) * Frames + I));
               end loop;
               Into.Put (C, 0, Ready);
            end loop;
         end;
      end if;
      Into.Set_Frames (Frames);
   end Decode;

   overriding procedure Reset (Item : in out Flash_Decoder) is
   begin
      Flash_Sound.Reset (Item.Past);
   end Reset;

end Audiolib.Internal.Codecs.Flash;
