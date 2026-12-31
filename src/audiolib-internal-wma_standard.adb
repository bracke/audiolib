with Ada.Numerics.Long_Elementary_Functions;
with Audiolib.Internal.Code_Books;
with Audiolib.Internal.MSB_Bits;
with Audiolib.Internal.WMA_Codes;
with Audiolib.Internal.WMA_Tables;
with Interfaces;

package body Audiolib.Internal.WMA_Standard is

   use Ada.Numerics.Long_Elementary_Functions;
   use Interfaces;
   use Audiolib.Internal.Sound_Sinks;
   use Audiolib.Internal.WMA_Sound;

   package T renames Audiolib.Internal.WMA_Tables;

   --  The limits of the bands in hertz.
   Limits : constant array (Band_Index) of Positive :=
     [100, 200, 300, 400, 510, 630, 770, 920, 1_080, 1_270, 1_480, 1_720, 2_000, 2_320, 2_700, 3_150, 3_700, 4_400,
      5_300, 6_400, 7_700, 9_500, 12_000, 15_500, 24_500];

   --  The greatest sum of gains that is taken for sound, in decibels.
   Max_Gain : constant := 640;

   ---------------------------------------------------------------------------------------------------------------
   --  Setting up.

   --  The bands of a block of Lines lines.
   procedure Lay_Bands (Info : in out Size_Info; Version_1 : Boolean; Rate, Lines : Positive) is
      Last : Natural := 0;

      procedure Take (Widths : T.Symbol_List) is
      begin
         for W of Widths loop
            Info.Bands := Info.Bands + 1;
            Info.Widths (Info.Bands) := W;
         end loop;
      end Take;
   begin
      Info.Bands := 0;
      if not Version_1 and then Rate >= 22_050 and then Lines in 128 | 256 | 512 then
         if Rate >= 44_100 then
            Take (case Lines is when 128 => T.Bands_44100_128, when 256 => T.Bands_44100_256,
                                when others => T.Bands_44100_512);
         elsif Rate >= 32_000 then
            Take (case Lines is when 128 => T.Bands_32000_128, when 256 => T.Bands_32000_256,
                                when others => T.Bands_32000_512);
         else
            Take (case Lines is when 128 => T.Bands_22050_128, when 256 => T.Bands_22050_256,
                                when others => T.Bands_22050_512);
         end if;
         return;
      end if;
      for L of Limits loop
         declare
            Line : constant Natural := Natural'Min
              (Lines, (if Version_1 then (2 * Lines * L + Rate / 2) / Rate
                       else (2 * Lines * L + 2 * Rate) / (4 * Rate) * 4));
         begin
            if Version_1 or else Line > Last then
               Info.Bands := Info.Bands + 1;
               Info.Widths (Info.Bands) := Line - Last;
            end if;
            Last := Line;
            exit when Last = Lines;
         end;
      end loop;
      Info.Widths (Info.Bands) := Info.Widths (Info.Bands) + Lines - Last;
   end Lay_Bands;

   overriding procedure Configure
     (Item   : in out Standard_Core;
      Stream : WMA_Sound.Format;
      Fault  : out WMA_Sound.Problem)
   is
      Rate   : constant Positive := Stream.Sample_Rate;
      --  Bits of a sample, and those of a sample of two channels weighed as one.
      Spent, Weighed : Long_Float;
      Highest        : Long_Float := 0.5 * Long_Float (Rate);
      Variable       : Boolean;
   begin
      if Stream.Channels > 2 or else Rate not in 1_000 .. 50_000 or else Stream.Block_Align = 0
        or else Stream.Bytes_Per_Second not in 1 .. 1_000_000
      then
         Fault := Damaged;
         return;
      end if;
      Item.Version_1 := Stream.Version = Version_1;
      Item.Channels := Stream.Channels;
      Item.Align := Stream.Block_Align;
      Item.Coded_Exponents := (Stream.Flags and 1) /= 0;
      Item.Reservoir := (Stream.Flags and 2) /= 0;
      Variable := (Stream.Flags and 4) /= 0 and then not (Stream.Version = Version_2 and then Stream.Flags = 16#D#
                                                          and then Stream.Extra_Count >= 8);
      Item.Frame_Bits := WMA_Codes.Frame_Bits (Rate, (if Item.Version_1 then 1 else 2));
      Item.Frame := 2 ** Item.Frame_Bits;
      Item.Sizes := 1;
      Item.Size_Bits := 0;
      if Variable then
         Item.Sizes := 1 + Natural'Min
           (Natural (Shift_Right (Stream.Flags, 3) and 3) + 1
              + (if 8 * Stream.Bytes_Per_Second / Item.Channels >= 32_000 then 2 else 0),
            Item.Frame_Bits - 7);
         Item.Size_Bits := WMA_Codes.Log_2 (Item.Sizes - 1) + 1;
      end if;
      Spent := 8.0 * Long_Float (Stream.Bytes_Per_Second) / Long_Float (Item.Channels * Rate);
      Weighed := (if Item.Channels = 2 then 1.6 * Spent else Spent);
      Item.Offset_Bits :=
        2 + WMA_Codes.Log_2
              (Positive'Max (1, Natural (Long_Float'Floor (Spent * Long_Float (Item.Frame) / 8.0 + 0.5))));
      if Item.Offset_Bits > 22 then
         Fault := Damaged;
         return;
      end if;
      --  Whether bands are left to noise, and from which frequency on.
      Item.Noisy := True;
      declare
         Class : constant Natural :=
           (if Item.Version_1 then Rate
            elsif Rate >= 44_100 then 44_100
            elsif Rate >= 22_050 then 22_050
            elsif Rate >= 16_000 then 16_000
            elsif Rate >= 11_025 then 11_025
            elsif Rate >= 8_000 then 8_000
            else Rate);
         Part  : Long_Float;
      begin
         case Class is
            when 44_100 =>
               Item.Noisy := Weighed < 0.61;
               Part := 0.4;
            when 22_050 =>
               Item.Noisy := Weighed < 1.16;
               Part := (if Weighed >= 0.72 then 0.7 else 0.6);
            when 16_000 =>
               Part := (if Spent > 0.5 then 0.5 else 0.3);
            when 11_025 =>
               Part := 0.7;
            when 8_000 =>
               Item.Noisy := Spent <= 0.75;
               Part := (if Spent <= 0.625 then 0.5 else 0.65);
            when others =>
               Part := (if Spent >= 0.8 then 0.75 elsif Spent >= 0.6 then 0.6 else 0.5);
         end case;
         if Item.Noisy then
            Highest := Highest * Part;
         end if;
      end;
      Item.First_Line := (if Item.Version_1 then 3 else 0);
      for K in 0 .. Item.Sizes - 1 loop
         declare
            Info  : Size_Info renames Item.Of_Size (K);
            Lines : constant Positive := Item.Frame / 2 ** K;
            Line  : Natural := 0;
         begin
            Lay_Bands (Info, Item.Version_1, Rate, Lines);
            Info.Last_Line := (Item.Frame - Item.Frame * 9 / 100) / 2 ** K;
            Info.High_Start := Natural'Min
              (Info.Last_Line,
               Natural (Long_Float'Floor (2.0 * Long_Float (Lines) * Highest / Long_Float (Rate) + 0.5)));
            Info.Highs := 0;
            for B in 1 .. Info.Bands loop
               declare
                  From : constant Natural := Natural'Max (Line, Info.High_Start);
               begin
                  Line := Line + Info.Widths (B);
                  if Natural'Min (Line, Info.Last_Line) > From then
                     Info.Highs := Info.Highs + 1;
                     Info.High_Width (Info.Highs) := Natural'Min (Line, Info.Last_Line) - From;
                  end if;
               end;
            end loop;
            MDCT.Prepare (Item.Plans (K), 2 * Lines);
            Make_Window (Item.Windows (Lines .. 2 * Lines - 1));
         end;
      end loop;
      Item.Codes := (if Rate < 32_000 or else Weighed >= 1.16 then 5 elsif Weighed < 0.72 then 1 else 3);
      Item.Noise_Scale := (if Item.Coded_Exponents then 0.02 else 0.04);
      declare
         Seed : Unsigned_32 := 1;
      begin
         for N of Item.Noise loop
            Seed := Seed * 314_159 + 1;
            N := (if Seed >= 2 ** 31 then Long_Float (Seed) - 2.0 ** 32 else Long_Float (Seed))
                 * 2.0 ** (-31) * Sqrt (3.0) * Item.Noise_Scale;
         end loop;
      end;
      Reset (Item);
      Fault := No_Problem;
   end Configure;

   overriding procedure Reset (Item : in out Standard_Core) is
   begin
      for C of Item.Past loop
         C.Room := [others => 0.0];
         C.Has_Some := False;
      end loop;
      Item.Fresh_Sizes := True;
      Item.Before := 0;
      Item.Now := 0;
      Item.After := 0;
      Item.Kept_Bytes := 0;
      Item.Number := -1;
      Item.Begun := False;
      Item.To_Drop := Item.Frame;
   end Reset;

   ---------------------------------------------------------------------------------------------------------------
   --  Decoding.

   --  The exponents of a channel as ten line spectral coefficients.
   procedure Read_Spectrum
     (Item : in out Standard_Core; Channel : Pair; From : in out MSB_Bits.Reader; Data : Byte_Array)
   is
      Past  : Channel_State renames Item.Past (Channel);
      Lines : constant Positive := Item.Frame / 2 ** Item.Now;
      Pairs : array (0 .. 9) of Long_Float;
      Value : Unsigned_32;
   begin
      for K in Pairs'Range loop
         MSB_Bits.Read (From, Data, (if K in 0 | 8 | 9 then 3 else 4), Value);
         Pairs (K) := T.Line_Spectrum (K, Natural (Value));
      end loop;
      Past.Highest := 0.0;
      for L in 0 .. Lines - 1 loop
         declare
            W     : constant Long_Float := 2.0 * Cos (Ada.Numerics.Pi * Long_Float (L) / Long_Float (Lines));
            Even  : Long_Float := 0.5;
            Odd   : Long_Float := 0.5;
            Power : Long_Float;
         begin
            for K in 0 .. 4 loop
               Odd := Odd * (W - Pairs (2 * K));
               Even := Even * (W - Pairs (2 * K + 1));
            end loop;
            Power := Even * Even * (2.0 - W) + Odd * Odd * (2.0 + W);
            Power := 1.0 / Sqrt (Sqrt (Long_Float'Max (Power, 1.0E-30)));
            Past.Exponents (L) := Power;
            Past.Highest := Long_Float'Max (Past.Highest, Power);
         end;
      end loop;
   end Read_Spectrum;

   --  Ten to the power of Sixteenths / 16.
   Exponent_Values : constant array (-60 .. 95) of Long_Float :=
     [for K in -60 .. 95 => 10.0 ** (Long_Float (K) / 16.0)];

   --  The exponents of a channel, one for each band, as changes.
   procedure Read_Exponents
     (Item : in out Standard_Core; Channel : Pair; From : in out MSB_Bits.Reader; Data : Byte_Array; Good : out Boolean)
   is
      Info    : Size_Info renames Item.Of_Size (Item.Now);
      Past    : Channel_State renames Item.Past (Channel);
      Current : Integer := 36;
      Line    : Natural := 0;
      Value   : Unsigned_32;
      Change  : Natural;
   begin
      Good := False;
      Past.Highest := 0.0;
      for B in 1 .. Info.Bands loop
         if B = 1 and then Item.Version_1 then
            MSB_Bits.Read (From, Data, 5, Value);
            Current := Natural (Value) + 10;
         else
            Code_Books.Read (WMA_Codes.Exponent, From, Data, Change);
            Current := Current + Change - 60;
         end if;
         if Current not in Exponent_Values'Range then
            return;
         end if;
         Past.Exponents (Line .. Line + Info.Widths (B) - 1) := [others => Exponent_Values (Current)];
         Past.Highest := Long_Float'Max (Past.Highest, Exponent_Values (Current));
         Line := Line + Info.Widths (B);
      end loop;
      Good := True;
   end Read_Exponents;

   --  The levels of Count lines as runs of zeros and what ends them.
   procedure Read_Levels
     (Book       : Code_Books.Run_Book;
      Count      : Natural;
      Run_Bits   : Natural;
      Level_Bits : Natural;
      From       : in out MSB_Bits.Reader;
      Data       : Byte_Array;
      Into       : in out Block_Lines;
      Sounds       : in out Boolean;
      Good       : out Boolean)
   is
      Line   : Natural := 0;
      Symbol : Natural;
      Level, Run, Plus : Unsigned_32;
   begin
      Good := False;
      while Line < Count loop
         Code_Books.Read (Book.Code, From, Data, Symbol);
         exit when Symbol = 1;
         if Symbol = 0 then
            MSB_Bits.Read (From, Data, Level_Bits, Level);
            MSB_Bits.Read (From, Data, Run_Bits, Run);
         else
            Level := Unsigned_32 (Book.Levels (Symbol + 1));
            Run := Unsigned_32 (Book.Runs (Symbol + 1));
         end if;
         MSB_Bits.Read (From, Data, 1, Plus);
         Line := Line + Natural (Run);
         if Line >= Count then
            return;
         end if;
         Into (Line) := (if Plus = 1 then Long_Float (Level) else -Long_Float (Level));
         Sounds := True;
         Line := Line + 1;
      end loop;
      Good := True;
   end Read_Levels;

   --  Add a transformed block to the room of a channel, with windows that fit its neighbours.
   procedure Overlap (Item : in out Standard_Core; Channel : Pair; Place : Natural; Sound : MDCT.Real_Array) is
      Room  : Frame_Room renames Item.Past (Channel).Room;
      Lines : constant Positive := Item.Frame / 2 ** Item.Now;
      Rise  : constant Positive := Positive'Min (Lines, Item.Frame / 2 ** Item.Before);
      Fall  : constant Positive := Positive'Min (Lines, Item.Frame / 2 ** Item.After);
      First : Natural := Place + (Lines - Rise) / 2;
      From  : Natural := Sound'First + (Lines - Rise) / 2;
   begin
      for K in 0 .. Rise - 1 loop
         Room (First + K) := Room (First + K) + Sound (From + K) * Item.Windows (Rise + K);
      end loop;
      Room (First + Rise .. Place + Lines - 1) := Sound (From + Rise .. Sound'First + Lines - 1);
      First := Place + Lines;
      From := Sound'First + Lines;
      Room (First .. First + (Lines - Fall) / 2 - 1) := Sound (From .. From + (Lines - Fall) / 2 - 1);
      First := First + (Lines - Fall) / 2;
      From := From + (Lines - Fall) / 2;
      for K in 0 .. Fall - 1 loop
         Room (First + K) := Sound (From + K) * Item.Windows (2 * Fall - 1 - K);
      end loop;
      Room (First + Fall .. Place + 2 * Lines - 1) := [others => 0.0];
   end Overlap;

   --  Decode the block at Position of the frame.
   procedure Decode_Block
     (Item     : in out Standard_Core;
      From     : in out MSB_Bits.Reader;
      Data     : Byte_Array;
      Position : in out Natural;
      Coded    : in out Boolean;
      Sounds     : in out Boolean;
      Good     : out Boolean)
   is
      type Flag_List is array (Pair) of Boolean;
      type High_Flags is array (Pair, High_Index) of Boolean;
      type High_Levels is array (Pair, High_Index) of Integer;

      --  A size of a block.
      procedure Read_Size (Size : out Size_Index; Right : in out Boolean) is
         Value : Unsigned_32;
      begin
         MSB_Bits.Read (From, Data, Item.Size_Bits, Value);
         Right := Right and then Value < Unsigned_32 (Item.Sizes);
         Size := (if Value < Unsigned_32 (Item.Sizes) then Natural (Value) else 0);
      end Read_Size;

      Right     : Boolean := True;
      Lines     : Positive;
      Value     : Unsigned_32;
      Joint     : Boolean := False;
      Is_Coded  : Flag_List := [others => False];
      Gain      : Natural := 1;
      Lefts     : array (Pair) of Natural := [others => 0];     --  how many lines have levels
      Is_Noise  : High_Flags := [others => [others => False]];
      Loudness  : High_Levels := [others => [others => 0]];
      Levels    : array (Pair) of Block_Lines;
      Spectrum  : array (Pair) of Block_Lines;
   begin
      Good := False;
      if Item.Size_Bits > 0 then
         if Item.Fresh_Sizes then
            Read_Size (Item.Before, Right);
            Read_Size (Item.Now, Right);
            Item.Fresh_Sizes := False;
         else
            Item.Before := Item.Now;
            Item.Now := Item.After;
         end if;
         Read_Size (Item.After, Right);
      end if;
      Lines := Item.Frame / 2 ** Item.Now;
      if not Right or else Position + Lines > Item.Frame then
         return;
      end if;
      if Item.Channels = 2 then
         MSB_Bits.Read (From, Data, 1, Value);
         Joint := Value = 1;
      end if;
      for C in 1 .. Item.Channels loop
         MSB_Bits.Read (From, Data, 1, Value);
         Is_Coded (C) := Value = 1;
         Coded := Coded or else Is_Coded (C);
      end loop;
      if (for some F of Is_Coded => F) then
         declare
            Info : Size_Info renames Item.Of_Size (Item.Now);
         begin
            loop
               MSB_Bits.Read (From, Data, 7, Value);
               Gain := Gain + Natural (Value);
               if MSB_Bits.Overrun (From) or else Gain > Max_Gain then
                  return;
               end if;
               exit when Value /= 127;
            end loop;
            --  Which of the high bands are noise, and how loud it is.
            for C in 1 .. Item.Channels loop
               Lefts (C) := Info.Last_Line - Item.First_Line;
               if Is_Coded (C) and then Item.Noisy then
                  for B in 1 .. Info.Highs loop
                     MSB_Bits.Read (From, Data, 1, Value);
                     Is_Noise (C, B) := Value = 1;
                     if Value = 1 then
                        Lefts (C) := Lefts (C) - Info.High_Width (B);
                     end if;
                  end loop;
               end if;
            end loop;
            for C in 1 .. Item.Channels loop
               declare
                  First   : Boolean := True;
                  Current : Integer := 0;
                  Change  : Natural;
               begin
                  for B in 1 .. Info.Highs loop
                     if Is_Noise (C, B) then
                        if First then
                           MSB_Bits.Read (From, Data, 7, Value);
                           Current := Natural (Value) - 19;
                           First := False;
                        else
                           Code_Books.Read (WMA_Codes.Noise_Level, From, Data, Change);
                           Current := Current + Change - 18;
                        end if;
                        Loudness (C, B) := Current;
                     end if;
                  end loop;
               end;
            end loop;
            --  A block shorter than the frame can keep the exponents of the one before.
            Value := 1;
            if Item.Now > 0 then
               MSB_Bits.Read (From, Data, 1, Value);
            end if;
            for C in 1 .. Item.Channels loop
               if Is_Coded (C) then
                  if Value = 1 then
                     if Item.Coded_Exponents then
                        Read_Exponents (Item, C, From, Data, Right);
                     else
                        Read_Spectrum (Item, C, From, Data);
                     end if;
                     if not Right then
                        return;
                     end if;
                     Item.Past (C).Exponent_Of := Item.Now;
                     Item.Past (C).Has_Some := True;
                  elsif not Item.Past (C).Has_Some then
                     return;
                  end if;
               end if;
            end loop;
            for C in 1 .. Item.Channels loop
               if Is_Coded (C) then
                  Levels (C) := [others => 0.0];
                  Read_Levels
                    (WMA_Codes.Runs (Item.Codes + (if C = 2 and then Joint then 1 else 0)).all, Lefts (C),
                     Item.Frame_Bits,
                     (if Gain < 15 then 13 elsif Gain < 32 then 12 elsif Gain < 40 then 11 elsif Gain < 45 then 10
                      else 9),
                     From, Data, Levels (C), Sounds, Right);
                  if not Right then
                     return;
                  end if;
               end if;
               if Item.Version_1 and then Item.Channels = 2 then
                  MSB_Bits.Align (From);
               end if;
            end loop;
            if MSB_Bits.Overrun (From) then
               return;
            end if;
            --  From levels to lines.
            for C in 1 .. Item.Channels loop
               if Is_Coded (C) then
                  declare
                     Past   : Channel_State renames Item.Past (C);
                     Into   : Block_Lines renames Spectrum (C);
                     --  The transform of these formats has the opposite sign.
                     Whole  : constant Long_Float :=
                       -(if Item.Version_1 then Sqrt (2.0 / Long_Float (Lines)) else 2.0 / Long_Float (Lines))
                         / Past.Highest / 32_768.0;
                     Factor : constant Long_Float := Whole * 10.0 ** (Long_Float (Gain) / 20.0);
                     Line   : Natural := 0;      --  of the block
                     Base   : Natural := 0;      --  of the exponents
                     Next   : Natural := 0;      --  of the levels
                     Power  : array (High_Index) of Long_Float := [others => 1.0];
                     Loud   : High_Index := 1;

                     --  The place among the exponents that is Count lines of this block further.
                     function Further (Count : Natural) return Natural is
                       (Natural'Min (Max_Frame - 1, Base + Count * 2 ** Item.Now / 2 ** Past.Exponent_Of));

                     function Noise return Long_Float is
                     begin
                        return Result : constant Long_Float := Item.Noise (Item.Next_Noise) do
                           Item.Next_Noise := (Item.Next_Noise + 1) mod 8_192;
                        end return;
                     end Noise;

                     --  Lines with levels, and a little noise.
                     procedure Fill_Coded (Count : Natural) is
                     begin
                        for K in 0 .. Count - 1 loop
                           Into (Line) := (Levels (C) (Next) + (if Item.Noisy then Noise else 0.0))
                             * Past.Exponents (Further (K)) * Factor;
                           Line := Line + 1;
                           Next := Next + 1;
                        end loop;
                        Base := Further (Count);
                     end Fill_Coded;
                  begin
                     if not Item.Noisy then
                        Into (0 .. Item.First_Line - 1) := [others => 0.0];
                        Line := Item.First_Line;
                        Base := Further (Item.First_Line);
                        Fill_Coded (Lefts (C));
                        Into (Line .. Lines - 1) := [others => 0.0];
                     else
                        for K in 0 .. Item.First_Line - 1 loop
                           Into (K) := Noise * Past.Exponents (Further (K)) * Factor;
                        end loop;
                        Base := Further (Info.High_Start);
                        for B in 1 .. Info.Highs loop
                           if Is_Noise (C, B) then
                              declare
                                 Sum : Long_Float := 0.0;
                              begin
                                 for K in 0 .. Info.High_Width (B) - 1 loop
                                    Sum := Sum + Past.Exponents (Further (K)) ** 2;
                                 end loop;
                                 Power (B) := Sum / Long_Float (Info.High_Width (B));
                                 Loud := B;
                              end;
                           end if;
                           Base := Further (Info.High_Width (B));
                        end loop;
                        Base := 0;
                        Line := Item.First_Line;
                        Base := Further (Item.First_Line);
                        Fill_Coded (Info.High_Start - Item.First_Line);
                        for B in 1 .. Info.Highs loop
                           if Is_Noise (C, B) then
                              declare
                                 Level : constant Long_Float :=
                                   Sqrt (Power (B) / Power (Loud)) * 10.0 ** (Long_Float (Loudness (C, B)) / 20.0)
                                   * Whole / Item.Noise_Scale;
                              begin
                                 for K in 0 .. Info.High_Width (B) - 1 loop
                                    Into (Line) := Noise * Past.Exponents (Further (K)) * Level;
                                    Line := Line + 1;
                                 end loop;
                                 Base := Further (Info.High_Width (B));
                              end;
                           else
                              Fill_Coded (Info.High_Width (B));
                           end if;
                        end loop;
                        declare
                           Step : constant Natural :=
                             (2 ** Item.Now + 2 ** Past.Exponent_Of - 1) / 2 ** Past.Exponent_Of;
                           Last : constant Long_Float := Past.Exponents (Natural'Max (Base, Step) - Step) * Factor;
                        begin
                           while Line < Lines loop
                              Into (Line) := Noise * Last;
                              Line := Line + 1;
                           end loop;
                        end;
                     end if;
                  end;
               end if;
            end loop;
         end;
         if Joint and then Is_Coded (2) then
            if not Is_Coded (1) then
               Spectrum (1) (0 .. Lines - 1) := [others => 0.0];
               Is_Coded (1) := True;
            end if;
            for K in 0 .. Lines - 1 loop
               declare
                  Middle : constant Long_Float := Spectrum (1) (K);
                  Side   : constant Long_Float := Spectrum (2) (K);
               begin
                  Spectrum (1) (K) := Middle + Side;
                  Spectrum (2) (K) := Middle - Side;
               end;
            end loop;
         end if;
      end if;
      declare
         Sound : MDCT.Real_Array (0 .. 2 * Lines - 1) := [others => 0.0];
      begin
         for C in 1 .. Item.Channels loop
            if Is_Coded (C) then
               MDCT.Inverse (Item.Plans (Item.Now), Spectrum (C) (0 .. Lines - 1), Sound);
            elsif not (Joint and then C = 2) then
               --  Without a difference both channels are the same.
               Sound := [others => 0.0];
            end if;
            Overlap (Item, C, Item.Frame / 2 + Position - Lines / 2, Sound);
         end loop;
      end;
      Position := Position + Lines;
      Good := True;
   end Decode_Block;

   --  Samples of the room behind the frame that no later block changes.
   function Settled (Item : Standard_Core) return Natural is
     ((Item.Frame - Item.Frame / 2 ** Natural'Max (Item.Now, Item.After)) / 2);

   --  Give Count samples of the room, and move it on by a frame.
   procedure Give (Item : in out Standard_Core; Count : Natural; Into : in out Sink; Fits : out Boolean) is
      First : constant Natural := Frames (Into);
   begin
      Extend (Into, Count, Fits);
      if Fits then
         for C in 1 .. Item.Channels loop
            Put (Into, C, First, Item.Past (C).Room (0 .. Count - 1));
         end loop;
      end if;
      for C of Item.Past loop
         C.Room (0 .. Item.Frame - 1) := C.Room (Item.Frame .. 2 * Item.Frame - 1);
         C.Room (Item.Frame .. 2 * Item.Frame - 1) := [others => 0.0];
      end loop;
   end Give;

   --  Decode a frame. Silent: it is the first, and codes sound without a single level.
   procedure Decode_Frame
     (Item   : in out Standard_Core;
      From   : in out MSB_Bits.Reader;
      Data   : Byte_Array;
      Silent : in out Boolean;
      Good   : out Boolean)
   is
      Position : Natural := 0;
      Coded    : Boolean := False;
      Sounds     : Boolean := False;
   begin
      loop
         Decode_Block (Item, From, Data, Position, Coded, Sounds, Good);
         exit when not Good or else Position = Item.Frame;
      end loop;
      if Good and then not Item.Begun then
         Item.Begun := True;
         Silent := Coded and then not Sounds;
      end if;
   end Decode_Frame;

   overriding procedure Decode
     (Item   : in out Standard_Core;
      Packet : Byte_Array;
      Into   : in out Sound_Sinks.Sink;
      Where  : out WMA_Sound.Place;
      Fault  : out WMA_Sound.Problem)
   is
      From    : MSB_Bits.Reader;
      Value   : Unsigned_32;
      Silent  : Boolean := False;
      Good    : Boolean := True;
      Fits    : Boolean := True;
      Gapped  : Boolean := False;             --  packets are missing before this one
      Lost    : Boolean := False;             --  they are, or the packet before could not be decoded
      Starts  : Natural := 1;
      Offset  : Natural := 0;
      Begun   : constant Boolean := Item.Begun;
      Leading : Natural := 0;                 --  samples given before the first frame that starts in this packet
      Taken   : constant Natural := Frames (Into);  --  of the packets before

      --  Give up; what a later packet needs of this one is gone.
      procedure Fail (Why : WMA_Sound.Failure) is
      begin
         Fault := Why;
         Item.Kept_Bytes := 0;
         Item.Fresh_Sizes := True;
         Item.Lost := True;
      end Fail;

      --  Decode a frame and give it.
      procedure One_Frame (Reader : in out MSB_Bits.Reader; Data : Byte_Array) is
      begin
         Decode_Frame (Item, Reader, Data, Silent, Good);
         if Good then
            Give (Item, Item.Frame, Into, Fits);
         end if;
         if not Good then
            Fail (if MSB_Bits.Overrun (Reader) then Short else Damaged);
         elsif not Fits then
            Fail (Too_Much);
         end if;
      end One_Frame;
   begin
      Where := (others => <>);
      Fault := No_Problem;
      if Packet'Length < Item.Align then
         Fail (Short);
         return;
      end if;
      declare
         Data : Byte_Array renames Packet (Packet'First .. Packet'First + Byte_Offset (Item.Align) - 1);
      begin
         MSB_Bits.Start (From, Data, Data'First);
         if Item.Reservoir then
            MSB_Bits.Read (From, Data, 4, Value);
            Gapped := not Item.Lost and then Item.Number >= 0 and then Natural (Value) /= (Item.Number + 1) mod 16;
            Lost := Item.Lost or else Gapped;
            if Lost then
               Reset (Item);
               Item.Begun := True;
            end if;
            Item.Number := Natural (Value);
            MSB_Bits.Read (From, Data, 4, Value);
            Starts := Natural (Value);
            if Starts = 0 then
               --  No frame ends here, and no offset follows: the packet is the middle of the frame that is kept.
               Where.Strays := Begun and then not Lost;
               if Item.Kept_Bytes > 0 then
                  if Item.Kept_Bytes + Data'Length - 1 > Max_Kept then
                     Fail (Damaged);
                     return;
                  end if;
                  Item.Kept (Item.Kept_Bytes .. Item.Kept_Bytes + Data'Length - 2) :=
                    Data (Data'First + 1 .. Data'Last);
                  Item.Kept_Bytes := Item.Kept_Bytes + Data'Length - 1;
               end if;
               if Gapped then
                  Fault := Gap;
               end if;
               return;
            end if;
            MSB_Bits.Read (From, Data, Item.Offset_Bits + 3, Value);
            Offset := Natural (Value);
            if Offset > 8 * Item.Align - 8 - (Item.Offset_Bits + 3) then
               Fail (Damaged);
               return;
            end if;
            if Item.Kept_Bytes > 0 then
               --  The frame that began in the packet before.
               declare
                  Left : Natural := Offset;
               begin
                  if Item.Kept_Bytes + Byte_Offset ((Offset + 7) / 8) > Max_Kept then
                     Fail (Damaged);
                     return;
                  end if;
                  while Left > 0 loop
                     MSB_Bits.Read (From, Data, Natural'Min (Left, 8), Value);
                     Item.Kept (Item.Kept_Bytes) := Byte (Shift_Left (Value, 8 - Natural'Min (Left, 8)));
                     Item.Kept_Bytes := Item.Kept_Bytes + 1;
                     Left := Left - Natural'Min (Left, 8);
                  end loop;
                  declare
                     Whole  : constant Byte_Array := Item.Kept (0 .. Item.Kept_Bytes - 1);
                     Reader : MSB_Bits.Reader;
                  begin
                     MSB_Bits.Start (Reader, Whole, 0);
                     MSB_Bits.Skip (Reader, Whole, Item.Kept_Skip);
                     Item.Kept_Bytes := 0;
                     One_Frame (Reader, Whole);
                     if Fault /= No_Problem then
                        return;
                     end if;
                  end;
                  Leading := Item.Frame;
               end;
            else
               MSB_Bits.Skip (From, Data, Offset);
            end if;
            Item.Fresh_Sizes := True;
         end if;
         Where.Known := Starts > 0;
         Where.Strays := Item.Reservoir and then Begun and then not Lost;
         Where.Early := Leading + (if Item.Reservoir then Settled (Item) else 0);
         for K in 1 .. (if Item.Reservoir then Starts - 1 else 1) loop
            One_Frame (From, Data);
            exit when Fault /= No_Problem;
         end loop;
         if Silent and then not Begun then
            --  The time of the first packet is that of the first sound.
            Item.To_Drop := 2 * Item.Frame;
            Where.Early := (if Item.Reservoir then 2 * Item.Frame else 0);
         end if;
         if Fault = No_Problem and then Item.Reservoir and then Starts > 0 then
            declare
               First : constant Byte_Offset :=
                 Byte_Offset (MSB_Bits.Bit_Position (From) / 8);
               Count : constant Byte_Offset := Data'Last - First + 1;
            begin
               if Count > Max_Kept then
                  Fail (Damaged);
               elsif Count > 0 then
                  Item.Kept (0 .. Count - 1) := Data (First .. Data'Last);
                  Item.Kept_Bytes := Count;
                  Item.Kept_Skip := Natural (MSB_Bits.Bit_Position (From) mod 8);
               end if;
            end;
         end if;
         declare
            Dropped : constant Natural := Natural'Min (Item.To_Drop, Frames (Into) - Taken);
         begin
            Drop_From (Into, Taken, Dropped);
            Item.To_Drop := Item.To_Drop - Dropped;
            Where.Early := Where.Early - Dropped;
         end;
         if Fault = No_Problem and then Gapped then
            Fault := Gap;
         end if;
      end;
   end Decode;

   overriding procedure Drain (Item : in out Standard_Core; Into : in out Sound_Sinks.Sink) is
      Good   : Boolean := False;
      Silent : Boolean := False;
      Fits   : Boolean;
   begin
      if Item.Kept_Bytes > 0 and then Item.Begun then
         declare
            Whole   : constant Byte_Array := Item.Kept (0 .. Item.Kept_Bytes - 1);
            Reader  : MSB_Bits.Reader;
            Rooms   : array (Pair) of MDCT.Real_Array (0 .. Max_Frame - 1);
         begin
            --  The frame may be cut off; the blocks before it are good all the same.
            for C in Rooms'Range loop
               Rooms (C) := Item.Past (C).Room (0 .. Max_Frame - 1);
            end loop;
            MSB_Bits.Start (Reader, Whole, 0);
            MSB_Bits.Skip (Reader, Whole, Item.Kept_Skip);
            Item.Kept_Bytes := 0;
            declare
               Now   : constant Size_Index := Item.Now;
               After : constant Size_Index := Item.After;
            begin
               Decode_Frame (Item, Reader, Whole, Silent, Good);
               Good := Good and then not MSB_Bits.Overrun (Reader);
               if Good then
                  Give (Item, Item.Frame, Into, Fits);
               else
                  for C in Rooms'Range loop
                     Item.Past (C).Room (0 .. Max_Frame - 1) := Rooms (C);
                  end loop;
                  Item.Now := Now;
                  Item.After := After;
               end if;
            end;
         end;
      end if;
      if Item.Begun then
         Give (Item, Settled (Item), Into, Fits);
      end if;
      Drop_First (Into, Natural'Min (Item.To_Drop, Frames (Into)));
      Reset (Item);
   end Drain;

end Audiolib.Internal.WMA_Standard;
