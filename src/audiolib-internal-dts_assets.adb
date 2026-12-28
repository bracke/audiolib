with Audiolib.Internal.MSB_Bits;

package body Audiolib.Internal.DTS_Assets is

   use type Interfaces.Unsigned_16;
   use type Interfaces.Unsigned_32;

   function Check (Data : Byte_Array) return Interfaces.Unsigned_16 is
      Result : Interfaces.Unsigned_16 := 16#FFFF#;
   begin
      for Item of Data loop
         Result := Result xor Interfaces.Shift_Left (Interfaces.Unsigned_16 (Item), 8);
         for Bit in 1 .. 8 loop
            Result :=
              (if (Result and 16#8000#) /= 0 then Interfaces.Shift_Left (Result, 1) xor 16#1021#
               else Interfaces.Shift_Left (Result, 1));
         end loop;
      end loop;
      return Result;
   end Check;

   --  The channels of a loudspeaker mask: some of its bits stand for a pair.
   function Channels_Of (Mask : Interfaces.Unsigned_32) return Natural is
      Pairs  : constant Interfaces.Unsigned_32 := 16#AE66#;
      Result : Natural := 0;
      Bit    : Interfaces.Unsigned_32;
   begin
      for K in 0 .. 15 loop
         Bit := Interfaces.Shift_Left (1, K);
         if (Mask and Bit) /= 0 then
            Result := Result + (if (Pairs and Bit) /= 0 then 2 else 1);
         end if;
      end loop;
      return Result;
   end Channels_Of;

   function Ones (Item : Interfaces.Unsigned_32) return Natural is
      Result : Natural := 0;
   begin
      for K in 0 .. 31 loop
         Result := Result + Natural (Interfaces.Shift_Right (Item, K) and 1);
      end loop;
      return Result;
   end Ones;

   procedure Parse
     (Data : Byte_Array; From : Byte_Offset; Static_Mapped : in out Boolean; Item : out Asset; Result : out Problem)
   is
      Reader : MSB_Bits.Reader;

      function Get (Count : Natural) return Interfaces.Unsigned_32 is
         Value : Interfaces.Unsigned_32;
      begin
         MSB_Bits.Read (Reader, Data, Count, Value);
         return Value;
      end Get;

      function Number (Count : Natural) return Natural is (Natural (Get (Count))) with Pre => Count <= 30;
      function Flag return Boolean is (Get (1) = 1);

      --  Pass over Count bits; no more than the data hold are read.
      procedure Skip (Count : Natural) is
         Left    : Natural := Count;
         Ignored : Interfaces.Unsigned_32;
      begin
         while Left > 0 and then not MSB_Bits.Overrun (Reader) loop
            Ignored := Get (Natural'Min (Left, 32));
            Left := Left - Natural'Min (Left, 32);
         end loop;
      end Skip;

      type Count_List is array (0 .. 7) of Natural;

      Index        : Natural;
      Wide         : Boolean;
      Header_Bytes : Natural;
      Size_Bits    : Positive;
      Static       : Boolean;
      Mixed        : Boolean := False;
      Mixes        : Natural := 0;
      Mix_Channels : Count_List := [others => 0];
      Asset_Bytes  : Natural;

      --  The static description of the asset: its languages, channels and loudspeakers.
      procedure Read_Static (Channels : out Natural; Stereo_Inside, Six_Inside : out Boolean) is
         Mask_Bits : Natural := 0;
         Remaps    : Natural;
         Speakers  : Count_List := [others => 0];
         Decoded   : Natural;
      begin
         Skip (if Flag then 4 else 0);
         Skip (if Flag then 24 else 0);
         if Flag then
            Skip (8 * (Number (10) + 1));
         end if;
         Skip (9);                                   --  the resolution and the highest sampling rate
         Channels := Number (8) + 1;
         Stereo_Inside := False;
         Six_Inside := False;
         Static_Mapped := Flag;
         if not Static_Mapped then
            Skip (3);
            return;
         end if;
         Stereo_Inside := Channels > 2 and then Flag;
         Six_Inside := Channels > 6 and then Flag;
         if Flag then
            Mask_Bits := 4 * (Number (2) + 1);
            Skip (Mask_Bits);
         end if;
         Remaps := Number (3);
         for K in 0 .. Remaps - 1 loop
            Speakers (K) := Channels_Of (Get (Mask_Bits));
         end loop;
         for K in 0 .. Remaps - 1 loop
            Decoded := Number (5) + 1;
            for S in 1 .. Speakers (K) loop
               Skip (5 * Ones (Get (Decoded)));
            end loop;
         end loop;
      end Read_Static;

      --  The levels for mixing with other sound, which are not applied.
      procedure Read_Mixing (Channels : Natural; Stereo_Inside, Six_Inside : Boolean) is
         Sources : constant Natural :=
           Channels + (if Six_Inside then 6 else 0) + (if Stereo_Inside then 2 else 0);
      begin
         Skip (7);
         Skip (if Number (2) = 3 then 8 else 3);
         if Flag then
            for K in 0 .. Mixes - 1 loop
               Skip (6 * Mix_Channels (K));
            end loop;
         else
            Skip (6 * Mixes);
         end if;
         for K in 0 .. Mixes - 1 loop
            for S in 1 .. Sources loop
               exit when MSB_Bits.Overrun (Reader);
               Skip (6 * Ones (Get (Mix_Channels (K))));
            end loop;
         end loop;
      end Read_Mixing;

      procedure Read_Lossless is
         Delay_Bits : Positive;
      begin
         Item.Parts (Lossless).Bytes := Number (Size_Bits) + 1;
         Item.Sync_Known := Flag;
         if Item.Sync_Known then
            Skip (4);
            Delay_Bits := Number (5) + 1;
            Item.Sync_Delay := Natural (Interfaces.Unsigned_32'Min (Get (Delay_Bits), 2 ** 16));
            Item.Sync_Place := Number (Size_Bits);
         end if;
      end Read_Lossless;

      procedure Read_Low_Bit_Rate is
      begin
         Item.Parts (Low_Bit_Rate).Bytes := Number (14) + 1;
         Skip (if Flag then 2 else 0);
      end Read_Low_Bit_Rate;

      procedure Read_Descriptor is
         Channels      : Natural := 0;
         Stereo_Inside : Boolean := False;
         Six_Inside    : Boolean := False;
         Compressed    : Boolean;
         Parts         : Interfaces.Unsigned_32;

         function Has (Bit : Natural) return Boolean is ((Parts and Interfaces.Shift_Left (1, Bit)) /= 0);
      begin
         Skip (12);                                  --  the length of the descriptor and the asset's number
         if Static then
            Read_Static (Channels, Stereo_Inside, Six_Inside);
         end if;
         Item.Mapped := Static_Mapped;
         Compressed := Flag;
         Skip (if Compressed then 8 else 0);
         Skip (if Flag then 5 else 0);
         Skip (if Compressed and then Stereo_Inside then 8 else 0);
         if Mixed and then Flag then
            Read_Mixing (Channels, Stereo_Inside, Six_Inside);
         end if;
         case Number (2) is
            when 0 =>
               Parts := Get (12);
               if Has (4) then
                  Item.Parts (Substream_Core).Bytes := Number (14) + 1;
                  Skip (if Flag then 2 else 0);
               end if;
               if Has (5) then
                  Item.Parts (Higher_Resolution).Bytes := Number (14) + 1;
               end if;
               if Has (6) then
                  Item.Parts (More_Channels).Bytes := Number (14) + 1;
               end if;
               if Has (7) then
                  Item.Parts (Double_Rate).Bytes := Number (12) + 1;
               end if;
               if Has (8) then
                  Read_Low_Bit_Rate;
               end if;
               if Has (9) then
                  Read_Lossless;
               end if;
               Skip (if Has (10) then 16 else 0);
               Skip (if Has (11) then 16 else 0);
            when 1 => Read_Lossless;
            when 2 => Read_Low_Bit_Rate;
            when others => null;                     --  an unknown codec
         end case;
         if Item.Parts (Lossless).Bytes > 0 then
            Item.Stream := Number (3);
         end if;
      end Read_Descriptor;

      Place : Byte_Offset;
      Left  : Natural;
   begin
      Item := (others => <>);
      Result := Truncated;
      if From > Data'Last or else Data'Last - From + 1 < 10 then
         return;
      end if;
      MSB_Bits.Start (Reader, Data, From);
      if Get (32) /= 16#6458_2025# then
         Result := No_Substream;
         return;
      end if;
      Skip (8);
      Index := Number (2);
      Wide := Flag;
      Header_Bytes := Number (if Wide then 12 else 8) + 1;
      Size_Bits := (if Wide then 20 else 16);
      Item.Bytes := Number (Size_Bits) + 1;
      if Data'Last - From + 1 < Byte_Offset (Item.Bytes) then
         return;
      elsif Header_Bytes not in 10 .. Item.Bytes then
         Result := Bad_Sizes;
         return;
      elsif Check (Data (From + 5 .. From + Byte_Offset (Header_Bytes) - 1)) /= 0 then
         Result := Bad_Checksum;
         return;
      end if;
      Static := Flag;
      if Static then
         Skip (5);                                   --  the clock and the duration
         Skip (if Flag then 36 else 0);
         if Number (3) > 0 or else Number (3) > 0 then
            Result := Several_Assets;
            return;
         end if;
         Skip (8 * Ones (Get (Index + 1)));
         Mixed := Flag;
         if Mixed then
            Skip (2);
            declare
               Mask_Bits : constant Positive := 4 * (Number (2) + 1);
            begin
               Mixes := Number (2) + 1;
               for K in 0 .. Mixes - 1 loop
                  Mix_Channels (K) := Channels_Of (Get (Mask_Bits));
               end loop;
            end;
         end if;
      end if;
      Asset_Bytes := Number (Size_Bits) + 1;
      if Asset_Bytes > Item.Bytes - Header_Bytes then
         Result := Bad_Sizes;
         return;
      end if;
      Read_Descriptor;
      if MSB_Bits.Overrun (Reader)
        or else MSB_Bits.Byte_Position (Reader) > From + Byte_Offset (Header_Bytes)
      then
         Result := Bad_Sizes;
         return;
      end if;
      Place := From + Byte_Offset (Header_Bytes);
      Left := Asset_Bytes;
      for Part of Item.Parts loop
         if Part.Bytes > Left then
            Result := Bad_Sizes;
            return;
         elsif Part.Bytes > 0 then
            Part.First := Place;
            Place := Place + Byte_Offset (Part.Bytes);
            Left := Left - Part.Bytes;
         end if;
      end loop;
      Result := No_Problem;
   end Parse;

end Audiolib.Internal.DTS_Assets;
