package body Audiolib_Fixtures.ALAC is

   use Interfaces;
   use type Byte;
   use type Ada.Streams.Stream_Element_Offset;
   subtype Offset is Ada.Streams.Stream_Element_Offset;

   type Numbers is array (Natural range <>) of Integer_64;

   function Signal (Channel : Positive; Frame : Natural; Bits : Positive) return Integer_64 is
      Half   : constant Integer_64 := 2 ** (Bits - 1);
      Period : constant Positive := 80 + 13 * Channel;
      Phase  : constant Integer_64 := Integer_64 (abs (Frame mod Period - Period / 2));  --  0 .. Period / 2
      Smooth : constant Integer_64 := Phase * Half / Integer_64 (Period) - Half / 4;
   begin
      return
        (case (Frame + 50 * Channel) mod 1_000 is
            when 0 .. 399   => Smooth,
            when 400 .. 599 => 0,
            when 600 .. 699 => Integer_Signal (Channel, Frame, 4),
            when 700 .. 749 => Integer_Signal (Channel, Frame, Bits),
            when 750 .. 899 => (if Frame mod 37 = 0 then -1 elsif Frame mod 41 = 0 then 1 else 0),
            when others     => Smooth + Integer_Signal (Channel, Frame, Bits - 6));
   end Signal;

   function Random_Shape (Seed : Positive) return Shape is
      State : Unsigned_64 := Unsigned_64 (Seed) * 16#9E37_79B9_7F4A_7C15#;

      --  A number in 0 .. Count - 1.
      function Pick (Count : Positive) return Natural is
      begin
         --  Xorshift.
         State := State xor Shift_Left (State, 13);
         State := State xor Shift_Right (State, 7);
         State := State xor Shift_Left (State, 17);
         return Natural (Shift_Right (State, 32) mod Unsigned_64 (Count));
      end Pick;

      type Depth_List is array (0 .. 3) of Positive;
      Depths : constant Depth_List := [16, 20, 24, 32];
      Result : Shape;
   begin
      Result.Bits := Depths (Pick (4));
      Result.Channels := 1 + Pick (8);
      Result.Low_Bytes := (if Result.Bits = 32 then 1 + Pick (2) elsif Result.Bits = 24 then Pick (3) else 0);
      Result.Order := Pick (32);
      Result.Shift := 1 + Pick (13);
      Result.Twice := Pick (3) = 0;
      Result.Factor := Pick (8);
      Result.Weight := (if Pick (2) = 0 then 0 else Pick (256) - 128);
      Result.Weight_Shift := Pick (8);
      Result.Raw := Pick (10) = 0;
      Result.Extras := Pick (4) = 0;
      if Pick (2) = 0 then
         Result.Mean_Factor := Pick (256);
         Result.First_Mean := Pick (256);
         Result.Max_Parameter := 1 + Pick (20);
      end if;
      Result.Frame_Length := 200 + Pick (900);
      return Result;
   end Random_Shape;

   function Cookie (Item : Shape; Rate : Positive := 48_000) return Byte_Array is
      B : Builder;
   begin
      B.U32_BE (Unsigned_32 (Item.Frame_Length));
      B.U8 (0);
      B.U8 (Item.Bits);
      B.U8 (Item.Mean_Factor);
      B.U8 (Item.First_Mean);
      B.U8 (Item.Max_Parameter);
      B.U8 (Item.Channels);
      B.U16_BE (255);
      B.U32_BE (0);
      B.U32_BE (0);
      B.U32_BE (Unsigned_32 (Rate));
      return B.To_Array;
   end Cookie;

   --  Bits, the most significant first.
   type Bit_Writer is record
      Bytes : Builder;
      Last  : Natural := 0;  --  the bits of the byte not yet written
      Count : Natural := 0;
   end record;

   procedure Put (B : in out Bit_Writer; Value : Unsigned_64; Width : Natural) is
   begin
      for K in reverse 0 .. Width - 1 loop
         B.Last := 2 * B.Last + Natural (Shift_Right (Value, K) and 1);
         B.Count := B.Count + 1;
         if B.Count = 8 then
            B.Bytes.U8 (B.Last);
            B.Last := 0;
            B.Count := 0;
         end if;
      end loop;
   end Put;

   procedure Put_Signed (B : in out Bit_Writer; Value : Integer_64; Width : Natural) is
   begin
      Put (B, Unsigned_64'Mod (Value), Width);
   end Put_Signed;

   function Floor_Div (Value : Integer_64; Count : Natural) return Integer_64 is
     ((Value - Value mod 2 ** Count) / 2 ** Count);

   --  Value as a number of Width bits.
   function Folded (Value : Integer_64; Width : Positive) return Integer_64 is
     ((Value + 2 ** (Width - 1)) mod 2 ** Width - 2 ** (Width - 1));

   --  Write Value with the entropy code of Parameter bits.
   procedure Put_Number (B : in out Bit_Writer; Value : Unsigned_64; Parameter : Positive; Unit : Unsigned_64;
                         Escape_Bits : Positive)
   is
      Ones : constant Unsigned_64 := Value / Unit;
      Rest : constant Unsigned_64 := Value mod Unit;
   begin
      if Ones >= 9 then
         Put (B, 2 ** 9 - 1, 9);
         Put (B, Value, Escape_Bits);
      else
         Put (B, 2 ** (Natural (Ones) + 1) - 2, Natural (Ones) + 1);
         if Rest = 0 then
            Put (B, 0, Parameter - 1);
         else
            Put (B, Rest + 1, Parameter);
         end if;
      end if;
   end Put_Number;

   procedure Put_Errors (B : in out Bit_Writer; Item : Shape; Errors : Numbers; Width : Positive) is
      Speed   : constant Unsigned_64 := Unsigned_64 (Item.Mean_Factor * Item.Factor / 4);
      Largest : constant Positive := Positive'Min (Item.Max_Parameter, 31);
      Mean    : Unsigned_64 := Unsigned_64 (Item.First_Mean);
      Biased  : Unsigned_64 := 0;
      N       : Natural := Errors'First;

      function Bits_Of (Value : Unsigned_64) return Natural is
         Result : Natural := 0;
      begin
         while 2 ** Result <= Value loop
            Result := Result + 1;
         end loop;
         return Result;
      end Bits_Of;

      K, Zeros : Natural;
      Code     : Unsigned_64;
   begin
      while N <= Errors'Last loop
         K := Natural'Min (Bits_Of (Mean / 512 + 3) - 1, Largest);
         Code := (if Errors (N) >= 0 then Unsigned_64 (2 * Errors (N)) else Unsigned_64 ((-2) * Errors (N) - 1));
         Put_Number (B, Code - Biased, K, 2 ** K - 1, Width);
         Mean := (if Code - Biased > 65_535 then 65_535 else Speed * Code + Mean - (Speed * Mean mod 2 ** 32) / 512)
           mod 2 ** 32;
         Biased := 0;
         N := N + 1;
         if Mean < 128 and then N <= Errors'Last then
            Zeros := 0;
            while N + Zeros <= Errors'Last and then Errors (N + Zeros) = 0 loop
               Zeros := Zeros + 1;
            end loop;
            K := 8 - Bits_Of (Mean) + Natural ((Mean + 16) / 64);
            Put_Number (B, Unsigned_64 (Zeros), K, (2 ** K - 1) and (2 ** Largest - 1), 16);
            N := N + Zeros;
            Biased := 1;
            Mean := 0;
         end if;
      end loop;
   end Put_Errors;

   type Coefficient_Array is array (0 .. 30) of Integer_64;

   function First_Coefficients (Shift : Natural) return Coefficient_Array is
     ([0 => 5 * 2 ** Shift / 4, 1 => -(2 ** Shift / 4), 2 => 7, 3 => -7, others => 1]);

   --  The prediction errors of Samples.
   function Errors_Of (Samples : Numbers; Item : Shape; Order : Natural; Width : Positive) return Numbers is
      Result : Numbers := Samples;
      Start  : constant Coefficient_Array := First_Coefficients (Item.Shift);
      Weights : Coefficient_Array := Start;
      Oldest, Sum, Left, Difference, Used : Integer_64;

      function Sign (Value : Integer_64) return Integer_64 is
        (if Value > 0 then 1 elsif Value < 0 then -1 else 0);
   begin
      if Order > 0 then
         for N in reverse 1 .. Samples'Last loop
            Result (N) := Folded (Samples (N) - Samples (N - 1), Width);
         end loop;
      end if;
      if Order in 1 .. 30 then
         for N in Order + 1 .. Samples'Last loop
            Oldest := Samples (N - Order - 1);
            Sum := 0;
            for K in 0 .. Order - 1 loop
               Sum := Sum + Weights (K) * (Samples (N - 1 - K) - Oldest);
            end loop;
            Result (N) := Folded
              (Samples (N) - Oldest - Floor_Div (Folded (Sum + 2 ** Item.Shift / 2, 32), Item.Shift), Width);
            Left := abs Result (N);
            for K in reverse 0 .. Order - 1 loop
               exit when Left <= 0;
               Difference := Samples (N - 1 - K) - Oldest;
               Weights (K) := Folded (Weights (K) + Sign (Difference) * Sign (Result (N)), 16);
               --  The size of the difference is rounded down for positive errors, its negative for the others.
               Used := (if Result (N) > 0 then Floor_Div (abs Difference, Item.Shift)
                        else -(Floor_Div (-(abs Difference), Item.Shift)));
               Left := Left - Integer_64 (Order - K) * Used;
            end loop;
         end loop;
      end if;
      if Item.Twice then
         for N in reverse 1 .. Samples'Last loop
            Result (N) := Folded (Result (N) - Result (N - 1), Width);
         end loop;
      end if;
      return Result;
   end Errors_Of;

   procedure Put_Element (B : in out Bit_Writer; Item : Shape; Channel, Count : Positive; First : Natural;
                          Frames : Positive)
   is
      Low   : constant Natural := 8 * Item.Low_Bytes;
      Width : constant Positive := Item.Bits - Low + Count - 1;
      type Plane_Array is array (1 .. Count) of Numbers (0 .. Frames - 1);
      Planes : Plane_Array;
   begin
      Put (B, Unsigned_64 (Channel - 1), 4);
      Put (B, 0, 12);
      Put (B, (if Frames /= Item.Frame_Length then 1 else 0), 1);
      Put (B, (if Item.Raw then 0 else Unsigned_64 (Item.Low_Bytes)), 2);
      Put (B, (if Item.Raw then 1 else 0), 1);
      if Frames /= Item.Frame_Length then
         Put (B, Unsigned_64 (Frames), 32);
      end if;
      if Item.Raw then
         for N in 0 .. Frames - 1 loop
            for C in 1 .. Count loop
               Put_Signed (B, Signal (Channel + C - 1, First + N, Item.Bits), Item.Bits);
            end loop;
         end loop;
         return;
      end if;
      Put (B, Unsigned_64 (if Count = 2 then Item.Weight_Shift else 0), 8);
      Put_Signed (B, (if Count = 2 then Integer_64 (Item.Weight) else 0), 8);
      for C in 1 .. Count loop
         Put (B, (if Item.Twice then 15 else 0), 4);
         Put (B, Unsigned_64 (Item.Shift), 4);
         Put (B, Unsigned_64 (Item.Factor), 3);
         declare
            Order : constant Natural := (if C = 1 or else Item.Order = 31 then Item.Order else Item.Order / 2);
            Start : constant Coefficient_Array := First_Coefficients (Item.Shift);
         begin
            Put (B, Unsigned_64 (Order), 5);
            for K in 0 .. Order - 1 loop
               Put_Signed (B, Start (K), 16);
            end loop;
         end;
      end loop;
      if Low > 0 then
         for N in 0 .. Frames - 1 loop
            for C in 1 .. Count loop
               Put_Signed (B, Signal (Channel + C - 1, First + N, Item.Bits), Low);
            end loop;
         end loop;
      end if;
      for C in 1 .. Count loop
         for N in 0 .. Frames - 1 loop
            Planes (C) (N) := Floor_Div (Signal (Channel + C - 1, First + N, Item.Bits), Low);
         end loop;
      end loop;
      if Count = 2 and then Item.Weight /= 0 then
         for N in 0 .. Frames - 1 loop
            declare
               Right      : constant Integer_64 := Planes (2) (N);
               Difference : constant Integer_64 := Planes (1) (N) - Right;
            begin
               Planes (1) (N) := Folded
                 (Right + Floor_Div (Integer_64 (Item.Weight) * Difference, Item.Weight_Shift), Width);
               Planes (2) (N) := Difference;
            end;
         end loop;
      end if;
      for C in 1 .. Count loop
         Put_Errors
           (B, Item,
            Errors_Of (Planes (C), Item, (if C = 1 or else Item.Order = 31 then Item.Order else Item.Order / 2), Width),
            Width);
      end loop;
   end Put_Element;

   function Packet (Item : Shape; First : Natural; Frames : Positive) return Byte_Array is
      type Count_List is array (Positive range <>) of Natural;
      Counts : constant Count_List (1 .. 5) :=
        (case Item.Channels is
            when 1      => [1, 0, 0, 0, 0],
            when 2      => [2, 0, 0, 0, 0],
            when 3      => [1, 2, 0, 0, 0],
            when 4      => [1, 2, 1, 0, 0],
            when 5      => [1, 2, 2, 0, 0],
            when 6      => [1, 2, 2, 1, 0],
            when 7      => [1, 2, 2, 1, 1],
            when others => [1, 2, 2, 2, 1]);
      B       : Bit_Writer;
      Channel : Positive := 1;
   begin
      for Count of Counts loop
         exit when Count = 0;
         if Item.Extras then
            --  Data of 3 bytes, aligned, and of 300; filling of 2 and of 20 bytes.
            Put (B, 4, 3);
            Put (B, 0, 4);
            Put (B, 1, 1);
            Put (B, 3, 8);
            while B.Count /= 0 loop
               Put (B, 0, 1);
            end loop;
            Put (B, 16#ABCDEF#, 24);
            Put (B, 4, 3);
            Put (B, 0, 5);
            Put (B, 255, 8);
            Put (B, 45, 8);
            for K in 1 .. 300 loop
               Put (B, 16#FF#, 8);
            end loop;
            Put (B, 6, 3);
            Put (B, 2, 4);
            Put (B, 16#FFFF#, 16);
            Put (B, 6, 3);
            Put (B, 15, 4);
            Put (B, 6, 8);
            for K in 1 .. 20 loop
               Put (B, 16#FF#, 8);
            end loop;
         end if;
         Put (B, (if Count = 2 then 1 elsif Item.Channels >= 6 and then Channel = Item.Channels then 3 else 0), 3);
         Put_Element (B, Item, Channel, Count, First, Frames);
         Channel := Channel + Count;
      end loop;
      Put (B, 7, 3);
      while B.Count /= 0 loop
         Put (B, 0, 1);
      end loop;
      return B.Bytes.To_Array;
   end Packet;

   function Random_Frames (Seed : Positive) return Positive is
     (if Seed mod 3 = 0 then 1 + Seed mod 190 else Random_Shape (Seed).Frame_Length);

   function Random_Packet (Seed : Positive) return Byte_Array is
     (Packet (Random_Shape (Seed), Random_First (Seed), Random_Frames (Seed)));

   function C (Name : String; Item : Shape; Digest : String) return Case_Info is
     (Name => new String'(Name), Shape => Item, Digest => new String'(Digest));

   Table : constant Case_Array :=
     [C ("mono_16", (Channels => 1, others => <>),
         "8fa1f5cee8f36a06a1d3994f139e167e89a9ab6a2b814d6b413f57618f3ef365"),
      C ("stereo_16_weighted", (Order => 8, Weight => 1, others => <>),
         "95a739bc5e7a0a964bc05f916ffeaea2b899c59ddc1616fd74460a7adcfe5f4a"),
      C ("stereo_16_twice", (Order => 2, Twice => True, others => <>),
         "dde110066386f375144d1ecfa4dce518b1027f3022759c819da06eaf2c96be88"),
      C ("stereo_16_plain", (Order => 0, others => <>),
         "20586d1c660b89e52696663ef5bbfb0d5aaa7bdb4915a8b3f1c4e25425090082"),
      C ("stereo_16_sum", (Order => 31, Weight => 3, others => <>),
         "b12af7513c168e05a0720cacc425cc6f61ec915f6a9e8e43b76106b89701ef84"),
      C ("stereo_16_coarse", (Order => 5, Shift => 1, Weight => 3, others => <>),
         "c1a867c03a9f49c5b2f5cd29e3533d3a2d2c4b89ce3fae3cd69ce4e8e5a7e323"),
      C ("stereo_20", (Bits => 20, Order => 16, Shift => 13, Weight => 2, others => <>),
         "fc80a9ff669ebd664593e177918c91703cc969b4c6953874cbc377d1f977f69f"),
      C ("mono_24_low", (Bits => 24, Channels => 1, Low_Bytes => 1, Order => 30, Shift => 7, others => <>),
         "5badef1d7639901331ddd990b2dfe152f7ba3ca82ac2db49631cd043bab66a69"),
      C ("stereo_24_low", (Bits => 24, Low_Bytes => 1, Order => 6, Weight => 3, others => <>),
         "4927020a9e105e4d719bfe44a5746c9d3c61bc17d292175d1a8238c763ede1ca"),
      C ("stereo_24_low_2", (Bits => 24, Low_Bytes => 2, Order => 6, others => <>),
         "edc0a7e01b41c5932e27bc1293336a92ddcc55f42db10cd059cf59c862017cff"),
      C ("surround_51_24", (Bits => 24, Channels => 6, Order => 5, others => <>),
         "53e2abf6937f834ee652c81fa003229d958480b393c957fec4233167ad154fb1"),
      C ("stereo_32_low", (Bits => 32, Low_Bytes => 2, Weight => 1, Weight_Shift => 1, others => <>),
         "fd57c4e979993924d044714da5693005361a17538cf39e28ea2b7b4b7e024c33"),
      C ("mono_32_low", (Bits => 32, Channels => 1, Low_Bytes => 1, Order => 12, others => <>),
         "e0a73ba2dca9de4853481afe727f4c6ec4848a574051d5eff02d379ba83b5d37"),
      C ("three_16_raw", (Channels => 3, Raw => True, others => <>),
         "9084b89cd52bc6912594dbe9f51f68d1034d9f460960abf4499095fd89d6dba2"),
      C ("four_24_raw", (Bits => 24, Channels => 4, Raw => True, others => <>),
         "a0b3dc42881fd509e9ac08616ab82b0a6b341a6fb4e912ad83934d53824200f8"),
      C ("five_16", (Channels => 5, Order => 7, Weight => 2, others => <>),
         "c80d998a72fc69921a654b10acc2ba13ba4b8de6221f948b44b5ad1412226352"),
      C ("seven_16", (Channels => 7, Order => 9, others => <>),
         "25fb272ce0828f75427e3b1420d258ff3af6a4e2a5534dc6b812010bb14f0f84"),
      C ("eight_24", (Bits => 24, Channels => 8, Low_Bytes => 1, Order => 4, Twice => True, Weight => 4, others => <>),
         "a722d56430d6f6d190465937579d2a454f3c8ee2838229cfe928bd4bdfc539a6"),
      C ("small_parameter", (Max_Parameter => 3, others => <>),
         "14a880034bda718448c037728fbf6959ecb6cd915c97a32c5913fd7c5792c5f4"),
      C ("fast_mean", (Mean_Factor => 255, First_Mean => 255, Factor => 7, others => <>),
         "07de149feb880abccda58de464dbfe897cc5a3545e36282254a6df5542a621c8"),
      C ("slow_mean", (Factor => 1, First_Mean => 1, others => <>),
         "dec49027ad7c9c1656b457cd73e5d6b8e60533d7663febdb2c798061da488474")];

   function Cases return Case_Array is (Table);

   function Case_Packet (Item : Case_Info; Index : Positive) return Byte_Array is
     (Packet (Item.Shape, (Index - 1) * Item.Shape.Frame_Length,
              (if Index = Case_Packets then 37 else Item.Shape.Frame_Length)));

   function Case_File (Item : Case_Info) return Byte_Array is
      Sizes : Builder;
      Data  : Builder;
      B     : Builder;

      procedure Chunk (Name : String; Size : Natural) is
      begin
         B.Text (Name);
         B.U32_BE (0);
         B.U32_BE (Unsigned_32 (Size));
      end Chunk;
   begin
      for K in 1 .. Case_Packets loop
         declare
            One  : constant Byte_Array := Case_Packet (Item, K);
            Size : constant Natural := One'Length;
         begin
            Data.Bytes (One);
            Sizes.U8 (128 + Size / 128 ** 2);
            Sizes.U8 (128 + Size / 128 mod 128);
            Sizes.U8 (Size mod 128);
         end;
      end loop;
      B.Text ("caff");
      B.U16_BE (1);
      B.U16_BE (0);
      Chunk ("desc", 32);
      B.Bytes ([16#40#, 16#E7#, 16#70#, 0, 0, 0, 0, 0]);  --  48000.0
      B.Text ("alac");
      B.U32_BE (case Item.Shape.Bits is when 16 => 1, when 20 => 2, when 24 => 3, when others => 4);
      B.U32_BE (0);
      B.U32_BE (Unsigned_32 (Item.Shape.Frame_Length));
      B.U32_BE (Unsigned_32 (Item.Shape.Channels));
      B.U32_BE (0);
      Chunk ("kuki", 24);
      B.Bytes (Cookie (Item.Shape));
      Chunk ("pakt", 24 + Sizes.Length);
      B.U32_BE (0);
      B.U32_BE (Case_Packets);
      B.U32_BE (0);
      B.U32_BE (Unsigned_32 (Case_Frames (Item)));
      B.U32_BE (0);
      B.U32_BE (Unsigned_32 (Item.Shape.Frame_Length - 37));
      B.Bytes (Sizes.To_Array);
      Chunk ("data", 4 + Data.Length);
      B.U32_BE (0);
      B.Bytes (Data.To_Array);
      return B.To_Array;
   end Case_File;

   function Mask_Order (Channels, Channel : Positive) return Positive is
      type Order_List is array (Positive range 1 .. 8) of Positive;
      Order : constant Order_List :=
        (case Channels is
            when 1 | 2  => [1, 2, 3, 4, 5, 6, 7, 8],
            when 3 .. 5 => [3, 1, 2, 4, 5, 6, 7, 8],
            when 6 | 7  => [3, 1, 2, 5, 6, (if Channels = 6 then 4 else 7), 4, 8],
            when others => [3, 7, 8, 1, 2, 5, 6, 4]);
   begin
      return Order (Channel);
   end Mask_Order;

   function F (Name : String; Bits, Channels, Rate, Frames : Positive; Size : Natural; Digest : String)
               return File_Info is
     (Name => new String'(Name), Bits => Bits, Channels => Channels, Rate => Rate, Frames => Frames, Size => Size,
      Digest => new String'(Digest));

   File_Table : constant File_Array :=
     [F ("alac_mono_16.caf", 16, 1, 44_100, 9_000, 9_178,
         "71bca097d3b38ea88eebf1027306dd599bfbf4e5408747344c06fcde9269e37a"),
      F ("alac_stereo_16.caf", 16, 2, 48_000, 9_000, 17_825,
         "d184b8c5e9382615bf7fc188a45c1761d0c59aa555f165aa406b673ae0b9105b"),
      F ("alac_stereo_24.caf", 24, 2, 96_000, 9_000, 35_695,
         "5ad72861151bfa3253972f2238ae6896eee5d1f1cb89c7a84b8fe3134064809c"),
      F ("alac_surround_16.caf", 16, 6, 48_000, 5_000, 28_427,
         "85146a7ef46e1def96176b4be45420c750b00e9b33a09105bdf242ba1bb40e91")];

   function Files return File_Array is (File_Table);

   function U32 (File : Byte_Array; At_Byte : Offset) return Natural is
     (Natural (File (At_Byte)) * 2 ** 24 + Natural (File (At_Byte + 1)) * 2 ** 16
      + Natural (File (At_Byte + 2)) * 256 + Natural (File (At_Byte + 3)));

   function Name_At (File : Byte_Array; At_Byte : Offset) return String is
     ([Character'Val (File (At_Byte)), Character'Val (File (At_Byte + 1)), Character'Val (File (At_Byte + 2)),
       Character'Val (File (At_Byte + 3))]);

   --  The contents of the chunk Name, which must exist.
   function Chunk_Of (File : Byte_Array; Name : String) return Byte_Array is
      P : Offset := File'First + 8;
   begin
      while Name_At (File, P) /= Name loop
         P := P + 12 + Offset (U32 (File, P + 8));
      end loop;
      return File (P + 12 .. (if Name = "data" then File'Last else P + 11 + Offset (U32 (File, P + 8))));
   end Chunk_Of;

   function Cookie_Of (File : Byte_Array) return Byte_Array is (Chunk_Of (File, "kuki"));

   function Packets_Of (File : Byte_Array) return Natural is
      Table_Bytes : constant Byte_Array := Chunk_Of (File, "pakt");
   begin
      return U32 (Table_Bytes, Table_Bytes'First + 4);
   end Packets_Of;

   function Packet_Of (File : Byte_Array; Index : Positive) return Byte_Array is
      Sizes : constant Byte_Array := Chunk_Of (File, "pakt");
      Data  : constant Byte_Array := Chunk_Of (File, "data");
      P     : Offset := Sizes'First + 24;
      Start : Offset := Data'First + 4;
      Size  : Offset := 0;
   begin
      for K in 1 .. Index loop
         Start := Start + Size;
         Size := 0;
         loop
            Size := Size * 128 + Offset (Sizes (P) mod 128);
            P := P + 1;
            exit when Sizes (P - 1) < 128;
         end loop;
      end loop;
      return Data (Start .. Start + Size - 1);
   end Packet_Of;

end Audiolib_Fixtures.ALAC;
