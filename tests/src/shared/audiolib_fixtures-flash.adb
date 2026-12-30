with Ada.Unchecked_Conversion;
with Audiolib_Fixtures.Oracle;

package body Audiolib_Fixtures.Flash is

   use Interfaces;
   use type Ada.Streams.Stream_Element;
   use type Ada.Streams.Stream_Element_Offset;

   function Bits_Of is new Ada.Unchecked_Conversion (IEEE_Float_32, Unsigned_32);

   Signal_Frames : constant := 6_000;
   Block_Bytes   : constant := 64;

   function C (Name : String; Kind : Case_Kind; Code_Bits, Channels, Rate : Positive;
               Stream_Digest, PCM_Digest : String)
               return Case_Info is
     (Name => new String'(Name), Kind => Kind, Code_Bits => Code_Bits, Channels => Channels, Rate => Rate,
      Stream_Digest => new String'(Stream_Digest), PCM_Digest => new String'(PCM_Digest));

   Table : constant Case_Array :=
     [C ("flash_adpcm_2_mono", ADPCM, 2, 1, 11_025,
         "ca8f52de5342082a13f9f828b7ddb3b62ca6868e328ddd72e611a77dd6bbe05b",
         "2bca76546b2e491f310117e11f0a22e04f7c07389e3465d248f8b3b349da6632"),
      C ("flash_adpcm_2_stereo", ADPCM, 2, 2, 44_100,
         "deb6f65d46a52613b0376cf1fcecb6d5362aa384155140db726e4ec485af2be5",
         "0f18f5a0e47eee16825468fd39d2aed71351972817e42d21478f942151b30ba3"),
      C ("flash_adpcm_3_mono", ADPCM, 3, 1, 22_050,
         "3c9fb3c3a4bc5ecdf659511b8913f8ad3afa1846fc1732e21bc485163a552dec",
         "ac70e0acf2bbf345abd87f89a7fe4c37146b698722d15fdf16d9985ba0852394"),
      C ("flash_adpcm_3_stereo", ADPCM, 3, 2, 22_050,
         "7bd0f11f10ed705f83dc5d65b7ee9f8d5a9782fc4717a5d5457bb01e9df750b6",
         "d123714b135c9a3abedac207cdb69232c379f28d47c21a9dcccbbab6c078316d"),
      C ("flash_adpcm_4_mono", ADPCM, 4, 1, 44_100,
         "6d4c3a6ba31e47cc764a6d6407ae43860aa2b0ed4bd28ff37e9d324701af2781",
         "8fa8dae7d66a4dbdb00a8a6ba6d3f0f618254371ecdb66349f34bd7880e894fb"),
      C ("flash_adpcm_4_stereo", ADPCM, 4, 2, 11_025,
         "faadbd080b97da68287ebe88fb8c18c440924ae19214dcb1212514a7a9559041",
         "5b4a57c01b19274f85a5e6bab7b4f8c2e6a2f7e02006c9a9bebb457014e96707"),
      C ("flash_adpcm_5_mono", ADPCM, 5, 1, 44_100,
         "7eac8dfa68270a5d35d39e89b27f56314caa378daac66107a3dfb8e85a42d1a9",
         "c60a4596d52cef42d81013cd486c5cb5a44c1039f3def74e2539ce5ad331c95f"),
      C ("flash_adpcm_5_stereo", ADPCM, 5, 2, 44_100,
         "ef6c7b6c6ddff3874dc49d36ba414a2f2acd297e6fdc0614f57b1cf54a698327",
         "1010726396a2befb7b6c6ceeaacba2f367674333d5071b80b16a5d6c58111f77"),
      C ("nellymoser_coded", Coded, 1, 1, 22_050,
         "629459e4d146a96ca402f7bad134e92829b1945e8e97709ca0eb23f6fb6a5258",
         "8e7b284076277a2e6b73d77ca1c3bb22850903a7c3d41786826bc62c4e78b605"),
      C ("nellymoser_noisy", Noisy, 1, 1, 44_100,
         "d0c943a5bc8c3eb67fe511a4fdbb07b1deea8ed55ed789482a8837399ba8455c",
         "1552487f810d1e98c1b2bbe626620d5dfe7bc94c24b4aad8aa65caae4ff1e343"),
      C ("nellymoser_8000", Encoded, 1, 1, 8_000,
         "19e0ef37a872c8d89d47c50859a9a5221335ba6e2587bb0711dd142e4327d652",
         "cf98b6282fd89321728530edacb52582443dcbfa3700718a94f0cad86996c28f"),
      C ("nellymoser_22050", Encoded, 1, 1, 22_050,
         "0459fbf05002ede0ace4b7c9ec786752c654f7e0f0a35883ded38ba55741ba33",
         "d6747080af1fb068c88eb409d1739df21b3decc211284b91d4f6ca98af0da965")];

   function Cases return Case_Array is (Table);

   --  The first 116 bits of blocks, the energies of the bands, whose lines all get a code.
   subtype Header_Text is String (1 .. 29);
   Headers : constant array (1 .. 12) of Header_Text :=
     ["941cead2b073a10852b1ab9d293d8", "8c65084a528c25184a518c2508c8b", "8ca518c6328423094250942109409",
      "8c65284a31942328c250846329466", "9421294652842129425194650844e", "8ba6f8c2119428f9c1efa420f9d18",
      "9c6707ce5194a2f7bdf29be4f9c37", "8c6518c671849f08be5394a529bfd", "8423184a32846529421184a12841d",
      "8ce148c5ed8d64e8c6af73e927b4c", "9ce719ce137be5284df083e5294ab", "8ca5293e509c2328c9ef7cdf09453"];

   function Digit (Item : Character) return Unsigned_8 is
     (if Item in '0' .. '9' then Character'Pos (Item) - Character'Pos ('0')
      else Character'Pos (Item) - Character'Pos ('a') + 10);

   function Packets (Item : Case_Info) return Packet_Lists.Vector is
      State  : Unsigned_32 := Unsigned_32 (Item.Code_Bits * 16 + Item.Channels * 4 + Case_Kind'Pos (Item.Kind));
      Result : Packet_Lists.Vector;

      function Next (Bound : Positive) return Natural is
      begin
         State := State * 1_103_515_245 + 12_345;
         return Natural (Shift_Right (State, 8) mod Unsigned_32 (Bound));
      end Next;

      function Random_Bytes (Length : Positive) return Byte_Array is
      begin
         return Bytes : Byte_Array (1 .. Ada.Streams.Stream_Element_Offset (Length)) do
            for B of Bytes loop
               B := Byte (Next (256));
            end loop;
         end return;
      end Random_Bytes;
   begin
      case Item.Kind is
         when ADPCM =>
            --  Short packets, and some of more than 4096 frames, after which the samples are stated anew.
            for K in 1 .. 12 loop
               declare
                  Packet : Byte_Array :=
                    Random_Bytes (if K mod 4 = 0 then 5_500 else 3 * Item.Channels + 1 + Next (400));
               begin
                  Packet (1) := Byte ((Item.Code_Bits - 2) * 64) + Packet (1) mod 64;
                  Result.Append (Packet);
               end;
            end loop;
         when Coded =>
            for K in 1 .. 2 * Headers'Last loop
               declare
                  Packet : Byte_Array := Random_Bytes (Block_Bytes);
                  Head   : Header_Text renames Headers ((K - 1) mod Headers'Last + 1);
                  Value  : Unsigned_8;
               begin
                  --  The last digit has the lowest bits.
                  for D in 0 .. Header_Text'Last - 1 loop
                     Value := Digit (Head (Header_Text'Last - D));
                     declare
                        At_Byte : Byte renames Packet (1 + Ada.Streams.Stream_Element_Offset (D / 2));
                     begin
                        At_Byte := (if D mod 2 = 0 then At_Byte / 16 * 16 + Byte (Value)
                                    else At_Byte mod 16 + 16 * Byte (Value));
                     end;
                  end loop;
                  Result.Append (Packet);
               end;
            end loop;
         when Noisy =>
            --  Neighbouring bands of nearly equal energy keep the levels within reason.
            for K in 1 .. 16 loop
               declare
                  Packet : Byte_Array := Random_Bytes (2 * Block_Bytes);
                  Place  : Natural;
                  Value  : Natural;
               begin
                  for Block in 0 .. 1 loop
                     Place := Block * 8 * Block_Bytes + 6;
                     for Band in 2 .. 23 loop
                        Value := 15 + Next (5);
                        for Bit in 0 .. 4 loop
                           declare
                              At_Byte : Byte renames Packet (1 + Ada.Streams.Stream_Element_Offset (Place / 8));
                              Weight  : constant Byte := 2 ** (Place mod 8);
                           begin
                              At_Byte := (At_Byte and not Weight)
                                or (if Value / 2 ** Bit mod 2 = 1 then Weight else 0);
                           end;
                           Place := Place + 1;
                        end loop;
                     end loop;
                  end loop;
                  Result.Append (Packet);
               end;
            end loop;
         when Encoded =>
            null;
      end case;
      return Result;
   end Packets;

   function File_Of (Item : Case_Info; List : Packet_Lists.Vector) return Byte_Array is
      B     : Builder;
      Flags : constant Natural :=
        (case Item.Kind is
            when ADPCM  => 16 + (if Item.Rate = 11_025 then 4 elsif Item.Rate = 22_050 then 8 else 12) + 2
                           + Item.Channels - 1,
            when others => (if Item.Rate = 8_000 then 80 + 2
                            else 96 + (if Item.Rate = 22_050 then 8 else 12) + 2));

      procedure U24 (Value : Natural) is
      begin
         B.U8 (Value / 2 ** 16);
         B.U16_BE (Value mod 2 ** 16);
      end U24;
      Time : Natural := 0;
   begin
      B.Text ("FLV");
      B.U8 (1);
      B.U8 (4);
      B.U32_BE (9);
      B.U32_BE (0);
      for Packet of List loop
         B.U8 (8);
         U24 (Packet'Length + 1);
         U24 (Time);
         B.U32_BE (0);
         B.U8 (Flags);
         B.Bytes (Packet);
         B.U32_BE (Packet'Length + 12);
         Time := Time + 20;
      end loop;
      return B.To_Array;
   end File_Of;

   function Packets_In (File : Byte_Array) return Packet_Lists.Vector is
      Place  : Ada.Streams.Stream_Element_Offset := File'First + 13;
      Length : Ada.Streams.Stream_Element_Offset;
      Result : Packet_Lists.Vector;
   begin
      while Place + 11 <= File'Last loop
         Length := (Ada.Streams.Stream_Element_Offset (File (Place + 1)) * 256
                    + Ada.Streams.Stream_Element_Offset (File (Place + 2))) * 256
           + Ada.Streams.Stream_Element_Offset (File (Place + 3));
         if File (Place) = 8 and then Length > 1 then
            Result.Append (File (Place + 12 .. Place + 10 + Length));
         end if;
         Place := Place + 15 + Length;
      end loop;
      return Result;
   end Packets_In;

   function Signal_WAV (Item : Case_Info) return Byte_Array is
      B     : Builder;
      Bytes : constant Natural := Signal_Frames * 4;
   begin
      B.Text ("RIFF");
      B.U32_LE (Unsigned_32 (36 + Bytes));
      B.Text ("WAVEfmt ");
      B.U32_LE (16);
      B.U16_LE (3);
      B.U16_LE (1);
      B.U32_LE (Unsigned_32 (Item.Rate));
      B.U32_LE (Unsigned_32 (Item.Rate * 4));
      B.U16_LE (4);
      B.U16_LE (32);
      B.Text ("data");
      B.U32_LE (Unsigned_32 (Bytes));
      for N in 0 .. Signal_Frames - 1 loop
         B.U32_LE (Bits_Of (IEEE_Float_32 (Oracle.Signal (1, N, Item.Rate))));
      end loop;
      return B.To_Array;
   end Signal_WAV;

end Audiolib_Fixtures.Flash;
