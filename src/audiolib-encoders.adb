with Ada.Unchecked_Deallocation;
with Audiolib.Internal.AAC;
with Audiolib.Internal.Bit_Writers;
with Audiolib.Internal.Codecs.ALAC;
with Audiolib.Internal.Containers.FLAC;
with Audiolib.Internal.Encoders.AAC;
with Audiolib.Internal.Encoders.ALAC;
with Audiolib.Internal.Encoders.FLAC;
with Audiolib.Internal.Codecs.Vorbis;
with Audiolib.Internal.Encoders.Opus;
with Audiolib.Internal.Encoders.PCM;
with Audiolib.Internal.Encoders.Vorbis;
with Audiolib.Internal.Optional_Formats;

package body Audiolib.Encoders is

   package Parts renames Audiolib.Internal.Encoders;
   package D renames Audiolib.Diagnostics;
   use type Descriptions.Sample_Kind;
   use type Descriptions.Speaker_Position;
   use type PCM_Layouts.Encoding;
   use type Parts.Encoder_Access;
   use type Parts.Samples_Access;

   Usual_Block : constant := 4_096;

   function Can_Encode (Codec : Codec_Id) return Boolean is
     ((Codec in Audiolib.PCM | Audiolib.FLAC | Audiolib.ALAC or else Lossy (Codec))
      and then not Internal.Optional_Formats.Left_Out (Codec));

   procedure Free is new Ada.Unchecked_Deallocation (Parts.Channel_Rooms, Rooms_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Buffers.Integer_Samples, Parts.Samples_Access);

   overriding procedure Finalize (Item : in out Encoder) is
   begin
      Parts.Free (Item.Coder);
      if Item.Rooms /= null then
         for R of Item.Rooms.all loop
            Free (R.Integers);
            Parts.Free (R.Values);
         end loop;
         Free (Item.Rooms);
      end if;
      Item.Filled := 0;
      Item.Total := 0;
      Item.Told := 0;
      Item.Ended := False;
   end Finalize;

   --  Find where the channels that a codec wants in the order Target are. Loudspeakers at the sides and at the back
   --  stand for each other when only one of the two pairs is there.
   procedure Match
     (Given, Target : Descriptions.Position_Array; Channels : Channel_Index; Order : out Channel_Order;
      Found : out Boolean)
   is
      use Descriptions;

      function Has (List : Position_Array; Position : Speaker_Position) return Boolean is
        (for some C in 1 .. Channels => List (C) = Position);

      function Stand_In (Position : Speaker_Position) return Speaker_Position is
        (case Position is
            when Back_Left => Side_Left, when Back_Right => Side_Right,
            when Side_Left => Back_Left, when Side_Right => Back_Right,
            when Mono => Front_Center, when others => Position);
   begin
      Order := [others => 1];
      for C in 1 .. Channels loop
         declare
            Wanted : constant Speaker_Position :=
              (if Has (Given, Target (C)) or else Has (Target, Stand_In (Target (C))) then Target (C)
               else Stand_In (Target (C)));
         begin
            Found := False;
            for G in 1 .. Channels loop
               if Given (G) = Wanted and then not Found then
                  Order (C) := G;
                  Found := True;
               end if;
            end loop;
            if not Found then
               return;
            end if;
         end;
      end loop;
   end Match;

   --  The bit rate asked for, or the usual one, within what a codec can do.
   function Fitting_Rate (Wanted, Usual, Least, Most : Natural) return Natural is
     (Natural'Max (Least, Natural'Min (Most, (if Wanted = 0 then Usual else Wanted))));

   procedure Configure
     (Item   : in out Encoder;
      Want   : Settings;
      Status : out Status_Code;
      Bounds : Limits.Limits := Limits.Default)
   is
      Plan  : Parts.Plan;
      Found : Boolean;
      Named : Boolean := False;
      Next  : Natural := 0;

      procedure Refuse (Code : D.Diagnostic_Code; Why : String; Result : Status_Code) is
      begin
         D.Add (Item.Diags, Code, D.Error, Why);
         Status := Result;
      end Refuse;
   begin
      Finalize (Item);
      Item.Diags := D.Empty;
      Item.Order := [others => 1];
      if not Can_Encode (Want.Codec) then
         Refuse (D.Generic_Unsupported, "there is no encoder for " & Codec_Image (Want.Codec), Unsupported_Codec);
         return;
      elsif Want.Sample_Rate = 0 or else Want.Channels = 0
        or else (Want.Codec = Audiolib.PCM and then not PCM_Layouts.Valid (Want.Layout))
      then
         Refuse (D.Generic_Unsupported, "a sample rate or a number of channels of 0, or an invalid layout",
                 Invalid_Argument);
         return;
      elsif Want.Sample_Rate > Bounds.Max_Sample_Rate or else Want.Channels > Bounds.Max_Channels
        or else Want.Block_Frames > Bounds.Max_Block_Frames
      then
         Refuse (D.Generic_Limit, "the sample rate, the channels or the frames of a block exceed their limit",
                 Over_Limit);
         return;
      end if;
      Plan.Sample_Rate := Want.Sample_Rate;
      Plan.Channels := Want.Channels;
      Plan.Layout := Want.Layout;
      Plan.Block_Frames := (if Want.Block_Frames = 0 then Usual_Block else Want.Block_Frames);
      Plan.Effort := Parts.Effort_Level'Val (Effort_Level'Pos (Want.Effort));
      Plan.Bits := (if Want.Codec = Audiolib.PCM then PCM_Layouts.Decoded_Bits (Want.Layout)
                    else Natural'Max (Want.Bits, 1));
      for C in 1 .. Want.Channels loop
         Item.Order (C) := C;
         Named := Named or else Want.Positions (C) /= Descriptions.Unassigned;
      end loop;
      case Want.Codec is
         when Audiolib.FLAC =>
            if Plan.Bits not in 4 .. 32 or else Want.Channels > 8 or else Want.Sample_Rate > 2 ** 20 - 1
              or else Plan.Block_Frames not in 16 .. 65_535
            then
               Refuse (D.Generic_Unsupported,
                       "FLAC has 4 to 32 bits, up to 8 channels, rates up to 1048575 and blocks of 16 to 65535 frames",
                       Unsupported_Feature);
               return;
            end if;
            if Named then
               Match (Want.Positions, Internal.Containers.FLAC.Default_Positions (Want.Channels), Want.Channels,
                      Item.Order, Found);
               if not Found then
                  --  A mask says which loudspeakers there are, in their order.
                  declare
                     Next : Channel_Count := 0;
                     Used : array (1 .. Want.Channels) of Boolean := [others => False];
                  begin
                     for P in Descriptions.Front_Left .. Descriptions.Top_Back_Right loop
                        for C in 1 .. Want.Channels loop
                           if Want.Positions (C) = P and then not Used (C) then
                              Next := Next + 1;
                              Item.Order (Next) := C;
                              Used (C) := True;
                              Plan.Mask := Plan.Mask + 2 ** Descriptions.Speaker_Position'Pos (P);
                              exit;
                           end if;
                        end loop;
                     end loop;
                     if Next < Want.Channels then
                        Refuse (D.Generic_Unsupported, "FLAC cannot say which loudspeakers these channels are for",
                                Unsupported_Feature);
                        return;
                     end if;
                     Plan.Mask_Known := True;
                  end;
               end if;
            end if;
            Item.Coder := new Parts.FLAC.FLAC_Encoder;
         when Audiolib.ALAC =>
            if Plan.Bits not in 16 | 20 | 24 | 32 or else Want.Channels > 8 then
               Refuse (D.Alac_Unsupported, "ALAC has 16, 20, 24 or 32 bits and up to 8 channels",
                       Unsupported_Feature);
               return;
            end if;
            if Named then
               Match (Want.Positions, Internal.Codecs.ALAC.Positions_Of (Want.Channels), Want.Channels, Item.Order,
                      Found);
               if not Found then
                  Refuse (D.Alac_Unsupported, "ALAC has no order for these loudspeakers", Unsupported_Feature);
                  return;
               end if;
            end if;
            Item.Coder := new Parts.ALAC.ALAC_Encoder;
         when Audiolib.AAC =>
            if Named then
               for C in 1 .. Want.Channels loop
                  if Want.Positions (C) <= Descriptions.Side_Right
                    and then Plan.Mask / 2 ** Descriptions.Speaker_Position'Pos (Want.Positions (C)) mod 2 = 0
                  then
                     Plan.Mask := Plan.Mask + 2 ** Descriptions.Speaker_Position'Pos (Want.Positions (C));
                     Next := Next + 1;
                  end if;
               end loop;
               if Next < Want.Channels or else not Parts.AAC.Can_State (Plan.Mask) then
                  Plan.Mask := 0;
               end if;
            end if;
            if not Parts.AAC.Known_Rate (Want.Sample_Rate)
              or else (Parts.AAC.Layout_Number (Want.Channels) = 0 and then Plan.Mask = 0)
            then
               Refuse (D.Aac_Unsupported,
                       "AAC has twelve rates from 8000 to 96000 and 1 to 6 or 8 channels, or named loudspeakers",
                       Unsupported_Feature);
               return;
            elsif Want.Block_Frames not in 0 | Internal.AAC.Frame_Length then
               Refuse (D.Aac_Unsupported, "a packet of AAC stands for 1024 frames", Unsupported_Feature);
               return;
            end if;
            Plan.Block_Frames := Internal.AAC.Frame_Length;
            if Named then
               declare
                  Config : Internal.AAC.Configuration;
                  Result : Internal.AAC.Problem;
               begin
                  Found := False;
                  if Parts.AAC.Layout_Number (Want.Channels) > 0 then
                     Internal.AAC.Make_Configuration
                       (Want.Sample_Rate, Parts.AAC.Layout_Number (Want.Channels), Config, Result);
                     Match (Want.Positions, Config.Positions, Want.Channels, Item.Order, Found);
                  end if;
                  if not Found and then Plan.Mask > 0 then
                     Internal.AAC.Parse_Configuration
                       (Parts.AAC.Configured (Want.Sample_Rate, Want.Channels, Plan.Mask), Config, Result);
                     Match (Want.Positions, Config.Positions, Want.Channels, Item.Order, Found);
                     Plan.Mask_Known := Found;
                  end if;
               end;
               if not Found then
                  Refuse (D.Aac_Unsupported, "AAC has no order for these loudspeakers", Unsupported_Feature);
                  return;
               end if;
            end if;
            --  The usual rate is 64 kbit/s for each channel at 44.1 kHz and above, less at lower rates. More than
            --  288 kbit/s at 48 kHz does not fit into the packets.
            Plan.Bit_Rate := Fitting_Rate
              (Want.Bit_Rate, Usual => Natural'Min (64_000, 8_000 + Want.Sample_Rate * 5 / 4) * Want.Channels,
               Least => 8_000 * Want.Channels, Most => Want.Sample_Rate * 6 * Want.Channels);
            Item.Coder := new Parts.AAC.AAC_Encoder;
         when Audiolib.Vorbis =>
            if Want.Sample_Rate not in 8_000 .. 192_000 or else Want.Channels > 8
              or else Want.Block_Frames /= 0
            then
               Refuse (D.Generic_Unsupported,
                       "the Vorbis encoder has rates from 8000 to 192000, up to 8 channels and its own blocks",
                       Unsupported_Feature);
               return;
            end if;
            Plan.Block_Frames := Parts.Vorbis.Portion;
            if Named then
               Match (Want.Positions, Internal.Codecs.Vorbis.Positions (Want.Channels), Want.Channels, Item.Order,
                      Found);
               if not Found then
                  Refuse (D.Generic_Unsupported, "Vorbis has no order for these loudspeakers", Unsupported_Feature);
                  return;
               end if;
            end if;
            Plan.Bit_Rate := Fitting_Rate
              (Want.Bit_Rate, Usual => Natural'Min (64_000, 8_000 + Want.Sample_Rate * 5 / 4) * Want.Channels,
               Least => 12_000 * Want.Channels, Most => Want.Sample_Rate * 6 * Want.Channels);
            Item.Coder := new Parts.Vorbis.Vorbis_Encoder;
         when Audiolib.Opus =>
            if Want.Sample_Rate not in 8_000 .. 192_000 or else Want.Channels > 8
              or else Want.Block_Frames not in 0 | 960
            then
               Refuse (D.Generic_Unsupported,
                       "the Opus encoder has rates from 8000 to 192000, up to 8 channels and packets of 20 ms",
                       Unsupported_Feature);
               return;
            end if;
            Plan.Block_Frames := Parts.Opus.Portion;
            if Named then
               Match (Want.Positions, Internal.Codecs.Vorbis.Positions (Want.Channels), Want.Channels, Item.Order,
                      Found);
               if not Found then
                  Refuse (D.Generic_Unsupported, "Opus has no order for these loudspeakers", Unsupported_Feature);
                  return;
               end if;
            end if;
            Plan.Bit_Rate := Fitting_Rate
              (Want.Bit_Rate, Usual => (if Want.Channels = 1 then 64_000 else 48_000 * Want.Channels),
               Least => 8_000 * Want.Channels, Most => 250_000 * Want.Channels);
            Item.Coder := new Parts.Opus.Opus_Encoder;
         when others =>
            Item.Coder := new Parts.PCM.PCM_Encoder;
      end case;
      if Byte_Count (Plan.Block_Frames) * (Byte_Count (Plan.Channels) * 8 + 64) > Bounds.Max_Decoder_Memory then
         Parts.Free (Item.Coder);
         Refuse (D.Generic_Limit, "the encoder would need more than Max_Decoder_Memory", Over_Limit);
         return;
      end if;
      Item.Lossy := Lossy (Want.Codec);
      Item.Float := Item.Lossy
        or else (Want.Codec = Audiolib.PCM and then Want.Layout.Kind = PCM_Layouts.IEEE_Float);
      Item.Want := Plan;
      Item.Rooms := new Parts.Channel_Rooms (1 .. Want.Channels);
      for R of Item.Rooms.all loop
         if Item.Float then
            R.Values := new Buffers.Float_Samples'(0 .. Plan.Block_Frames - 1 => 0.0);
         else
            R.Integers := new Buffers.Integer_Samples'(0 .. Plan.Block_Frames - 1 => 0);
         end if;
      end loop;
      Item.Coder.Configure (Plan);
      Status := Ok;
   exception
      when Storage_Error =>
         Finalize (Item);
         Refuse (D.Out_Of_Memory_Condition, "the encoder", Out_Of_Memory);
   end Configure;

   --  Give a packet away. The last one stands only for the sound that is left.
   procedure Hand_Over
     (Item : in out Encoder; Packet : Byte_Array;
      Receive : not null access procedure (Packet : Byte_Array; Frames : Natural))
   is
      Left   : constant Frame_Count :=
        Item.Coder.Coded_Frames (Item.Total) + Frame_Count (Item.Coder.Lead_In) - Item.Told;
      Frames : constant Natural := Natural (Frame_Count'Min (Left, Frame_Count (Item.Coder.Packet_Frames)));
   begin
      Item.Told := Item.Told + Frame_Count (Frames);
      Receive (Packet, Frames);
   end Hand_Over;

   --  Give away the packets that the encoder still has.
   procedure Give_Rest
     (Item : in out Encoder; Final : Boolean;
      Receive : not null access procedure (Packet : Byte_Array; Frames : Natural)) is
   begin
      loop
         declare
            Output : Internal.Bit_Writers.Writer;
            Done   : Boolean;
         begin
            Output.Start;
            Item.Coder.Continue (Final, Output, Done);
            exit when Done;
            Hand_Over (Item, Output.Data, Receive);
         end;
      end loop;
   end Give_Rest;

   --  Encode the samples that have been collected.
   procedure Encode_Block
     (Item : in out Encoder; Receive : not null access procedure (Packet : Byte_Array; Frames : Natural))
   is
      Output : Internal.Bit_Writers.Writer;
      Frames : constant Positive := Item.Filled;
   begin
      Output.Start;
      Item.Coder.Encode (Item.Rooms.all, Frames, Output);
      Item.Filled := 0;
      if Output.Length_In_Bits > 0 then
         Hand_Over (Item, Output.Data, Receive);
      end if;
      Give_Rest (Item, Final => False, Receive => Receive);
   end Encode_Block;

   --  What a lossy encoder gets for a sample: numbers far beyond full scale (16 is 24 dB above it) are no sound.
   function Audible (Value : Long_Float) return Long_Float is
     (Long_Float'Max (-16.0, Long_Float'Min (16.0, Value)));

   procedure Encode
     (Item    : in out Encoder;
      Sound   : Buffers.Buffer;
      Receive : not null access procedure (Packet : Byte_Array; Frames : Natural);
      Status  : out Status_Code)
   is
      Count : constant Natural := Sound.Frames;
      Taken : Natural := 0;
      Part  : Positive;
   begin
      if Item.Coder = null or else Item.Ended then
         Status := Invalid_State;
         return;
      elsif Count = 0 then
         Status := Ok;
         return;
      elsif Sound.Channels /= Item.Want.Channels
        or else (not Item.Float
                 and then (Sound.Kind /= Descriptions.Integer_Samples or else Sound.Bits /= Item.Want.Bits))
      then
         D.Add (Item.Diags, D.Generic_Unsupported, D.Error,
                "the sound has other channels or other samples than the encoder was configured for");
         Status := Invalid_Argument;
         return;
      end if;
      while Taken < Count loop
         Part := Positive'Min (Count - Taken, Item.Want.Block_Frames - Item.Filled);
         for C in Item.Rooms'Range loop
            if Item.Float then
               for K in 0 .. Part - 1 loop
                  Item.Rooms (C).Values (Item.Filled + K) :=
                    (if not Sound.Is_Number (Item.Order (C), Taken + K) then 0.0
                     elsif Item.Lossy then Audible (Sound.Normalised_Sample (Item.Order (C), Taken + K))
                     else Sound.Normalised_Sample (Item.Order (C), Taken + K));
               end loop;
            else
               for K in 0 .. Part - 1 loop
                  Item.Rooms (C).Integers (Item.Filled + K) := Sound.Integer_Sample (Item.Order (C), Taken + K);
               end loop;
            end if;
         end loop;
         Item.Filled := Item.Filled + Part;
         Item.Total := Item.Total + Frame_Count (Part);
         Taken := Taken + Part;
         if Item.Filled = Item.Want.Block_Frames then
            Encode_Block (Item, Receive);
         end if;
      end loop;
      Status := Ok;
   end Encode;

   procedure Finish
     (Item    : in out Encoder;
      Receive : not null access procedure (Packet : Byte_Array; Frames : Natural);
      Status  : out Status_Code) is
   begin
      if Item.Coder = null or else Item.Ended then
         Status := Invalid_State;
         return;
      end if;
      if Item.Filled > 0 then
         Encode_Block (Item, Receive);
      end if;
      Give_Rest (Item, Final => True, Receive => Receive);
      Item.Ended := True;
      Status := Ok;
   end Finish;

   function Setup (Item : Encoder) return Byte_Array is
     (if Item.Coder = null then [1 .. 0 => 0] else Item.Coder.Setup);

   function Packet_Frames (Item : Encoder) return Natural is
     (if Item.Coder = null then 0 else Item.Coder.Packet_Frames);

   function Lead_In (Item : Encoder) return Natural is (if Item.Coder = null then 0 else Item.Coder.Lead_In);

   function Total_Frames (Item : Encoder) return Frame_Count is (Item.Total);

   function Diagnostics (Item : Encoder) return Audiolib.Diagnostics.Diagnostic_List is (Item.Diags);

end Audiolib.Encoders;
