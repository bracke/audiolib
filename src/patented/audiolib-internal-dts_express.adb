with Ada.Numerics.Long_Elementary_Functions;
with Ada.Unchecked_Deallocation;
with Audiolib.Internal.DTS_Express_Tables;
with Audiolib.Internal.LSB_Bits;

package body Audiolib.Internal.DTS_Express is

   use DTS_Express_Tables;
   use type Interfaces.Unsigned_32;
   use type Interfaces.Unsigned_64;
   use type DTS_Speakers.Speaker_Set;
   use type DTS_Speakers.Speaker;
   use type Byte;
   package Math renames Ada.Numerics.Long_Elementary_Functions;

   subtype Word is Interfaces.Unsigned_32;

   --  Raised within this body when a chunk cannot be read further.
   Failed : exception;

   Pi        : constant := Ada.Numerics.Pi;
   Loudest   : constant := 56;                      --  the last amplitude, which is silence like 0
   Rare      : constant := 0;

   -------------------------
   --  Fixed small tables --
   -------------------------

   type Natural_List is array (Natural range <>) of Natural;
   type Integer_List is array (Natural range <>) of Integer;

   --  The distances of tones that need more bits (table 9-15).
   Distances : constant Natural_List (0 .. 43) :=
     [0, 1, 2, 3, 4, 6, 8, 10, 12, 16, 20, 24, 28, 36, 44, 52, 60, 76, 92, 108, 124, 156, 188, 220, 252, 316, 380, 444,
      508, 636, 764, 892, 1_020, 1_276, 1_532, 1_788, 2_044, 2_556, 3_068, 3_580, 4_092, 5_116, 6_140, 7_164];

   --  The scale factor of a tone for its place in quarters of the frequency range.
   Tone_Areas : constant Natural_List (0 .. 31) :=
     [0 => 0, 1 => 1, 2 .. 3 => 2, 4 .. 7 => 3, 8 .. 15 => 4, 16 .. 31 => 5];

   Start_Phases : constant array (Natural range 0 .. 7) of Phase := [224, 96, 160, 32, 96, 224, 32, 160];

   --  The first grid: the subbands at which its values stand, between which they are interpolated, the value at or
   --  before each subband, and the first subband each value has a share in.
   Centres   : constant Natural_List (0 .. 11) := [0, 1, 2, 3, 5, 6, 9, 13, 18, 24, 31, 32];
   At_Or_Before : constant Natural_List (0 .. 31) :=
     [0 => 0, 1 => 1, 2 => 2, 3 => 3, 4 .. 5 => 4, 6 .. 8 => 5, 9 .. 12 => 6, 13 .. 17 => 7,
      18 .. 23 => 8, 24 .. 30 => 9, 31 => 10];
   First_Share : constant Natural_List (0 .. 10) := [0, 1, 2, 3, 4, 6, 7, 10, 14, 19, 26];

   --  The second grid: the part a subband belongs to, and the first subband of its share.
   function Second_Part (S : Subband) return Natural is (if S < 10 then 0 elsif S < 18 then 1 else 2);
   Second_Share : constant Natural_List (0 .. 2) := [4, 10, 18];

   --  The order of the quantisers of the first eight subbands, for each place of the strongest (table 9-20).
   Reordered : constant array (Eighth, Eighth) of Eighth :=
     [[0, 1, 2, 3, 4, 5, 6, 7],
      [1, 0, 2, 3, 4, 5, 6, 7],
      [3, 1, 0, 2, 4, 5, 6, 7],
      [1, 2, 3, 0, 4, 5, 6, 7],
      [1, 2, 5, 3, 0, 4, 6, 7],
      [1, 2, 2, 5, 3, 0, 4, 6],
      [1, 2, 2, 6, 5, 3, 0, 4],
      [1, 2, 2, 6, 5, 4, 0, 3]];

   --  Quantised samples of eight levels (table 9-46), two of which the code has twice.
   Eight_Levels : constant Real_List (0 .. 7) := [-1.0, -0.625, -7.0 / 24.0, 0.0, 0.25, 0.5, 0.75, 1.0];

   --  The changes of the step size of the low frequency channel (tables 9-52 and 9-53).
   Low_Changes_16 : constant Integer_List (0 .. 7) := [-4, -3, -2, -1, 2, 4, 6, 8];
   Low_Changes_24 : constant Integer_List (0 .. 31) :=
     [-8, -8, -7, -7, -6, -6, -5, -5, -4, -4, -3, -3, -2, -2, -1, -1,
      1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8];

   --  The five sections of the filter of the low frequency channel at 48 kHz: the factors of its two past values
   --  going in and coming out. The other two factors are 1.
   type Low_Filter_Table is array (Natural range 0 .. 4, Natural range 0 .. 2) of Long_Float;
   Low_Filter : constant Low_Filter_Table :=
     [[-0.98618466, 1.986_125_9, -1.984_051_0],
      [-0.98883152, 1.988_719_3, -1.997_984_8],
      [-0.99252087, 1.992_338_1, -1.999_089_7],
      [-0.99591690, 1.995_678_1, -1.999_374_5],
      [-0.99872285, 1.998_455_0, -1.999_463_9]];
   Low_Peak : constant := 1.3;
   Low_Gain : constant := 0.000_007_826_589_4;

   Cosines : constant array (Phase) of Long_Float :=
     [for K in Phase => Math.Cos (Pi * Long_Float (K) / 128.0)];

   --  The coefficients of prediction are sines, with steps of a 17th and a 15th of a half turn.
   Reflections : constant Real_List (0 .. 15) :=
     [for K in 0 .. 15 =>
        (if K < 8 then -Math.Sin (Long_Float (8 - K) * Pi / 17.0) else Math.Sin (Long_Float (K - 8) * Pi / 15.0))];

   --  The rising half of the window of N lines (table 9-51, which has it for 128). The square of it is the integral of
   --  the fifth power of a sine.
   function Rising (Size : Positive) return MDCT.Real_Array is
      C : Long_Float;
   begin
      return Result : MDCT.Real_Array (0 .. Size - 1) do
         for K in Result'Range loop
            C := Math.Cos (Pi * (Long_Float (K) + 0.5) / Long_Float (Size));
            Result (K) := Math.Sqrt
              (Long_Float'Max (0.0, 0.5 - 15.0 / 16.0 * (C - 2.0 / 3.0 * C ** 3 + 0.2 * C ** 5)));
         end loop;
      end return;
   end Rising;

   Windows_32  : constant MDCT.Real_Array := Rising (32);
   Windows_64  : constant MDCT.Real_Array := Rising (64);
   Windows_128 : constant MDCT.Real_Array := Rising (128);

   function Image (Item : Problem) return String is
     (case Item is
         when No_Problem      => "no problem",
         when No_Sync         => "no DTS Express frame starts where one is announced",
         when Truncated       => "the DTS Express frame is cut off",
         when Bad_Check       => "the check of the DTS Express frame fails",
         when Not_Described   => "the frame that describes the DTS Express stream was not seen",
         when Bad_Code        => "a code of the DTS Express frame has a value that is not allowed",
         when Bad_Sizes       => "the parts of the DTS Express frame exceed it",
         when Other_Version   => "this version of DTS Express is not supported",
         when Unusual_Rate    => "this sampling rate of DTS Express is reserved",
         when Unusual_Layout  => "DTS Express with these loudspeakers is not supported",
         when Unusual_Band    => "this band limit of DTS Express is not supported",
         when Unusual_Downmix => "DTS Express with an embedded multichannel downmix is not supported");

   ---------------
   --  Reading  --
   ---------------

   function Bits_Left (R : LSB_Bits.Reader; Data : Byte_Array) return Long_Long_Integer renames LSB_Bits.Bits_Left;

   --  The next Count bits as a number.
   function Get (R : in out LSB_Bits.Reader; Data : Byte_Array; Count : Natural) return Natural is
      Value : Word;
   begin
      LSB_Bits.Read (R, Data, Count, Value);
      return Natural (Value);
   end Get;

   --  The next value of Book.
   function Get (R : in out LSB_Bits.Reader; Data : Byte_Array; Book : Code_Book) return Natural is
      Value : Word;
      Turned : Natural := 0;
   begin
      LSB_Bits.Peek (R, Data, 16, Value);
      for K in 1 .. 16 loop
         Turned := 2 * Turned + Natural (Value and 1);
         Value := Interfaces.Shift_Right (Value, 1);
      end loop;
      for Row of Book loop
         if Turned < Row.Beyond then
            LSB_Bits.Skip (R, Data, Row.Length);
            return Row.Value;
         end if;
      end loop;
      raise Failed;
   end Get;

   --  The same, where value 0 announces one in plain bits and the others count from one.
   function Get_Usual (R : in out LSB_Bits.Reader; Data : Byte_Array; Book : Code_Book) return Natural is
      Value : constant Natural := Get (R, Data, Book);
   begin
      return (if Value = Rare then Get (R, Data, Get (R, Data, 3) + 1) else Value - 1);
   end Get_Usual;

   --  Whether Count bits are left. If not, the rest is passed over.
   function Enough (R : in out LSB_Bits.Reader; Data : Byte_Array; Count : Positive) return Boolean is
      Left : Long_Long_Integer := Bits_Left (R, Data);
   begin
      if LSB_Bits.Overrun (R) then
         raise Failed;
      elsif Left >= Long_Long_Integer (Count) then
         return True;
      end if;
      while Left > 0 loop
         LSB_Bits.Skip (R, Data, Natural (Long_Long_Integer'Min (Left, 32)));
         Left := Left - Long_Long_Integer'Min (Left, 32);
      end loop;
      return False;
   end Enough;

   ------------------------------
   --  Low frequency channel  --
   ------------------------------

   procedure Read_Low (Self : in out State; Data : Byte_Array) is
      R      : LSB_Bits.Reader;
      Fine   : constant Boolean := Data'Length >= 52;
      Steps  : constant Real_List := (if Fine then Low_Steps_24 else Low_Steps_16);
      Width  : constant Positive := (if Fine then 6 else 4);
      Bits   : constant Positive := (if Fine then 24 else 16);
      Top    : constant Positive := 2 ** (Width - 1);          --  the sign's weight
      Place  : Natural;
      Code   : Natural;
      Weight : Natural;
      Value  : Long_Float;
      Change : Long_Float;
   begin
      if Data'Length < 35 then
         raise Failed;
      end if;
      LSB_Bits.Start (R, Data, Data'First);
      Code := Get (R, Data, Bits);
      --  The first value has its sign in the highest bit.
      Value := Long_Float (Code mod 2 ** (Bits - 1)) / Long_Float (2 ** (Bits - 1) - 1);
      if Code >= 2 ** (Bits - 1) then
         Value := -Value;
      end if;
      Place := Get (R, Data, 8);
      if Place > Steps'Last then
         raise Failed;
      end if;
      for K in Self.Low'Range loop
         Code := Get (R, Data, Width);
         --  Its bits stand for the step, half of it and so on, and half of the last is added.
         Weight := 2 * (Code mod Top) + 1;
         Change := Steps (Place) * Long_Float (Weight) / Long_Float (Top);
         Value := (if Code >= Top then Long_Float'Max (-Low_Peak, Value - Change)
                   else Long_Float'Min (Low_Peak, Value + Change));
         Place := Integer'Max
           (0, Integer'Min (Steps'Last, Place + (if Fine then Low_Changes_24 (Code mod Top)
                                                 else Low_Changes_16 (Code mod Top))));
         Self.Low (K) := Value;
      end loop;
   end Read_Low;

   -------------
   --  Tones  --
   -------------

   --  Read the tones of a group (table 9-15), which has 2 ** Group parts in a frame.
   procedure Read_Tones (Self : in out State; R : in out LSB_Bits.Reader; Data : Byte_Array; Group : Group_Index) is
      type All_Channels is array (Natural range 0 .. 31) of Integer;
      type All_Phases is array (Natural range 0 .. 31) of Integer;
      Total      : constant Positive := Self.About.Total;
      Which_Bits : constant Natural :=
        (case Total is when 1 => 0, when 2 => 1, when 3 | 4 => 2, when others => 3);
      Finer      : constant Positive := 2 ** (5 - Group);
      Part       : Natural := 0;
      Slot       : Subband;
      Code       : Natural;
      Place      : Natural;
      Main       : Natural;
      Levels     : All_Channels := [others => 0];
      Angles     : All_Phases := [others => 0];
      Shift      : Phase;
   begin
      while Part < 2 ** Group loop
         Slot := (Self.Turn * 2 ** Group + Part) mod 32;
         Self.Ranges (Group, Slot).First := Self.Next_Tone;
         Place := 1;
         loop
            if Bits_Left (R, Data) < 1 then
               raise Failed;
            end if;
            Code := Get_Usual (R, Data, (case Group is when 0 => Group_0, when 1 => Group_1, when 2 => Group_2,
                                                       when 3 => Group_3, when 4 => Group_4));
            if Code > Distances'Last then
               raise Failed;
            end if;
            Code := Get (R, Data, Code / 4) + Distances (Code);
            exit when Code <= 1;                               --  the end of the part, or of eight parts
            Place := Place + Code - 2;
            if Place / Finer > 4 * Self.Bands - 6 then
               raise Failed;
            end if;
            Main := Get (R, Data, Which_Bits);
            Levels (Main) := Get_Usual (R, Data, Tone_Scale)
              + Self.Tone_Scales (Tone_Areas (Place / (4 * Finer))) + Self.About.Coded_Reach - 2;
            if Levels (Main) not in 0 .. Loudest - 1 then
               Levels (Main) := 0;
            end if;
            Angles (Main) := Get (R, Data, 3);
            for C in 0 .. Total - 1 loop
               if C /= Main then
                  if Get (R, Data, 1) = 1 then
                     Levels (C) := Levels (Main) - Get_Usual (R, Data, Amplitude_Change);
                     Angles (C) := Angles (Main) - Get_Usual (R, Data, Phase_Change);
                  else
                     Levels (C) := 0;
                     Angles (C) := 0;
                  end if;
               end if;
            end loop;
            if Levels (Main) > 0 then
               declare
                  New_Tone : Tone renames Self.Ring (Self.Next_Tone);
               begin
                  New_Tone.Line := Place / Finer;
                  New_Tone.Between := (Place mod Finer) * 2 ** Group;
                  New_Tone.Turn := Phase'Mod (-(128 * (New_Tone.Line mod 2) + 4 * New_Tone.Between));
                  Shift := Start_Phases (2 * (New_Tone.Line mod 4) + Place mod 2)
                    - New_Tone.Turn * Phase'Mod (Finer - 1);
                  for C in 0 .. Self.About.Full - 1 loop
                     New_Tone.Levels (C) := (if Levels (C) in 0 .. Loudest - 1 then Levels (C) else 0);
                     New_Tone.Phases (C) := Phase'Mod (128 - 32 * Angles (C)) + Shift;
                  end loop;
               end;
               Self.Next_Tone := (Self.Next_Tone + 1) mod Tones;
            end if;
            Place := Place + 1;
         end loop;
         Self.Ranges (Group, Slot).Behind := Self.Next_Tone;
         Part := Part + (if Code = 1 then 8 else 1);
      end loop;
      if LSB_Bits.Overrun (R) then
         raise Failed;
      end if;
   end Read_Tones;

   --  Add the tones of the parts of a frame to Lines for Step, a 32nd of a frame, of a channel.
   procedure Add_Tones (Self : in out State; Channel : Channel_Index; Step : Subband; Lines : in out MDCT.Real_Array) is

      procedure Add (Group : Group_Index; Slot : Subband; Rise : Integer) is
         Span  : constant Tone_Range := Self.Ranges (Group, Slot);
         Count : constant Natural := (Span.Behind - Span.First) mod Tones;
         Loud  : Long_Float;
         Along : Long_Float;
         Aside : Long_Float;
         Place : Integer;
      begin
         if Rise < 0 then
            return;
         end if;
         for K in 0 .. Count - 1 loop
            declare
               T : Tone renames Self.Ring ((Span.First + K) mod Tones);
            begin
               if T.Levels (Channel) > 0 then
                  Loud := Envelope (Rise) * Amplitudes (T.Levels (Channel));
                  Along := Loud * Cosines (T.Phases (Channel));
                  Aside := Loud * Cosines (T.Phases (Channel) + 64);
                  --  Around the tone's place the lines are a quarter of a turn apart.
                  for J in 0 .. 10 loop
                     Place := T.Line - 5 + J;
                     --  Lines below the first are reflected, except for a tone at that one.
                     if Place < 0 and then T.Line > 0 then
                        Place := -1 - Place;
                     end if;
                     if Place >= 0 then
                        Lines (Place) := Lines (Place)
                          + Corrections (T.Between, J)
                            * (case J mod 4 is when 0      => -Aside,
                                               when 1      => Along,
                                               when 2      => Aside,
                                               when others => -Along);
                     end if;
                  end loop;
               end if;
               T.Phases (Channel) := T.Phases (Channel) + T.Turn;
            end;
         end loop;
      end Add;

      Late : constant Integer := Step - 22;                    --  tones are 22 steps behind the residue
      Rise : Natural;
      Slot : Integer;
   begin
      for Group in Group_Index loop
         Slot := Self.Turn * 2 ** Group + (if Late >= 0 then Late / 2 ** (5 - Group)
                                           else -((-Late + 2 ** (5 - Group) - 1) / 2 ** (5 - Group)));
         Rise := (Late mod 32) * 2 ** Group mod 32 + 2 ** Group - 1;
         Add (Group, (Slot - 1) mod 32, 30 - Rise);
         Add (Group, Slot mod 32, Rise);
      end loop;
   end Add_Tones;

   ---------------
   --  Residue  --
   ---------------

   --  Read eight scale factors, some of which are interpolated (table 9-29).
   procedure Read_Scales (R : in out LSB_Bits.Reader; Data : Byte_Array; Row : out Scale_Row) is
      Before : Integer;
      Next   : Integer;
      Code   : Natural;
      Along  : Positive;
      Place  : Natural := 0;
   begin
      Row := [others => 0];
      if not Enough (R, Data, 20) then
         return;
      end if;
      Before := Get_Usual (R, Data, First_Residue);
      loop
         Row (Place) := Before;
         exit when Place = 7 or else not Enough (R, Data, 20);
         Along := Get_Usual (R, Data, Residue_Distance) + 1;
         if Along > 7 - Place then
            raise Failed;
         end if;
         exit when not Enough (R, Data, 20);
         Code := Get_Usual (R, Data, Residue_Scale);
         Next := (if Code mod 2 = 1 then Before + (Code + 1) / 2 else Before - Code / 2);
         for K in 1 .. Along - 1 loop
            --  Truncated towards the value before.
            Row (Place + K) := Before + (Next - Before) * K / Along;
         end loop;
         Place := Place + Along;
         Before := Next;
      end loop;
   end Read_Scales;

   procedure Check_Level (Value : Integer) is
   begin
      if Value not in -1_024 .. 1_024 then
         raise Failed;
      end if;
   end Check_Level;

   --  Read an average of the third grid.
   function Average (R : in out LSB_Bits.Reader; Data : Byte_Array) return Integer is
     (Get_Usual (R, Data, Average_Grid) - 16);

   --  The first grid of a pair, or of a single channel when A = B (tables 9-23 and 9-26).
   procedure Read_First_Grid (Self : in out State; Data : Byte_Array; A, B : Channel_Index) is
      R      : LSB_Bits.Reader;
      Last   : constant Natural := At_Or_Before (Self.Bands - 1);
      Lowest : array (0 .. 1) of Natural;
      Code   : Natural;
   begin
      LSB_Bits.Start (R, Data, Data'First);
      for G in 2 .. Last loop
         Read_Scales (R, Data, Self.Grid_1 (A, G));
         if A /= B and then First_Share (G) < Self.Mono_From then
            Read_Scales (R, Data, Self.Grid_1 (B, G));
         end if;
      end loop;
      if Bits_Left (R, Data) < 1 then
         return;
      end if;
      for S in 0 .. Self.Bands - 5 loop
         Self.Averages (A, S) := Average (R, Data);
         if A /= B then
            Self.Averages (B, S) := (if S + 4 < Self.Mono_From then Average (R, Data) else Self.Averages (A, S));
         end if;
      end loop;
      if LSB_Bits.Overrun (R) then
         raise Failed;
      elsif A = B or else not Enough (R, Data, 8) then
         return;
      end if;
      Lowest := [Get (R, Data, 4), 0];
      Lowest (1) := Get (R, Data, 4);
      for S in 0 .. (Self.Bands - Self.Mono_From + 3) / 4 - 1 loop
         for C in A .. B loop
            for Part in 1 .. 4 loop
               Code := Get_Usual (R, Data, Stereo_Grid) + Lowest (C - A);
               Code := (if Code mod 2 = 1 then 16 + Code / 2
                        elsif Code / 2 <= 16 then 16 - Code / 2
                        else 16);
               Self.Places (C, S) (Part) := (if Code <= Stereo_Factors'Last then Code else 16);
            end loop;
         end loop;
      end loop;
      --  What follows is a coarser picture of the sound's place, which is not needed.
      Self.Placed (A / 2) := not LSB_Bits.Overrun (R);
   end Read_First_Grid;

   --  The part of the first grid that is stored later: the second channel of a pair where samples may be shared.
   procedure Read_First_Grid_Rest (Self : in out State; R : in out LSB_Bits.Reader; Data : Byte_Array;
                                   B    : Channel_Index) is
   begin
      for G in 2 .. At_Or_Before (Self.Bands - 1) loop
         if First_Share (G) >= Self.Mono_From then
            Read_Scales (R, Data, Self.Grid_1 (B, G));
         end if;
      end loop;
      for S in 0 .. Self.Bands - 5 loop
         if S + 4 >= Self.Mono_From then
            exit when not Enough (R, Data, 20);
            Self.Averages (B, S) := Average (R, Data);
         end if;
      end loop;
   end Read_First_Grid_Rest;

   --  Parts From .. Last of the second grid (table 9-27). Later asks for those that are stored in the second part.
   procedure Read_Second_Grid (Self : in out State; R : in out LSB_Bits.Reader; Data : Byte_Array;
                               A, B : Channel_Index; From, Last : Natural; Later : Boolean) is
   begin
      for G in From .. Natural'Min (Last, Second_Part (Self.Bands - 1)) loop
         for C in A .. B loop
            if (C /= A and then Second_Share (G) >= Self.Mono_From) /= Later then
               if not Later then
                  Self.Grid_2 (C, G) := Self.Grid_2 (A, G);
               end if;
            else
               Self.Grid_2 (C, G) := [others => 0];
               for Block in Eighth loop
                  exit when Bits_Left (R, Data) < 1;
                  if Get (R, Data, 1) = 1 then
                     for K in Eighth loop
                        exit when not Enough (R, Data, 20);
                        Self.Grid_2 (C, G) (8 * Block + K) := Get_Usual (R, Data, DTS_Express_Tables.Second_Grid);
                     end loop;
                  end if;
               end loop;
            end if;
         end loop;
      end loop;
   end Read_Second_Grid;

   --  Subband S + 4 of the third grid (table 9-30).
   procedure Read_Third_Grid (Self : in out State; R : in out LSB_Bits.Reader; Data : Byte_Array;
                              A, B : Channel_Index; S : Subband; Later : Boolean) is
   begin
      for C in A .. B loop
         if (C /= A and then S + 4 >= Self.Mono_From) = Later and then not Self.Grid_3_Seen (C, S) then
            for K in Eighth loop
               if not Enough (R, Data, 20) then
                  return;
               end if;
               Self.Grid_3 (C, S) (K) := Get_Usual (R, Data, DTS_Express_Tables.Third_Grid) - 16;
            end loop;
            Self.Grid_3_Seen (C, S) := True;
         end if;
      end loop;
   end Read_Third_Grid;

   --  A random value for a subband without samples.
   function Noise (Self : in out State; S : Subband) return Long_Float is
   begin
      Self.Random := Word (Interfaces.Unsigned_64 (Self.Random) * 1_103_515_245 mod 2 ** 32) + 12_345;
      return Self.Noise (S)
        * (if Self.Random >= 2 ** 31 then Long_Float (Self.Random) - 4_294_967_296.0 else Long_Float (Self.Random));
   end Noise;

   --  The quantised samples of a subband of a channel (table 9-28). Those that are missing are replaced by noise.
   procedure Read_Samples (Self : in out State; R : in out LSB_Bits.Reader; Data : Byte_Array;
                           C    : Channel_Index; S : Subband; Level : Positive; Second : Boolean)
   is
      Into  : Slots renames Self.Samples (C, S);
      Next  : Natural := 0;
      Coded : Boolean;
      Code  : Natural;

      procedure Put (Value : Long_Float) is
      begin
         if Next < Time_Slots then
            Into (Next) := Value;
         end if;
         Next := Next + 1;
      end Put;

      function Left return Long_Long_Integer is (Bits_Left (R, Data));
   begin
      if not Enough (R, Data, 20) then
         return;
      end if;
      Coded := Get (R, Data, 1) = 1;
      case Level is
         when 1 =>
            while Next < Time_Slots and then Left >= 8 loop
               Code := Get (R, Data, 8);
               for K in Eighth loop
                  Put (if Code / 2 ** K mod 2 = 1 then 0.47 else -0.47);
               end loop;
            end loop;
         when 2 =>
            if Coded then
               while Next < Time_Slots and then Left >= 2 loop
                  Put (if Get (R, Data, 1) = 0 then 0.0 elsif Get (R, Data, 1) = 1 then 0.645 else -0.645);
               end loop;
            else
               while Next < Time_Slots and then Left >= 8 loop
                  Code := Get (R, Data, 8);
                  for K in reverse 0 .. 4 loop
                     --  The codes beyond those of five digits stand for zeros.
                     Put (if Code < 243 then 0.645 * Long_Float (Code / 3 ** K mod 3 - 1) else 0.0);
                  end loop;
               end loop;
            end if;
         when 3 =>
            while Next < Time_Slots and then Left >= 7 loop
               Code := Get (R, Data, 7);
               for K in reverse 0 .. 2 loop
                  case (if Code < 125 then Code / 5 ** K mod 5 else 2) is
                     when 0      => Put (-0.875);
                     when 1      => Put (-0.375);
                     when 2      => Put (0.0);
                     when 3      => Put (0.375);
                     when others => Put (0.875);
                  end case;
               end loop;
            end loop;
         when 4 =>
            while Next < Time_Slots and then Left >= 6 loop
               Put (Eight_Levels (Get (R, Data, DTS_Express_Tables.Samples)));
            end loop;
         when others =>
            while Next < Time_Slots and then Left >= 4 loop
               Put (0.175 * Long_Float (Get (R, Data, 4)) - 1.3125);
            end loop;
      end case;
      if Second and then Left < 20 then
         return;                                                --  the samples of the first channel are used
      end if;
      while Next < Time_Slots loop
         Put (Noise (Self, S));
      end loop;
      Self.Present (C, S) := True;
   end Read_Samples;

   --  Subbands From .. Last of a pair, in the order in which they are stored (table 9-28). Later asks for the second
   --  part, which holds second channels and the highest subbands.
   procedure Read_Subbands (Self : in out State; R : in out LSB_Bits.Reader; Data : Byte_Array;
                            A, B : Channel_Index; From, Last : Integer; Later : Boolean)
   is
      Pair  : constant Pair_Index := A / 2;
      S     : Natural;
      Level : Natural;
   begin
      for Place in From .. Last loop
         if Place < 6 then
            S := Place;
         elsif Later and then Place < Self.Mono_Last then
            S := Self.Order (Place);
         else
            exit when not Enough (R, Data, 28);
            S := Natural'Max (6, Get (R, Data, Self.About.Coded_Reach + 3));
            Self.Order (Place) := S;
         end if;
         if S >= Self.Bands then
            raise Failed;
         end if;
         if Place = 12 then
            for G in 0 .. Self.Third_From - 5 loop
               Read_Third_Grid (Self, R, Data, A, B, G, Later);
            end loop;
         elsif Place < 12 and then S >= 4 then
            Read_Third_Grid (Self, R, Data, A, B, S - 4, Later);
         end if;
         if A /= B then
            exit when not Enough (R, Data, 20);
            if not Later or else S >= Self.Mono_Last then
               Self.Sums (Pair, S) := Word (Get (R, Data, 8));
            end if;
            if Later and then S >= Self.Mono_From then
               Self.Swaps (Pair, S) := Word (Get (R, Data, 8));
            end if;
         end if;
         Level := Self.Levels (Pair, Place);
         if Level = 0 then
            raise Failed;
         elsif Place < Self.Mono_Last and then S >= Self.Mono_From then
            if not Later then
               Read_Samples (Self, R, Data, A, S, Level, False);
            elsif A /= B then
               Read_Samples (Self, R, Data, B, S, Level, True);
            end if;
         else
            Read_Samples (Self, R, Data, A, S, Level, False);
            if A /= B then
               Read_Samples (Self, R, Data, B, S, Level, False);
            end if;
         end if;
      end loop;
   end Read_Subbands;

   --  The coefficients of the predictors of subbands From .. Last (table 9-31).
   procedure Read_Predictors (Self : in out State; R : in out LSB_Bits.Reader; Data : Byte_Array;
                              A, B : Channel_Index; From, Last : Natural)
   is
      Newer  : constant Boolean := Self.Turn mod 2 = 1;
      Codes  : array (Natural range 0 .. 15) of Natural range 0 .. 15;
      Sets   : Positive;
      Factor : Long_Float;
      Row    : Predictor;
      Before : Predictor;
   begin
      for S in From .. Last loop
         Sets := (if S < 2 then 2 else 1);
         for C in A .. B loop
            if not Enough (R, Data, 32 * Sets) then
               return;
            end if;
            for K in 0 .. 8 * Sets - 1 loop
               Codes (K) := Get (R, Data, 4);
            end loop;
            for Set in 0 .. Sets - 1 loop
               Row := [others => 0.0];
               for K in Eighth loop
                  Factor := Reflections (Codes (8 * Set + K));
                  Before := Row;
                  for J in 0 .. K - 1 loop
                     Row (J) := Before (J) + Factor * Before (K - 1 - J);
                  end loop;
                  Row (K) := Factor;
               end loop;
               Self.Predictors (Newer, C, S, Set) := Row;
            end loop;
         end loop;
      end loop;
   end Read_Predictors;

   --  The chunk with the quantisers, the first two subbands and their scale factors (table 9-24).
   procedure Read_Fine_Grid (Self : in out State; Data : Byte_Array; A, B : Channel_Index) is
      R         : LSB_Bits.Reader;
      Profile   : Natural;
      Steepness : Natural;
      Loudness  : Natural;
      Quantisers : array (Subband) of Natural range 0 .. 5 := [others => 0];
      Value     : Natural;
   begin
      LSB_Bits.Start (R, Data, Data'First);
      Profile := Get (R, Data, 8);
      Loudness := Profile / 8 mod 8;
      Steepness := Profile / 64;
      for S in 0 .. Self.Bands - 1 loop
         Value := S * (Self.About.Sample_Rate / 2 ** (Self.About.Reach - Self.About.Coded_Reach)) / Self.Bands;
         Value := 18_000 / (12 * Value / 1_000 + 100 + 40 * Steepness) + 20 * Loudness;
         Quantisers (S) :=
           (if Value <= 95 then 1 elsif Value <= 140 then 2 elsif Value <= 180 then 3 elsif Value <= 230 then 4 else 5);
      end loop;
      for S in 0 .. Self.Bands - 1 loop
         Self.Levels (A / 2, S) := Quantisers (if S < 8 then Reordered (Profile mod 8, S) else S);
      end loop;
      Read_Predictors (Self, R, Data, A, B, 0, 1);
      Read_Subbands (Self, R, Data, A, B, 0, 1, False);
      for G in 0 .. 1 loop
         for C in A .. B loop
            Read_Scales (R, Data, Self.Grid_1 (C, G));
         end loop;
      end loop;
   end Read_Fine_Grid;

   --  The two chunks with the samples of the other subbands (tables 9-22 and 9-25).
   procedure Read_First_Samples (Self : in out State; Data : Byte_Array; A, B : Channel_Index) is
      R : LSB_Bits.Reader;
   begin
      LSB_Bits.Start (R, Data, Data'First);
      Read_Predictors (Self, R, Data, A, B, 2, 2);
      Read_Subbands (Self, R, Data, A, B, 2, 3, False);
      Read_Second_Grid (Self, R, Data, A, B, 0, 0, False);
      Read_Subbands (Self, R, Data, A, B, 4, 5, False);
   end Read_First_Samples;

   procedure Read_Second_Samples (Self : in out State; Data : Byte_Array; A, B : Channel_Index) is
      R : LSB_Bits.Reader;
   begin
      LSB_Bits.Start (R, Data, Data'First);
      Read_Second_Grid (Self, R, Data, A, B, 1, 2, False);
      Read_Subbands (Self, R, Data, A, B, 6, Self.Mono_Last - 1, False);
      if A /= B then
         Read_First_Grid_Rest (Self, R, Data, B);
         Read_Second_Grid (Self, R, Data, A, B, 0, 2, True);
      end if;
      Read_Subbands (Self, R, Data, A, B, Self.Mono_From, Self.Bands - 1, True);
   end Read_Second_Samples;

   --  Fill the subbands without samples: nothing in the first two, noise in the others, which from the tenth on
   --  follows the loudness of subbands 2 to 5.
   procedure Fill (Self : in out State; C : Channel_Index) is
      Loud : Long_Float;
   begin
      for S in 0 .. Self.Bands - 1 loop
         if not Self.Present (C, S) then
            for K in 0 .. Time_Slots - 1 loop
               if S < 2 then
                  Self.Samples (C, S) (K) := 0.0;
               elsif S < 10 then
                  Self.Samples (C, S) (K) := Noise (Self, S);
               else
                  Loud := 0.5;
                  for Other in 2 .. 5 loop
                     Loud := Loud + 0.25 * abs Self.Samples (C, Other) (K);
                  end loop;
                  Self.Samples (C, S) (K) := Loud * Noise (Self, S);
               end if;
            end loop;
         end if;
      end loop;
   end Fill;

   --  Multiply the samples of a channel's subband with the scale factors of the three grids (clause 9.6.3.3.3).
   procedure Scale (Self : in out State; C : Channel_Index; S : Subband) is
      G      : constant Low_Group := At_Or_Before (S);
      Share  : constant Natural :=
        (if G >= 10 or else S <= Centres (G) then 128
         else (256 * (Centres (G + 1) - S) / (Centres (G + 1) - Centres (G)) + 1) / 2);
      Fine   : Scale_Row;
      Level  : Integer;
      Into   : Slots renames Self.Samples (C, S);
   begin
      for K in Eighth loop
         Level := (Share * Self.Grid_1 (C, G) (K) + (128 - Share) * Self.Grid_1 (C, G + 1) (K));
         Level := (if Level >= 0 then Level / 128 else -((127 - Level) / 128));
         if S >= 4 then
            Level := Level - Self.Averages (C, S - 4) - Self.Grid_3 (C, S - 4) (K);
         end if;
         Check_Level (Level);
         Fine (K) := Level;
      end loop;
      for K in 0 .. Time_Slots - 1 loop
         Level := Fine (K / 16);
         if S >= 4 then
            Level := Level - Self.Grid_2 (C, Second_Part (S)) (K / 2);
         end if;
         Into (K) := Into (K) * Amplitudes (if Level in 0 .. Loudest then Level else Loudest);
      end loop;
   end Scale;

   --  Undo what pairs share in a subband (clause 9.6.3.6).
   procedure Part_Pair (Self : in out State; A, B : Channel_Index; S : Subband) is
      Second : constant Boolean := Self.Present (B, S);
      First  : Slots renames Self.Samples (A, S);
      Other  : Slots renames Self.Samples (B, S);
      Value  : Long_Float;
      Sum    : Boolean;
      Swap   : Boolean;
   begin
      for K in 0 .. Time_Slots - 1 loop
         Sum := (Interfaces.Shift_Right (Self.Sums (A / 2, S), K / 16) and 1) = 1;
         Swap := (Interfaces.Shift_Right (Self.Swaps (A / 2, S), K / 16) and 1) = 1;
         Value := First (K);
         if S >= Self.Mono_From then
            if not Second then
               Other (K) := (if Sum and then Self.Placed (A / 2) then -Value else Value);
            elsif Swap then
               First (K) := Other (K);
               Other (K) := (if Sum then -Value else Value);
            end if;
         elsif Sum and then Second then
            First (K) := (Value + Other (K)) * 0.5;
            Other (K) := (Value - Other (K)) * 0.5;
         end if;
      end loop;
   end Part_Pair;

   --  Undo the prediction of one of the first three subbands. The first samples still have the predictor of the frame
   --  before.
   procedure Predict (Self : in out State; C : Channel_Index; S : Natural) is
      Newer : constant Boolean := Self.Turn mod 2 = 1;
      Into  : Slots renames Self.Samples (C, S);
      Total : Long_Float;
   begin
      if not Self.Present (C, S) then
         return;
      end if;
      for K in 0 .. Time_Slots - 1 loop
         declare
            Row : Predictor renames Self.Predictors
              ((if K < 16 then not Newer else Newer), C, S,
               (if S = 2 then 0 elsif K < 16 or else K >= 80 then 1 else 0));
         begin
            Total := 0.0;
            for J in Eighth loop
               Total := Total + Row (J) * Into (K - 1 - J);
            end loop;
         end;
         --  A predictor that is not stable must not run away.
         Into (K) := Long_Float'Max (-1.0E15, Long_Float'Min (1.0E15, Into (K) - Total));
      end loop;
   end Predict;

   --  Glide between the places of a pair that shares its samples.
   procedure Glide (Self : in out State; A, B : Channel_Index) is
      From, To : Long_Float;
   begin
      for C in A .. B loop
         for S in Self.Mono_From .. Self.Bands - 1 loop
            if not Self.Present (B, S) then
               for Part in 1 .. 4 loop
                  From := Stereo_Factors (Self.Places (C, (S - Self.Mono_From) / 4) (Part - 1));
                  To := Stereo_Factors (Self.Places (C, (S - Self.Mono_From) / 4) (Part));
                  for K in 0 .. 31 loop
                     Self.Samples (C, S) (32 * (Part - 1) + K) := Self.Samples (C, S) (32 * (Part - 1) + K)
                       * (Long_Float (32 - K) * From + Long_Float (K) * To);
                  end loop;
               end loop;
            end if;
         end loop;
      end loop;
   end Glide;

   -------------------
   --  Filter bank  --
   -------------------

   --  Turn the subbands and tones of a channel into sound (clause 9.6.4).
   procedure Transform (Self : in out State; Plan : MDCT.Plan; C, Place : Channel_Index) is
      Into   : MDCT.Real_Array renames Self.Output (Place);
      Size   : constant Positive := 32 * 2 ** Self.About.Reach;
      Window : constant MDCT.Real_Array :=
        (case Self.About.Reach is when 0 => Windows_32, when 1 => Windows_64, when others => Windows_128);
      --  The short window (table 9-34) and the cosines of a transform of eight points with a quarter of its gain.
      W0     : constant := 0.022_810_892_882_56;
      W1     : constant := 0.417_997_730_233_26;
      W2     : constant := 0.908_448_070_898_85;
      W3     : constant := 0.999_739_797_730_34;
      C1     : constant := 0.068_974_844_820_735_753;
      C2     : constant := 0.346_759_961_330_536_89;
      C3     : constant := 0.293_968_900_606_048_4;
      C4     : constant := 0.196_423_739_596_775_54;
      Near   : constant := 0.308_658_283_817_46;
      Far    : constant := 0.038_060_233_744_36;
      Gain   : constant Long_Float :=
        Math.Sqrt (Long_Float (2 ** (2 - Self.About.Coded_Reach))) / 131_072.0;
      Lines  : MDCT.Real_Array (0 .. 127);
      Wave   : MDCT.Real_Array (0 .. 2 * Size - 1);
      P, Q   : Long_Float;
      E, F, G, H : Long_Float;
   begin
      for Step in Subband loop
         Lines := [others => 0.0];
         for S in 0 .. Self.Bands - 1 loop
            declare
               X : Slots renames Self.Samples (C, S);
               O : constant Natural := 4 * Step;
            begin
               E := X (O - 4) * W0 - X (O - 1) * W3;
               F := X (O - 3) * W1 - X (O - 2) * W2;
               G := X (O + 2) * W1 + X (O + 1) * W2;
               H := X (O + 3) * W0 + X (O) * W3;
            end;
            Lines (4 * S) := C1 * F - C2 * G + C4 * E - C3 * H;
            Lines (4 * S + 1) := C1 * H - C2 * E - C4 * F - C3 * G;
            Lines (4 * S + 2) := C3 * F + C2 * H - C4 * G + C1 * E;
            Lines (4 * S + 3) := C3 * E - C2 * F + C4 * H - C1 * G;
         end loop;
         for S in 12 .. Self.Bands - 2 loop
            P := Lines (4 * S + 3) * Near;
            Q := Lines (4 * S + 4) * Near;
            Lines (4 * S + 3) := Lines (4 * S + 3) + Q - P;
            Lines (4 * S + 4) := Lines (4 * S + 4) - Q - P;
            P := Lines (4 * S + 2) * Far;
            Q := Lines (4 * S + 5) * Far;
            Lines (4 * S + 2) := Lines (4 * S + 2) + Q - P;
            Lines (4 * S + 5) := Lines (4 * S + 5) - Q - P;
         end loop;
         Add_Tones (Self, C, Step, Lines);
         MDCT.Inverse (Plan, Lines (0 .. Size - 1), Wave);
         for K in 0 .. Size - 1 loop
            Into (Step * Size + K) := Gain * (Self.Overlap (C) (K) + Wave (K) * Window (K));
            Self.Overlap (C) (K) := Wave (Size + K) * Window (Size - 1 - K);
         end loop;
      end loop;
      for S in 0 .. Self.Bands - 1 loop
         Self.Samples (C, S) (-Past .. -1) := Self.Samples (C, S) (Time_Slots - Past .. Time_Slots - 1);
      end loop;
   end Transform;

   --  Interpolate the low frequency channel, whose filter is made for 48 kHz; at lower rates its output is thinned out.
   procedure Transform_Low (Self : in out State; Channel : Channel_Index) is
      Into  : MDCT.Real_Array renames Self.Output (Channel);
      Thin  : constant Positive := 2 ** (2 - Self.About.Reach);
      Value : Long_Float;
      Inner : Long_Float;
      Place : Natural := 0;
   begin
      for X of Self.Low loop
         Value := 64.0 * Low_Gain * X;
         for K in 0 .. 63 loop
            for N in Low_Filter'Range (1) loop
               Inner := Self.Low_Past (N) (0) * Low_Filter (N, 0) + Self.Low_Past (N) (1) * Low_Filter (N, 1) + Value;
               Value := Self.Low_Past (N) (0) + Self.Low_Past (N) (1) * Low_Filter (N, 2) + Inner;
               Self.Low_Past (N) := [Self.Low_Past (N) (1), Inner];
            end loop;
            if K mod Thin = 0 then
               Into (Place) := Value;
               Place := Place + 1;
            end if;
            Value := 0.0;
         end loop;
      end loop;
   end Transform_Low;

   --------------
   --  Frames  --
   --------------

   --  The channels in the order in which they are coded.
   Coded_Order : constant array (Natural range 0 .. 4) of DTS_Speakers.Speaker :=
     [DTS_Speakers.Left, DTS_Speakers.Right, DTS_Speakers.Left_Surround, DTS_Speakers.Right_Surround,
      DTS_Speakers.Centre];

   --  Read what describes the stream, eleven bytes from Place on (table 9-1).
   procedure Read_Description (Data : Byte_Array; Place : Byte_Offset; About : out Description; Result : out Problem) is
      function Pair (At_Place : Byte_Offset) return Natural is
        (Natural (Data (At_Place)) + 256 * Natural (Data (At_Place + 1)));
      Mask  : constant Natural := Pair (Place + 1);
      Flags : constant Natural := Natural (Data (Place + 5));
      High  : constant Natural := Natural (Data (Place + 6));
   begin
      About := (others => <>);
      Result := Unusual_Rate;
      case Data (Place) is
         when 0      => About.Sample_Rate := 8_000;
         when 1      => About.Sample_Rate := 16_000;
         when 2      => About.Sample_Rate := 32_000;
         when 5      => About.Sample_Rate := 22_050;
         when 6      => About.Sample_Rate := 44_100;
         when 10     => About.Sample_Rate := 12_000;
         when 11     => About.Sample_Rate := 24_000;
         when 12     => About.Sample_Rate := 48_000;
         when others => return;
      end case;
      About.Reach := (if About.Sample_Rate < 16_000 then 0 elsif About.Sample_Rate < 32_000 then 1 else 2);
      if Data (Place + 4) /= 8 then
         Result := Other_Version;
         return;
      elsif Mask mod 8 = 0 or else Mask >= 16 then
         Result := Unusual_Layout;
         return;
      elsif Flags / 64 mod 2 = 1 then
         Result := Unusual_Downmix;
         return;
      end if;
      case Flags / 4 mod 8 is
         when 5      => About.Coded_Reach := About.Reach;
         when 2 | 4  =>
            if About.Reach < Flags / 8 mod 4 then
               Result := Bad_Code;
               return;
            end if;
            About.Coded_Reach := About.Reach - Flags / 8 mod 4;
         when others =>
            Result := Unusual_Band;
            return;
      end case;
      About.Speakers (DTS_Speakers.Centre) := Mask mod 2 = 1;
      About.Speakers (DTS_Speakers.Left) := Mask / 2 mod 2 = 1;
      About.Speakers (DTS_Speakers.Right) := Mask / 2 mod 2 = 1;
      About.Speakers (DTS_Speakers.Left_Surround) := Mask / 4 mod 2 = 1;
      About.Speakers (DTS_Speakers.Right_Surround) := Mask / 4 mod 2 = 1;
      About.Full := DTS_Speakers.Count (About.Speakers);
      About.Total := About.Full;
      About.Own := About.Full;
      About.Low := Flags / 2 mod 2 = 1;
      About.Speakers (DTS_Speakers.Low) := About.Low;
      About.Original_Rate := Pair (Place + 7) + 65_536 * (High mod 16);
      About.Scaled_Rate := Pair (Place + 9) + 65_536 * (High / 16);
      if Flags / 32 mod 2 = 1 then
         if About.Total < 3 then
            Result := Bad_Code;
            return;
         end if;
         About.Total := About.Total + 2;
         About.Full := 2;
         About.Low := False;
         About.Speakers := DTS_Speakers.Nobody;
         About.Speakers (DTS_Speakers.Left) := True;
         About.Speakers (DTS_Speakers.Right) := True;
      end if;
      Result := No_Problem;
   end Read_Description;

   procedure Reset (Self : in out State) is
   begin
      Self.Turn := 0;
      Self.Next_Tone := 0;
      Self.Ranges := [others => [others => <>]];
      Self.Places := [others => [others => [others => 16]]];
      Self.Predictors := [others => [others => [others => [others => [others => 0.0]]]]];
      for C in Channel_Index loop
         for S in Subband loop
            Self.Samples (C, S) := [others => 0.0];
         end loop;
         Self.Overlap (C) := [others => 0.0];
      end loop;
      Self.Low_Past := [others => [others => 0.0]];
      Self.Random := 1;
      Self.Frames := 0;
   end Reset;

   overriding procedure Finalize (Item : in out Decoder) is
      procedure Free is new Ada.Unchecked_Deallocation (State, State_Access);
   begin
      Free (Item.Data);
      MDCT.Finalize (Item.Plan);
   end Finalize;

   procedure Prepare (Item : in out Decoder) is
   begin
      if Item.Data = null then
         Item.Data := new State;
      end if;
      Item.Data.Known := False;
      Item.Data.Random := 1;
      Reset (Item);
   end Prepare;

   procedure Reset (Item : in out Decoder) is
   begin
      Reset (Item.Data.all);
   end Reset;

   --  Prepare for a stream that is described as About.
   procedure Follow (Self : in out State; Plan : in out MDCT.Plan; About : Description) is
      Half : constant Positive := About.Sample_Rate / 2 ** (About.Reach - About.Coded_Reach) / 2;
      Each : constant Natural := About.Scaled_Rate / About.Own;
      Gain : Long_Float;
   begin
      Self.About := About;
      Self.Known := True;
      Self.Bands := 8 * 2 ** About.Coded_Reach;
      Self.Third_From := Natural'Min
        (Self.Bands,
         Self.Bands * (if About.Original_Rate >= 44_000 * (About.Own + 2) then 24_000
                       elsif About.Original_Rate >= 25_000 * (About.Own + 2) then 18_000
                       else 16_000) / Half);
      Self.Mono_From := Natural'Min (Self.Bands, Self.Bands * 2_000 / Half);
      Self.Mono_Last := Natural'Min (Self.Bands, Self.Bands * 14_000 / Half);
      Gain := (if Each < 14_000 then 0.85
               elsif Each < 32_000 then Long_Float (Each - 14_000) / 120_000.0 + 0.85
               else 1.0) * 0.785 / 2_147_483_647.0;
      for S in Subband loop
         Self.Noise (S) :=
           (if S < 2 then 0.0 elsif S < 5 then Long_Float (S - 1) * 0.25 * Gain else Gain);
      end loop;
      Self.Layout := DTS_Speakers.Layout_Of (About.Speakers);
      if MDCT.Size (Plan) /= 64 * 2 ** About.Reach then
         MDCT.Prepare (Plan, 64 * 2 ** About.Reach);
      end if;
   end Follow;

   procedure Decode_Frame
     (Item : in out Decoder; Data : Byte_Array; Place : DTS_Assets.Extent; Result : out Problem)
   is
      Self  : State renames Item.Data.all;
      Stop  : Byte_Offset := Place.First + Byte_Offset (Place.Bytes);
      Next  : Byte_Offset := Place.First + 5;

      type Chunk is record
         Kind  : Natural := 0;
         First : Byte_Offset := 0;
         Bytes : Natural := 0;
      end record;
      type Group_Chunks is array (Group_Index) of Chunk;
      type Pair_Chunks is array (Pair_Index) of Chunk;

      Low_Chunk     : Chunk;
      Tone_Chunk    : Chunk;
      Groups        : Group_Chunks;
      Coarse, Fine  : Pair_Chunks;
      Early, Late   : Pair_Chunks;

      --  Read the head of a chunk (table 9-9) and pass over it. Content.Kind is 256 when there is no whole one.
      procedure Read_Chunk (Content : out Chunk) is
      begin
         Content := (Kind => 256, others => <>);
         if Stop - Next < 2 then
            return;
         elsif Data (Next) < 128 then
            Content := (Natural (Data (Next)), Next + 2, Natural (Data (Next + 1)));
         elsif Stop - Next < 3 then
            return;
         else
            Content := (Natural (Data (Next)) - 128, Next + 3,
                        256 * Natural (Data (Next + 1)) + Natural (Data (Next + 2)));
         end if;
         Next := Content.First + Byte_Offset (Content.Bytes);
         if Next > Stop then
            Content.Kind := 256;
         end if;
      end Read_Chunk;

      function Of_Chunk (Item : Chunk) return Byte_Array is
        (Data (Item.First .. Item.First + Byte_Offset (Item.Bytes) - 1));

      procedure Read_Tone_Chunk (Content : Chunk; First, Last : Group_Index; With_Scales : Boolean;
                                 Plain                         : Boolean) is
         R    : LSB_Bits.Reader;
         View : constant Byte_Array := Of_Chunk (Content);
      begin
         LSB_Bits.Start (R, View, View'First);
         if With_Scales then
            if Content.Bytes < 5 then
               raise Failed;
            end if;
            for K in Self.Tone_Scales'Range loop
               Self.Tone_Scales (K) := Get (R, View, 6);
            end loop;
         end if;
         if Plain then
            for Group in First .. Last loop
               Read_Tones (Self, R, View, Group);
            end loop;
         end if;
      end Read_Tone_Chunk;

      procedure Read_Header is
         About   : Description;
         Content : Chunk;
         Sum     : Word := 0;
      begin
         Self.Frames := 0;
         if Place.Bytes < 6 then
            Result := Truncated;
            return;
         elsif Data (Place.First) /= 16#0A# or else Data (Place.First + 1) /= 16#80#
           or else Data (Place.First + 2) /= 16#19# or else Data (Place.First + 3) /= 16#21#
         then
            Result := No_Sync;
            return;
         end if;
         case Data (Place.First + 4) is
            when 1 =>
               if not Self.Known then
                  Result := Not_Described;
                  return;
               end if;
            when 2 =>
               if Place.Bytes < 17 then
                  Result := Truncated;
                  return;
               end if;
               Read_Description (Data, Next, About, Result);
               if Result /= No_Problem then
                  Self.Known := False;
                  return;
               end if;
               Next := Next + 11;
               if not Self.Known or else About /= Self.About then
                  Follow (Self, Item.Plan, About);
                  Reset (Self);
               end if;
            when others =>
               Result := Bad_Code;
               return;
         end case;
         --  One chunk holds all others, after a check sum of 16 bits or without one.
         declare
            Head : constant Byte_Offset := Next;
         begin
            Read_Chunk (Content);
            if Content.Kind = 256 then
               Result := Truncated;
               return;
            elsif Content.Kind not in 4 | 6 then
               Result := Bad_Code;
               return;
            end if;
            Stop := Next;
            Next := Content.First;
            if Content.Kind = 4 then
               if Content.Bytes < 2 then
                  Result := Truncated;
                  return;
               end if;
               for K in Content.First + 2 .. Stop - 1 loop
                  Sum := Sum + Word (Data (K));
               end loop;
               Sum := Sum + Word (Data (Head)) + Word (Content.Bytes / 256) + Word (Content.Bytes mod 256);
               if (Sum and 16#FFFF#) /= 256 * Word (Data (Next)) + Word (Data (Next + 1)) then
                  Result := Bad_Check;
                  return;
               end if;
               Next := Next + 2;
            end if;
         end;
         Result := No_Problem;
      end Read_Header;

      Content : Chunk;
      A, B    : Channel_Index;
   begin
      Read_Header;
      if Result /= No_Problem then
         Reset (Self);
         return;
      end if;
      --  Empty chunks fill a frame up, and half of one may be left at its end.
      while Next < Stop and then not (Next = Stop - 1 and then Data (Next) = 0) loop
         Read_Chunk (Content);
         if Content.Kind = 256 then
            Reset (Self);
            Result := Bad_Sizes;
            return;
         end if;
         case Content.Kind is
            when 16#0A#           => Low_Chunk := Content;
            when 16#0E# | 16#10# | 16#16# => Tone_Chunk := Content;
            when 16#11# .. 16#15# => Groups (16#15# - Content.Kind) := Content;
            when 16#17# .. 16#1B# => Groups (16#1B# - Content.Kind) := Content;
            when 16#30# .. 16#32# => Coarse (Content.Kind - 16#30#) := Content;
            when 16#40# .. 16#42# => Fine (Content.Kind - 16#40#) := Content;
            when 16#50# .. 16#52# => Early (Content.Kind - 16#50#) := Content;
            when 16#60# .. 16#62# => Late (Content.Kind - 16#60#) := Content;
            when others           => null;                      --  filling, extensions and other channels
         end case;
      end loop;

      Self.Turn := (Self.Turn + 1) mod 32;
      Self.Levels := [others => [others => 0]];
      Self.Order := [others => 31];
      Self.Sums := [others => [others => 0]];
      Self.Swaps := [others => [others => 0]];
      Self.Present := [others => [others => False]];
      Self.Grid_1 := [others => [others => [others => 0]]];
      Self.Grid_2 := [others => [others => [others => 0]]];
      Self.Averages := [others => [others => 0]];
      Self.Grid_3 := [others => [others => [others => 0]]];
      Self.Grid_3_Seen := [others => [others => False]];
      Self.Tone_Scales := [others => 0];
      Self.Low := [others => 0.0];
      Self.Placed := [others => False];
      for C in Channel_Index loop
         for S in Eighth loop
            Self.Places (C, S) (0) := Self.Places (C, S) (4);
            Self.Places (C, S) (4) := 16;
         end loop;
      end loop;
      for C in Channel_Index loop
         for S in 0 .. 2 loop
            for Set in 0 .. 1 loop
               Self.Predictors (Self.Turn mod 2 = 1, C, S, Set) := [others => 0.0];
            end loop;
         end loop;
      end loop;
      for Group in Group_Index loop
         for Part in 0 .. 2 ** Group - 1 loop
            Self.Ranges (Group, (Self.Turn * 2 ** Group + Part) mod 32) := (Self.Next_Tone, Self.Next_Tone);
         end loop;
      end loop;

      if Self.About.Low and then Low_Chunk.Bytes > 0 then
         Read_Low (Self, Of_Chunk (Low_Chunk));
      end if;
      if Tone_Chunk.Bytes > 0 then
         Read_Tone_Chunk (Tone_Chunk, 0, 4, Tone_Chunk.Kind /= 16#10#, Tone_Chunk.Kind /= 16#0E#);
      end if;
      for Group in Group_Index loop
         if Groups (Group).Bytes > 0 then
            Read_Tone_Chunk (Groups (Group), Group, Group, False, True);
         end if;
      end loop;
      for Pair in 0 .. (Self.About.Full + 1) / 2 - 1 loop
         A := 2 * Pair;
         B := Natural'Min (A + 1, Self.About.Full - 1);
         if Coarse (Pair).Bytes > 0 then
            Read_First_Grid (Self, Of_Chunk (Coarse (Pair)), A, B);
         end if;
         if Fine (Pair).Bytes > 0 then
            Read_Fine_Grid (Self, Of_Chunk (Fine (Pair)), A, B);
         end if;
         if Coarse (Pair).Bytes > 0 and then Fine (Pair).Bytes > 0 and then Early (Pair).Bytes > 0 then
            Read_First_Samples (Self, Of_Chunk (Early (Pair)), A, B);
            if Late (Pair).Bytes > 0 then
               Read_Second_Samples (Self, Of_Chunk (Late (Pair)), A, B);
            end if;
         end if;
      end loop;

      Self.Frames := 1_024 * 2 ** Self.About.Reach;
      for Pair in 0 .. (Self.About.Full + 1) / 2 - 1 loop
         A := 2 * Pair;
         B := Natural'Min (A + 1, Self.About.Full - 1);
         for C in A .. B loop
            Fill (Self, C);
         end loop;
         for S in 0 .. Self.Bands - 1 loop
            for C in A .. B loop
               Scale (Self, C, S);
            end loop;
            if A /= B then
               Part_Pair (Self, A, B, S);
            end if;
            if S < 3 then
               for C in A .. B loop
                  Predict (Self, C, S);
               end loop;
            end if;
         end loop;
         if A /= B and then Self.Placed (Pair) then
            Glide (Self, A, B);
         end if;
      end loop;
      for C in 1 .. Self.Layout.Count loop
         if Self.Layout.Speakers (C) = DTS_Speakers.Low then
            Transform_Low (Self, C - 1);
         else
            A := 0;
            --  The channels that are there, counted in the coded order.
            for Own of Coded_Order loop
               exit when Own = Self.Layout.Speakers (C);
               A := A + (if Self.About.Speakers (Own) then 1 else 0);
            end loop;
            Transform (Self, Item.Plan, A, C - 1);
         end if;
      end loop;
      Result := No_Problem;
   exception
      when Failed =>
         Reset (Self);
         Result := Bad_Code;
   end Decode_Frame;

end Audiolib.Internal.DTS_Express;
