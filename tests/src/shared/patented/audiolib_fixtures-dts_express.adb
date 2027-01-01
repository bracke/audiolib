with Interfaces;
with Audiolib_Fixtures.DTS;

package body Audiolib_Fixtures.DTS_Express is

   use Interfaces;
   use type Ada.Streams.Stream_Element;
   use type Ada.Streams.Stream_Element_Array;
   use type Ada.Streams.Stream_Element_Offset;

   subtype Offset is Ada.Streams.Stream_Element_Offset;
   subtype Element is Ada.Streams.Stream_Element;

   Frame_Bytes : constant := 2_048;

   type Rate_List is array (0 .. 12) of Natural;
   Rates : constant Rate_List :=
     [8_000, 16_000, 32_000, 0, 0, 22_050, 44_100, 0, 0, 0, 12_000, 24_000, 48_000];

   function Reach (Item : Shape) return Natural is
     (if Rates (Item.Rate_Code) < 16_000 then 0 elsif Rates (Item.Rate_Code) < 32_000 then 1 else 2);

   function Frame_Length (Item : Shape) return Positive is (1_024 * 2 ** Reach (Item));

   --  Raised when random numbers do not make up a valid frame; another one is tried.
   Unlucky : exception;

   --  The scale factor bands of the first grid behind each subband, and the subband from which a pair shares them.
   type Grid_List is array (0 .. 31) of Natural;
   Grids  : constant Grid_List := [0, 1, 2, 3, 4, 4, 5, 5, 5, 6, 6, 6, 6, 7, 7, 7, 7, 7, 8, 8, 8, 8, 8, 8, 9, 9, 9, 9,
                                   9, 9, 9, 10];
   type Share_List is array (0 .. 10) of Natural;
   Shares : constant Share_List := [0, 1, 2, 3, 4, 6, 7, 10, 14, 19, 26];
   type Part_List is array (0 .. 2) of Natural;
   Part_Shares : constant Part_List := [4, 10, 18];

   function Part_Of (Subband : Natural) return Natural is
     (if Subband < 10 then 0 elsif Subband < 18 then 1 else 2);

   --  The order in which the first eight subbands take their levels.
   type Order_Table is array (0 .. 7, 0 .. 7) of Natural;
   Orders : constant Order_Table :=
     [[0, 1, 2, 3, 4, 5, 6, 7], [1, 0, 2, 3, 4, 5, 6, 7], [3, 1, 0, 2, 4, 5, 6, 7], [1, 2, 3, 0, 4, 5, 6, 7],
      [1, 2, 5, 3, 0, 4, 6, 7], [1, 2, 2, 5, 3, 0, 4, 6], [1, 2, 2, 6, 5, 3, 0, 4], [1, 2, 2, 6, 5, 4, 0, 3]];

   --  The base of the distance codes, which carry Code / 4 more bits.
   type Distance_List is array (0 .. 43) of Natural;
   Distances : constant Distance_List :=
     [0, 1, 2, 3, 4, 6, 8, 10, 12, 16, 20, 24, 28, 36, 44, 52, 60, 76, 92, 108, 124, 156, 188, 220, 252, 316, 380, 444,
      508, 636, 764, 892, 1_020, 1_276, 1_532, 1_788, 2_044, 2_556, 3_068, 3_580, 4_092, 5_116, 6_140, 7_164];

   function Random_Stream (Item : Shape; Seed, Count : Positive; Codes : Coder) return Byte_Array is
      State : Unsigned_64 := Unsigned_64 (Seed) * 16#9E37_79B9_7F4A_7C15#;

      Rate     : constant Positive := Rates (Item.Rate_Code);
      Own      : constant Positive :=
        Boolean'Pos (Item.Centre) + 2 * Boolean'Pos (Item.Front) + 2 * Boolean'Pos (Item.Surround);
      Total    : constant Positive := (if Item.Downmix then Own + 2 else Own);
      Full     : constant Positive := (if Item.Downmix then 2 else Own);
      Low      : constant Boolean := Item.Low and then not Item.Downmix;
      Sizes    : constant Natural := Reach (Item) - Item.Limit;
      Bands    : constant Positive := 8 * 2 ** Sizes;
      Coded    : constant Positive := Rate / 2 ** Item.Limit;
      Half     : constant Positive := Coded / 2;
      Third    : constant Positive := Natural'Min
        (Bands, Bands * (if Item.Bit_Rate >= 44_000 * (Own + 2) then 24_000
                         elsif Item.Bit_Rate >= 25_000 * (Own + 2) then 18_000
                         else 16_000) / Half);
      Mono     : constant Natural := Natural'Min (Bands, Bands * 2_000 / Half);
      Mono_End : constant Natural := Natural'Min (Bands, Bands * 14_000 / Half);

      --  A number in 0 .. Limit - 1.
      function Pick (Limit : Positive) return Natural is
      begin
         State := State xor Shift_Left (State, 13);
         State := State xor Shift_Right (State, 7);
         State := State xor Shift_Left (State, 17);
         return Natural (Shift_Right (State, 20) mod Unsigned_64 (Limit));
      end Pick;

      function Noise (Bytes : Natural) return Byte_Array is
        ([for K in 1 .. Offset (Bytes) => Element (Pick (256))]);

      -------------------------------
      --  Bits, the lowest first  --
      -------------------------------

      type Bit_List is array (0 .. 8 * Frame_Bytes - 1) of Boolean;
      Bits  : Bit_List;
      Used  : Natural := 0;
      Room  : Natural := 0;

      procedure Start (Limit : Natural) is
      begin
         Used := 0;
         Room := Limit;
      end Start;

      function Left return Integer is (Room - Used);

      procedure Put (Bit : Boolean) is
      begin
         if Used >= Room then
            raise Unlucky;
         end if;
         Bits (Used) := Bit;
         Used := Used + 1;
      end Put;

      procedure Put (Value : Natural; Width : Natural) is
      begin
         for K in 0 .. Width - 1 loop
            Put (Value / 2 ** K mod 2 = 1);
         end loop;
      end Put;

      procedure Put_Random (Width : Natural) is
      begin
         Put (Pick (2 ** Width), Width);
      end Put_Random;

      --  Whether Width bits are left; what is left of fewer is filled.
      function Enough (Width : Natural) return Boolean is
      begin
         if Left >= Width then
            return True;
         end if;
         while Left > 0 loop
            Put (False);
         end loop;
         return False;
      end Enough;

      function Taken return Byte_Array is
         Result : Byte_Array (1 .. Offset ((Used + 7) / 8)) := [others => 0];
      begin
         for K in 0 .. Used - 1 loop
            if Bits (K) then
               Result (1 + Offset (K / 8)) := Result (1 + Offset (K / 8)) + Element (2 ** (K mod 8));
            end if;
         end loop;
         return Result;
      end Taken;

      function Filled return Byte_Array is
         Result : constant Byte_Array := Taken;
      begin
         return Result & Byte_Array'(1 .. Offset (Room / 8) - Result'Length => 0);
      end Filled;

      --  A random code of a book: mostly as likely as it is short, sometimes any.
      procedure Pick_Code (From : Book; Value, Length, First : out Natural) is
         Any    : constant Boolean := Pick (7) = 0;
         Wanted : Natural;
         Rows   : Natural := 0;
         Before : Natural := 0;
         Row    : Code_Row;
      begin
         while Codes (From, Rows + 1).Length > 0 loop
            Rows := Rows + 1;
         end loop;
         Wanted := (if Any then 1 + Pick (Rows) else Pick (65_536));
         for K in 1 .. Rows loop
            Row := Codes (From, K);
            exit when (if Any then K = Wanted else Row.Beyond > Wanted);
            Before := Row.Beyond;
         end loop;
         Value := Row.Value;
         Length := Row.Length;
         First := Before;
      end Pick_Code;

      procedure Put_Bits (Length, First : Natural) is
      begin
         for K in 1 .. Length loop
            Put (First / 2 ** (16 - K) mod 2 = 1);
         end loop;
      end Put_Bits;

      --  Put a random value of a book in Lowest .. Highest.
      procedure Put_Code (From : Book; Value : out Natural; Lowest : Natural := 0; Highest : Natural := 255) is
         Length, First : Natural;
         Width         : Natural;
      begin
         loop
            Pick_Code (From, Value, Length, First);
            if From = Samples then
               Put_Bits (Length, First);
               return;
            elsif Value > 0 then
               Value := Value - 1;
               if Value in Lowest .. Highest then
                  Put_Bits (Length, First);
                  return;
               end if;
            else
               --  A rare value: the number of its bits less one, and the bits.
               Width := Pick (8);
               Value := Pick (2 ** (Width + 1));
               if Value in Lowest .. Highest then
                  Put_Bits (Length, First);
                  Put (Width, 3);
                  Put (Value, Width + 1);
                  return;
               end if;
            end if;
         end loop;
      end Put_Code;

      procedure Put_Any (From : Book; Lowest : Natural := 0; Highest : Natural := 255) is
         Ignored : Natural;
      begin
         Put_Code (From, Ignored, Lowest, Highest);
      end Put_Any;

      ---------------
      --  Residue  --
      ---------------

      procedure Put_Scales is
         Last     : Integer;
         Place    : Natural := 0;
         Distance : Natural;
         Step     : Natural;
         Next     : Integer;
         Saved    : Natural;
      begin
         if not Enough (20) then
            return;
         end if;
         Put_Code (First_Residue, Last, 20, 44);
         while Place < 7 loop
            if not Enough (20) then
               return;
            end if;
            Put_Code (Residue_Distance, Distance, 0, 6 - Place);
            if not Enough (20) then
               return;
            end if;
            loop
               Saved := Used;
               Put_Code (Residue_Scale, Step);
               Next := (if Step mod 2 = 1 then Last + (Step + 1) / 2 else Last - Step / 2);
               exit when Next in 0 .. 48;
               Used := Saved;
            end loop;
            Last := Next;
            Place := Place + Distance + 1;
         end loop;
      end Put_Scales;

      type Level_List is array (0 .. 31) of Natural;
      type Order_List is array (0 .. 31) of Integer;
      type Seen_Table is array (0 .. 1, 0 .. 31) of Boolean;

      --  A pair of channels, or the last single one.
      type Pair is record
         Two    : Boolean := False;
         Levels : Level_List := [others => 0];
         Order  : Order_List := [others => -1];
         Seen   : Seen_Table := [others => [others => False]];
      end record;

      procedure Put_First_Grid (Of_Pair : Pair) is
      begin
         for K in 2 .. Grids (Bands - 1) loop
            Put_Scales;
            if Of_Pair.Two and then Shares (K) < Mono then
               Put_Scales;
            end if;
         end loop;
         if Left < 1 then
            return;
         end if;
         for B in 0 .. Bands - 5 loop
            Put_Any (Average_Grid, 8, 24);
            if Of_Pair.Two and then B + 4 < Mono then
               Put_Any (Average_Grid, 8, 24);
            end if;
         end loop;
         if Of_Pair.Two and then Enough (8) then
            Put_Random (8);
            for B in 1 .. (Bands - Mono + 3) / 4 loop
               for C in 1 .. 8 loop
                  Put_Any (Stereo_Grid, 0, 39);
               end loop;
            end loop;
         end if;
      end Put_First_Grid;

      procedure Put_Predictors (Of_Pair : Pair; First, Last : Natural) is
      begin
         for Subband in First .. Last loop
            for C in 0 .. Boolean'Pos (Of_Pair.Two) loop
               if not Enough (if Subband < 2 then 64 else 32) then
                  return;
               end if;
               for K in 1 .. (if Subband < 2 then 16 else 8) loop
                  Put (3 + Pick (10), 4);
               end loop;
            end loop;
         end loop;
      end Put_Predictors;

      procedure Put_Samples (Level : Natural) is
         Together : Boolean;
         Slots    : Natural := 0;
      begin
         if not Enough (20) then
            return;
         end if;
         Together := Pick (2) = 1;
         Put (Together);
         while Slots < 128 loop
            if Level = 1 or else (Level = 2 and then not Together) then
               exit when Left < 8;
               Put_Random (8);
               Slots := Slots + (if Level = 1 then 8 else 5);
            elsif Level = 2 then
               exit when Left < 2;
               declare
                  Coded : constant Boolean := Pick (2) = 1;
               begin
                  Put (Coded);
                  if Coded then
                     Put_Random (1);
                  end if;
               end;
               Slots := Slots + 1;
            elsif Level = 3 then
               exit when Left < 7;
               Put_Random (7);
               Slots := Slots + 3;
            elsif Level = 4 then
               exit when Left < 6;
               Put_Any (Samples);
               Slots := Slots + 1;
            else
               exit when Left < 4;
               Put_Random (4);
               Slots := Slots + 1;
            end if;
         end loop;
      end Put_Samples;

      procedure Put_Third_Grid (Of_Pair : in out Pair; B : Natural; Later : Boolean) is
      begin
         for C in 0 .. Boolean'Pos (Of_Pair.Two) loop
            if (C > 0 and then B + 4 >= Mono) = Later and then not Of_Pair.Seen (C, B) then
               for K in 1 .. 8 loop
                  if not Enough (20) then
                     return;
                  end if;
                  Put_Any (Third_Grid, 8, 24);
               end loop;
               Of_Pair.Seen (C, B) := True;
            end if;
         end loop;
      end Put_Third_Grid;

      procedure Put_Bands (Of_Pair : in out Pair; First, Behind : Natural; Later : Boolean) is
         Subband : Natural;
      begin
         for Place in First .. Behind - 1 loop
            if Place < 6 then
               Subband := Place;
            elsif Later and then Place < Mono_End then
               if Of_Pair.Order (Place) < 0 then
                  raise Unlucky;
               end if;
               Subband := Of_Pair.Order (Place);
            else
               if not Enough (28) then
                  return;
               end if;
               Subband := Pick (Bands);
               Put (Subband, Sizes + 3);
               Subband := Natural'Max (6, Subband);
               Of_Pair.Order (Place) := Subband;
            end if;
            if Place = 12 then
               for B in 0 .. Third - 5 loop
                  Put_Third_Grid (Of_Pair, B, Later);
               end loop;
            elsif Place < 12 and then Subband >= 4 then
               Put_Third_Grid (Of_Pair, Subband - 4, Later);
            end if;
            if Of_Pair.Two then
               if not Enough (20) then
                  return;
               end if;
               if not Later or else Subband >= Mono_End then
                  Put_Random (8);
               end if;
               if Later and then Subband >= Mono then
                  Put_Random (8);
               end if;
            end if;
            if Place < Mono_End and then Subband >= Mono then
               if not Later or else Of_Pair.Two then
                  Put_Samples (Of_Pair.Levels (Place));
               end if;
            else
               Put_Samples (Of_Pair.Levels (Place));
               if Of_Pair.Two then
                  Put_Samples (Of_Pair.Levels (Place));
               end if;
            end if;
         end loop;
      end Put_Bands;

      procedure Put_Second_Grid (Of_Pair : Pair; First, Last : Natural; Later : Boolean) is
         Coded : Boolean;
      begin
         for Part in First .. Natural'Min (Last, Part_Of (Bands - 1)) loop
            for C in 0 .. Boolean'Pos (Of_Pair.Two) loop
               if (C > 0 and then Part_Shares (Part) >= Mono) = Later then
                  for K in 1 .. 8 loop
                     exit when Left < 1;
                     Coded := Pick (2) = 1;
                     Put (Coded);
                     if Coded then
                        for J in 1 .. 8 loop
                           exit when not Enough (20);
                           Put_Any (Second_Grid, 0, 59);
                        end loop;
                     end if;
                  end loop;
               end if;
            end loop;
         end loop;
      end Put_Second_Grid;

      procedure Put_Fine (Of_Pair : in out Pair) is
         Profile : constant Natural := Pick (256);
         Level   : Level_List := [others => 0];
         Weight  : Natural;
      begin
         Put (Profile, 8);
         for B in 0 .. Bands - 1 loop
            Weight := 18_000 / (12 * (B * Coded / Bands) / 1_000 + 100 + 40 * (Profile / 64))
              + 20 * (Profile / 8 mod 8);
            Level (B) := (if Weight <= 95 then 1 elsif Weight <= 140 then 2 elsif Weight <= 180 then 3
                          elsif Weight <= 230 then 4 else 5);
         end loop;
         for B in 0 .. Bands - 1 loop
            Of_Pair.Levels (B) := (if B < 8 then Level (Orders (Profile mod 8, B)) else Level (B));
         end loop;
         Put_Predictors (Of_Pair, 0, 1);
         Put_Bands (Of_Pair, 0, 2, Later => False);
         for K in 1 .. 2 loop
            Put_Scales;
            if Of_Pair.Two then
               Put_Scales;
            end if;
         end loop;
      end Put_Fine;

      procedure Put_Low_Part (Of_Pair : in out Pair) is
      begin
         Put_Predictors (Of_Pair, 2, 2);
         Put_Bands (Of_Pair, 2, 4, Later => False);
         Put_Second_Grid (Of_Pair, 0, 0, Later => False);
         Put_Bands (Of_Pair, 4, 6, Later => False);
      end Put_Low_Part;

      procedure Put_High_Part (Of_Pair : in out Pair) is
      begin
         Put_Second_Grid (Of_Pair, 1, 2, Later => False);
         Put_Bands (Of_Pair, 6, Mono_End, Later => False);
         if Of_Pair.Two then
            for K in 2 .. Grids (Bands - 1) loop
               if Shares (K) >= Mono then
                  Put_Scales;
               end if;
            end loop;
            for B in 0 .. Bands - 5 loop
               if B + 4 >= Mono then
                  exit when not Enough (20);
                  Put_Any (Average_Grid, 8, 24);
               end if;
            end loop;
            Put_Second_Grid (Of_Pair, 0, 2, Later => True);
         end if;
         Put_Bands (Of_Pair, Mono, Bands, Later => True);
      end Put_High_Part;

      -------------
      --  Tones  --
      -------------

      procedure Put_Tones (Group : Natural) is
         Channel_Bits : constant Natural :=
           (case Total is when 1 => 0, when 2 => 1, when 3 .. 4 => 2, when others => 3);
         Highest      : constant Positive := (Bands * 4 - 6) * 2 ** (5 - Group) - 1;
         Place        : Natural := 0;
         Frequency    : Positive;
         Many         : Natural;
         Code         : Natural;
         Distance     : Natural;
         Main         : Natural;
         Saved        : Natural;
         Stop         : Boolean;
      begin
         while Place < 2 ** Group loop
            Frequency := 1;
            Many := 1 + Pick (3);
            loop
               Stop := Many = 0 or else Frequency > Highest - 4;
               loop
                  Saved := Used;
                  Put_Code (Book'Val (Group), Code, 0, 43);
                  Distance := Pick (2 ** (Code / 4));
                  Put (Distance, Code / 4);
                  Distance := Distance + Distances (Code);
                  exit when (if Stop then Distance <= 1
                             else Distance > 1 and then Frequency + Distance - 2 <= Highest);
                  Used := Saved;
                  Stop := Stop or else Frequency > Highest - 4;
               end loop;
               exit when Distance <= 1;
               Frequency := Frequency + Distance - 1;
               Many := Many - 1;
               Main := (if Channel_Bits = 0 then 0 else Pick (Total));
               Put (Main, Channel_Bits);
               Put_Any (Tone_Scale);
               Put_Random (3);
               for C in 0 .. Total - 1 loop
                  if C /= Main then
                     declare
                        Too : constant Boolean := Pick (2) = 1;
                     begin
                        Put (Too);
                        if Too then
                           Put_Any (Amplitude_Change);
                           Put_Any (Phase_Change);
                        end if;
                     end;
                  end if;
               end loop;
            end loop;
            Place := Place + (if Distance = 1 then 8 else 1);
         end loop;
      end Put_Tones;

      --------------
      --  Frames  --
      --------------

      function Chunk (Name : Element; Data : Byte_Array) return Byte_Array is
        (if Data'Length > 255 or else Pick (3) = 0
         then Byte_Array'([Name + 128, Element (Data'Length / 256), Element (Data'Length mod 256)]) & Data
         else Byte_Array'([Name, Element (Data'Length)]) & Data);

      function Low_Chunk return Byte_Array is
        (if Item.Fine_Low then Chunk (16#0A#, Noise (3) & Element (Pick (100)) & Noise (48))
         else Chunk (16#0A#, Noise (2) & Element (Pick (60)) & Noise (32)));

      --  The levels of six frequency ranges, and the tones of the five groups.
      function Tone_Chunks return Byte_Array is
         Result : Builder;
      begin
         Start (36);
         for K in 1 .. 6 loop
            Put (20 + Pick (25), 6);
         end loop;
         Result.Bytes (Chunk (16#0E#, Taken));
         for Group in 0 .. 4 loop
            Start (Bits'Length);
            Put_Tones (Group);
            Result.Bytes (Chunk (Element (16#1B# - Group), Taken));
         end loop;
         return Result.To_Array;
      end Tone_Chunks;

      function Pair_Chunks (Number : Natural; Space : Natural) return Byte_Array is
         Of_Pair : Pair;
         Rest    : Integer := Space - 1;
         Size    : Positive;
         Result  : Builder;
      begin
         Of_Pair.Two := 2 * Number + 1 < Full;
         Start (1_600);
         Put_First_Grid (Of_Pair);
         Result.Bytes (Chunk (Element (16#30# + Number), Taken));
         Rest := Rest - (Used + 7) / 8;
         Size := 70 + Pick (70);
         Start (8 * Size);
         Put_Fine (Of_Pair);
         Result.Bytes (Chunk (Element (16#40# + Number), Filled));
         Rest := Rest - Size;
         Size := 60 + Pick (80);
         Start (8 * Size);
         Put_Low_Part (Of_Pair);
         Result.Bytes (Chunk (Element (16#50# + Number), Filled));
         Rest := Rest - Size;
         if Rest < 20 then
            raise Unlucky;
         end if;
         Start (8 * Rest);
         Put_High_Part (Of_Pair);
         Result.Bytes (Chunk (Element (16#60# + Number), Filled));
         return Result.To_Array;
      end Pair_Chunks;

      Mask  : constant Natural :=
        Boolean'Pos (Item.Centre) + 2 * Boolean'Pos (Item.Front) + 4 * Boolean'Pos (Item.Surround)
        + 8 * Boolean'Pos (Item.Low);
      Flags : constant Natural :=
        Boolean'Pos (Item.Fine_Low) + 2 * Boolean'Pos (Item.Low) + 32 * Boolean'Pos (Item.Downmix)
        + (case Item.Limit is when 0 => 20, when 1 => 8, when others => 16);

      function Low_Byte (Value : Natural; Number : Natural) return Element is
        (Element (Value / 256 ** Number mod 256));

      function Description return Byte_Array is
        ([Element (Item.Rate_Code), Element (Mask), 0, 0, 8, Element (Flags),
          Element (Item.Bit_Rate / 65_536 + 16 * (Item.Own_Rate / 65_536)),
          Low_Byte (Item.Bit_Rate, 0), Low_Byte (Item.Bit_Rate, 1),
          Low_Byte (Item.Own_Rate, 0), Low_Byte (Item.Own_Rate, 1)]);

      function Frame (Described : Boolean) return Byte_Array is
         Head  : constant Byte_Array :=
           Byte_Array'([16#0A#, 16#80#, 16#19#, 16#21#, (if Described then 2 else 1)])
           & (if Described then Description else Byte_Array'(1 .. 0 => 0));
         Size  : constant Positive := Frame_Bytes - Audiolib_Fixtures.DTS.Substream_Header - Head'Length - 3;
         Pairs : constant Positive := (Full + 1) / 2;
         Data  : Builder;
      begin
         if Low then
            Data.Bytes (Low_Chunk);
         end if;
         if Item.Tones then
            Data.Bytes (Tone_Chunks);
         end if;
         declare
            Before : constant Natural := Data.To_Array'Length;
         begin
            if Before + 200 * Pairs > Size then
               raise Unlucky;
            end if;
            for P in 0 .. Pairs - 1 loop
               Data.Bytes (Pair_Chunks (P, (Size - 2 - Before - 14 * Pairs) / Pairs));
            end loop;
         end;
         declare
            Content : constant Byte_Array := Data.To_Array;
            Sound   : constant Byte_Array := Content & Byte_Array'(1 .. Offset (Size - 2) - Content'Length => 0);
            Sum     : Natural := 16#84# + Size / 256 + Size mod 256;
         begin
            for B of Sound loop
               Sum := (Sum + Natural (B)) mod 65_536;
            end loop;
            return Audiolib_Fixtures.DTS.Substream
              (Head
               & (if Item.Checked
                  then Byte_Array'([16#84#, Element (Size / 256), Element (Size mod 256), Element (Sum / 256),
                                    Element (Sum mod 256)])
                  else Byte_Array'([16#86#, Element ((Size - 2) / 256), Element ((Size - 2) mod 256)]))
               & Sound,
               Audiolib_Fixtures.DTS.Express_Sound);
         end;
      end Frame;

      Result : Builder;
      Done   : Natural := 0;
   begin
      while Done < Count loop
         begin
            Result.Bytes (Frame (Described => Done = 0 or else Pick (4) = 0));
            Done := Done + 1;
         exception
            when Unlucky => null;
         end;
      end loop;
      return Result.To_Array;
   end Random_Stream;

end Audiolib_Fixtures.DTS_Express;
