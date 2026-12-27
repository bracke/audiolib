with Ada.Numerics.Long_Elementary_Functions;
with Ada.Unchecked_Deallocation;
with Audiolib.Internal.MSB_Bits;

package body Audiolib.Internal.AAC is

   use Ada.Numerics.Long_Elementary_Functions;
   use Interfaces;
   use type Byte;

   package Bits renames Audiolib.Internal.MSB_Bits;

   Pi : constant := Ada.Numerics.Pi;

   procedure Free is new Ada.Unchecked_Deallocation (Channel_States, States_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Stream_Pair, Pair_Access);

   --  The largest quantised magnitude a stream may code.
   Max_Quantised : constant := 8_191;

   --  Magnitude ** (4 / 3); four pulses can add 60 to the largest coded value.
   type Power_Table is array (0 .. Max_Quantised + 60) of Long_Float;

   function Make_Powers return Power_Table is
   begin
      return Result : Power_Table do
         Result (0) := 0.0;
         for K in 1 .. Result'Last loop
            Result (K) := Long_Float (K) ** (4.0 / 3.0);
         end loop;
      end return;
   end Make_Powers;

   Powers : constant Power_Table := Make_Powers;

   subtype Long_Window is Real_Array (0 .. 1_023);
   subtype Short_Window is Real_Array (0 .. 127);

   --  The rising half of a sine window.
   function Sine_Window (Length : Positive) return Real_Array is
     ([for K in 0 .. Length - 1 => Sin (Pi / Long_Float (2 * Length) * (Long_Float (K) + 0.5))]);

   --  The rising half of a Kaiser-Bessel derived window.
   function Kaiser_Bessel_Window (Length : Positive; Alpha : Long_Float) return Real_Array is

      --  The modified Bessel function of the first kind and order zero.
      function Bessel (X : Long_Float) return Long_Float is
         Sum, Term : Long_Float := 1.0;
      begin
         for K in 1 .. 100 loop
            Term := Term * (X / 2.0 / Long_Float (K)) ** 2;
            Sum := Sum + Term;
            exit when Term < 1.0E-18 * Sum;
         end loop;
         return Sum;
      end Bessel;

      Kernel : constant Real_Array (0 .. Length) :=
        [for K in 0 .. Length =>
           Bessel (Pi * Alpha * Sqrt (Long_Float'Max
                     (0.0, 1.0 - (2.0 * Long_Float (K) / Long_Float (Length) - 1.0) ** 2)))];
      Total  : Long_Float := 0.0;
      Sum    : Long_Float := 0.0;
   begin
      for Value of Kernel loop
         Total := Total + Value;
      end loop;
      return Result : Real_Array (0 .. Length - 1) do
         for K in Result'Range loop
            Sum := Sum + Kernel (K);
            Result (K) := Sqrt (Sum / Total);
         end loop;
      end return;
   end Kaiser_Bessel_Window;

   Long_Sine    : constant Long_Window := Sine_Window (1_024);
   Short_Sine   : constant Short_Window := Sine_Window (128);
   Long_Kaiser  : constant Long_Window := Kaiser_Bessel_Window (1_024, 4.0);
   Short_Kaiser : constant Short_Window := Kaiser_Bessel_Window (128, 6.0);

   function Image (Item : Problem) return String is
     (case Item is
         when No_Problem         => "no problem",
         when Truncated          => "the data ends early",
         when Reserved_Value     => "a reserved value is used",
         when Bad_Bands          => "more scale factor bands than the sampling rate has",
         when Bad_Section        => "a section uses a reserved codebook or leaves the coded bands",
         when Bad_Scale_Factor   => "a scale factor is out of range",
         when Bad_Spectrum       => "a spectral value is out of range",
         when Bad_Pulse          => "pulse data leaves the spectrum or is used with short windows",
         when Bad_Shaping        => "a temporal noise shaping filter is out of range",
         when Unexpected_Element => "a channel element is not part of the configuration",
         when Missing_Element    => "a channel element of the configuration is missing",
         when No_Channels        => "the configuration has no channels",
         when Other_Profile      => "only the Low Complexity profile is supported",
         when High_Efficiency    => "HE-AAC (spectral band replication) is not supported",
         when Short_Frames       => "960-sample frames are not supported",
         when Unsupported_Rate   => "sampling rates above 48 kHz are not supported",
         when Unsupported_Layout => "this channel configuration is not supported",
         when Prediction         => "prediction is not part of the Low Complexity profile",
         when Gain_Control       => "gain control is not part of the Low Complexity profile",
         when Coupling           => "coupling channel elements are not supported",
         when Layout_Change      => "the channel layout changes within the stream");

   -------------------
   -- Configuration --
   -------------------

   type Rate_List is array (0 .. 12) of Positive;
   Rates : constant Rate_List :=
     [96_000, 88_200, 64_000, 48_000, 44_100, 32_000, 24_000, 22_050, 16_000, 12_000, 11_025, 8_000, 7_350];

   --  The rate whose bands a sampling rate uses: the boundaries are the geometric means of neighbours.
   procedure Classify (Config : in out Configuration; Result : out Problem) is
      Rate : constant Natural := Config.Sample_Rate;
   begin
      Result := No_Problem;
      if Rate = 0 then
         Result := Reserved_Value;
      elsif Rate >= 55_426 then
         Result := Unsupported_Rate;
      else
         Config.Class :=
           (if Rate >= 46_009 then 0
            elsif Rate >= 37_566 then 1
            elsif Rate >= 27_713 then 2
            elsif Rate >= 23_004 then 3
            elsif Rate >= 18_783 then 4
            elsif Rate >= 13_856 then 5
            elsif Rate >= 11_502 then 6
            elsif Rate >= 9_391 then 7
            else 8);
      end if;
   end Classify;

   procedure Append (Config : in out Configuration; Kind : Element_Kind; Tag : Natural;
                     First, Second : Descriptions.Speaker_Position) is
   begin
      Config.Count := Config.Count + 1;
      Config.Elements (Config.Count) := (Kind => Kind, Tag => Tag, First => Config.Channels + 1);
      Config.Channels := Config.Channels + (if Kind = Pair then 2 else 1);
      if Kind = Pair then
         Config.Positions (Config.Channels - 1) := First;
         Config.Positions (Config.Channels) := Second;
      else
         Config.Positions (Config.Channels) := First;
      end if;
   end Append;

   --  Set the layout of channel configuration Number (1 .. 7).
   procedure Fixed_Layout (Config : in out Configuration; Number : Positive) is
      use Descriptions;
   begin
      if Number = 1 then
         Append (Config, Single, 0, Mono, Unassigned);
      elsif Number = 2 then
         Append (Config, Pair, 0, Front_Left, Front_Right);
      else
         Append (Config, Single, 0, Front_Center, Unassigned);
         if Number = 7 then
            Append (Config, Pair, 0, Front_Left_Of_Center, Front_Right_Of_Center);
         end if;
         Append (Config, Pair, 0, Front_Left, Front_Right);
         if Number = 4 then
            Append (Config, Single, 0, Back_Center, Unassigned);
         elsif Number >= 5 then
            Append (Config, Pair, 0, Back_Left, Back_Right);
         end if;
         if Number >= 6 then
            Append (Config, Low_Frequency, 0, Descriptions.Low_Frequency, Unassigned);
         end if;
      end if;
      Config.Layout_Known := True;
   end Fixed_Layout;

   function Get (Reader : in out Bits.Reader; Data : Byte_Array; Count : Natural) return Natural is
      Value : Unsigned_32;
   begin
      Bits.Read (Reader, Data, Count, Value);
      return Natural (Value);
   end Get;

   procedure Skip (Reader : in out Bits.Reader; Data : Byte_Array; Count : Natural) is
      Ignored : constant Natural := Get (Reader, Data, Count);
   begin
      null;
   end Skip;

   function Flag (Reader : in out Bits.Reader; Data : Byte_Array) return Boolean is (Get (Reader, Data, 1) = 1);

   --  Read a program configuration element after its identifier; it sets the layout of Config.
   procedure Read_Program (Reader : in out Bits.Reader; Data : Byte_Array; Config : in out Configuration;
                           Result : out Problem) is
      type Area is (Front, Side, Back);
      type Coded is record
         Is_Pair : Boolean := False;
         Tag     : Natural range 0 .. 15 := 0;
      end record;
      type Coded_List is array (Area, 1 .. 15) of Coded;
      List                  : Coded_List;
      Counts                : array (Area) of Natural range 0 .. 15;
      Low, Associated, Side_Coupling : Natural;
      use Descriptions;

      --  Append the elements of one area. Pairs of the front are coded from the centre outwards.
      procedure Place (Where : Area) is
         Pairs, Seen : Natural := 0;
      begin
         for K in 1 .. Counts (Where) loop
            Pairs := Pairs + Boolean'Pos (List (Where, K).Is_Pair);
         end loop;
         for K in 1 .. Counts (Where) loop
            if List (Where, K).Is_Pair then
               Seen := Seen + 1;
               declare
                  Outermost : constant Boolean := Seen = Pairs;
                  Next      : constant Boolean := Seen = Pairs - 1;
               begin
                  Append (Config, Pair, List (Where, K).Tag,
                          (case Where is
                              when Front => (if Outermost then Front_Left elsif Next then Front_Left_Of_Center
                                             else Unassigned),
                              when Side  => (if Seen = 1 then Side_Left else Unassigned),
                              when Back  => (if Seen = 1 then Back_Left else Unassigned)),
                          (case Where is
                              when Front => (if Outermost then Front_Right elsif Next then Front_Right_Of_Center
                                             else Unassigned),
                              when Side  => (if Seen = 1 then Side_Right else Unassigned),
                              when Back  => (if Seen = 1 then Back_Right else Unassigned)));
               end;
            else
               --  A single element is the centre of its area, unless there are several.
               Append (Config, Single, List (Where, K).Tag,
                       (if Counts (Where) - Pairs > 1 then Unassigned
                        elsif Where = Front then Front_Center
                        elsif Where = Back then Back_Center
                        else Unassigned),
                       Unassigned);
            end if;
         end loop;
      end Place;
   begin
      Config.Count := 0;
      Config.Channels := 0;
      Config.Positions := [others => Unassigned];
      --  The element's own tag, object type and rate index.
      Skip (Reader, Data, 10);
      for Where in Area loop
         Counts (Where) := Get (Reader, Data, 4);
      end loop;
      Low := Get (Reader, Data, 2);
      Associated := Get (Reader, Data, 3);
      Side_Coupling := Get (Reader, Data, 4);
      if Flag (Reader, Data) then
         Skip (Reader, Data, 4);
      end if;
      if Flag (Reader, Data) then
         Skip (Reader, Data, 4);
      end if;
      if Flag (Reader, Data) then
         Skip (Reader, Data, 3);
      end if;
      for Where in Area loop
         for K in 1 .. Counts (Where) loop
            List (Where, K).Is_Pair := Flag (Reader, Data);
            List (Where, K).Tag := Get (Reader, Data, 4);
         end loop;
         Place (Where);
      end loop;
      for K in 1 .. Low loop
         Append (Config, Low_Frequency, Get (Reader, Data, 4),
                 (if K = 1 then Descriptions.Low_Frequency else Unassigned), Unassigned);
      end loop;
      for K in 1 .. Associated loop
         Skip (Reader, Data, 4);
      end loop;
      for K in 1 .. Side_Coupling loop
         Skip (Reader, Data, 5);
      end loop;
      Bits.Align (Reader);
      for K in 1 .. Get (Reader, Data, 8) loop
         Skip (Reader, Data, 8);
      end loop;
      if Config.Channels = 1 then
         Config.Positions (1) := Mono;
      end if;
      Config.By_Tag := True;
      Config.Layout_Known := Config.Channels > 0;
      Result := (if Bits.Overrun (Reader) then Truncated
                 elsif Config.Channels = 0 then No_Channels
                 elsif Side_Coupling > 0 then Coupling
                 else No_Problem);
   end Read_Program;

   procedure Parse_Configuration (Data : Byte_Array; Config : out Configuration; Result : out Problem) is
      Reader : Bits.Reader;
      Kind   : Natural;
      Number : Natural;

      procedure Read_Object_Type (Value : out Natural) is
      begin
         Value := Get (Reader, Data, 5);
         if Value = 31 then
            Value := 32 + Get (Reader, Data, 6);
         end if;
      end Read_Object_Type;

      procedure Read_Rate (Value : out Natural) is
      begin
         Value := Get (Reader, Data, 4);
         Value := (if Value = 15 then Get (Reader, Data, 24)
                   elsif Value in Rates'Range then Rates (Value)
                   else 0);
      end Read_Rate;
   begin
      Config := (others => <>);
      if Data'Length < 2 then
         Result := Truncated;
         return;
      end if;
      Bits.Start (Reader, Data, Data'First);
      Read_Object_Type (Kind);
      Read_Rate (Config.Sample_Rate);
      Number := Get (Reader, Data, 4);
      if Kind in 5 | 29 then
         Result := High_Efficiency;
         return;
      elsif Kind /= 2 then
         Result := (if Kind = 0 then Reserved_Value else Other_Profile);
         return;
      end if;
      Classify (Config, Result);
      if Result /= No_Problem then
         return;
      end if;
      if Flag (Reader, Data) then
         Result := Short_Frames;
         return;
      end if;
      if Flag (Reader, Data) then
         --  The delay of a core coder.
         Skip (Reader, Data, 14);
      end if;
      if Flag (Reader, Data) and then Bits.Overrun (Reader) then
         Result := Truncated;
         return;
      end if;
      if Number = 0 then
         Read_Program (Reader, Data, Config, Result);
         if Result /= No_Problem then
            return;
         end if;
      elsif Number <= 7 then
         Fixed_Layout (Config, Number);
      else
         Result := Unsupported_Layout;
         return;
      end if;
      if Bits.Overrun (Reader) then
         Result := Truncated;
         return;
      end if;
      --  An optional extension announces band replication compatibly: the AAC-LC part stands on its own.
      if Get (Reader, Data, 11) = 16#2B7# then
         Read_Object_Type (Kind);
         Config.Band_Replication := Kind in 5 | 22 and then Flag (Reader, Data) and then not Bits.Overrun (Reader);
      end if;
   end Parse_Configuration;

   procedure Make_Configuration
     (Sample_Rate : Natural; Channel_Configuration : Natural; Config : out Configuration; Result : out Problem) is
   begin
      Config := (Sample_Rate => Sample_Rate, others => <>);
      Classify (Config, Result);
      if Result /= No_Problem then
         return;
      elsif Channel_Configuration in 1 .. 7 then
         Fixed_Layout (Config, Channel_Configuration);
      elsif Channel_Configuration > 7 then
         Result := Unsupported_Layout;
      end if;
   end Make_Configuration;

   procedure Adopt_Layout
     (Data : Byte_Array; From : Byte_Offset; Config : in out Configuration; Result : out Problem)
   is
      Reader : Bits.Reader;
   begin
      Bits.Start (Reader, Data, From);
      if Get (Reader, Data, 3) /= 5 then
         Result := No_Channels;
      else
         Read_Program (Reader, Data, Config, Result);
      end if;
   end Adopt_Layout;

   procedure Parse_ADTS
     (Data : Byte_Array; From : Byte_Offset; Header : out ADTS_Header; Valid : out Boolean)
   is
      function Octet (K : Byte_Offset) return Natural is (Natural (Data (From + K)));
   begin
      Header := (others => <>);
      Valid := False;
      if From < Data'First or else Data'Last - From < ADTS_Header_Bytes - 1
        or else Octet (0) /= 16#FF# or else (Data (From + 1) and 16#F6#) /= 16#F0#
      then
         return;
      end if;
      Header.Protected_Frame := (Data (From + 1) and 1) = 0;
      Header.Profile := Octet (2) / 64;
      Header.Rate_Index := Octet (2) / 4 mod 16;
      Header.Channel_Configuration := Natural (Data (From + 2) and 1) * 4 + Octet (3) / 64;
      Header.Frame_Bytes := Octet (3) mod 4 * 2_048 + Octet (4) * 8 + Octet (5) / 32;
      Header.Blocks := Octet (6) mod 4 + 1;
      Header.Header_Bytes :=
        (if Header.Protected_Frame then ADTS_Header_Bytes + 2 * Header.Blocks else ADTS_Header_Bytes);
      Valid := Header.Rate_Index in Rates'Range and then Header.Frame_Bytes > Header.Header_Bytes;
   end Parse_ADTS;

   procedure Configuration_Of (Header : ADTS_Header; Config : out Configuration; Result : out Problem) is
   begin
      Make_Configuration
        ((if Header.Rate_Index in Rates'Range then Rates (Header.Rate_Index) else 0),
         Header.Channel_Configuration, Config, Result);
      if Header.Profile /= 1 then
         Result := Other_Profile;
      end if;
   end Configuration_Of;

   -----------
   -- State --
   -----------

   function Memory (Channels : Positive) return Byte_Count is
     (Byte_Count (Channels) * Byte_Count (Channel_State'Object_Size / 8)
      + Byte_Count (Stream_Pair'Object_Size / 8) + 40 * 1_024);

   procedure Initialize_For (Item : in out Decoder; Config : Configuration) is
   begin
      Free (Item.States);
      Free (Item.Work);
      Item.Config := Config;
      Item.Extended := False;
      Item.States := new Channel_States (1 .. Config.Channels);
      Item.Work := new Stream_Pair;
      MDCT.Prepare (Item.Long_Plan, 2_048);
      MDCT.Prepare (Item.Short_Plan, 256);
   end Initialize_For;

   procedure Reset (Item : in out Decoder) is
   begin
      if Item.States /= null then
         for State of Item.States.all loop
            State := (others => <>);
         end loop;
      end if;
   end Reset;

   overriding procedure Finalize (Item : in out Decoder) is
   begin
      Free (Item.States);
      Free (Item.Work);
   end Finalize;

   ---------------------------
   -- Channel stream syntax --
   ---------------------------

   Zero_Book        : constant := 0;
   Escape_Book      : constant := 11;
   Reserved_Book    : constant := 12;
   Noise_Book       : constant := 13;
   Out_Of_Phase     : constant := 14;
   In_Phase         : constant := 15;

   subtype Coded_Book is Book_Number range 1 .. 11;
   subtype Intensity_Book is Book_Number range Out_Of_Phase .. In_Phase;

   --  Decode one codeword.
   procedure Get_Symbol (Reader : in out Bits.Reader; Data : Byte_Array; Code : Prefix_Code; Symbol : out Natural)
   is
      Value : Natural := 0;   --  the bits so far
      First : Natural := 0;   --  the first codeword of this length
      Index : Natural := 0;   --  its place in Code.Symbols
      Bit   : Unsigned_32;
   begin
      for Count of Code.Counts loop
         Bits.Read (Reader, Data, 1, Bit);
         Value := 2 * Value + Natural (Bit);
         if Value - First < Count then
            Symbol := Code.Symbols (Index + Value - First);
            return;
         end if;
         Index := Index + Count;
         First := 2 * (First + Count);
      end loop;
      --  Not reached: every code is complete.
      Symbol := 0;
   end Get_Symbol;

   function First_Line (Class : Rate_Class; Window : Window_Info; Band : Natural) return Line_Offset is
     (if Window.Sequence = Eight_Short then Short_Bands (Class, Band) else Long_Bands (Class, Band));

   procedure Read_Window (Reader : in out Bits.Reader; Data : Byte_Array; Class : Rate_Class;
                          Window : out Window_Info; Result : out Problem) is
      Grouping : Natural;
      Bands    : Natural;
   begin
      Window := (others => <>);
      Result := No_Problem;
      if Flag (Reader, Data) then
         Result := Reserved_Value;
         return;
      end if;
      Window.Sequence := Window_Sequence'Val (Get (Reader, Data, 2));
      Window.Shape := Window_Shape'Val (Get (Reader, Data, 1));
      if Window.Sequence = Eight_Short then
         Window.Total := Short_Count (Class);
         Bands := Get (Reader, Data, 4);
         Grouping := Get (Reader, Data, 7);
         for K in reverse 0 .. 6 loop
            if Grouping / 2 ** K mod 2 = 1 then
               Window.Lengths (Window.Groups - 1) := Window.Lengths (Window.Groups - 1) + 1;
            else
               Window.Groups := Window.Groups + 1;
               Window.Lengths (Window.Groups - 1) := 1;
            end if;
         end loop;
      else
         Window.Total := Long_Count (Class);
         Bands := Get (Reader, Data, 6);
         if Flag (Reader, Data) then
            Result := Prediction;
            return;
         end if;
      end if;
      if Bands > Window.Total then
         Result := Bad_Bands;
      else
         Window.Bands := Bands;
      end if;
   end Read_Window;

   procedure Read_Sections (Reader : in out Bits.Reader; Data : Byte_Array; Stream : in out Channel_Stream;
                            Result : out Problem) is
      Width  : constant Positive := (if Stream.Window.Sequence = Eight_Short then 3 else 5);
      Escape : constant Positive := 2 ** Width - 1;
      Band, Book, Length, Part : Natural;
   begin
      Result := No_Problem;
      Stream.Books := [others => [others => Zero_Book]];
      for Group in 0 .. Stream.Window.Groups - 1 loop
         Band := 0;
         while Band < Stream.Window.Bands loop
            Book := Get (Reader, Data, 4);
            Length := 0;
            loop
               Part := Get (Reader, Data, Width);
               Length := Length + Part;
               exit when Part /= Escape or else Length > Stream.Window.Bands;
            end loop;
            if Bits.Overrun (Reader) then
               Result := Truncated;
               return;
            elsif Book = Reserved_Book or else Length > Stream.Window.Bands - Band then
               Result := Bad_Section;
               return;
            end if;
            for K in Band .. Band + Length - 1 loop
               Stream.Books (Group, K) := Book;
            end loop;
            Band := Band + Length;
         end loop;
      end loop;
   end Read_Sections;

   --  Scale factors, intensity positions and noise energies: three running values, coded as differences.
   procedure Read_Scales (Reader : in out Bits.Reader; Data : Byte_Array; Global_Gain : Natural;
                          Stream : in out Channel_Stream; Result : out Problem) is
      Factor      : Integer := Global_Gain;
      Position    : Integer := 0;
      Energy      : Integer := Global_Gain - 90;
      First_Noise : Boolean := True;
      Symbol      : Natural;
   begin
      Result := No_Problem;
      for Group in 0 .. Stream.Window.Groups - 1 loop
         for Band in 0 .. Stream.Window.Bands - 1 loop
            case Stream.Books (Group, Band) is
               when Zero_Book | Reserved_Book =>
                  Stream.Scales (Group, Band) := 0;
               when Noise_Book =>
                  if First_Noise then
                     First_Noise := False;
                     Energy := Energy + Get (Reader, Data, 9) - 256;
                  else
                     Get_Symbol (Reader, Data, Scale_Code, Symbol);
                     Energy := Energy + Symbol - 60;
                  end if;
                  Stream.Scales (Group, Band) := Energy;
               when Intensity_Book =>
                  Get_Symbol (Reader, Data, Scale_Code, Symbol);
                  Position := Position + Symbol - 60;
                  Stream.Scales (Group, Band) := Position;
               when Coded_Book =>
                  Get_Symbol (Reader, Data, Scale_Code, Symbol);
                  Factor := Factor + Symbol - 60;
                  Stream.Scales (Group, Band) := Factor;
            end case;
            if Factor not in 0 .. 255 or else abs Position > 255 or else abs Energy > 512 then
               Result := Bad_Scale_Factor;
               return;
            end if;
         end loop;
      end loop;
   end Read_Scales;

   Max_Pulses : constant := 4;
   type Pulse is record
      Offset, Amplitude : Natural := 0;
   end record;
   type Pulse_List is array (1 .. Max_Pulses) of Pulse;
   type Pulse_Data is record
      Count  : Natural range 0 .. Max_Pulses := 0;
      Band   : Natural := 0;
      Pulses : Pulse_List;
   end record;

   procedure Read_Pulses (Reader : in out Bits.Reader; Data : Byte_Array; Window : Window_Info;
                          Pulses : out Pulse_Data; Result : out Problem) is
   begin
      Pulses := (others => <>);
      Result := No_Problem;
      if not Flag (Reader, Data) then
         return;
      end if;
      Pulses.Count := Get (Reader, Data, 2) + 1;
      Pulses.Band := Get (Reader, Data, 6);
      for K in 1 .. Pulses.Count loop
         Pulses.Pulses (K).Offset := Get (Reader, Data, 5);
         Pulses.Pulses (K).Amplitude := Get (Reader, Data, 4);
      end loop;
      if Window.Sequence = Eight_Short or else Pulses.Band >= Window.Total then
         Result := Bad_Pulse;
      end if;
   end Read_Pulses;

   procedure Add_Pulses (Pulses : Pulse_Data; Class : Rate_Class; Stream : in out Channel_Stream;
                         Result : out Problem) is
      Place : Natural;
   begin
      Result := No_Problem;
      if Pulses.Count = 0 then
         return;
      end if;
      Place := Long_Bands (Class, Pulses.Band);
      for Item of Pulses.Pulses (1 .. Pulses.Count) loop
         Place := Place + Item.Offset;
         if Place not in Line then
            Result := Bad_Pulse;
            return;
         end if;
         Stream.Quantised (Place) :=
           Stream.Quantised (Place) + (if Stream.Quantised (Place) > 0 then Item.Amplitude else -Item.Amplitude);
      end loop;
   end Add_Pulses;

   procedure Read_Shaping (Reader : in out Bits.Reader; Data : Byte_Array; Stream : in out Channel_Stream;
                           Result : out Problem) is
      Short   : constant Boolean := Stream.Window.Sequence = Eight_Short;
      Fine    : Boolean;
      Bottom, Length, Order, Width, Coded : Natural;
      Index   : Integer;
      Compact : Boolean;
      Half    : Long_Float;
   begin
      Result := No_Problem;
      Stream.Shapings := [others => 0];
      if not Flag (Reader, Data) then
         return;
      end if;
      for Window in 0 .. (if Short then 7 else 0) loop
         Stream.Shapings (Window) := Get (Reader, Data, (if Short then 1 else 2));
         if Stream.Shapings (Window) > 0 then
            Fine := Flag (Reader, Data);
            Bottom := Stream.Window.Total;
            for K in 1 .. Stream.Shapings (Window) loop
               Length := Get (Reader, Data, (if Short then 4 else 6));
               Order := Get (Reader, Data, (if Short then 3 else 5));
               if Length > Bottom or else Order > Max_Shaping_Order then
                  Result := Bad_Shaping;
                  return;
               end if;
               declare
                  Filter : Shaping_Filter renames Stream.Filters (Window, K);
               begin
                  Filter := (First => Bottom - Length, Last => Bottom, Order => Order, others => <>);
                  Bottom := Bottom - Length;
                  if Order > 0 then
                     Filter.Downward := Flag (Reader, Data);
                     Compact := Flag (Reader, Data);
                     --  Compact coefficients leave out the most significant of their three or four bits.
                     Width := (if Fine then 4 else 3) - Boolean'Pos (Compact);
                     Half := (if Fine then 8.0 else 4.0);
                     for C in 1 .. Order loop
                        Coded := Get (Reader, Data, Width);
                        Index := (if Coded >= 2 ** (Width - 1) then Coded - 2 ** Width else Coded);
                        Filter.Factors (C) :=
                          Sin (Long_Float (Index) * (Pi / 2.0) / (if Index >= 0 then Half - 0.5 else Half + 0.5));
                     end loop;
                  end if;
               end;
            end loop;
         end if;
      end loop;
   end Read_Shaping;

   --  Read the lines of one band of one window, starting at line Start of the spectrum.
   procedure Read_Lines (Reader : in out Bits.Reader; Data : Byte_Array; Code : Prefix_Code; Book : Coded_Book;
                         Start, Count : Natural; Lines : in out Quantised_Lines; Result : out Problem) is
      Digits_In : constant Positive := (if Book <= 4 then 4 else 2);
      Place     : Natural := Start;
      Symbol    : Natural;
      Values    : array (1 .. 4) of Integer := [others => 0];

      --  The value after an escape of 16: a run of ones gives the number of further bits.
      procedure Read_Escape (Value : out Natural) is
         Width : Natural := 4;
      begin
         while Flag (Reader, Data) loop
            Width := Width + 1;
            if Width > 12 then
               Result := Bad_Spectrum;
               Value := 0;
               return;
            end if;
         end loop;
         Value := 2 ** Width + Get (Reader, Data, Width);
      end Read_Escape;
   begin
      Result := No_Problem;
      while Place < Start + Count loop
         Get_Symbol (Reader, Data, Code, Symbol);
         for K in reverse 1 .. Digits_In loop
            Values (K) := Symbol mod Radix (Book) - Bias (Book);
            Symbol := Symbol / Radix (Book);
         end loop;
         if Bias (Book) = 0 then
            --  Unsigned codes: the signs of the nonzero values follow, then the escapes.
            declare
               Negative : array (1 .. 4) of Boolean := [others => False];
            begin
               for K in 1 .. Digits_In loop
                  Negative (K) := Values (K) /= 0 and then Flag (Reader, Data);
               end loop;
               for K in 1 .. Digits_In loop
                  if Book = Escape_Book and then Values (K) = 16 then
                     Read_Escape (Values (K));
                     if Result /= No_Problem then
                        return;
                     end if;
                  end if;
                  if Negative (K) then
                     Values (K) := -Values (K);
                  end if;
               end loop;
            end;
         end if;
         for K in 1 .. Digits_In loop
            Lines (Place) := Values (K);
            Place := Place + 1;
         end loop;
      end loop;
   end Read_Lines;

   --  Read the quantised spectrum. Lines of window W start at 128 * W.
   procedure Read_Spectrum (Reader : in out Bits.Reader; Data : Byte_Array; Class : Rate_Class;
                            Stream : in out Channel_Stream; Result : out Problem) is
      Window : Natural := 0;

      procedure Read_Band (Code : Prefix_Code; Book : Coded_Book; Start, Count : Natural) is
      begin
         Read_Lines (Reader, Data, Code, Book, Start, Count, Stream.Quantised, Result);
      end Read_Band;
   begin
      Result := No_Problem;
      Stream.Quantised := [others => 0];
      for Group in 0 .. Stream.Window.Groups - 1 loop
         for Band in 0 .. Stream.Window.Bands - 1 loop
            if Stream.Books (Group, Band) in Coded_Book then
               declare
                  First : constant Natural := First_Line (Class, Stream.Window, Band);
                  Count : constant Natural := First_Line (Class, Stream.Window, Band + 1) - First;
                  Book  : constant Coded_Book := Stream.Books (Group, Band);
               begin
                  for W in Window .. Window + Stream.Window.Lengths (Group) - 1 loop
                     case Book is
                        when 1  => Read_Band (Code_1, Book, 128 * W + First, Count);
                        when 2  => Read_Band (Code_2, Book, 128 * W + First, Count);
                        when 3  => Read_Band (Code_3, Book, 128 * W + First, Count);
                        when 4  => Read_Band (Code_4, Book, 128 * W + First, Count);
                        when 5  => Read_Band (Code_5, Book, 128 * W + First, Count);
                        when 6  => Read_Band (Code_6, Book, 128 * W + First, Count);
                        when 7  => Read_Band (Code_7, Book, 128 * W + First, Count);
                        when 8  => Read_Band (Code_8, Book, 128 * W + First, Count);
                        when 9  => Read_Band (Code_9, Book, 128 * W + First, Count);
                        when 10 => Read_Band (Code_10, Book, 128 * W + First, Count);
                        when 11 => Read_Band (Code_11, Book, 128 * W + First, Count);
                     end case;
                     if Result = No_Problem and then Bits.Overrun (Reader) then
                        Result := Truncated;
                     end if;
                     if Result /= No_Problem then
                        return;
                     end if;
                  end loop;
               end;
            end if;
         end loop;
         Window := Window + Stream.Window.Lengths (Group);
      end loop;
   end Read_Spectrum;

   --  Scale the quantised lines into Stream.Lines, so that a full-scale output is 1.0.
   procedure Rescale (Class : Rate_Class; Stream : in out Channel_Stream) is
      Window : Natural := 0;
      Factor : Long_Float;
      Value  : Integer;
   begin
      Stream.Lines := [others => 0.0];
      for Group in 0 .. Stream.Window.Groups - 1 loop
         for Band in 0 .. Stream.Window.Total - 1 loop
            --  Pulses may put lines into bands without a codebook; their scale factor is then 0.
            Factor := 2.0 ** (0.25 * Long_Float ((if Stream.Books (Group, Band) in Coded_Book
                                                  then Stream.Scales (Group, Band) else 0) - 100)) / 32_768.0;
            for W in Window .. Window + Stream.Window.Lengths (Group) - 1 loop
               for K in 128 * W + First_Line (Class, Stream.Window, Band)
                        .. 128 * W + First_Line (Class, Stream.Window, Band + 1) - 1
               loop
                  Value := Stream.Quantised (K);
                  if Value /= 0 then
                     Stream.Lines (K) := (if Value > 0 then Factor else -Factor) * Powers (abs Value);
                  end if;
               end loop;
            end loop;
         end loop;
         Window := Window + Stream.Window.Lengths (Group);
      end loop;
   end Rescale;

   --  Read an individual channel stream. With Shared_Window, Stream.Window is already set.
   procedure Read_Stream (Reader : in out Bits.Reader; Data : Byte_Array; Class : Rate_Class;
                          Shared_Window : Boolean; Stream : in out Channel_Stream; Result : out Problem) is
      Gain   : constant Natural := Get (Reader, Data, 8);
      Pulses : Pulse_Data;
   begin
      Result := No_Problem;
      if not Shared_Window then
         Read_Window (Reader, Data, Class, Stream.Window, Result);
      end if;
      if Result = No_Problem then
         Read_Sections (Reader, Data, Stream, Result);
      end if;
      if Result = No_Problem then
         Read_Scales (Reader, Data, Gain, Stream, Result);
      end if;
      if Result = No_Problem then
         Read_Pulses (Reader, Data, Stream.Window, Pulses, Result);
      end if;
      if Result = No_Problem then
         Read_Shaping (Reader, Data, Stream, Result);
      end if;
      if Result = No_Problem and then Flag (Reader, Data) then
         Result := Gain_Control;
      end if;
      if Result = No_Problem then
         Read_Spectrum (Reader, Data, Class, Stream, Result);
      end if;
      if Bits.Overrun (Reader) then
         Result := Truncated;
      end if;
      if Result = No_Problem then
         Add_Pulses (Pulses, Class, Stream, Result);
      end if;
      if Result = No_Problem then
         Rescale (Class, Stream);
      end if;
   end Read_Stream;

   --------------------
   -- Spectral tools --
   --------------------

   --  Fill the noise bands of Stream: random lines whose energy is the coded one. The standard leaves the random
   --  numbers to the decoder.
   procedure Fill_Noise (Seed : in out Unsigned_32; Class : Rate_Class; Stream : in out Channel_Stream) is
      Window : Natural := 0;
      Sum    : Long_Float;
      Scale  : Long_Float;
      Value  : Long_Float;
   begin
      for Group in 0 .. Stream.Window.Groups - 1 loop
         for Band in 0 .. Stream.Window.Bands - 1 loop
            if Stream.Books (Group, Band) = Noise_Book then
               for W in Window .. Window + Stream.Window.Lengths (Group) - 1 loop
                  declare
                     First : constant Natural := 128 * W + First_Line (Class, Stream.Window, Band);
                     Last  : constant Natural := 128 * W + First_Line (Class, Stream.Window, Band + 1) - 1;
                  begin
                     Sum := 0.0;
                     for K in First .. Last loop
                        Seed := Seed * 1_664_525 + 1_013_904_223;
                        --  Centred on zero and never zero.
                        Value := Long_Float (Seed / 2 ** 8) + 0.5 - 2.0 ** 23;
                        Stream.Lines (K) := Value;
                        Sum := Sum + Value * Value;
                     end loop;
                     Scale := 2.0 ** (0.25 * Long_Float (Stream.Scales (Group, Band))) / Sqrt (Sum) / 32_768.0;
                     for K in First .. Last loop
                        Stream.Lines (K) := Stream.Lines (K) * Scale;
                     end loop;
                  end;
               end loop;
            end if;
         end loop;
         Window := Window + Stream.Window.Lengths (Group);
      end loop;
   end Fill_Noise;

   type Stereo_Mask is array (Window_Index, Band_Index) of Boolean;

   --  Undo mid/side and intensity coding of a pair whose noise bands are filled.
   procedure Apply_Stereo (Class : Rate_Class; Mask : Stereo_Mask; Work : in out Stream_Pair) is
      Shared : Window_Info renames Work (2).Window;
      Window : Natural := 0;
      Factor : Long_Float;
      Mid, Side : Long_Float;
   begin
      for Group in 0 .. Shared.Groups - 1 loop
         for Band in 0 .. Shared.Bands - 1 loop
            declare
               Left  : constant Book_Number := Work (1).Books (Group, Band);
               Right : constant Book_Number := Work (2).Books (Group, Band);
               First : constant Natural := First_Line (Class, Shared, Band);
               Last  : constant Natural := First_Line (Class, Shared, Band + 1) - 1;
            begin
               for W in Window .. Window + Shared.Lengths (Group) - 1 loop
                  if Right in Intensity_Book then
                     Factor := 0.5 ** (0.25 * Long_Float (Work (2).Scales (Group, Band)));
                     if (Right = Out_Of_Phase) /= Mask (Group, Band) then
                        Factor := -Factor;
                     end if;
                     for K in 128 * W + First .. 128 * W + Last loop
                        Work (2).Lines (K) := Work (1).Lines (K) * Factor;
                     end loop;
                  elsif Mask (Group, Band) and then Left = Noise_Book and then Right = Noise_Book then
                     --  Correlated noise: both channels use the same random lines.
                     Factor := 2.0 ** (0.25 * Long_Float (Work (2).Scales (Group, Band)
                                                          - Work (1).Scales (Group, Band)));
                     for K in 128 * W + First .. 128 * W + Last loop
                        Work (2).Lines (K) := Work (1).Lines (K) * Factor;
                     end loop;
                  elsif Mask (Group, Band) and then Left /= Noise_Book and then Right /= Noise_Book then
                     for K in 128 * W + First .. 128 * W + Last loop
                        Mid := Work (1).Lines (K);
                        Side := Work (2).Lines (K);
                        Work (1).Lines (K) := Mid + Side;
                        Work (2).Lines (K) := Mid - Side;
                     end loop;
                  end if;
               end loop;
            end;
         end loop;
         Window := Window + Shared.Lengths (Group);
      end loop;
   end Apply_Stereo;

   --  Temporal noise shaping: an all-pole filter along the lines of each window.
   procedure Shape_Noise (Class : Rate_Class; Stream : in out Channel_Stream) is
      Limit : constant Natural :=
        Natural'Min (Stream.Window.Bands,
                     (if Stream.Window.Sequence = Eight_Short then TNS_Short_Limit (Class)
                      else TNS_Long_Limit (Class)));
      Direct  : Reflection;
      Mirror  : Reflection;
      Sum     : Long_Float;
   begin
      for Window in Window_Index loop
         for F in 1 .. Stream.Shapings (Window) loop
            declare
               Filter : Shaping_Filter renames Stream.Filters (Window, F);
               First  : constant Natural :=
                 128 * Window + First_Line (Class, Stream.Window, Natural'Min (Filter.First, Limit));
               After  : constant Natural :=
                 128 * Window + First_Line (Class, Stream.Window, Natural'Min (Filter.Last, Limit));
               Place  : Natural;
            begin
               if Filter.Order > 0 and then After > First then
                  --  The direct form of the lattice given by the reflection coefficients.
                  Direct := [others => 0.0];
                  for M in 1 .. Filter.Order loop
                     Mirror := Direct;
                     for K in 1 .. M - 1 loop
                        Direct (K) := Mirror (K) + Filter.Factors (M) * Mirror (M - K);
                     end loop;
                     Direct (M) := Filter.Factors (M);
                  end loop;
                  for N in 0 .. After - First - 1 loop
                     Place := (if Filter.Downward then After - 1 - N else First + N);
                     Sum := Stream.Lines (Place);
                     for K in 1 .. Natural'Min (Filter.Order, N) loop
                        Sum := Sum - Direct (K)
                                     * Stream.Lines (if Filter.Downward then Place + K else Place - K);
                     end loop;
                     Stream.Lines (Place) := Sum;
                  end loop;
               end if;
            end;
         end loop;
      end loop;
   end Shape_Noise;

   ----------------
   -- Filterbank --
   ----------------

   function Long_Slope (Shape : Window_Shape; K : Natural) return Long_Float is
     (if Shape = Sine then Long_Sine (K) else Long_Kaiser (K)) with Inline;

   function Short_Slope (Shape : Window_Shape; K : Natural) return Long_Float is
     (if Shape = Sine then Short_Sine (K) else Short_Kaiser (K)) with Inline;

   --  Turn the spectrum of a channel into samples and overlap them with the previous block.
   procedure Synthesise (Long_Plan, Short_Plan : MDCT.Plan; State : in out Channel_State) is
      Time  : Real_Array (0 .. 2_047) := [others => 0.0];
      Block : Real_Array (0 .. 255);
      --  The first line after the flat part of a long window that meets a short one.
      Flat  : constant := 448;
   begin
      if State.Sequence = Eight_Short then
         for W in 0 .. 7 loop
            MDCT.Inverse (Short_Plan, State.Lines (128 * W .. 128 * W + 127), Block);
            for K in 0 .. 127 loop
               Time (Flat + 128 * W + K) := Time (Flat + 128 * W + K)
                 + Block (K) * Short_Slope ((if W = 0 then State.Previous else State.Shape), K) / 128.0;
               Time (Flat + 128 * W + 128 + K) := Time (Flat + 128 * W + 128 + K)
                 + Block (128 + K) * Short_Slope (State.Shape, 127 - K) / 128.0;
            end loop;
         end loop;
      else
         MDCT.Inverse (Long_Plan, State.Lines, Time);
         for K in 0 .. 1_023 loop
            Time (K) := Time (K) / 1_024.0
              * (if State.Sequence /= Long_Stop then Long_Slope (State.Previous, K)
                 elsif K < Flat then 0.0
                 elsif K < Flat + 128 then Short_Slope (State.Previous, K - Flat)
                 else 1.0);
            Time (2_047 - K) := Time (2_047 - K) / 1_024.0
              * (if State.Sequence /= Long_Start then Long_Slope (State.Shape, K)
                 elsif K < Flat then 0.0
                 elsif K < Flat + 128 then Short_Slope (State.Shape, K - Flat)
                 else 1.0);
         end loop;
      end if;
      for K in Line loop
         State.Output (K) := State.Overlap (K) + Time (K);
         State.Overlap (K) := Time (Frame_Length + K);
      end loop;
      State.Previous := State.Shape;
   end Synthesise;

   ---------------------
   -- Raw data blocks --
   ---------------------

   procedure Decode_Block
     (Item   : in out Decoder;
      Data   : Byte_Array;
      From   : Byte_Offset;
      Next   : out Byte_Offset;
      Result : out Problem)
   is
      Class  : constant Rate_Class := Item.Config.Class;
      Reader : Bits.Reader;
      Seen   : array (1 .. Max_Elements) of Boolean := [others => False];

      --  The configured element an element of the stream is, or 0: by tag, or the next of its kind.
      function Find (Kind : Element_Kind; Tag : Natural) return Natural is
      begin
         for K in 1 .. Item.Config.Count loop
            if Item.Config.Elements (K).Kind = Kind and then not Seen (K)
              and then (not Item.Config.By_Tag or else Item.Config.Elements (K).Tag = Tag)
            then
               return K;
            end if;
         end loop;
         return 0;
      end Find;

      --  Finish channel stream Index of the element and hand it to output channel Channel.
      procedure Store (Index : Positive; Channel : Positive) is
         Stream : Channel_Stream renames Item.Work (Index);
         State  : Channel_State renames Item.States (Channel);
      begin
         Shape_Noise (Class, Stream);
         State.Lines := Stream.Lines;
         State.Sequence := Stream.Window.Sequence;
         State.Shape := Stream.Window.Shape;
      end Store;

      procedure Read_Channel_Element (Kind : Element_Kind) is
         Index  : constant Natural := Find (Kind, Get (Reader, Data, 4));
         Shared : Boolean := False;
         Mode   : Natural;
         Mask   : Stereo_Mask := [others => [others => False]];
      begin
         if Index = 0 then
            Result := Unexpected_Element;
            return;
         end if;
         Seen (Index) := True;
         if Kind = Pair then
            Shared := Flag (Reader, Data);
            if Shared then
               Read_Window (Reader, Data, Class, Item.Work (1).Window, Result);
               if Result /= No_Problem then
                  return;
               end if;
               Item.Work (2).Window := Item.Work (1).Window;
               Mode := Get (Reader, Data, 2);
               if Mode = 3 then
                  Result := Reserved_Value;
                  return;
               end if;
               for Group in 0 .. Item.Work (1).Window.Groups - 1 loop
                  for Band in 0 .. Item.Work (1).Window.Bands - 1 loop
                     Mask (Group, Band) := Mode = 2 or else (Mode = 1 and then Flag (Reader, Data));
                  end loop;
               end loop;
            end if;
         end if;
         for K in 1 .. (if Kind = Pair then 2 else 1) loop
            Read_Stream (Reader, Data, Class, Shared, Item.Work (K), Result);
            if Result /= No_Problem then
               return;
            end if;
            Fill_Noise (Item.Seed, Class, Item.Work (K));
         end loop;
         if Kind = Pair then
            if Shared then
               Apply_Stereo (Class, Mask, Item.Work.all);
            elsif (for some Book of Item.Work (2).Books => Book in Intensity_Book) then
               --  Intensity copies lines of the left channel, so both need the same windows.
               Result := Bad_Section;
               return;
            end if;
         end if;
         Store (1, Item.Config.Elements (Index).First);
         if Kind = Pair then
            Store (2, Item.Config.Elements (Index).First + 1);
         end if;
      end Read_Channel_Element;

      procedure Skip_Bytes (Count : Natural) is
      begin
         for K in 1 .. Count loop
            exit when Bits.Overrun (Reader);
            Skip (Reader, Data, 8);
         end loop;
      end Skip_Bytes;

      procedure Skip_Data_Element is
         Tag     : constant Natural := Get (Reader, Data, 4);
         pragma Unreferenced (Tag);
         Aligned : constant Boolean := Flag (Reader, Data);
         Count   : Natural := Get (Reader, Data, 8);
      begin
         if Count = 255 then
            Count := Count + Get (Reader, Data, 8);
         end if;
         if Aligned then
            Bits.Align (Reader);
         end if;
         Skip_Bytes (Count);
      end Skip_Data_Element;

      procedure Skip_Fill_Element is
         Count   : Natural := Get (Reader, Data, 4);
         Kind    : Natural;
      begin
         if Count = 15 then
            Count := Count + Get (Reader, Data, 8) - 1;
         end if;
         if Count > 0 then
            Kind := Get (Reader, Data, 4);
            if Kind in 13 | 14 then
               Item.Extended := True;
            end if;
            Skip (Reader, Data, 4);
            Skip_Bytes (Count - 1);
         end if;
      end Skip_Fill_Element;

      procedure Check_Program is
         Program : Configuration := Item.Config;
      begin
         Read_Program (Reader, Data, Program, Result);
         if Result = No_Problem and then Program.Channels /= Item.Config.Channels then
            Result := Layout_Change;
         end if;
      end Check_Program;
   begin
      Result := No_Problem;
      Next := From;
      --  The random numbers depend on the block alone, so decoding after a seek repeats them.
      Item.Seed := 1;
      for K in From .. Byte_Offset'Min (Data'Last, From + 31) loop
         Item.Seed := (Item.Seed xor Unsigned_32 (Data (K))) * 16_777_619;
      end loop;
      Bits.Start (Reader, Data, From);
      loop
         case Get (Reader, Data, 3) is
            when 0      => Read_Channel_Element (Single);
            when 1      => Read_Channel_Element (Pair);
            when 2      => Result := Coupling;
            when 3      => Read_Channel_Element (Low_Frequency);
            when 4      => Skip_Data_Element;
            when 5      => Check_Program;
            when 6      => Skip_Fill_Element;
            when others => exit;
         end case;
         if Result = No_Problem and then Bits.Overrun (Reader) then
            Result := Truncated;
         end if;
         exit when Result /= No_Problem;
      end loop;
      if Result = No_Problem then
         if Bits.Overrun (Reader) then
            Result := Truncated;
         elsif (for some K in 1 .. Item.Config.Count => not Seen (K)) then
            Result := Missing_Element;
         end if;
      end if;
      if Result /= No_Problem then
         Reset (Item);
         return;
      end if;
      Bits.Align (Reader);
      Next := Bits.Byte_Position (Reader);
      for State of Item.States.all loop
         Synthesise (Item.Long_Plan, Item.Short_Plan, State);
      end loop;
   end Decode_Block;

end Audiolib.Internal.AAC;
