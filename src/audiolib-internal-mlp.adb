with Ada.Unchecked_Conversion;
with Audiolib.Internal.MSB_Bits;

package body Audiolib.Internal.MLP is

   use Interfaces;
   use Audiolib.Descriptions;
   use type Byte;

   package Bits renames Audiolib.Internal.MSB_Bits;

   function Signed is new Ada.Unchecked_Conversion (Unsigned_32, Integer_32);
   function Raw is new Ada.Unchecked_Conversion (Integer_32, Unsigned_32);
   function Raw is new Ada.Unchecked_Conversion (Integer_64, Unsigned_64);
   function Signed is new Ada.Unchecked_Conversion (Unsigned_64, Integer_64);

   --  Arithmetic of the format is modulo 2**32.
   function Wrap (X : Integer_64) return Value is
     (if X in Integer_64 (Value'First) .. Integer_64 (Value'Last) then Value (X)
      else Signed (Unsigned_32 (Raw (X) and 16#FFFF_FFFF#)))
     with Inline;

   --  X / 2**Count, rounded down.
   function Shifted (X : Integer_64; Count : Natural) return Integer_64 is
     (Signed (Shift_Right_Arithmetic (Raw (X), Count)))
     with Inline;

   --  All bits but the lowest Count.
   function Mask (Count : Natural) return Word is (Shift_Left (Word'Last, Count));

   --  The noise of streams whose restart headers ask for a table (numbers of the format).
   type Noise_Table is array (Unsigned_8) of Value;
   Noise : constant Noise_Table :=
     [
      30, 51, 22, 54, 3, 7, -4, 38, 14, 55, 46, 81, 22, 58, -3, 2, 52, 31, -7, 51,
      15, 44, 74, 30, 85, -17, 10, 33, 18, 80, 28, 62, 10, 32, 23, 69, 72, 26, 35, 17,
      73, 60, 8, 56, 2, 6, -2, -5, 51, 4, 11, 50, 66, 76, 21, 44, 33, 47, 1, 26,
      64, 48, 57, 40, 38, 16, -10, -28, 92, 22, -18, 29, -10, 5, -13, 49, 19, 24, 70, 34,
      61, 48, 30, 14, -6, 25, 58, 33, 42, 60, 67, 17, 54, 17, 22, 30, 67, 44, -9, 50,
      -11, 43, 40, 32, 59, 82, 13, 49, -14, 55, 60, 36, 48, 49, 31, 47, 15, 12, 4, 65,
      1, 23, 29, 39, 45, -2, 84, 69, 0, 72, 37, 57, 27, 41, -15, -16, 35, 31, 14, 61,
      24, 0, 27, 24, 16, 41, 55, 34, 53, 9, 56, 12, 25, 29, 53, 5, 20, -20, -8, 20,
      13, 28, -3, 78, 38, 16, 11, 62, 46, 29, 21, 24, 46, 65, 43, -23, 89, 18, 74, 21,
      38, -12, 19, 12, -19, 8, 15, 33, 4, 57, 9, -8, 36, 35, 26, 28, 7, 83, 63, 79,
      75, 11, 3, 87, 37, 47, 34, 40, 39, 19, 20, 42, 27, 34, 39, 77, 13, 42, 59, 64,
      45, -1, 32, 37, 45, -5, 53, -6, 7, 36, 50, 23, 6, 32, 9, -21, 18, 71, 27, 52,
      -25, 31, 35, 42, -1, 68, 63, 52, 26, 43, 66, 37, 41, 25, 40, 70];

   --  The two checksums: polynomials x^8 + x^6 + x^5 + x + 1 and x^16 + x^5 + x^3 + x^2 + 1.
   type Table_8 is array (Byte) of Byte;
   type Table_16 is array (Byte) of Unsigned_16;

   function Make_Table return Table_8 is
      Result : Table_8;
   begin
      for K in Result'Range loop
         Result (K) := K;
         for J in 1 .. 8 loop
            Result (K) := (2 * Result (K)) xor (if Result (K) >= 16#80# then 16#63# else 0);
         end loop;
      end loop;
      return Result;
   end Make_Table;

   function Make_Table return Table_16 is
      Result : Table_16;
   begin
      for K in Result'Range loop
         Result (K) := Shift_Left (Unsigned_16 (K), 8);
         for J in 1 .. 8 loop
            Result (K) := Shift_Left (Result (K), 1) xor (if (Result (K) and 16#8000#) /= 0 then 16#002D# else 0);
         end loop;
      end loop;
      return Result;
   end Make_Table;

   Steps_8  : constant Table_8 := Make_Table;
   Steps_16 : constant Table_16 := Make_Table;

   --  The checksum of a substream: over all bytes but the last, to which the last is added.
   function Checksum (Data : Byte_Array) return Byte is
      Result : Byte := 16#3C#;
   begin
      if Data'Length = 0 then
         return 0;
      end if;
      for B of Data (Data'First .. Data'Last - 1) loop
         Result := Steps_8 (Result xor B);
      end loop;
      return Result xor Data (Data'Last);
   end Checksum;

   function Parity (Data : Byte_Array) return Byte is
      Result : Byte := 0;
   begin
      for B of Data loop
         Result := Result xor B;
      end loop;
      return Result;
   end Parity;

   function Number_16 (Data : Byte_Array; From : Byte_Offset) return Unsigned_16 is
     (Shift_Left (Unsigned_16 (Data (From)), 8) or Unsigned_16 (Data (From + 1)));

   --  The checksum of a major sync, whose last four bytes are a number that is added and the checksum itself.
   function Sync_Checksum_Right (Data : Byte_Array) return Boolean is
      Result : Unsigned_16 := 0;
   begin
      for B of Data (Data'First .. Data'Last - 4) loop
         Result := Shift_Left (Result, 8) xor Steps_16 (Byte (Shift_Right (Result, 8)) xor B);
      end loop;
      return (Result xor Number_16 (Data, Data'Last - 3)) = Number_16 (Data, Data'Last - 1);
   end Sync_Checksum_Right;

   Sync_Bytes : constant := 28;

   --  Whether the unit at From starts with a major sync.
   function Has_Sync (Data : Byte_Array; From : Byte_Offset) return Boolean is
     (Data'Last - From >= Header_Bytes - 1
      and then Data (From + 4) = 16#F8# and then Data (From + 5) = 16#72# and then Data (From + 6) = 16#6F#
      and then Data (From + 7) in 16#BA# | 16#BB#);

   --  The bytes of the major sync of the unit at From, or 0 when Data ends before that is known.
   function Sync_Length (Data : Byte_Array; From : Byte_Offset) return Natural is
     (if Data'Last - From < 4 + Sync_Bytes - 1 then 0
      elsif Data (From + 7) = 16#BA# and then (Data (From + 4 + 25) and 1) = 1
      then Sync_Bytes + 2 + 2 * Natural (Data (From + 4 + 26) / 16)
      else Sync_Bytes);

   procedure Measure (Data : Byte_Array; From : Byte_Offset; Length : out Natural; Major : out Boolean) is
   begin
      Length := 0;
      Major := False;
      if From <= Data'Last - 3 then
         Length := 2 * Natural (Number_16 (Data, From) and 16#0FFF#);
         Major := Has_Sync (Data, From);
         if Length < 8 then
            Length := 0;
         end if;
      end if;
   end Measure;

   --  Where the substreams of a unit are.
   --  @field Start The first byte of the first one.
   --  @field Stop For each the first byte behind it.
   --  @field Checked Whether a parity byte and a checksum end it.
   type Stop_List is array (0 .. 15) of Byte_Offset;
   type Flag_List is array (0 .. 15) of Boolean;
   type Directory is record
      Start   : Byte_Offset := 0;
      Stop    : Stop_List := [others => 0];
      Checked : Flag_List := [others => False];
      Valid   : Boolean := False;
   end record;

   --  Read the directory of the unit at From, whose other headers have Header bytes. Data may end behind the directory.
   function Read_Directory
     (Data : Byte_Array; From : Byte_Offset; Header : Natural; Major : Boolean; Info : Stream_Info) return Directory
   is
      Place  : Byte_Offset := From + Byte_Offset (Header);
      Word   : Unsigned_16;
      Check  : Byte;
      Result : Directory;
   begin
      for S in 0 .. Info.Substreams - 1 loop
         if Place + 1 > Data'Last then
            return Result;
         end if;
         Word := Number_16 (Data, Place);
         Place := Place + 2;
         --  From the highest bit on: another word follows; no restart header; checked; reserved; the end in words.
         if (Word and 16#8000#) /= 0 then
            if not Info.TrueHD then
               return Result;
            end if;
            Place := Place + 2;
         end if;
         if ((Word and 16#4000#) = 0) /= Major then
            return Result;
         end if;
         Result.Checked (S) := (Word and 16#2000#) /= 0;
         Result.Stop (S) := 2 * Byte_Offset (Word and 16#0FFF#);
         if S > 0 and then Result.Stop (S) < Result.Stop (S - 1) then
            return Result;
         end if;
      end loop;
      if Place - 1 > Data'Last then
         return Result;
      end if;
      Check := Parity (Data (From .. From + 3)) xor Parity (Data (From + Byte_Offset (Header) .. Place - 1));
      Result.Start := Place;
      for S in 0 .. Info.Substreams - 1 loop
         Result.Stop (S) := Result.Stop (S) + Place;
      end loop;
      Result.Valid := ((Check / 16 xor Check) and 16#0F#) = 16#0F#;
      return Result;
   end Read_Directory;

   --  The rate of a code, or 0.
   function Rate_Of (Code : Unsigned_32) return Natural is
     (if (Code and 7) > 2 then 0 else (if (Code and 8) /= 0 then 44_100 else 48_000) * 2 ** Natural (Code and 7));

   --  The loudspeakers of a channel arrangement of MLP, in the order of the stream.
   type Speaker_List is array (Positive range <>) of Speaker_Position;
   L  : constant Speaker_Position := Front_Left;
   R  : constant Speaker_Position := Front_Right;
   C  : constant Speaker_Position := Front_Center;
   B  : constant Speaker_Position := Low_Frequency;
   S  : constant Speaker_Position := Back_Center;
   Ls : constant Speaker_Position := Back_Left;
   Rs : constant Speaker_Position := Back_Right;

   function Arrangement (Code : Natural) return Speaker_List is
     (case Code is
         when 0      => [Mono],
         when 1      => [L, R],
         when 2      => [L, R, S],
         when 3      => [L, R, Ls, Rs],
         when 4      => [L, R, B],
         when 5      => [L, R, B, S],
         when 6      => [L, R, B, Ls, Rs],
         when 7      => [L, R, C],
         when 8 | 13 => [L, R, C, S],
         when 9 | 14 => [L, R, C, Ls, Rs],
         when 10 | 15 => [L, R, C, B],
         when 11 | 16 => [L, R, C, B, S],
         when 12 | 17 => [L, R, C, B, Ls, Rs],
         when 18     => [L, R, Ls, Rs, B],
         when 19     => [L, R, Ls, Rs, C],
         when 20     => [L, R, Ls, Rs, C, B],
         when others => []);

   --  The loudspeakers of a channel map of TrueHD: a bit for each loudspeaker or pair, in the order of the stream.
   function Mapped (Map : Unsigned_32) return Speaker_List is
      function Part (Bit : Natural; Speakers : Speaker_List) return Speaker_List is
        (if (Shift_Right (Map, Bit) and 1) = 1 then Speakers else []);
   begin
      return
        Part (0, [L, R]) & Part (1, [C]) & Part (2, [B]) & Part (3, [Side_Left, Side_Right])
        & Part (4, [Top_Front_Left, Top_Front_Right]) & Part (5, [Front_Left_Of_Center, Front_Right_Of_Center])
        & Part (6, [Back_Left, Back_Right]) & Part (7, [Back_Center]) & Part (8, [Top_Center])
        & Part (9, [Unassigned, Unassigned])     --  direct surround pair
        & Part (10, [Unassigned, Unassigned])    --  wide pair
        & Part (11, [Top_Front_Center])
        & Part (12, [Unassigned]);               --  second low-frequency channel
   end Mapped;

   --  Set the channels of Info: those of List, output in the order of their positions.
   procedure Set_Channels (Info : in out Stream_Info; List : Speaker_List) is
      Place : Natural;
   begin
      Info.Channels := List'Length;
      for K in List'Range loop
         Place := 0;
         for J in List'Range loop
            if List (J) < List (K) or else (List (J) = List (K) and then J < K) then
               Place := Place + 1;
            end if;
         end loop;
         Info.Order (K - List'First) := Place;
         Info.Positions (Place + 1) := List (K);
      end loop;
   end Set_Channels;

   procedure Read_Sync
     (Data : Byte_Array; From : Byte_Offset; Info : out Stream_Info; Bytes : out Natural; Problem : out Failure)
   is
      Input : Bits.Reader;
      V     : Unsigned_32;
      Six   : Unsigned_32 := 0;
      Eight : Unsigned_32 := 0;
      Code  : Unsigned_32 := 0;

      procedure Get (Count : Natural) is
      begin
         Bits.Read (Input, Data, Count, V);
      end Get;

      --  The bits of a sample.
      function Depth return Natural is (case V is when 0 => 16, when 1 => 20, when 2 => 24, when others => 0);
   begin
      Info := (others => <>);
      Bytes := 0;
      Problem := Damaged;
      if not Has_Sync (Data, From) then
         return;
      end if;
      Bytes := Sync_Length (Data, From);
      if Bytes = 0 or else Data'Last - From < Byte_Offset (4 + Bytes) - 1 then
         Problem := Cut_Off;
         return;
      elsif not Sync_Checksum_Right (Data (From + 4 .. From + 4 + Byte_Offset (Bytes) - 1)) then
         return;
      end if;
      Info.TrueHD := Data (From + 7) = 16#BA#;
      Bits.Start (Input, Data, From + 8);
      if Info.TrueHD then
         Info.Bits := 24;
         Get (4);
         Info.Sample_Rate := Rate_Of (V);
         Code := V;
         Get (8);        --  reserved, and how the first two presentations were mixed
         Get (5);
         Six := V;
         Get (2);
         Get (13);
         Eight := V;
      else
         Get (4);
         Info.Bits := Depth;
         Get (4);
         if Depth > Info.Bits then
            Info.Bits := 0;
         end if;
         Get (4);
         Code := V;
         Info.Sample_Rate := Rate_Of (V);
         Get (4);
         if V /= 15 and then V /= Code then
            Info.Sample_Rate := 0;
         end if;
         Get (11);
         Get (5);
         Code := (Code and 15) or Shift_Left (V, 8);
      end if;
      Get (32);          --  signature, flags
      Get (32);          --  reserved, data rate
      Get (4);
      Info.Substreams := Natural (V);
      Get (4);
      Get (8);
      Info.Presentations := Byte (V);
      Problem := Unsupported;
      if Info.Sample_Rate = 0 or else Info.Bits = 0 or else Info.Substreams not in 1 .. 4
        or else (not Info.TrueHD and then Info.Substreams > 2)
      then
         return;
      end if;
      Info.Unit_Frames := 40 * 2 ** Natural (Code and 3);
      if not Info.TrueHD then
         Set_Channels (Info, Arrangement (Natural (Shift_Right (Code, 8))));
      elsif Info.Substreams = 1 then
         Set_Channels (Info, (if Six = 2 and then Eight in 0 | 2 then [Mono] else [L, R]));
      else
         declare
            Map      : constant Unsigned_32 := (if Eight /= 0 then Eight else Six);
            Speakers : constant Speaker_List := Mapped (Map);
         begin
            if Speakers'Length > Max_Channels then
               return;
            end if;
            Set_Channels (Info, Speakers);
         end;
      end if;
      if Info.Channels > 0 then
         Problem := Nothing;
      end if;
   end Read_Sync;

   function Plausible (Data : Byte_Array; From : Byte_Offset; Info : Stream_Info) return Boolean is
      Length  : Natural;
      Major   : Boolean;
      Stream  : Stream_Info := Info;
      Header  : Natural := 0;
      Problem : Failure;
   begin
      Measure (Data, From, Length, Major);
      if Length = 0 then
         return False;
      end if;
      if Major then
         Read_Sync (Data, From, Stream, Header, Problem);
         if Problem /= Nothing then
            return False;
         end if;
      end if;
      declare
         Where : constant Directory := Read_Directory (Data, From, 4 + Header, Major, Stream);
      begin
         return Where.Valid and then Where.Stop (Stream.Substreams - 1) <= From + Byte_Offset (Length);
      end;
   end Plausible;

   --  The last substream that is decoded; a fourth one describes sound objects.
   function Last_Of (Info : Stream_Info) return Natural is
     (Natural'Min (Info.Substreams, Max_Substreams) - 1);

   function May_End_Stream (Data : Byte_Array; Info : Stream_Info) return Boolean is
      Major : constant Boolean := Has_Sync (Data, Data'First);
      Where : constant Directory :=
        (if Info.Substreams = 0 then (others => <>)
         else Read_Directory (Data, Data'First, 4 + (if Major then Sync_Length (Data, Data'First) else 0), Major,
                              Info));
      Stop  : Byte_Offset;
   begin
      if not Where.Valid then
         return False;
      end if;
      Stop := Where.Stop (Last_Of (Info)) - (if Where.Checked (Last_Of (Info)) then 2 else 0);
      return Stop - 4 >= Where.Start and then Stop - 1 <= Data'Last and then Number_16 (Data, Stop - 4) = 16#D234#;
   end May_End_Stream;

   procedure Reset (Item : in out Decoder) is
   begin
      Item.Started := False;
      Item.Checking := False;
      Item.Failed := False;
      Item.Frames := 0;
      Item.Length := 0;
      Item.Subs := [others => (others => <>)];
   end Reset;

   --  A unit cannot be decoded; Text says why.
   Bad_Unit : exception;

   procedure Fail (Item : in out Decoder; Text : String) is
   begin
      Item.Length := Natural'Min (Text'Length, Item.Text'Length);
      Item.Text (1 .. Item.Length) := Text (Text'First .. Text'First + Item.Length - 1);
      raise Bad_Unit;
   end Fail;

   --  Read the restart header behind the two bits that announce it.
   procedure Read_Restart
     (Item : in out Decoder; Number : Natural; Data : Byte_Array; Input : in out Bits.Reader)
   is
      Sub    : Substream renames Item.Subs (Number);
      Final  : constant Boolean := Number = Last_Of (Item.Stream);
      Begun  : constant Long_Long_Integer := Bits.Bit_Position (Input);
      V      : Unsigned_32;
      Check  : Unsigned_32;
      First  : Natural;
      Last   : Natural;
      Matrix : Natural;
      Used   : array (Channel_Index) of Boolean := [others => False];

      procedure Get (Count : Natural) is
      begin
         Bits.Read (Input, Data, Count, V);
      end Get;

      --  The remainder of the bits read so far, divided by x^8 + x^4 + x^3 + x^2 + 1.
      function Remainder return Unsigned_32 is
         Result : Unsigned_32 := 0;
         Where  : Byte_Offset;
      begin
         for K in Begun .. Bits.Bit_Position (Input) - 1 loop
            Where := Byte_Offset (K / 8);
            Result := 2 * Result
              + (if Where <= Data'Last then (Unsigned_32 (Data (Where)) / 2 ** (7 - Natural (K mod 8)) and 1)
                 else 0);
            if Result >= 256 then
               Result := Result xor 16#11D#;
            end if;
         end loop;
         return Result;
      end Remainder;
   begin
      Get (13);
      if V /= 16#18F5# then
         Fail (Item, "a restart header has no sync word");
      end if;
      Get (1);
      Sub.Table_Noise := V = 1;
      Get (16);                      --  the time of the output
      Get (4);
      First := Natural (V);
      Get (4);
      Last := Natural (V);
      Get (4);
      Matrix := Natural (V);
      if (Sub.Table_Noise and then not Item.Stream.TrueHD) or else Last >= Max_Channels or else First > Last + 1
        or else Matrix > (if Sub.Table_Noise then 7 else 5)
      then
         Fail (Item, "a restart header names channels that cannot be");
      end if;
      Sub.First := First;
      Sub.Last := Last;
      Sub.Last_Matrix := Matrix;
      Get (4);
      Sub.Noise_Shift := Natural (V);
      Get (23);
      Sub.Seed := V;
      Get (19);
      Get (1);
      Sub.Has_Lengths := V = 1;
      Get (8);
      Check := V;
      Get (16);
      if Final and then Matrix + 1 /= Item.Stream.Channels then
         Fail (Item, "the channels differ from those of the major sync");
      end if;
      Sub.Source := [others => 0];
      for K in 0 .. Matrix loop
         Get (6);
         if Final then
            if V > Unsigned_32 (Matrix) or else Used (Natural (V)) then
               Fail (Item, "a channel has no place");
            end if;
            Used (Natural (V)) := True;
            Sub.Source (Item.Stream.Order (Natural (V))) := K;
         end if;
      end loop;
      declare
         Expected : constant Unsigned_32 := Remainder;
      begin
         Get (8);
         if V /= Expected or else Bits.Overrun (Input) then
            Fail (Item, "the checksum of a restart header is wrong");
         end if;
      end;

      if Final then
         if Item.Checking then
            V := Item.Check xor Shift_Right (Item.Check, 16);
            V := (V xor Shift_Right (V, 8)) and 255;
            Item.Failed := Item.Failed or else V /= Check;
         end if;
         Item.Checking := True;
         Item.Check := 0;
      end if;
      Sub.Ready := True;
      Sub.Present := [others => True];
      Sub.Matrices := 0;
      Sub.Block := 8;
      Sub.Out_Shift := [others => 0];
      for K in Channel_Index loop
         Sub.Channel (K).Step := 0;
         if K in First .. Last then
            Sub.Channel (K).Fir.Order := 0;
            Sub.Channel (K).Fir.Shift := 0;
            Sub.Channel (K).Iir.Order := 0;
            Sub.Channel (K).Iir.Shift := 0;
            Sub.Channel (K).Offset := 0;
            Sub.Channel (K).Codebook := 0;
            Sub.Channel (K).Low_Bits := 24;
         end if;
      end loop;
   end Read_Restart;

   --  Read the parameters that a block may change.
   procedure Read_Parameters
     (Item : in out Decoder; Sub : in out Substream; Data : Byte_Array; Input : in out Bits.Reader)
   is
      V : Unsigned_32;
      N : Integer_64;

      procedure Get (Count : Natural) is
      begin
         Bits.Read (Input, Data, Count, V);
      end Get;

      --  A bit that says whether something follows.
      function Given return Boolean is
      begin
         Get (1);
         return V = 1;
      end Given;

      procedure Read_Matrices is
      begin
         Get (4);
         if V > (if Item.Stream.TrueHD then 8 else 6) then
            Fail (Item, "there are too many matrices");
         end if;
         Sub.Matrices := Natural (V);
         for K in 1 .. Sub.Matrices loop
            declare
               M        : Matrix renames Sub.Matrix (K);
               Fraction : Natural;
            begin
               Get (4);
               if V > Unsigned_32 (Sub.Last_Matrix) then
                  Fail (Item, "a matrix has no channel to go to");
               end if;
               M.Target := Natural (V);
               Get (4);
               if V > 14 then
                  Fail (Item, "the numbers of a matrix are too fine");
               end if;
               Fraction := Natural (V);
               M.Bypass := Given;
               M.Coeff := [others => 0];
               for J in 0 .. Sub.Last_Matrix + (if Sub.Table_Noise then 0 else 2) loop
                  if Given then
                     Bits.Read_Signed (Input, Data, Fraction + 2, N);
                     M.Coeff (J) := Value (N * 2 ** (14 - Fraction));
                  end if;
               end loop;
               M.Noise_Shift := 0;
               if Sub.Table_Noise then
                  Get (4);
                  M.Noise_Shift := Natural (V);
               end if;
            end;
         end loop;
      end Read_Matrices;

      procedure Read_Filter (F : in out Filter; Most : Positive; Has_State : Boolean) is
         Width, Shift : Natural;
      begin
         Get (4);
         if V > Unsigned_32 (Most) then
            Fail (Item, "a filter is too long");
         end if;
         F.Order := Natural (V);
         if F.Order = 0 then
            return;
         end if;
         Get (4);
         F.Shift := Natural (V);
         Get (5);
         Width := Natural (V);
         Get (3);
         Shift := Natural (V);
         if Width not in 1 .. 16 or else Width + Shift > 16 then
            Fail (Item, "the numbers of a filter are too large");
         end if;
         for K in 1 .. F.Order loop
            Bits.Read_Signed (Input, Data, Width, N);
            F.Coeff (K) := Value (N * 2 ** Shift);
         end loop;
         if Given then
            if not Has_State then
               Fail (Item, "a filter brings a state that it cannot have");
            end if;
            Get (4);
            Width := Natural (V);
            Get (4);
            Shift := Natural (V);
            for K in 1 .. F.Order loop
               if Width = 0 then
                  F.Past (K) := 0;
               else
                  Bits.Read_Signed (Input, Data, Width, N);
                  F.Past (K) := Value (N * 2 ** Shift);
               end if;
            end loop;
         end if;
      end Read_Filter;
   begin
      if Sub.Present (0) and then Given then
         Get (8);
         for K in Sub.Present'Range loop
            Sub.Present (K) := (Shift_Right (V, K) and 1) = 1;
         end loop;
      end if;
      if Sub.Present (7) and then Given then
         Get (9);
         if V not in 8 .. Unsigned_32 (Item.Stream.Unit_Frames) then
            Fail (Item, "a block has a wrong length");
         end if;
         Sub.Block := Natural (V);
      end if;
      if Sub.Present (6) and then Given then
         Read_Matrices;
      end if;
      if Sub.Present (5) and then Given then
         for K in 0 .. Sub.Last_Matrix loop
            Get (4);
            if V > 7 then
               Fail (Item, "a channel is made softer by a shift");
            end if;
            Sub.Out_Shift (K) := Natural (V);
         end loop;
      end if;
      if Sub.Present (4) and then Given then
         for K in 0 .. Sub.Last loop
            Get (4);
            Sub.Channel (K).Step := Natural (V);
         end loop;
      end if;
      for K in Sub.First .. Sub.Last loop
         if Given then
            declare
               Ch : Channel_State renames Sub.Channel (K);
            begin
               if Sub.Present (3) and then Given then
                  Read_Filter (Ch.Fir, Fir_Order, False);
               end if;
               if Sub.Present (2) and then Given then
                  Read_Filter (Ch.Iir, Iir_Order, True);
               end if;
               if Ch.Fir.Order + Ch.Iir.Order > 8
                 or else (Ch.Fir.Order > 0 and then Ch.Iir.Order > 0 and then Ch.Fir.Shift /= Ch.Iir.Shift)
               then
                  Fail (Item, "the two filters of a channel do not fit each other");
               end if;
               if Sub.Present (1) and then Given then
                  Bits.Read_Signed (Input, Data, 15, N);
                  Ch.Offset := Value (N);
               end if;
               Get (2);
               Ch.Codebook := Natural (V);
               Get (5);
               Ch.Low_Bits := Natural (V);
               if Ch.Codebook > 0 and then Ch.Low_Bits > 24 then
                  Fail (Item, "a value has too many bits");
               end if;
            end;
         end if;
      end loop;
      for K in 0 .. Sub.Last loop
         if Sub.Channel (K).Codebook > 0 and then Sub.Channel (K).Low_Bits < Sub.Channel (K).Step then
            Fail (Item, "a quantiser step is larger than a value");
         end if;
      end loop;
   end Read_Parameters;

   --  Read the prefix code of a value. All three codebooks are symmetric but for the values that start with a one.
   procedure Read_Code
     (Input : in out Bits.Reader; Data : Byte_Array; Codebook : Positive; Code : out Natural; Valid : out Boolean)
     with Inline
   is
      V     : Unsigned_32;
      Zeros : Natural;
   begin
      Valid := True;
      Bits.Read (Input, Data, 1, V);
      if V = 1 then
         Bits.Read (Input, Data, 3 - Codebook, V);
         Code := 7 + Natural (V);
         return;
      end if;
      Bits.Read (Input, Data, 1, V);
      Bits.Read_Unary (Input, Data, 7, Zeros);
      Valid := Zeros <= 6 and then not Bits.Overrun (Input);
      if not Valid then
         Code := 0;
         return;
      end if;
      Code := (if V = 0 then 6 - Zeros else 7 + 2 ** (3 - Codebook) + Zeros);
   end Read_Code;

   --  Run the filters of a channel over Count values from From on.
   procedure Run_Filters (Ch : in out Channel_State; Values : in out Plane; From, Count : Natural) is
      type History is array (Integer range <>) of Value;
      Outputs : History (-Fir_Order .. Count - 1);
      Rests   : History (-Fir_Order .. Count - 1);
      Fir     : Filter renames Ch.Fir;
      Iir     : Filter renames Ch.Iir;
      Shift   : constant Natural := (if Fir.Order > 0 then Fir.Shift else Iir.Shift);
      Keep    : constant Word := Mask (Ch.Step);
      Sum     : Integer_64;
      Result  : Value;
   begin
      for K in 1 .. Fir_Order loop
         Outputs (-K) := Fir.Past (K);
         Rests (-K) := Iir.Past (K);
      end loop;
      for K in 0 .. Count - 1 loop
         Sum := 0;
         for J in 1 .. Fir.Order loop
            Sum := Sum + Integer_64 (Outputs (K - J)) * Integer_64 (Fir.Coeff (J));
         end loop;
         for J in 1 .. Iir.Order loop
            Sum := Sum + Integer_64 (Rests (K - J)) * Integer_64 (Iir.Coeff (J));
         end loop;
         Sum := Shifted (Sum, Shift);
         Result := Signed (Raw (Wrap (Sum + Integer_64 (Values (From + K)))) and Keep);
         Outputs (K) := Result;
         Rests (K) := Wrap (Integer_64 (Result) - Sum);
         Values (From + K) := Result;
      end loop;
      for K in 1 .. Fir_Order loop
         Fir.Past (K) := Outputs (Count - K);
         Iir.Past (K) := Rests (Count - K);
      end loop;
   end Run_Filters;

   procedure Read_Block
     (Item : in out Decoder; Sub : in out Substream; Data : Byte_Array; Input : in out Bits.Reader)
   is
      From  : constant Natural := Sub.Done;
      Low   : array (Channel_Index) of Natural := [others => 0];
      Base  : array (Channel_Index) of Integer_64 := [others => 0];
      V     : Unsigned_32;
      Code  : Natural;
      Valid : Boolean := True;
      N     : Integer_64;
   begin
      if Sub.Has_Lengths then
         Bits.Read (Input, Data, 16, V);
      end if;
      if From + Sub.Block > Item.Stream.Unit_Frames then
         Fail (Item, "a unit has too many samples");
      end if;
      for K in Sub.First .. Sub.Last loop
         declare
            Ch    : Channel_State renames Sub.Channel (K);
            Extra : constant Integer := Ch.Low_Bits - Ch.Step;
            Half  : constant Integer := Extra + (if Ch.Codebook > 0 then 2 - Ch.Codebook else -1);
         begin
            Low (K) := Natural'Max (0, Extra);
            Base (K) := Integer_64 (Ch.Offset) - (if Ch.Codebook > 0 then 7 * 2 ** Extra else 0)
              - (if Half >= 0 then 2 ** Half else 0);
         end;
      end loop;
      for Bypassed of Item.Bypassed loop
         Bypassed (From .. From + Sub.Block - 1) := [others => 0];
      end loop;
      for F in From .. From + Sub.Block - 1 loop
         for M in 1 .. Sub.Matrices loop
            if Sub.Matrix (M).Bypass then
               Bits.Read (Input, Data, 1, V);
               Item.Bypassed (M) (F) := Value (V);
            end if;
         end loop;
         for K in Sub.First .. Sub.Last loop
            Code := 0;
            if Sub.Channel (K).Codebook > 0 then
               Read_Code (Input, Data, Sub.Channel (K).Codebook, Code, Valid);
               if not Valid then
                  Fail (Item, "a value has no code");
               end if;
            end if;
            Bits.Read (Input, Data, Low (K), V);
            N := Integer_64 (Code) * 2 ** Low (K) + Integer_64 (V) + Base (K);
            Item.Planes (K) (F) := Wrap (N * 2 ** Sub.Channel (K).Step);
         end loop;
      end loop;
      if Bits.Overrun (Input) then
         Fail (Item, "a block goes beyond its substream");
      end if;
      for K in Sub.First .. Sub.Last loop
         Run_Filters (Sub.Channel (K), Item.Planes (K), From, Sub.Block);
      end loop;
      Sub.Done := From + Sub.Block;
      if Sub.Has_Lengths then
         Bits.Read (Input, Data, 8, V);
      end if;
   end Read_Block;

   --  Whether substream Number is not needed because the ones behind it bring its channels too.
   function Is_Spare (Item : Decoder; Number : Natural) return Boolean is
      Sub   : Substream renames Item.Subs (Number);
      Last  : constant Natural := Last_Of (Item.Stream);
      Final : Substream renames Item.Subs (Last);
      Six   : constant Byte := Item.Stream.Presentations / 4 and 3;
      Eight : constant Byte := Item.Stream.Presentations / 16 and 7;
   begin
      if Number = Last then
         return False;
      end if;
      return
        (Number > 0
         and then ((Item.Stream.Channels = 6 and then Six /= 3)
                   or else (Item.Stream.Channels = 8 and then Eight not in 3 | 6 | 7))
         and then Sub.First <= Item.Subs (Number - 1).Last)
        or else (Final.Ready and then Sub.First <= Final.Last and then Final.First <= Sub.Last);
   end Is_Spare;

   --  Decode substream Number, which is Data.
   procedure Read_Substream (Item : in out Decoder; Number : Natural; Data : Byte_Array; Checked : Boolean) is
      Sub   : Substream renames Item.Subs (Number);
      Input : Bits.Reader;
      Begun : constant Long_Long_Integer := 8 * Long_Long_Integer (Data'First);
      Total : constant Long_Long_Integer := 8 * Long_Long_Integer (Data'Length);
      V     : Unsigned_32;

      procedure Get (Count : Natural) is
      begin
         Bits.Read (Input, Data, Count, V);
      end Get;

      function Left return Long_Long_Integer is (Total - (Bits.Bit_Position (Input) - Begun));
   begin
      Sub.Done := 0;
      Bits.Start (Input, Data, Data'First);
      loop
         Get (1);
         if V = 1 then
            Get (1);
            if V = 1 then
               Read_Restart (Item, Number, Data, Input);
            end if;
            if Sub.Ready then
               Read_Parameters (Item, Sub, Data, Input);
            end if;
         end if;
         if Is_Spare (Item, Number) then
            --  The parameters in the rest of it stay unread, so it can only go on with its next restart header.
            Sub.Ready := False;
            return;
         elsif not Sub.Ready then
            Fail (Item, "a substream has no restart header");
         end if;
         Read_Block (Item, Sub, Data, Input);
         if Left <= 0 then
            Fail (Item, "a substream ends within its blocks");
         end if;
         Get (1);
         exit when V = 1;
      end loop;
      Get (Natural (Left mod 16));
      if Left >= 32 then
         Get (16);
         if V /= 16#D234# then
            Fail (Item, "a substream is longer than its blocks");
         end if;
         Get (16);
         if Item.Stream.TrueHD then
            if (V and 16#2000#) /= 0 then
               Sub.Done := Sub.Done - Natural'Min (Natural (V and 16#1FFF#), Sub.Done);
            end if;
         elsif V /= 16#D234# then
            Fail (Item, "the mark of the end of the stream is wrong");
         end if;
         Sub.Ended := True;
      end if;
      if Checked and then Left = 16 then
         Get (8);
         if (Byte (V) xor Parity (Data (Data'First .. Data'Last - 2))) /= 16#A9# then
            Fail (Item, "the parity of a substream is wrong");
         end if;
         Get (8);
         if Byte (V) /= Checksum (Data (Data'First .. Data'Last - 2)) then
            Fail (Item, "the checksum of a substream is wrong");
         end if;
      end if;
      if Left /= 0 then
         Fail (Item, "a substream has a wrong length");
      end if;
   end Read_Substream;

   --  Turn the decoded channels of the last substream into the output.
   procedure Put_Out (Item : in out Decoder; Sub : in out Substream) is
      Count   : constant Natural := Sub.Done;
      Period  : constant Positive := Item.Stream.Unit_Frames / 5 * 8;
      Grain   : array (0 .. 255) of Value := [others => 0];
      Last    : constant Matrix_Index := Sub.Last_Matrix + (if Sub.Table_Noise then 0 else 2);
      Low     : Word;
      Sum     : Integer_64;
      Used    : array (1 .. Matrix_Index'Last + 1) of Matrix_Index;
      Uses    : Natural;
      Bit     : Natural;
      Keep    : Word;

      --  The low eight bits of X as a signed number.
      function Signed_8 (X : Word) return Value is
        (Value ((X and 255)) - (if (X and 128) /= 0 then 256 else 0));
   begin
      if Sub.Table_Noise then
         for K in 0 .. Period - 1 loop
            Low := Shift_Right (Sub.Seed, 15) and 255;
            Grain (K) := Noise (Unsigned_8 (Low));
            Sub.Seed := Shift_Left (Sub.Seed, 8) xor Low xor Shift_Left (Low, 5);
         end loop;
      else
         for K in 0 .. Count - 1 loop
            Low := Shift_Right (Sub.Seed, 7) and 16#FFFF#;
            Item.Planes (Last - 1) (K) := Signed_8 (Shift_Right (Sub.Seed, 15)) * 2 ** Sub.Noise_Shift;
            Item.Planes (Last) (K) := Signed_8 (Low) * 2 ** Sub.Noise_Shift;
            Sub.Seed := Shift_Left (Sub.Seed, 16) xor Low xor Shift_Left (Low, 5);
         end loop;
      end if;
      for M in 1 .. Sub.Matrices loop
         Uses := 0;
         for K in 0 .. Last loop
            if Sub.Matrix (M).Coeff (K) /= 0 then
               Uses := Uses + 1;
               Used (Uses) := K;
            end if;
         end loop;
         Bit := Sub.Matrices + 1 - M;
         Keep := Mask (Sub.Channel (Sub.Matrix (M).Target).Step);
         for F in 0 .. Count - 1 loop
            Sum := 0;
            for K in 1 .. Uses loop
               Sum := Sum
                 + Integer_64 (Item.Planes (Used (K)) (F)) * Integer_64 (Sub.Matrix (M).Coeff (Used (K)));
            end loop;
            if Sub.Matrix (M).Noise_Shift > 0 then
               Bit := Bit mod Period;
               Sum := Sum + Integer_64 (Grain (Bit)) * 2 ** (Sub.Matrix (M).Noise_Shift + 7);
               Bit := Bit + 2 * (Sub.Matrices + 1 - M) + 1;
            end if;
            Item.Planes (Sub.Matrix (M).Target) (F) :=
              Wrap (Integer_64 (Signed (Raw (Wrap (Shifted (Sum, 14))) and Keep))
                    + Integer_64 (Item.Bypassed (M) (F)));
         end loop;
      end loop;
      for C in 0 .. Item.Stream.Channels - 1 loop
         declare
            From : constant Channel_Index := Sub.Source (C);
            V    : Word;
         begin
            for F in 0 .. Count - 1 loop
               V := Shift_Left (Raw (Item.Planes (From) (F)), Sub.Out_Shift (From)) and 16#FF_FFFF#;
               Item.Check := Item.Check xor Shift_Left (V, From);
               Item.Output (C) (F) := Signed (Shift_Right_Arithmetic (Shift_Left (V, 8), 32 - Item.Stream.Bits));
            end loop;
         end;
      end loop;
      Item.Frames := Count;
   end Put_Out;

   procedure Decode (Item : in out Decoder; Data : Byte_Array; Problem : out Failure) is
      Length : Natural;
      Major  : Boolean;
      Header : Natural := 0;
      Where  : Directory;
      Last   : Natural;
      Start  : Byte_Offset;
   begin
      Item.Frames := 0;
      Item.Failed := False;
      Item.Length := 0;
      Measure (Data, Data'First, Length, Major);
      Problem := Damaged;
      if Length = 0 then
         Fail (Item, "a unit has no length");
      elsif Length > Data'Length then
         Problem := Cut_Off;
         Fail (Item, "a unit is cut off");
      end if;
      if Major then
         Read_Sync (Data, Data'First, Item.Stream, Header, Problem);
         if Problem = Unsupported then
            Fail (Item, "the kind of samples, the rate or the channels are not supported");
         elsif Problem /= Nothing then
            Fail (Item, "a major sync is damaged");
         end if;
         for Sub of Item.Subs loop
            Sub.Ready := False;
         end loop;
         Item.Started := True;
         Problem := Damaged;
      elsif not Item.Started then
         Problem := Waiting;
         return;
      end if;
      Where := Read_Directory (Data, Data'First, 4 + Header, Major, Item.Stream);
      Last := Last_Of (Item.Stream);
      if not Where.Valid or else Where.Stop (Last) > Data'First + Byte_Offset (Length) then
         Fail (Item, "the header of a unit is damaged");
      end if;
      for Sub of Item.Subs loop
         Sub.Ended := False;
      end loop;
      Start := Where.Start;
      for S in 0 .. Last loop
         Read_Substream (Item, S, Data (Start .. Where.Stop (S) - 1), Where.Checked (S));
         Start := Where.Stop (S);
      end loop;
      if Item.Subs (Last).Done = 0 and then not Item.Subs (Last).Ended then
         Fail (Item, "a unit has no samples");
      end if;
      Put_Out (Item, Item.Subs (Last));
      if (for some Sub of Item.Subs (0 .. Last) => Sub.Ended) then
         Item.Started := False;
         Item.Checking := False;
      end if;
      Problem := Nothing;
   exception
      when Bad_Unit =>
         Item.Frames := 0;
         Item.Started := False;
         Item.Checking := False;
   end Decode;

end Audiolib.Internal.MLP;
