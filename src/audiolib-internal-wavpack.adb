with Ada.Numerics.Long_Elementary_Functions;
with Ada.Unchecked_Conversion;
with Audiolib.Internal.LSB_Bits;
with Audiolib.Internal.Reads;

package body Audiolib.Internal.WavPack is

   use Interfaces;
   use Audiolib.Internal.Reads;
   use type Byte;

   package Bits renames Audiolib.Internal.LSB_Bits;

   function Signed is new Ada.Unchecked_Conversion (Unsigned_32, Integer_32);
   function Raw is new Ada.Unchecked_Conversion (Integer_32, Unsigned_32);
   function To_Float is new Ada.Unchecked_Conversion (Unsigned_32, Float);

   --  The low 32 bits of a number.
   function Wrapped (Value : Integer_64) return Integer_32 is
     (Signed (Unsigned_32 (Unsigned_64'Mod (Value) and 16#FFFF_FFFF#)));

   function Arithmetic (Value : Integer_64; Amount : Natural) return Integer_64 is
     (if Value >= 0 then Value / 2 ** Amount else -((-Value + 2 ** Amount - 1) / 2 ** Amount))
     with Pre => Amount <= 40;

   function Log_2 (Value : Unsigned_32) return Natural is
      Rest   : Unsigned_32 := Value;
      Result : Natural := 0;
   begin
      while Rest > 1 loop
         Rest := Shift_Right (Rest, 1);
         Result := Result + 1;
      end loop;
      return Result;
   end Log_2;

   ------------------------------------------------------------------------------------------------------------
   --  Numbers stored as logarithms with 8 bits of fraction

   type Fractions is array (Unsigned_8) of Unsigned_32;

   function Make_Powers return Fractions is
     ([for K in Unsigned_8 =>
         Unsigned_32 (Long_Float'Rounding
                      ((Ada.Numerics.Long_Elementary_Functions."**" (2.0, Long_Float (K) / 256.0) - 1.0) * 256.0))]);

   function Make_Logarithms return Fractions is
     ([for K in Unsigned_8 =>
         Unsigned_32 (Long_Float'Rounding
                      (Ada.Numerics.Long_Elementary_Functions.Log (1.0 + Long_Float (K) / 256.0, 2.0) * 256.0))]);

   Powers     : constant Fractions := Make_Powers;
   Logarithms : constant Fractions := Make_Logarithms;

   --  The number a stored logarithm stands for, with its sign.
   function Power (Value : Integer_32) return Integer_32 is
      Size   : constant Unsigned_32 := Unsigned_32 (abs Integer_64 (Value)) and 16#FFFF#;
      Whole  : constant Natural := Natural (Shift_Right (Size, 8));
      Result : Unsigned_32 := Powers (Unsigned_8 (Size and 16#FF#)) or 16#100#;
   begin
      if Whole > 31 then
         return Integer_32'First;
      end if;
      Result := (if Whole > 9 then Shift_Left (Result, Whole - 9) else Shift_Right (Result, 9 - Whole));
      return (if Value < 0 then Signed (-Result) else Signed (Result));
   end Power;

   function Logarithm (Value : Unsigned_32) return Integer_32 is
      Rest  : Unsigned_32 := Value;
      Width : Natural;
   begin
      if Value = 0 then
         return 0;
      elsif Value = 1 then
         return 256;
      end if;
      Rest := Rest + Shift_Right (Rest, 9);
      Width := Log_2 (Rest) + 1;
      return Integer_32
        (Unsigned_32 (Width) * 256
         + Logarithms (Unsigned_8 ((if Width < 9 then Shift_Left (Rest, 9 - Width) else Shift_Right (Rest, Width - 9))
                                   and 16#FF#)));
   end Logarithm;

   ------------------------------------------------------------------------------------------------------------

   procedure Parse_Header (Data : Byte_Array; At_Byte : Byte_Offset; Header : out Block_Header; Result : out Problem) is
   begin
      Header := (others => <>);
      Result := Bad_Header;
      if At_Byte < Data'First or else Data'Last - At_Byte < Header_Bytes - 1 then
         return;
      end if;
      declare
         H    : Byte_Array renames Data (At_Byte .. At_Byte + Header_Bytes - 1);
         Size : constant Unsigned_32 := U32_LE (H, 4);
      begin
         if Four_CC (H, 0) /= "wvpk" or else Size < Header_Bytes - 8 or else Size > 2 ** 24 or else Size mod 2 = 1 then
            return;
         end if;
         Header.Version := Natural (U16_LE (H, 8));
         Header.Bytes := Byte_Count (Size) + 8;
         Header.First := Frame_Count (U32_LE (H, 16)) + Frame_Count (H (H'First + 10)) * 2 ** 32;
         Header.Total_Known := U32_LE (H, 12) /= 16#FFFF_FFFF#;
         --  The upper byte counts up once for each low value left out.
         Header.Total := Frame_Count (U32_LE (H, 12)) + Frame_Count (H (H'First + 11)) * (2 ** 32 - 1);
         if U32_LE (H, 20) > Max_Samples or else Header.Version not in 16#402# .. 16#410# then
            return;
         end if;
         Header.Samples := Natural (U32_LE (H, 20));
         Header.Flags := U32_LE (H, 24);
         Header.Checksum := U32_LE (H, 28);
         Result := No_Problem;
      end;
   end Parse_Header;

   --  A part of a block: its kind and its bytes First .. Last. Next is where the following one starts.
   type Part is record
      Kind        : Unsigned_8 := 0;
      First, Last : Byte_Offset := 0;
      Next        : Byte_Offset := 0;
   end record;

   --  The part at At_Byte; Found is False at the end of the block or when the part leaves it.
   procedure Next_Part (Parts : Byte_Array; At_Byte : Byte_Offset; Item : out Part; Found : out Boolean) is
      Id    : Unsigned_8;
      Words : Byte_Offset;
      First : Byte_Offset := At_Byte + 2;
   begin
      Item := (others => <>);
      Found := False;
      if Parts'Last - At_Byte < 1 then
         return;
      end if;
      Id := Unsigned_8 (Parts (At_Byte));
      Words := Byte_Offset (Parts (At_Byte + 1));
      if (Id and 16#80#) /= 0 then
         if Parts'Last - At_Byte < 3 then
            return;
         end if;
         Words := Words + Byte_Offset (Parts (At_Byte + 2)) * 2 ** 8 + Byte_Offset (Parts (At_Byte + 3)) * 2 ** 16;
         First := At_Byte + 4;
      end if;
      if 2 * Words > Parts'Last - First + 1 or else (Words = 0 and then (Id and 16#40#) /= 0) then
         return;
      end if;
      Item := (Kind  => Id and 16#3F#,
               First => First,
               Last  => First + 2 * Words - 1 - (if (Id and 16#40#) /= 0 then 1 else 0),
               Next  => First + 2 * Words);
      Found := True;
   end Next_Part;

   Decorrelation_Terms   : constant := 16#02#;
   Decorrelation_Weights : constant := 16#03#;
   Decorrelation_Samples : constant := 16#04#;
   Entropy_Variables     : constant := 16#05#;
   Hybrid_Profile        : constant := 16#06#;
   Float_Information     : constant := 16#08#;
   Integer_Information   : constant := 16#09#;
   Packed_Samples        : constant := 16#0A#;
   Extra_Bits            : constant := 16#0C#;
   Channel_Information   : constant := 16#0D#;
   Limited_Extra_Bits    : constant := 16#2C#;
   Sample_Rate           : constant := 16#27#;

   Rates : constant array (Unsigned_32 range 0 .. 14) of Positive :=
     [6_000, 8_000, 9_600, 11_025, 12_000, 16_000, 22_050, 24_000, 32_000, 44_100, 48_000, 64_000, 88_200, 96_000,
      192_000];

   procedure Describe (Header : Block_Header; Parts : Byte_Array; Info : out Stream_Info; Result : out Problem) is
      Flags : Unsigned_32 renames Header.Flags;
      Code  : constant Unsigned_32 := Shift_Right (Flags, 23) and 15;
      Item  : Part;
      Found : Boolean;
      Place : Byte_Offset := Parts'First;
   begin
      Info := (Sample_Rate => (if Code = 15 then 0 else Rates (Code)),
               Channels    => (if Is_Mono (Flags) then 1 else 2),
               Kind        => (if Is_Float (Flags) then Descriptions.Float_Samples else Descriptions.Integer_Samples),
               Bits        => Sample_Bits (Flags),
               others      => <>);
      Result := (if Is_DSD (Flags) then Unsupported_DSD else No_Problem);
      loop
         Next_Part (Parts, Place, Item, Found);
         exit when not Found;
         declare
            Bytes : Byte_Array renames Parts (Item.First .. Item.Last);
            Long  : constant Boolean := Bytes'Length >= 6;
            Shift : Natural := 0;
         begin
            if Item.Kind = Sample_Rate and then Bytes'Length in 3 .. 4 and then Code = 15 then
               Info.Sample_Rate := Natural (Bytes (Bytes'First)) + Natural (Bytes (Bytes'First + 1)) * 2 ** 8
                 + Natural (Bytes (Bytes'First + 2) and 16#7F#) * 2 ** 16;
            elsif Item.Kind = Channel_Information and then Bytes'Length in 1 .. 7 then
               Info.Channels := Natural (Bytes (Bytes'First));
               if Long then
                  --  The count less one in 12 bits, around a count of streams.
                  Info.Channels := Info.Channels + Natural (Bytes (Bytes'First + 2) and 15) * 2 ** 8 + 1;
               end if;
               Info.Mask := 0;
               for K in Bytes'First + (if Long then 3 else 1) .. Bytes'Last loop
                  Info.Mask := Info.Mask or Shift_Left (Unsigned_32 (Bytes (K)), Shift);
                  Shift := Shift + 8;
               end loop;
               Info.Mask_Known := Info.Mask /= 0;
            end if;
         end;
         Place := Item.Next;
      end loop;
   end Describe;

   ------------------------------------------------------------------------------------------------------------
   --  Decoding

   type Pair is array (0 .. 1) of Integer_32;
   type Pair_History is array (0 .. 7) of Pair;

   --  One pass of decorrelation: a prediction from earlier samples (Term > 0) or across the channels.
   type Pass is record
      Term    : Integer := 0;
      Step    : Integer_32 := 0;
      Weight  : Pair := [others => 0];
      Past    : Pair_History := [others => [others => 0]];
   end record;

   type Pass_List is array (Positive range 1 .. 16) of Pass;

   type Median_List is array (0 .. 2) of Unsigned_32;

   --  The state of the entropy code of a channel, and of the noise allowed in lossy blocks.
   type Channel_State is record
      Medians     : Median_List := [others => 0];
      Slow_Level  : Integer_32 := 0;
      Limit       : Unsigned_32 := 0;
      Rate        : Unsigned_32 := 0;
      Rate_Change : Unsigned_32 := 0;
   end record;

   type Channel_States is array (0 .. 1) of Channel_State;

   procedure Decode
     (Header  : Block_Header;
      Parts   : Byte_Array;
      Into    : in out Buffers.Buffer;
      Channel : Channel_Index;
      Result  : out Problem)
   is
      Flags     : Unsigned_32 renames Header.Flags;
      Stereo    : constant Boolean := (Flags and (16#4# or 16#4000_0000#)) = 0;  --  two coded channels
      Sides     : constant Natural := (if Stereo then 1 else 0);
      Joint     : constant Boolean := (Flags and 16#10#) /= 0;
      Hybrid    : constant Boolean := (Flags and 16#8#) /= 0;
      By_Rate   : constant Boolean := (Flags and 16#200#) /= 0;
      As_Float  : constant Boolean := Is_Float (Flags);
      Width     : constant Positive := Sample_Bits (Flags);

      Passes    : Pass_List;
      Count     : Natural := 0;
      States    : Channel_States;

      Have_Terms, Have_Entropy, Have_Hybrid, Have_Float : Boolean := False;
      Main, Extra      : Part;
      Main_Bits, More  : Bits.Reader;
      Have_More        : Boolean := False;
      More_Checksum    : Unsigned_32 := 0;

      --  Extra bits of the newer kind leave out what no sample has: of integers the bits beyond Widest, of
      --  floating-point numbers the lowest bits, which are Low_Zeros zeros at least and Most_Ones others at most.
      --  0 says nothing.
      Newer              : Boolean := False;
      Widest               : Natural := 0;
      Low_Zeros, Most_Ones : Natural := 0;

      --  Integers of more bits than are coded, or with low bits that are all alike.
      Extra_Count : Natural := 0;
      Fill_And    : Unsigned_32 := 0;
      Fill_Or     : Unsigned_32 := 0;
      Fill_Shift  : Natural := 0;
      Low_Shift   : Natural := Natural (Shift_Right (Flags, 13) and 31);
      Largest     : Integer_64 := Arithmetic (2 ** (Width - 1) - 1, Low_Shift);
      Smallest    : Integer_64 := Arithmetic (-2 ** (Width - 1), Low_Shift);

      Float_Flags, Float_Shift, Float_Exponent : Natural := 0;

      --  Runs of zeros, and what the last number says about the next.
      Zeros               : Unsigned_32 := 0;
      Held_Zero, Held_One : Boolean := False;

      Sum       : Unsigned_32 := 16#FFFF_FFFF#;  --  the checksum of the samples
      More_Sum  : Unsigned_32 := 16#FFFF_FFFF#;  --  and that of the extra bits
      Place     : Byte_Offset := Parts'First;
      Item      : Part;
      Found     : Boolean;
      Good      : Boolean := True;

      function Byte_At (Offset : Byte_Offset) return Unsigned_8 is (Unsigned_8 (Parts (Offset)));

      function Word_At (Offset : Byte_Offset) return Integer_32 is
        (Integer_32 (Byte_At (Offset)) + Integer_32 (Byte_At (Offset + 1)) * 256
         - (if Byte_At (Offset + 1) >= 128 then 65_536 else 0));

      function Decay (Level : Integer_32) return Integer_32 is
        (Integer_32 (Arithmetic (Integer_64 (Level) + 128, 8)));

      function Weight_Of (Stored : Unsigned_8) return Integer_32 is
         Value : constant Integer_32 := 8 * (Integer_32 (Stored) - (if Stored >= 128 then 256 else 0));
      begin
         return (if Value > 0 then Value + (Value + 64) / 128 else Value);
      end Weight_Of;

      --  Take over one part. Good becomes False when it contradicts the format.
      procedure Take (Item : Part) is
         Length : constant Natural := Natural (Item.Last - Item.First + 1);
         From   : Byte_Offset := Item.First;

         function Next_Word return Integer_32 is
         begin
            if From + 1 > Item.Last then
               Good := False;
               return 0;
            end if;
            From := From + 2;
            return Word_At (From - 2);
         end Next_Word;
      begin
         case Item.Kind is
            when Decorrelation_Terms =>
               Good := Length <= Passes'Last;
               if Good then
                  Count := Length;
                  Have_Terms := True;
                  --  Stored in the order of encoding: decoding goes back.
                  for K in 1 .. Count loop
                     declare
                        Code : constant Unsigned_8 := Byte_At (Item.First + Byte_Offset (K) - 1);
                        P    : Pass renames Passes (Count - K + 1);
                     begin
                        P := (Term => Integer (Code and 31) - 5, Step => Integer_32 (Shift_Right (Code, 5)),
                              others => <>);
                        Good := Good
                          and then (P.Term in 1 .. 8 | 17 .. 18 or else (Stereo and then P.Term in -3 .. -1));
                     end;
                  end loop;
               end if;
            when Decorrelation_Weights =>
               Good := Have_Terms and then Length mod (Sides + 1) = 0 and then Length / (Sides + 1) <= Count;
               if Good then
                  for K in 1 .. Length / (Sides + 1) loop
                     for C in 0 .. Sides loop
                        Passes (Count - K + 1).Weight (C) := Weight_Of (Byte_At (From));
                        From := From + 1;
                     end loop;
                  end loop;
               end if;
            when Decorrelation_Samples =>
               Good := Have_Terms;
               for P of reverse Passes (1 .. Count) loop
                  exit when not Good or else From > Item.Last;
                  if P.Term > 8 then
                     for C in 0 .. Sides loop
                        P.Past (0) (C) := Power (Next_Word);
                        P.Past (1) (C) := Power (Next_Word);
                     end loop;
                  elsif P.Term < 0 then
                     P.Past (0) := [0 => Power (Next_Word), 1 => Power (Next_Word)];
                  else
                     for N in 0 .. P.Term - 1 loop
                        for C in 0 .. Sides loop
                           P.Past (N) (C) := Power (Next_Word);
                        end loop;
                     end loop;
                  end if;
               end loop;
            when Entropy_Variables =>
               Good := Length = 6 * (Sides + 1);
               for C in 0 .. Sides loop
                  exit when not Good;
                  for M of States (C).Medians loop
                     M := Raw (Power (Next_Word));
                  end loop;
               end loop;
               Have_Entropy := Good;
            when Hybrid_Profile =>
               if By_Rate then
                  for C in 0 .. Sides loop
                     States (C).Slow_Level := Power (Next_Word);
                  end loop;
               end if;
               for C in 0 .. Sides loop
                  States (C).Rate := Shift_Left (Raw (Next_Word), 16);
               end loop;
               if From <= Item.Last then
                  for C in 0 .. Sides loop
                     States (C).Rate_Change := Raw (Power (Next_Word));
                  end loop;
               end if;
               Have_Hybrid := Good;
            when Integer_Information =>
               Good := Length = 4 and then Byte_At (From) <= 30
                 and then (for all K in Item.First + 1 .. Item.Last => Byte_At (K) <= 31);
               if Good then
                  Extra_Count := Natural (Byte_At (From));
                  --  Low bits that are all zero, all one, or all like the bit above them.
                  if Byte_At (From + 1) /= 0 then
                     Fill_Shift := Natural (Byte_At (From + 1));
                  elsif Byte_At (From + 2) /= 0 then
                     Fill_And := 1;
                     Fill_Or := 1;
                     Fill_Shift := Natural (Byte_At (From + 2));
                  elsif Byte_At (From + 3) /= 0 then
                     Fill_And := 1;
                     Fill_Shift := Natural (Byte_At (From + 3));
                  end if;
                  --  Lossy sound of 32 bits is clipped at 24.
                  if Hybrid and then Width = 32 and then Low_Shift < 8 and then Fill_Shift > 8 then
                     Low_Shift := Low_Shift + 8;
                     Fill_Shift := Fill_Shift - 8;
                     Largest := Arithmetic (Largest, 8);
                     Smallest := Arithmetic (Smallest, 8);
                  end if;
               end if;
            when Float_Information =>
               Good := Length = 4 and then Byte_At (From + 1) <= 31;
               if Good then
                  Float_Flags := Natural (Byte_At (From));
                  Float_Shift := Natural (Byte_At (From + 1));
                  Float_Exponent := Natural (Byte_At (From + 2));
                  Have_Float := True;
               end if;
            when Packed_Samples =>
               Main := Item;
            when Extra_Bits | Limited_Extra_Bits =>
               if Length > 4 then
                  Extra := Item;
                  Have_More := True;
                  Newer := Item.Kind = Limited_Extra_Bits;
               end if;
            when others =>
               null;
         end case;
      end Take;

      --  The bits a lossy block spends on each channel at this sample, as limits of the error.
      procedure Update_Limits is
         Rates, Levels : Pair := [others => 0];
         Balance       : Integer_32;
      begin
         for C in 0 .. Sides loop
            States (C).Rate := States (C).Rate + States (C).Rate_Change;
            Rates (C) := Integer_32 (Shift_Right (States (C).Rate, 16));
            Levels (C) := Decay (States (C).Slow_Level);
         end loop;
         if Stereo and then By_Rate then
            Balance := Integer_32 (Arithmetic (Integer_64 (Levels (1)) - Integer_64 (Levels (0))
                                               + Integer_64 (Rates (1)) + 1, 1));
            if Balance > Rates (0) then
               Rates := [0 => 0, 1 => 2 * Rates (0)];
            elsif -Balance > Rates (0) then
               Rates := [0 => 2 * Rates (0), 1 => 0];
            else
               Rates := [0 => Rates (0) - Balance, 1 => Rates (0) + Balance];
            end if;
         end if;
         for C in 0 .. Sides loop
            declare
               Size : constant Integer_64 :=
                 (if By_Rate then Integer_64 (Levels (C)) - Integer_64 (Rates (C)) + 256 else Integer_64 (Rates (C)));
            begin
               States (C).Limit :=
                 (if Size <= 0 then (if By_Rate then 0 else Raw (Power (0)))
                  elsif Size > 16#7FFF# then 16#7FFF_FFFF#
                  else Raw (Power (Integer_32 (Size))) and 16#7FFF_FFFF#);
            end;
         end loop;
      end Update_Limits;

      --  A number of ones, or that many bits below a leading one.
      procedure Read_Count (Value : out Unsigned_32) is
         Ones : Natural;
         Low  : Unsigned_32;
      begin
         Bits.Read_Ones (Main_Bits, Parts (Main.First .. Main.Last), 33, Ones);
         Value := Unsigned_32 (Ones);
         if Ones >= 2 then
            if Ones >= 32 then
               Good := False;
               return;
            end if;
            Bits.Read (Main_Bits, Parts (Main.First .. Main.Last), Ones - 1, Low);
            Value := Low or Shift_Left (1, Ones - 1);
         end if;
      end Read_Count;

      procedure Read_Number (C : Natural; Value : out Integer_32) is
         Data  : Byte_Array renames Parts (Main.First .. Main.Last);
         S     : Channel_State renames States (C);
         Ones  : Natural;
         Level : Unsigned_32;
         Base  : Unsigned_32;
         Add   : Unsigned_32;
         Bit   : Unsigned_32;
         Low   : Unsigned_32;

         function Median (N : Natural) return Unsigned_32 is (Shift_Right (S.Medians (N), 4) + 1);

         procedure Lower (N : Natural) is
            Scale : constant Unsigned_32 := Shift_Right (128, N);
         begin
            S.Medians (N) := S.Medians (N) - (S.Medians (N) + Scale - 2) / Scale * 2;
         end Lower;

         procedure Raise_It (N : Natural) is
            Scale : constant Unsigned_32 := Shift_Right (128, N);
         begin
            S.Medians (N) := S.Medians (N) + (S.Medians (N) + Scale) / Scale * 5;
         end Raise_It;
      begin
         Value := 0;
         if not Held_Zero and then not Held_One
           and then States (0).Medians (0) < 2 and then States (1).Medians (0) < 2
         then
            if Zeros > 0 then
               Zeros := Zeros - 1;
            else
               Read_Count (Zeros);
               if not Good then
                  return;
               elsif Zeros > 0 then
                  States (0).Medians := [others => 0];
                  States (1).Medians := [others => 0];
               end if;
            end if;
            if Zeros > 0 then
               S.Slow_Level := S.Slow_Level - Decay (S.Slow_Level);
               return;
            end if;
         end if;
         if Held_Zero then
            Level := 0;
            Held_Zero := False;
         else
            Bits.Read_Ones (Main_Bits, Data, 33, Ones);
            Level := Unsigned_32 (Ones);
            if Ones = 16 then
               Read_Count (Low);
               Level := Level + Low;
            elsif Ones > 16 then
               Good := False;
            end if;
            if not Good or else Bits.Overrun (Main_Bits) then
               Good := False;
               return;
            end if;
            declare
               Before : constant Boolean := Held_One;
            begin
               Held_One := (Level and 1) = 1;
               Level := Shift_Right (Level, 1) + (if Before then 1 else 0);
            end;
            Held_Zero := not Held_One;
         end if;
         if Hybrid and then C = 0 then
            Update_Limits;
         end if;
         case Level is
            when 0 =>
               Base := 0;
               Add := Median (0) - 1;
               Lower (0);
            when 1 =>
               Base := Median (0);
               Add := Median (1) - 1;
               Raise_It (0);
               Lower (1);
            when 2 =>
               Base := Median (0) + Median (1);
               Add := Median (2) - 1;
               Raise_It (0);
               Raise_It (1);
               Lower (2);
            when others =>
               Base := Median (0) + Median (1) + Median (2) * (Level - 2);
               Add := Median (2) - 1;
               Raise_It (0);
               Raise_It (1);
               Raise_It (2);
         end case;
         if S.Limit = 0 then
            --  A number of 0 .. Add in as few bits as it takes.
            if Add > 0 then
               declare
                  Length : constant Natural := Log_2 (Add);
                  Spare  : constant Unsigned_32 :=
                    Unsigned_32 (Shift_Left (Unsigned_64'(1), Length + 1) - Unsigned_64 (Add) - 1);
               begin
                  Bits.Read (Main_Bits, Data, Length, Low);
                  if Low >= Spare then
                     Bits.Read (Main_Bits, Data, 1, Bit);
                     Low := 2 * Low - Spare + Bit;
                  end if;
                  Base := Base + Low;
               end;
            end if;
         else
            --  Halve the range until it is as small as the error allowed.
            declare
               Middle : Unsigned_32 := Shift_Right (2 * Base + Add + 1, 1);
            begin
               while Add > S.Limit and then not Bits.Overrun (Main_Bits) loop
                  Bits.Read (Main_Bits, Data, 1, Bit);
                  if Bit = 1 then
                     Add := Add - (Middle - Base);
                     Base := Middle;
                  else
                     Add := Middle - Base - 1;
                  end if;
                  Middle := Shift_Right (2 * Base + Add + 1, 1);
               end loop;
               Base := Middle;
            end;
         end if;
         Bits.Read (Main_Bits, Data, 1, Bit);
         if Bits.Overrun (Main_Bits) then
            Good := False;
            return;
         end if;
         if By_Rate then
            S.Slow_Level := S.Slow_Level + Logarithm (Base) - Decay (S.Slow_Level);
         end if;
         Value := Signed (if Bit = 1 then not Base else Base);
      end Read_Number;

      function Scaled (Weight, Sample : Integer_32) return Integer_64 is
        (Arithmetic (Integer_64 (Weight) * Integer_64 (Sample) + 512, 10));

      --  Move a weight by Step towards the sign of the product; across channels it stays within -1024 .. 1024.
      procedure Follow (Weight : in out Integer_32; Step, Source, Coded : Integer_32; Bounded : Boolean := True) is
      begin
         if Source /= 0 and then Coded /= 0 then
            Weight := (if (Source < 0) = (Coded < 0) then Weight + Step else Weight - Step);
            if Bounded then
               Weight := Integer_32'Max (-1_024, Integer_32'Min (1_024, Weight));
            end if;
         end if;
      end Follow;

      --  Undo one pass for the samples of a frame. Turn is the frame number modulo 8.
      procedure Undo (P : in out Pass; Sample : in out Pair; Turn : Natural) with Inline is
         Source : Integer_32;
         Before : Integer_32;
      begin
         if P.Term > 0 then
            for C in 0 .. Sides loop
               if P.Term = 17 then
                  Source := Wrapped (2 * Integer_64 (P.Past (0) (C)) - Integer_64 (P.Past (1) (C)));
               elsif P.Term = 18 then
                  Source := Wrapped (Arithmetic (Integer_64 (Wrapped (3 * Integer_64 (P.Past (0) (C))
                                                                      - Integer_64 (P.Past (1) (C)))), 1));
               else
                  Source := P.Past (Turn) (C);
               end if;
               Before := Sample (C);
               Sample (C) := Wrapped (Integer_64 (Before) + Scaled (P.Weight (C), Source));
               Follow (P.Weight (C), P.Step, Source, Before, Bounded => False);
            end loop;
            if P.Term > 8 then
               P.Past (1) := P.Past (0);
               P.Past (0) := Sample;
            else
               P.Past ((Turn + P.Term) mod 8) := Sample;
            end if;
         elsif P.Term = -1 then
            Before := Sample (0);
            Sample (0) := Wrapped (Integer_64 (Before) + Scaled (P.Weight (0), P.Past (0) (0)));
            Follow (P.Weight (0), P.Step, P.Past (0) (0), Before);
            Before := Sample (1);
            Sample (1) := Wrapped (Integer_64 (Before) + Scaled (P.Weight (1), Sample (0)));
            Follow (P.Weight (1), P.Step, Sample (0), Before);
            P.Past (0) (0) := Sample (1);
         else
            Before := Sample (1);
            Sample (1) := Wrapped (Integer_64 (Before) + Scaled (P.Weight (1), P.Past (0) (1)));
            Follow (P.Weight (1), P.Step, P.Past (0) (1), Before);
            Source := Sample (1);
            if P.Term = -3 then
               Source := P.Past (0) (0);
               P.Past (0) (0) := Sample (1);
            end if;
            Before := Sample (0);
            Sample (0) := Wrapped (Integer_64 (Before) + Scaled (P.Weight (0), Source));
            Follow (P.Weight (0), P.Step, Source, Before);
            P.Past (0) (1) := Sample (0);
         end if;
      end Undo;

      --  The integer a decoded number stands for.
      function Whole (Number : Integer_32) return Integer_32 is
         Value : Unsigned_32 := Raw (Number);
         Low   : Unsigned_32;
         Count : Natural;
      begin
         if Extra_Count > 0 then
            Value := Shift_Left (Value, Extra_Count);
            if Have_More then
               Count := Extra_Count;
               if Widest > 0 then
                  --  Large numbers have fewer extra bits, in the upper places.
                  Low := (if Number < 0 then not Raw (Number) else Raw (Number));
                  Count := Integer'Min (Count, Integer'Max (0, Widest - (if Low = 0 then 0 else Log_2 (Low) + 1)));
               end if;
               Bits.Read (More, Parts (Extra.First .. Extra.Last), Count, Low);
               Value := Value or Shift_Left (Low, Extra_Count - Count);
            end if;
         end if;
         Low := (Value and Fill_And) or Fill_Or;
         Value := Shift_Left (Value + Low, Fill_Shift) - Low;
         More_Sum := More_Sum * 9 + (Value and 16#FFFF#) * 3 + Shift_Right (Value, 16);
         if Hybrid then
            Value := Raw (Integer_32 (Integer_64'Max (Smallest, Integer_64'Min (Largest,
                                                                              Integer_64 (Signed (Value))))));
         end if;
         return Signed (Shift_Right_Arithmetic (Shift_Left (Shift_Left (Value, Low_Shift), 32 - Width), 32 - Width));
      end Whole;

      function More_Bits (Count : Natural) return Unsigned_32 is
         Value : Unsigned_32;
      begin
         Bits.Read (More, Parts (Extra.First .. Extra.Last), Count, Value);
         return Value;
      end More_Bits;

      --  The floating-point number a decoded number stands for.
      function Real (Number : Integer_32) return Long_Float is
         Size     : Unsigned_32 := Raw (Number);
         Negative : Boolean := False;
         Exponent : Natural := Float_Exponent;
         Shift    : Natural;
         Empty    : Natural;   --  the low bits that are zeros without saying so

         function Flag (Mask : Natural) return Boolean is ((Unsigned_32 (Float_Flags) and Unsigned_32 (Mask)) /= 0);
      begin
         if Size /= 0 then
            Size := Shift_Left (Size, Float_Shift);
            Negative := (Size and 16#8000_0000#) /= 0;
            if Negative then
               Size := -Size;
            end if;
            if Size >= 16#100_0000# then
               --  Not a finite number.
               Size := (if Have_More and then More_Bits (1) = 1 then More_Bits (23) else 0);
               Exponent := 255;
            elsif Exponent > 0 and then Size /= 0 then
               Shift := 23 - Log_2 (Size);
               if Exponent <= Shift then
                  Exponent := Exponent - 1;
                  Shift := Exponent;
               end if;
               Exponent := Exponent - Shift;
               if Shift > 0 then
                  Size := Shift_Left (Size, Shift);
                  if Flag (1) or else (Have_More and then Flag (2) and then More_Bits (1) = 1) then
                     Size := Size or (Shift_Left (1, Shift) - 1);
                  elsif Have_More and then Flag (4) then
                     Empty := (if Most_Ones > 0 and then Shift > Most_Ones then Shift - Most_Ones else 0);
                     Empty := Natural'Max (Empty, Natural'Min (Low_Zeros, Shift));
                     if Shift > Empty then
                        Size := Size or Shift_Left (More_Bits (Shift - Empty), Empty);
                     end if;
                  end if;
               end if;
            end if;
            Size := Size and 16#7F_FFFF#;
         else
            Exponent := 0;
            if Have_More and then Flag (8) then
               if More_Bits (1) = 1 then
                  Size := More_Bits (23);
                  if Float_Exponent >= 25 then
                     Exponent := Natural (More_Bits (8));
                  end if;
                  Negative := More_Bits (1) = 1;
               elsif Flag (16) then
                  Negative := More_Bits (1) = 1;
               end if;
            end if;
         end if;
         More_Sum := More_Sum * 27 + Size * 9 + Unsigned_32 (Exponent) * 3 + (if Negative then 1 else 0);
         if Exponent = 255 then
            return 0.0;
         end if;
         return Long_Float
           (To_Float ((if Negative then 16#8000_0000# else 0) or Shift_Left (Unsigned_32 (Exponent), 23) or Size));
      end Real;
   begin
      Result := Bad_Data;
      if Is_DSD (Flags) then
         Result := Unsupported_DSD;
         return;
      end if;
      loop
         Next_Part (Parts, Place, Item, Found);
         exit when not Found;
         Take (Item);
         if not Good then
            return;
         end if;
         Place := Item.Next;
      end loop;
      if not Have_Terms or else not Have_Entropy or else Main.Last < Main.First or else Main.First = 0
        or else (Hybrid and then not Have_Hybrid) or else (As_Float and then not Have_Float)
      then
         return;
      end if;
      Bits.Start (Main_Bits, Parts (Main.First .. Main.Last), Main.First);
      if Have_More then
         Bits.Start (More, Parts (Extra.First .. Extra.Last), Extra.First);
         More_Checksum := More_Bits (32);
         if Newer and then As_Float then
            Low_Zeros := Natural (More_Bits (5));
            Most_Ones := Natural (More_Bits (5));
         elsif Newer then
            Widest := Natural (More_Bits (5));
         end if;
      end if;
      declare
         Ints   : array (0 .. 1) of Buffers.Integer_Samples (0 .. 511) := [others => [others => 0]];
         Reals  : array (0 .. 1) of Buffers.Float_Samples (0 .. 511) := [others => [others => 0.0]];
         Sample : Pair := [others => 0];
         Filled : Natural := 0;

         --  Hand over what is gathered up to frame Last. A stereo block of two equal channels holds one of them.
         procedure Flush (Last : Natural) is
         begin
            for C in 0 .. (if Is_Mono (Flags) then 0 else 1) loop
               if As_Float then
                  Into.Put (Channel + C, Last + 1 - Filled, Reals (Natural'Min (C, Sides)) (0 .. Filled - 1));
               else
                  Into.Put (Channel + C, Last + 1 - Filled, Ints (Natural'Min (C, Sides)) (0 .. Filled - 1));
               end if;
            end loop;
            Filled := 0;
         end Flush;
      begin
         for N in 0 .. Header.Samples - 1 loop
            for C in 0 .. Sides loop
               Read_Number (C, Sample (C));
               if not Good then
                  return;
               end if;
            end loop;
            for P of Passes (1 .. Count) loop
               Undo (P, Sample, N mod 8);
            end loop;
            if Stereo then
               if Joint then
                  Sample (1) := Wrapped (Integer_64 (Sample (1)) - Arithmetic (Integer_64 (Sample (0)), 1));
                  Sample (0) := Wrapped (Integer_64 (Sample (0)) + Integer_64 (Sample (1)));
               end if;
               Sum := (Sum * 3 + Raw (Sample (0))) * 3 + Raw (Sample (1));
            else
               Sum := Sum * 3 + Raw (Sample (0));
            end if;
            for C in 0 .. Sides loop
               if As_Float then
                  Reals (C) (Filled) := Real (Sample (C));
               else
                  Ints (C) (Filled) := Whole (Sample (C));
               end if;
            end loop;
            Filled := Filled + 1;
            if Filled = 512 or else N = Header.Samples - 1 then
               Flush (N);
            end if;
         end loop;
         if Sum /= Header.Checksum or else (Have_More and then More_Sum /= More_Checksum) then
            Result := Bad_Checksum;
            return;
         end if;
      end;
      Result := No_Problem;
   end Decode;

end Audiolib.Internal.WavPack;
