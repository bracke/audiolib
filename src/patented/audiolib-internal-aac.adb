with Ada.Numerics.Long_Elementary_Functions;
with Ada.Unchecked_Conversion;
with Ada.Unchecked_Deallocation;
with Audiolib.Internal.MSB_Bits;
with Audiolib.Internal.USAC_Bits;

package body Audiolib.Internal.AAC is

   use Ada.Numerics.Long_Elementary_Functions;
   use Interfaces;
   use type Byte;

   package Bits renames Audiolib.Internal.MSB_Bits;

   Pi : constant := Ada.Numerics.Pi;

   --  The object type of Unified Speech and Audio Coding.
   Unified_Type : constant := 42;

   procedure Free is new Ada.Unchecked_Deallocation (Channel_States, States_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Stream_Pair, Pair_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Coupling_States, Couplings_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Extensions, Extensions_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Wide_Outputs, Wide_Access);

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

   --  Those of 960-line frames.
   Compact_Long_Sine    : constant Real_Array := Sine_Window (960);
   Compact_Short_Sine   : constant Real_Array := Sine_Window (120);
   Compact_Long_Kaiser  : constant Real_Array := Kaiser_Bessel_Window (960, 4.0);
   Compact_Short_Kaiser : constant Real_Array := Kaiser_Bessel_Window (120, 6.0);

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
         when Bad_Stereo         => "the stereo data are damaged",
         when Bad_Replication    => "the band replication data are damaged",
         when Unexpected_Element => "a channel element is not part of the configuration",
         when Missing_Element    => "a channel element of the configuration is missing",
         when No_Channels        => "the configuration has no channels",
         when Other_Profile      => "only the LC, Main, SSR, LTP and extended HE profiles are supported",
         when Unsupported_Layout => "this channel configuration is not supported",
         when Unsupported_Tool   => "a coding tool outside the profile is used",
         when Prediction         => "the Low Complexity profile has no prediction",
         when Layout_Change      => "the channel layout changes within the stream");

   function Problem_Of (Item : USAC.Problem) return Problem is
     (case Item is
         when USAC.No_Problem         => No_Problem,
         when USAC.Truncated          => Truncated,
         when USAC.Reserved_Value     => Reserved_Value,
         when USAC.Bad_Bands          => Bad_Bands,
         when USAC.Bad_Scale_Factor   => Bad_Scale_Factor,
         when USAC.Bad_Spectrum       => Bad_Spectrum,
         when USAC.Bad_Stereo         => Bad_Stereo,
         when USAC.Bad_Replication    => Bad_Replication,
         when USAC.No_Channels        => No_Channels,
         when USAC.Unsupported_Tool   => Unsupported_Tool,
         when USAC.Unsupported_Layout => Unsupported_Layout,
         when USAC.Unsupported_Change => Layout_Change);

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
      else
         Config.Class :=
           (if Rate >= 75_132 then 9
            elsif Rate >= 55_426 then 10
            elsif Rate >= 46_009 then 0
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

   --  The channel configurations that say where the loudspeakers are, but for 22.2 with its 24 channels (13).
   function Is_Fixed (Number : Natural) return Boolean is (Number in 1 .. 7 | 11 | 12 | 14);

   --  Set the layout of a channel configuration.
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
         elsif Number = 12 then
            Append (Config, Pair, 0, Side_Left, Side_Right);
            Append (Config, Pair, 0, Back_Left, Back_Right);
         elsif Number >= 5 then
            Append (Config, Pair, 0, Back_Left, Back_Right);
         end if;
         if Number = 11 then
            Append (Config, Single, 0, Back_Center, Unassigned);
         end if;
         if Number >= 6 then
            Append (Config, Low_Frequency, 0, Descriptions.Low_Frequency, Unassigned);
         end if;
         if Number = 14 then
            Append (Config, Pair, 0, Top_Front_Left, Top_Front_Right);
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
                  --  Of two pairs in the back the first stands at the sides, unless others do.
                  Around    : constant Boolean := Next and then Counts (Side) = 0;
               begin
                  Append (Config, Pair, List (Where, K).Tag,
                          (case Where is
                              when Front => (if Outermost then Front_Left elsif Next then Front_Left_Of_Center
                                             else Unassigned),
                              when Side  => (if Seen = 1 then Side_Left else Unassigned),
                              when Back  => (if Outermost then Back_Left elsif Around then Side_Left
                                             else Unassigned)),
                          (case Where is
                              when Front => (if Outermost then Front_Right elsif Next then Front_Right_Of_Center
                                             else Unassigned),
                              when Side  => (if Seen = 1 then Side_Right else Unassigned),
                              when Back  => (if Outermost then Back_Right elsif Around then Side_Right
                                             else Unassigned)));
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
         --  Whether it is independent, which the element repeats, and its tag.
         Skip (Reader, Data, 1);
         Config.Coupling_Tags (K) := Get (Reader, Data, 4);
      end loop;
      Config.Couplings := Side_Coupling;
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
                 else No_Problem);
   end Read_Program;

   --  The bits read so far.
   function Bits_Read (Reader : Bits.Reader; Data : Byte_Array) return Natural is
      Ahead : Bits.Reader := Reader;
      Count : Natural := 0;
   begin
      while not Bits.Aligned (Ahead) loop
         Skip (Ahead, Data, 1);
         Count := Count + 1;
      end loop;
      return 8 * Natural (Bits.Byte_Position (Ahead) - Data'First) - Count;
   end Bits_Read;

   --  Parse, and tell how many bits stand before any announcement of an extension.
   procedure Parse (Data : Byte_Array; Config : out Configuration; Length : out Natural; Result : out Problem) is
      Reader    : Bits.Reader;
      Kind      : Natural;
      Number    : Natural;
      Full_Rate : Natural := 0;
      Reserved  : Boolean := False;     --  whether Full_Rate was given and is no rate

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
      Length := 0;
      if Data'Length < 2 then
         Result := Truncated;
         return;
      end if;
      Bits.Start (Reader, Data, Data'First);
      Read_Object_Type (Kind);
      Read_Rate (Config.Sample_Rate);
      Number := Get (Reader, Data, 4);
      if Kind in 5 | 29 then
         --  Band replication comes first, with the output rate, and then what it builds on.
         Config.Band_Replication := Present;
         Config.Parametric_Stereo := (if Kind = 29 then Present else Unknown);
         Read_Rate (Full_Rate);
         Reserved := Full_Rate = 0;
         Read_Object_Type (Kind);
      end if;
      if Kind = Unified_Type and then Config.Band_Replication = Unknown then
         --  Its own configuration follows, which states the rate and the channels again.
         declare
            Rest  : USAC_Bits.Reader;
            Found : USAC.Problem;
         begin
            USAC_Bits.Start (Rest, Data);
            USAC_Bits.Skip (Rest, Bits_Read (Reader, Data));
            USAC.Parse (Rest, Data, Config.Speech_And_Audio, Found);
            Result := Problem_Of (Found);
            Config.Unified := True;
            Config.Sample_Rate := Config.Speech_And_Audio.Sample_Rate;
            Config.Channels := Config.Speech_And_Audio.Channels;
            Config.Positions := Config.Speech_And_Audio.Positions;
            Config.Layout_Known := True;
            Config.Band_Replication := Absent;        --  as something to be found out from outside
            Config.Parametric_Stereo := Absent;
            Length := 8 * Data'Length;
         end;
         return;
      end if;
      if Kind not in 1 .. 4 then
         Result := (if Kind = 0 then Reserved_Value else Other_Profile);
         return;
      end if;
      Config.Profile := (case Kind is
                            when 1 => Main, when 3 => Scalable_Rate, when 4 => Long_Term,
                            when others => Low_Complexity);
      Classify (Config, Result);
      if Result /= No_Problem then
         return;
      end if;
      Config.Compact := Flag (Reader, Data);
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
      elsif Is_Fixed (Number) then
         Fixed_Layout (Config, Number);
      else
         Result := Unsupported_Layout;
         return;
      end if;
      if Bits.Overrun (Reader) then
         Result := Truncated;
         return;
      end if;
      Length := Bits_Read (Reader, Data);
      --  An optional extension announces band replication, or its absence, compatibly.
      if Config.Band_Replication = Unknown and then Get (Reader, Data, 11) = 16#2B7# then
         Read_Object_Type (Kind);
         if Kind = 5 and then not Bits.Overrun (Reader) then
            Config.Band_Replication := (if Flag (Reader, Data) then Present else Absent);
            if Config.Band_Replication = Present then
               Read_Rate (Full_Rate);
               Reserved := Full_Rate = 0;
               if Get (Reader, Data, 11) = 16#548# and then not Bits.Overrun (Reader) then
                  Config.Parametric_Stereo := (if Flag (Reader, Data) then Present else Absent);
               end if;
            end if;
         end if;
      end if;
      if Config.Band_Replication = Present then
         Config.Halved := Full_Rate = Config.Sample_Rate;
         if Reserved or else Full_Rate not in Config.Sample_Rate | 2 * Config.Sample_Rate then
            Result := Reserved_Value;
         end if;
      end if;
   end Parse;

   procedure Parse_Configuration (Data : Byte_Array; Config : out Configuration; Result : out Problem) is
      Length : Natural;
   begin
      Parse (Data, Config, Length, Result);
   end Parse_Configuration;

   procedure Adopt_Rate (Config : in out Configuration; Stated : Natural) is
   begin
      if Config.Band_Replication = Unknown and then Config.Sample_Rate > 0 and then Stated = 2 * Config.Sample_Rate
      then
         Config.Band_Replication := Present;
      end if;
   end Adopt_Rate;

   function Announced (Data : Byte_Array; Config : Configuration) return Byte_Array is
      Old    : Configuration;
      Length : Natural;
      Result : Problem;
      Extra  : constant := 8;    --  bytes: 11 + 5 + 1 + 28 + 11 + 1 bits
   begin
      Parse (Data, Old, Length, Result);
      if Result /= No_Problem or else Old.Band_Replication /= Unknown or else Config.Band_Replication = Unknown then
         return Data;
      end if;
      declare
         Bytes : constant Byte_Offset := Byte_Offset ((Length + 7) / 8);
         Whole : Byte_Array (0 .. Bytes + Extra - 1) := [others => 0];
         Place : Natural := Length;

         procedure Put (Value, Count : Natural) is
            Spot : Byte_Offset;
         begin
            for K in reverse 0 .. Count - 1 loop
               Spot := Byte_Offset (Place / 8);
               if Value / 2 ** K mod 2 = 1 then
                  Whole (Spot) := Whole (Spot) or Byte (2 ** (7 - Place mod 8));
               end if;
               Place := Place + 1;
            end loop;
         end Put;
      begin
         Whole (0 .. Bytes - 1) := Data (Data'First .. Data'First + Bytes - 1);
         if Length mod 8 > 0 then
            Whole (Bytes - 1) := Whole (Bytes - 1) and not Byte (2 ** (8 - Length mod 8) - 1);
         end if;
         Put (16#2B7#, 11);
         Put (5, 5);
         if Config.Band_Replication = Absent then
            Put (0, 1);
         else
            Put (1, 1);
            Put (15, 4);
            Put (Output_Rate (Config), 24);
            if Config.Parametric_Stereo /= Unknown then
               Put (16#548#, 11);
               Put ((if Config.Parametric_Stereo = Present then 1 else 0), 1);
            end if;
         end if;
         return Whole (0 .. Byte_Offset ((Place + 7) / 8) - 1);
      end;
   end Announced;

   procedure Make_Configuration
     (Sample_Rate : Natural; Channel_Configuration : Natural; Config : out Configuration; Result : out Problem) is
   begin
      Config := (Sample_Rate => Sample_Rate, others => <>);
      Classify (Config, Result);
      if Result /= No_Problem then
         return;
      elsif Is_Fixed (Channel_Configuration) then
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
      Config.Profile := (case Header.Profile is
                            when 0 => Main, when 2 => Scalable_Rate, when 3 => Long_Term,
                            when others => Low_Complexity);
   end Configuration_Of;

   -----------
   -- State --
   -----------

   function Memory (Config : Configuration) return Byte_Count is
     (if Config.Unified then USAC.Memory (Config.Speech_And_Audio)
      else Byte_Count (Config.Channels) * Byte_Count (Channel_State'Object_Size / 8)
      + Byte_Count (Config.Couplings) * Byte_Count (Coupling_State'Object_Size / 8)
      + Byte_Count (Stream_Pair'Object_Size / 8) + 40 * 1_024
      + (if Config.Band_Replication = Present
         then Byte_Count (Config.Count + Config.Couplings) * Byte_Count (Replication.Element'Object_Size / 8)
           + Byte_Count (Output_Channels (Config) + Config.Couplings)
             * Byte_Count (Replication.Full_Samples'Object_Size / 8)
         else 0));

   procedure Initialize_For (Item : in out Decoder; Config : Configuration) is
   begin
      Free (Item.States);
      Free (Item.Work);
      Free (Item.Couplings);
      Free (Item.Wide);
      Free (Item.Extensions);
      Item.Config := Config;
      Item.Extended := False;
      if Config.Unified then
         USAC.Initialize_For (Item.Unified, Config.Speech_And_Audio);
         return;
      end if;
      if Config.Band_Replication = Present then
         Item.Wide := new Wide_Outputs (1 .. Output_Channels (Config) + Config.Couplings);
         for Output of Item.Wide.all loop
            Output := [others => 0.0];
         end loop;
         Item.Extensions := new Extensions (1 .. Config.Count + Config.Couplings);
         for K in Item.Extensions'Range loop
            Replication.Start
              (Item.Extensions (K), 2 * Config.Sample_Rate,
               Pair => K <= Config.Count and then Config.Elements (K).Kind = Pair, Compact => Config.Compact,
               Halved => Config.Halved);
         end loop;
      end if;
      Item.States := new Channel_States (1 .. Config.Channels);
      Item.Work := new Stream_Pair;
      Item.Couplings := new Coupling_States (1 .. Config.Couplings);
      if Config.Profile = Scalable_Rate then
         MDCT.Prepare (Item.Long_Plan, 2 * Band_Length);
         MDCT.Prepare (Item.Short_Plan, Band_Length / 4);
      else
         MDCT.Prepare (Item.Long_Plan, 2 * Block_Length (Config.Compact));
         MDCT.Prepare (Item.Short_Plan, Block_Length (Config.Compact) / 4);
      end if;
   end Initialize_For;

   procedure Reset (Item : in out Decoder) is
   begin
      if Item.Config.Unified then
         USAC.Reset (Item.Unified);
         return;
      end if;
      if Item.States /= null then
         for State of Item.States.all loop
            State := (others => <>);
         end loop;
      end if;
      if Item.Couplings /= null then
         for Coupling of Item.Couplings.all loop
            Coupling := (others => <>);
         end loop;
      end if;
      if Item.Extensions /= null then
         for Extension of Item.Extensions.all loop
            Replication.Reset (Extension);
         end loop;
      end if;
   end Reset;

   overriding procedure Finalize (Item : in out Decoder) is
   begin
      Free (Item.States);
      Free (Item.Work);
      Free (Item.Couplings);
      Free (Item.Wide);
      Free (Item.Extensions);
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
     (if Window.Sequence = Eight_Short
      then Natural'Min (Block_Length (Window.Compact) / 8, Short_Bands (Class, Band))
      else Natural'Min (Block_Length (Window.Compact), Long_Bands (Class, Band)));

   --  The bands of a long window. Frames of 960 lines have those that start below line 960, the last one cut off;
   --  short windows lose no band.
   function Long_Band_Count (Class : Rate_Class; Compact : Boolean) return Positive is
     (if not Compact or else Long_Bands (Class, Long_Count (Class) - 1) < 960 then Long_Count (Class)
      elsif Long_Bands (Class, Long_Count (Class) - 2) < 960 then Long_Count (Class) - 1
      else Long_Count (Class) - 2);

   --  The bands with predictors in the Main profile.
   Predicted_Bands : constant Count_Table := [40, 40, 40, 41, 41, 37, 37, 37, 34, 33, 38];

   procedure Read_Long_Term (Reader : in out Bits.Reader; Data : Byte_Array; Bands : Natural;
                             Info : out Long_Term_Info) is
   begin
      Info := (others => <>);
      Info.Present := Flag (Reader, Data);
      if Info.Present then
         Info.Lag := Get (Reader, Data, 11);
         Info.Gain := Get (Reader, Data, 3);
         for Band in 0 .. Natural'Min (Bands, Max_Long_Term_Bands) - 1 loop
            Info.Used (Band) := Flag (Reader, Data);
         end loop;
      end if;
   end Read_Long_Term;

   procedure Read_Window (Reader : in out Bits.Reader; Data : Byte_Array; Profile : Profile_Kind; Class : Rate_Class;
                          Compact : Boolean; Window : out Window_Info; Result : out Problem) is
      Grouping : Natural;
      Bands    : Natural;
   begin
      Window := (Compact => Compact, others => <>);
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
         Window.Total := Long_Band_Count (Class, Compact);
         Bands := Get (Reader, Data, 6);
         Window.Prediction := Flag (Reader, Data);
      end if;
      if Bands > Window.Total then
         Result := Bad_Bands;
      elsif Window.Prediction then
         Window.Bands := Bands;
         case Profile is
            when Low_Complexity | Scalable_Rate =>
               Result := Prediction;
            when Long_Term =>
               Read_Long_Term (Reader, Data, Bands, Window.Behind);
            when Main =>
               if Flag (Reader, Data) then
                  Grouping := Get (Reader, Data, 5);
                  if Grouping not in 1 .. 30 then
                     Result := Reserved_Value;
                     return;
                  end if;
                  Window.Reset_Group := Grouping;
               end if;
               for Band in 0 .. Natural'Min (Bands, Predicted_Bands (Class)) - 1 loop
                  Window.Predicted (Band) := Flag (Reader, Data);
               end loop;
         end case;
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
      Place := First_Line (Class, Stream.Window, Pulses.Band);
      for Item of Pulses.Pulses (1 .. Pulses.Count) loop
         Place := Place + Item.Offset;
         if Place >= Block_Length (Stream.Window.Compact) then
            Result := Bad_Pulse;
            return;
         end if;
         Stream.Quantised (Place) :=
           Stream.Quantised (Place) + (if Stream.Quantised (Place) > 0 then Item.Amplitude else -Item.Amplitude);
      end loop;
   end Add_Pulses;

   procedure Read_Shaping (Reader : in out Bits.Reader; Data : Byte_Array; Profile : Profile_Kind;
                           Stream : in out Channel_Stream; Result : out Problem) is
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
               if Length > Bottom or else Order > (if Profile = Main then Max_Shaping_Order else Other_Shaping_Order)
               then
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

   --  Read the gain changes of the upper three bands.
   procedure Read_Gain_Changes (Reader : in out Bits.Reader; Data : Byte_Array; Stream : in out Channel_Stream) is
      Bands : constant Natural := Get (Reader, Data, 2);
      Parts : constant Positive :=
        (case Stream.Window.Sequence is when Only_Long => 1, when Eight_Short => 8, when others => 2);

      --  The bits of a place, in units of eight samples.
      function Width (Part : Natural) return Positive is
        (case Stream.Window.Sequence is
            when Only_Long   => 5,
            when Eight_Short => 2,
            when Long_Start  => (if Part = 0 then 4 else 2),
            when Long_Stop   => (if Part = 0 then 4 else 5));
   begin
      for Band in 1 .. Bands loop
         for Part in 0 .. Parts - 1 loop
            declare
               Item : Gain_Changes renames Stream.Changes (Band, Part);
            begin
               Item.Count := Get (Reader, Data, 3);
               for K in 1 .. Item.Count loop
                  Item.Levels (K) := Get (Reader, Data, 4) - 4;
                  Item.Places (K) := 8 * Get (Reader, Data, Width (Part));
               end loop;
            end;
         end loop;
      end loop;
   end Read_Gain_Changes;

   --  Read an individual channel stream. With Shared_Window, Stream.Window is already set.
   procedure Read_Stream (Reader : in out Bits.Reader; Data : Byte_Array; Profile : Profile_Kind; Class : Rate_Class;
                          Compact, Shared_Window : Boolean; Stream : in out Channel_Stream; Result : out Problem) is
      Gain   : constant Natural := Get (Reader, Data, 8);
      Pulses : Pulse_Data;
   begin
      Result := No_Problem;
      if not Shared_Window then
         Read_Window (Reader, Data, Profile, Class, Compact, Stream.Window, Result);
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
         Read_Shaping (Reader, Data, Profile, Stream, Result);
      end if;
      Stream.Changes := [others => [others => (others => <>)]];
      if Result = No_Problem and then Flag (Reader, Data) then
         if Profile = Scalable_Rate then
            Read_Gain_Changes (Reader, Data, Stream);
         else
            Result := Reserved_Value;
         end if;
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

   --  Undo mid/side coding of a pair whose noise bands are filled.
   procedure Undo_Mid_Side (Class : Rate_Class; Mask : Stereo_Mask; Work : in out Stream_Pair) is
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
                     null;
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
   end Undo_Mid_Side;

   --  Undo intensity coding of a pair: its bands on the right are those of the left, scaled.
   procedure Undo_Intensity (Class : Rate_Class; Mask : Stereo_Mask; Work : in out Stream_Pair) is
      Shared : Window_Info renames Work (2).Window;
      Window : Natural := 0;
      Factor : Long_Float;
   begin
      for Group in 0 .. Shared.Groups - 1 loop
         for Band in 0 .. Shared.Bands - 1 loop
            if Work (2).Books (Group, Band) in Intensity_Book then
               Factor := 0.5 ** (0.25 * Long_Float (Work (2).Scales (Group, Band)));
               if (Work (2).Books (Group, Band) = Out_Of_Phase) /= Mask (Group, Band) then
                  Factor := -Factor;
               end if;
               for W in Window .. Window + Shared.Lengths (Group) - 1 loop
                  for K in 128 * W + First_Line (Class, Shared, Band)
                    .. 128 * W + First_Line (Class, Shared, Band + 1) - 1
                  loop
                     Work (2).Lines (K) := Work (1).Lines (K) * Factor;
                  end loop;
               end loop;
            end if;
         end loop;
         Window := Window + Shared.Lengths (Group);
      end loop;
   end Undo_Intensity;

   function Pattern is new Ada.Unchecked_Conversion (IEEE_Float_32, Unsigned_32);
   function Value is new Ada.Unchecked_Conversion (Unsigned_32, IEEE_Float_32);

   --  The predictors keep 16 bits of each number: cut off, rounded, or rounded to even.
   High_Half : constant Unsigned_32 := 16#FFFF_0000#;

   function Cut (X : IEEE_Float_32) return IEEE_Float_32 is (Value (Pattern (X) and High_Half)) with Inline;

   function Rounded (X : IEEE_Float_32) return IEEE_Float_32 is
     (Value ((Pattern (X) + 16#8000#) and High_Half)) with Inline;

   function Rounded_Even (X : IEEE_Float_32) return IEEE_Float_32 is
     (Value ((Pattern (X) + 16#7FFF# + (Shift_Right (Pattern (X), 16) and 1)) and High_Half)) with Inline;

   --  Prediction of the Main profile: each line has a lattice predictor of two stages that adapts to the lines of the
   --  blocks before. It runs in every block; its result is added in the bands that say so.
   procedure Predict (Class : Rate_Class; State : in out Channel_State; Stream : in out Channel_Stream) is
      Damping : constant IEEE_Float_32 := 0.953_125;
      Decay   : constant IEEE_Float_32 := 0.906_25;
      Scale   : constant := 32_768.0;
      --  Larger lines than any encoder writes would leave the range of single precision.
      Largest : constant := 1.0E+12;
   begin
      if Stream.Window.Sequence = Eight_Short then
         State.Predictors := [others => <>];
         return;
      end if;
      for Band in 0 .. Predicted_Bands (Class) - 1 loop
         for K in First_Line (Class, Stream.Window, Band) .. First_Line (Class, Stream.Window, Band + 1) - 1 loop
            declare
               P      : Predictor renames State.Predictors (K);
               Gain_0 : constant IEEE_Float_32 :=
                 (if P.Variance_0 > 1.0 then P.Correlation_0 * Rounded_Even (Damping / P.Variance_0) else 0.0);
               Gain_1 : constant IEEE_Float_32 :=
                 (if P.Variance_1 > 1.0 then P.Correlation_1 * Rounded_Even (Damping / P.Variance_1) else 0.0);
               Line_0, Line_1 : IEEE_Float_32;
            begin
               Line_0 := IEEE_Float_32
                 (Long_Float'Min (Largest, Long_Float'Max (-Largest, Stream.Lines (K) * Scale)));
               if Stream.Window.Predicted (Band) then
                  Line_0 := Line_0 + Rounded (Gain_0 * P.Delayed_0 + Gain_1 * P.Delayed_1);
                  Stream.Lines (K) := Long_Float (Line_0) / Scale;
               end if;
               Line_1 := Line_0 - Gain_0 * P.Delayed_0;
               P.Correlation_1 := Cut (Decay * P.Correlation_1 + P.Delayed_1 * Line_1);
               P.Variance_1 := Cut (Decay * P.Variance_1 + 0.5 * (P.Delayed_1 * P.Delayed_1 + Line_1 * Line_1));
               P.Correlation_0 := Cut (Decay * P.Correlation_0 + P.Delayed_0 * Line_0);
               P.Variance_0 := Cut (Decay * P.Variance_0 + 0.5 * (P.Delayed_0 * P.Delayed_0 + Line_0 * Line_0));
               P.Delayed_1 := Cut (Damping * (P.Delayed_0 - Gain_0 * Line_0));
               P.Delayed_0 := Cut (Damping * Line_0);
            end;
         end loop;
      end loop;
      if Stream.Window.Reset_Group > 0 then
         for K in State.Predictors'Range loop
            if K mod 30 = Stream.Window.Reset_Group - 1 then
               State.Predictors (K) := (others => <>);
            end if;
         end loop;
      end if;
   end Predict;

   --  Temporal noise shaping: an all-pole filter along the lines of each window, or, with Forward, its inverse,
   --  which an encoder applies.
   procedure Shape_Noise (Class : Rate_Class; Profile : Profile_Kind; Shared : Window_Info;
                          Shapings : Filter_Counts; Filters : Filter_Table; Lines : in out Line_Values;
                          Forward : Boolean := False) is
      Given   : constant Line_Values := (if Forward then Lines else [others => 0.0]);
      Limit : constant Natural :=
        Natural'Min (Shared.Bands,
                     (if Profile = Scalable_Rate then
                        (if Shared.Sequence = Eight_Short then Rate_Short_Limit (Class) else Rate_Long_Limit (Class))
                      elsif Shared.Sequence = Eight_Short then TNS_Short_Limit (Class)
                      else TNS_Long_Limit (Class)));
      Direct  : Reflection;
      Mirror  : Reflection;
      Sum     : Long_Float;
   begin
      for Window in Window_Index loop
         for F in 1 .. Shapings (Window) loop
            declare
               Filter : Shaping_Filter renames Filters (Window, F);
               First  : constant Natural :=
                 128 * Window + First_Line (Class, Shared, Natural'Min (Filter.First, Limit));
               After  : constant Natural :=
                 128 * Window + First_Line (Class, Shared, Natural'Min (Filter.Last, Limit));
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
                     Sum := Lines (Place);
                     for K in 1 .. Natural'Min (Filter.Order, N) loop
                        if Forward then
                           Sum := Sum + Direct (K) * Given (if Filter.Downward then Place + K else Place - K);
                        else
                           Sum := Sum - Direct (K) * Lines (if Filter.Downward then Place + K else Place - K);
                        end if;
                     end loop;
                     Lines (Place) := Sum;
                  end loop;
               end if;
            end;
         end loop;
      end loop;
   end Shape_Noise;

   --  Add the lines of a coupling channel to Lines, with the gains of a list.
   procedure Add_Lines (Class : Rate_Class; Stream : Channel_Stream; Gains : Gain_Table; List : Natural;
                        Lines : in out Line_Values) is
      Window : Natural := 0;
   begin
      for Group in 0 .. Stream.Window.Groups - 1 loop
         for Band in 0 .. Stream.Window.Bands - 1 loop
            if Stream.Books (Group, Band) /= Zero_Book then
               for W in Window .. Window + Stream.Window.Lengths (Group) - 1 loop
                  for K in 128 * W + First_Line (Class, Stream.Window, Band)
                    .. 128 * W + First_Line (Class, Stream.Window, Band + 1) - 1
                  loop
                     Lines (K) := Lines (K) + Gains (List, Group, Band) * Stream.Lines (K);
                  end loop;
               end loop;
            end if;
         end loop;
         Window := Window + Stream.Window.Lengths (Group);
      end loop;
   end Add_Lines;

   ----------------
   -- Filterbank --
   ----------------

   function Long_Slope (Shape : Window_Shape; Compact : Boolean; K : Natural) return Long_Float is
     (if Compact then (if Shape = Sine then Compact_Long_Sine (K) else Compact_Long_Kaiser (K))
      elsif Shape = Sine then Long_Sine (K)
      else Long_Kaiser (K)) with Inline;

   function Short_Slope (Shape : Window_Shape; Compact : Boolean; K : Natural) return Long_Float is
     (if Compact then (if Shape = Sine then Compact_Short_Sine (K) else Compact_Short_Kaiser (K))
      elsif Shape = Sine then Short_Sine (K)
      else Short_Kaiser (K)) with Inline;

   --  The first line after the flat part of a long window that meets a short one.
   function Flat_Part (Compact : Boolean) return Positive is (Block_Length (Compact) * 7 / 16);

   --  The weight of sample K of a block that is one long transform: the rising half meets the window before.
   function Long_Weight (Sequence : Window_Sequence; Previous, Shape : Window_Shape; Compact : Boolean;
                         K : Natural) return Long_Float is
      Length : constant Positive := Block_Length (Compact);
      Flat   : constant Positive := Flat_Part (Compact);
      Edge   : constant Natural := (if K < Length then K else 2 * Length - 1 - K);
      Slope  : constant Window_Shape := (if K < Length then Previous else Shape);
   begin
      return
        (if Sequence /= (if K < Length then Long_Stop else Long_Start) then Long_Slope (Slope, Compact, Edge)
         elsif Edge < Flat then 0.0
         elsif Edge < Flat + Length / 8 then Short_Slope (Slope, Compact, Edge - Flat)
         else 1.0);
   end Long_Weight;

   --  Long term prediction: add the spectrum of the output Lag samples back, in the bands that say so. The
   --  overlap stands in for output that is not complete yet.
   procedure Predict_From_Output (Long_Plan : MDCT.Plan; Class : Rate_Class; State : in out Channel_State) is
      Gains  : constant array (0 .. 7) of Long_Float :=
        [0.570_829, 0.696_616, 0.813_004, 0.911_304, 0.984_900, 1.067_894, 1.194_601, 1.369_533];
      Stream : Channel_Stream renames State.Stream;
      Info   : Long_Term_Info renames Stream.Window.Behind;
      Length : constant Positive := Block_Length (Stream.Window.Compact);
      Half   : constant Positive := Length / 2;
      Gain   : constant Long_Float := Gains (Info.Gain);
      Folded : Real_Array (0 .. Length - 1);
      Result : Real_Array (0 .. 2 * Length - 1);
      Lines  : Line_Values := [others => 0.0];
      --  Gains above 1 could make the output of a damaged stream grow without end.
      Largest : constant := 1.0E+12;

      --  Windowed sample N of the block predicted.
      function Past (N : Natural) return Long_Float is
         Place : constant Natural := N + 2 * Length - Info.Lag;
      begin
         return
           (if Place >= 3 * Length then 0.0
            else Gain * Long_Weight (Stream.Window.Sequence, State.Previous, Stream.Window.Shape,
                                   Stream.Window.Compact, N)
              * (if Place < Length then State.Before (Place)
                 elsif Place < 2 * Length then State.Output (Place - Length)
                 else State.Overlap (Place - 2 * Length)));
      end Past;
   begin
      --  The forward transform, 2 sum of x (n) cos (..), folds the block to the DCT-IV that the inverse contains.
      for M in 0 .. Half - 1 loop
         Folded (Half + M) := Past (M) - Past (Length - 1 - M);
         Folded (M) := -Past (3 * Half - 1 - M) - Past (3 * Half + M);
      end loop;
      MDCT.Inverse (Long_Plan, Folded, Result);
      for M in 0 .. Half - 1 loop
         Lines (Half + M) := 2.0 * Result (M);
         Lines (M) := -2.0 * Result (3 * Half - 1 - M);
      end loop;
      Shape_Noise (Class, Long_Term, Stream.Window, Stream.Shapings, Stream.Filters, Lines, Forward => True);
      for Band in 0 .. Natural'Min (Stream.Window.Bands, Max_Long_Term_Bands) - 1 loop
         if Info.Used (Band) then
            for K in First_Line (Class, Stream.Window, Band) .. First_Line (Class, Stream.Window, Band + 1) - 1 loop
               Stream.Lines (K) := Stream.Lines (K) + Long_Float'Max (-Largest, Long_Float'Min (Largest, Lines (K)));
            end loop;
         end if;
      end loop;
   end Predict_From_Output;

   --  Turn the spectrum of a channel into samples and overlap them with the previous block.
   procedure Synthesise (Long_Plan, Short_Plan : MDCT.Plan; State : in out Channel_State) is
      Window : Window_Info renames State.Stream.Window;
      Length : constant Positive := Block_Length (Window.Compact);
      Short  : constant Positive := Length / 8;
      Flat   : constant Positive := Flat_Part (Window.Compact);
      Time   : Real_Array (0 .. 2 * Length - 1) := [others => 0.0];
      Block  : Real_Array (0 .. 2 * Short - 1);
   begin
      if Window.Sequence = Eight_Short then
         for W in 0 .. 7 loop
            MDCT.Inverse (Short_Plan, State.Stream.Lines (128 * W .. 128 * W + Short - 1), Block);
            for K in 0 .. Short - 1 loop
               Time (Flat + Short * W + K) := Time (Flat + Short * W + K)
                 + Block (K) * Short_Slope ((if W = 0 then State.Previous else Window.Shape), Window.Compact, K)
                   / Long_Float (Short);
               Time (Flat + Short * W + Short + K) := Time (Flat + Short * W + Short + K)
                 + Block (Short + K) * Short_Slope (Window.Shape, Window.Compact, Short - 1 - K) / Long_Float (Short);
            end loop;
         end loop;
      else
         MDCT.Inverse (Long_Plan, State.Stream.Lines (0 .. Length - 1), Time);
         for K in Time'Range loop
            Time (K) := Time (K) / Long_Float (Length)
              * Long_Weight (Window.Sequence, State.Previous, Window.Shape, Window.Compact, K);
         end loop;
      end if;
      State.Before := State.Output;
      for K in 0 .. Length - 1 loop
         State.Output (K) := State.Overlap (K) + Time (K);
         State.Overlap (K) := Time (Length + K);
      end loop;
      State.Mixed := State.Output;
      State.Previous := Window.Shape;
   end Synthesise;

   --------------------------------------
   -- Scalable Sampling Rate filterbank --
   --------------------------------------

   Band_Sine   : constant Real_Array := Sine_Window (Band_Length);
   Part_Length : constant := Band_Length / 8;
   Part_Sine   : constant Real_Array := Sine_Window (Part_Length);
   Band_Kaiser : constant Real_Array := Kaiser_Bessel_Window (Band_Length, 4.0);
   Part_Kaiser : constant Real_Array := Kaiser_Bessel_Window (Part_Length, 6.0);

   --  The merge filter: the first half of its symmetrical prototype.
   Half_Prototype : constant Real_Array (0 .. Merge_Taps / 2 - 1) :=
     [1.2206911375946939E-05, 1.7261986723798209E-05, 1.2300093657077942E-05, -1.0833943097791965E-05,
      -5.7772498639901686E-05, -1.2764767618947719E-04, -2.0965186675013334E-04, -2.8166673689263850E-04,
      -3.1234860429017460E-04, -2.6738519958452353E-04, -1.1949424681824722E-04, 1.3965139412648678E-04,
      4.8864136409185725E-04, 8.7044629275148344E-04, 1.1949430269934793E-03, 1.3519708175026700E-03,
      1.2346314373964412E-03, 7.6953209114159191E-04, -5.2242432579537141E-05, -1.1516092887213454E-03,
      -2.3538469841711277E-03, -3.4033123072127277E-03, -4.0028551071986133E-03, -3.8745415659693259E-03,
      -2.8321073426874310E-03, -8.5038892323704195E-04, 1.8856751185350931E-03, 4.9688741735340923E-03,
      7.8056704536795926E-03, 9.7027909685901654E-03, 9.9960423120166159E-03, 8.2019366335594487E-03,
      4.1642072876103365E-03, -1.8364453822737758E-03, -9.0384863094167686E-03, -1.6241528177129844E-02,
      -2.1939551286300665E-02, -2.4533179947088161E-02, -2.2591663337768787E-02, -1.5122066420044672E-02,
      -1.7971713448186293E-03, 1.6903413428575379E-02, 3.9672315874127042E-02, 6.4487527248102796E-02,
      8.8850025474701726E-02, 0.1101132906105560, 0.1258540205143761, 0.1342239368467012];

   type Merge_Table is array (0 .. Rate_Bands - 1, 0 .. Merge_Taps - 1) of Long_Float;

   --  The filter of each band: the prototype, moved to the band.
   Merge_Filters : constant Merge_Table :=
     [for Band in 0 .. Rate_Bands - 1 =>
        [for Tap in 0 .. Merge_Taps - 1 =>
           8.0 * Half_Prototype (Natural'Min (Tap, Merge_Taps - 1 - Tap))
           * Cos (Long_Float ((2 * Band + 1) * (2 * Tap - 3)) * Pi / 16.0)]];

   --  The gain, relative to its end, that the encoder's changes give a window or part of Curve'Length samples. Each
   --  change takes eight samples.
   procedure Draw (Changes : Gain_Changes; Curve : out Real_Array) is
      Change : Natural := 0;   --  the last change begun

      function Level (K : Natural) return Integer is
        (if Changes.Count = 0 or else K > Changes.Count then 0 else Changes.Levels (Natural'Max (1, K)));
   begin
      for K in 0 .. Curve'Length - 1 loop
         while Change < Changes.Count and then Changes.Places (Change + 1) <= K loop
            Change := Change + 1;
         end loop;
         Curve (Curve'First + K) :=
           (if Change = 0 then 2.0 ** Level (0)
            elsif K - Changes.Places (Change) < 8 then
              Exp (Log (2.0) * Long_Float (Level (Change) * (8 - (K - Changes.Places (Change)))
                                           + Level (Change + 1) * (K - Changes.Places (Change))) / 8.0)
            else 2.0 ** Level (Change + 1));
      end loop;
   end Draw;

   --  Turn the spectrum of a channel into samples: each band by a transform of its own, whose output is divided by the
   --  gain curve and overlapped; then the bands are merged.
   procedure Synthesise_Bands (Long_Plan, Short_Plan : MDCT.Plan; State : in out Channel_State) is
      Window : Window_Info renames State.Stream.Window;
      Flat   : constant := (Band_Length - Part_Length) / 2;
      Time   : Real_Array (0 .. 2 * Band_Length - 1);
      Merged : Line_Values;

      function Long_Slope (Shape : Window_Shape; K : Natural) return Long_Float is
        (if Shape = Sine then Band_Sine (K) else Band_Kaiser (K));
      function Short_Slope (Shape : Window_Shape; K : Natural) return Long_Float is
        (if Shape = Sine then Part_Sine (K) else Part_Kaiser (K));

      function Start_Gain (Band, Part : Natural) return Long_Float is
        (if Band = 0 or else State.Stream.Changes (Band, Part).Count = 0 then 1.0
         else 2.0 ** State.Stream.Changes (Band, Part).Levels (1));

      procedure Draw_Part (Band, Part : Natural; Curve : out Real_Array) is
      begin
         if Band = 0 then
            Curve := [others => 1.0];
         else
            Draw (State.Stream.Changes (Band, Part), Curve);
         end if;
      end Draw_Part;

      procedure Transform_Long (Band : Natural; Lines : Real_Array) is
         Curve : Real_Array (0 .. 2 * Band_Length - 1) := [others => 1.0];
         Last  : Real_Array renames State.Curve (Band * Band_Length .. (Band + 1) * Band_Length - 1);
         Edge  : Natural;
         Slope : Window_Shape;
      begin
         MDCT.Inverse (Long_Plan, Lines, Time);
         case Window.Sequence is
            when Only_Long =>
               for K in 0 .. Band_Length - 1 loop
                  Curve (K) := Start_Gain (Band, 0) * Last (Last'First + K);
               end loop;
               Draw_Part (Band, 0, Curve (Band_Length .. 2 * Band_Length - 1));
               Last := Curve (Band_Length .. 2 * Band_Length - 1);
            when Long_Start =>
               for K in 0 .. Band_Length - 1 loop
                  Curve (K) := Start_Gain (Band, 0) * Start_Gain (Band, 1) * Last (Last'First + K);
               end loop;
               Draw_Part (Band, 0, Curve (Band_Length .. Band_Length + Flat - 1));
               for K in Band_Length .. Band_Length + Flat - 1 loop
                  Curve (K) := Curve (K) * Start_Gain (Band, 1);
               end loop;
               Draw_Part (Band, 1, Curve (Band_Length + Flat .. Band_Length + Flat + Part_Length - 1));
               Last (Last'First .. Last'First + Part_Length - 1) :=
                 Curve (Band_Length + Flat .. Band_Length + Flat + Part_Length - 1);
            when Long_Stop | Eight_Short =>
               for K in 0 .. Part_Length - 1 loop
                  Curve (Flat + K) := Start_Gain (Band, 0) * Start_Gain (Band, 1) * Last (Last'First + K);
               end loop;
               Draw_Part (Band, 0, Curve (Flat + Part_Length .. Band_Length - 1));
               for K in Flat + Part_Length .. Band_Length - 1 loop
                  Curve (K) := Curve (K) * Start_Gain (Band, 1);
               end loop;
               Draw_Part (Band, 1, Curve (Band_Length .. 2 * Band_Length - 1));
               Last := Curve (Band_Length .. 2 * Band_Length - 1);
         end case;
         for K in Time'Range loop
            Edge := (if K < Band_Length then K else 2 * Band_Length - 1 - K);
            Slope := (if K < Band_Length then State.Previous else Window.Shape);
            Time (K) := Time (K) / Long_Float (Band_Length) / Curve (K)
              * (if Window.Sequence /= (if K < Band_Length then Long_Stop else Long_Start) then Long_Slope (Slope, Edge)
                 elsif Edge < Flat then 0.0
                 elsif Edge < Flat + Part_Length then Short_Slope (Slope, Edge - Flat)
                 else 1.0);
         end loop;
      end Transform_Long;

      procedure Transform_Short (Band : Natural; Lines : Line_Values) is
         Last  : Real_Array renames State.Curve (Band * Band_Length .. Band * Band_Length + Part_Length - 1);
         Curve : Real_Array (0 .. Part_Length - 1);
         Part  : Real_Array (0 .. 2 * Part_Length - 1);
         First : Natural;
      begin
         --  Only the first short window meets the block before. A long window without the slope for this leaves samples
         --  after that one, which the reference decoder of ISO/IEC 14496-26 leaves out.
         State.Overlap (Band * Band_Length + Flat + Part_Length .. (Band + 1) * Band_Length - 1) := [others => 0.0];
         Time := [others => 0.0];
         for W in 0 .. 7 loop
            for K in 0 .. Part_Length - 1 loop
               Part (K) := Lines (128 * W + Part_Length * Band
                                  + (if Band mod 2 = 1 then Part_Length - 1 - K else K));
            end loop;
            MDCT.Inverse (Short_Plan, Real_Array'(Part (0 .. Part_Length - 1)), Part);
            First := Flat + Part_Length * W;
            Draw_Part (Band, W, Curve);
            for K in 0 .. Part_Length - 1 loop
               Time (First + K) := Time (First + K)
                 + Part (K) * Short_Slope ((if W = 0 then State.Previous else Window.Shape), K)
                   / Long_Float (Part_Length) / (Start_Gain (Band, W) * Last (Last'First + K));
               Time (First + Part_Length + K) := Time (First + Part_Length + K)
                 + Part (Part_Length + K) * Short_Slope (Window.Shape, Part_Length - 1 - K)
                   / Long_Float (Part_Length) / Curve (K);
            end loop;
            Last := Curve;
         end loop;
      end Transform_Short;
   begin
      for Band in 0 .. Rate_Bands - 1 loop
         if Window.Sequence = Eight_Short then
            Transform_Short (Band, State.Stream.Lines);
         else
            --  The lines of the odd bands are in descending order of frequency.
            Transform_Long
              (Band, [for K in 0 .. Band_Length - 1 =>
                        State.Stream.Lines (Band * Band_Length
                                            + (if Band mod 2 = 1 then Band_Length - 1 - K else K))]);
         end if;
         for K in 0 .. Band_Length - 1 loop
            Merged (Band * Band_Length + K) := State.Overlap (Band * Band_Length + K) + Time (K);
            State.Overlap (Band * Band_Length + K) := Time (Band_Length + K);
         end loop;
      end loop;
      State.Before := State.Output;
      State.Output := [others => 0.0];
      for Band in 0 .. Rate_Bands - 1 loop
         for N in 0 .. Frame_Length - 1 loop
            for Step in 0 .. Merge_Taps / Rate_Bands - 1 loop
               State.Output (N) := State.Output (N)
                 + Merge_Filters (Band, Rate_Bands * Step + N mod Rate_Bands)
                   * (if N / Rate_Bands >= Step then Merged (Band * Band_Length + N / Rate_Bands - Step)
                      else State.Delayed (Band, Step - N / Rate_Bands));
            end loop;
         end loop;
         for Step in 1 .. Merge_Taps / Rate_Bands - 1 loop
            State.Delayed (Band, Step) := Merged ((Band + 1) * Band_Length - Step);
         end loop;
      end loop;
      State.Mixed := State.Output;
      State.Previous := Window.Shape;
   end Synthesise_Bands;

   ---------------------
   -- Raw data blocks --
   ---------------------

   --  A raw data block of AAC proper.
   procedure Decode_Raw_Block
     (Item   : in out Decoder;
      Data   : Byte_Array;
      From   : Byte_Offset;
      Next   : out Byte_Offset;
      Result : out Problem)
   is
      Class  : constant Rate_Class := Item.Config.Class;
      Profile : constant Profile_Kind := Item.Config.Profile;
      Reader : Bits.Reader;
      Seen   : array (1 .. Max_Elements) of Boolean := [others => False];

      --  The extension state of the element before a fill element, or 0.
      Latest : Natural := 0;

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
         Latest := (if Kind = Low_Frequency then 0 else Index);
         if Kind = Pair then
            Shared := Flag (Reader, Data);
            if Shared then
               Read_Window (Reader, Data, Profile, Class, Item.Config.Compact, Item.Work (1).Window, Result);
               if Result /= No_Problem then
                  return;
               end if;
               Item.Work (2).Window := Item.Work (1).Window;
               if Profile = Long_Term and then Item.Work (1).Window.Prediction then
                  Read_Long_Term (Reader, Data, Item.Work (1).Window.Bands, Item.Work (2).Window.Behind);
               end if;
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
            Read_Stream (Reader, Data, Profile, Class, Item.Config.Compact, Shared, Item.Work (K), Result);
            if Result /= No_Problem then
               return;
            end if;
            Fill_Noise (Item.Seed, Class, Item.Work (K));
         end loop;
         if Shared then
            Undo_Mid_Side (Class, Mask, Item.Work.all);
         end if;
         if Profile = Main then
            for K in 1 .. (if Kind = Pair then 2 else 1) loop
               Predict (Class, Item.States (Item.Config.Elements (Index).First + K - 1), Item.Work (K));
            end loop;
         end if;
         if Kind = Pair then
            if Shared then
               Undo_Intensity (Class, Mask, Item.Work.all);
            elsif (for some Book of Item.Work (2).Books => Book in Intensity_Book) then
               --  Intensity copies lines of the left channel, so both need the same windows.
               Result := Bad_Section;
               return;
            end if;
         end if;
         for K in 1 .. (if Kind = Pair then 2 else 1) loop
            Item.States (Item.Config.Elements (Index).First + K - 1).Stream := Item.Work (K);
         end loop;
      end Read_Channel_Element;

      --  Read a coupling channel: the channels it goes to, its own stream, and the gains.
      procedure Read_Coupling_Element is
         Tag   : constant Natural := Get (Reader, Data, 4);
         Index : Natural := 0;
         Lists : Natural := 0;
         Signs : Boolean;
         Step  : Long_Float;

         --  The channels of a target element; the first gain list not used yet is theirs.
         procedure Read_Target (Coupling : in out Coupling_State) is
            Wanted : constant Element_Kind := (if Flag (Reader, Data) then Pair else Single);
            Number : constant Natural := Get (Reader, Data, 4);
            Left, Right : Boolean := True;
            First  : Natural := 0;

            procedure Add (Channel : Positive) is
            begin
               Coupling.Count := Coupling.Count + 1;
               Coupling.Targets (Coupling.Count) := (Channel => Channel, List => Lists);
            end Add;
         begin
            for K in 1 .. Item.Config.Count loop
               if Item.Config.Elements (K).Kind = Wanted and then Item.Config.Elements (K).Tag = Number then
                  First := Item.Config.Elements (K).First;
               end if;
            end loop;
            if First = 0 then
               Result := Unexpected_Element;
               return;
            end if;
            if Wanted = Single then
               Add (First);
            else
               Left := Flag (Reader, Data);
               Right := Flag (Reader, Data);
               if Left or else not Right then
                  Add (First);
               end if;
               if Left and then Right then
                  Lists := Lists + 1;
               end if;
               if Right or else not Left then
                  Add (First + 1);
               end if;
            end if;
            Lists := Lists + 1;
         end Read_Target;

         --  The gain of Steps steps. No encoder needs a level this far from the channel's own.
         function Gain (Steps : Integer) return Long_Float is
         begin
            if abs (Step * Long_Float (Steps)) > 60.0 then
               Result := Bad_Scale_Factor;
               return 0.0;
            end if;
            return 2.0 ** (-Step * Long_Float (Steps));
         end Gain;

         procedure Read_Gains (Coupling : in out Coupling_State; List : Natural) is
            Stream : Channel_Stream renames Coupling.Channel.Stream;
            --  The first list has the level of the channel itself.
            Common : constant Boolean := List = 0 or else Coupling.Independent or else Flag (Reader, Data);
            Symbol : Natural;
            Steps  : Integer := 0;
            Level  : Long_Float := 1.0;
         begin
            if Common and then List > 0 then
               Get_Symbol (Reader, Data, Scale_Code, Symbol);
               Level := Gain (Symbol - 60);
            end if;
            for Group in 0 .. Stream.Window.Groups - 1 loop
               for Band in 0 .. Stream.Window.Bands - 1 loop
                  if Stream.Books (Group, Band) /= Zero_Book then
                     if not Common then
                        Get_Symbol (Reader, Data, Scale_Code, Symbol);
                        Steps := Steps + Symbol - 60;
                        --  With signs, the lowest bit is one.
                        Level := (if not Signs then Gain (Steps)
                                  elsif Steps mod 2 = 1 then -Gain ((Steps - 1) / 2)
                                  else Gain (Steps / 2));
                     end if;
                     Coupling.Gains (List, Group, Band) := Level;
                  end if;
               end loop;
            end loop;
            if Coupling.Independent then
               Coupling.Gains (List, 0, 0) := Level;
            end if;
         end Read_Gains;
      begin
         for K in 1 .. Item.Config.Couplings loop
            if Item.Config.Coupling_Tags (K) = Tag and then not Item.Couplings (K).Present then
               Index := K;
               exit;
            end if;
         end loop;
         if Index = 0 then
            Result := Unexpected_Element;
            return;
         end if;
         declare
            Coupling : Coupling_State renames Item.Couplings (Index);
         begin
            Coupling.Present := True;
            Latest := Item.Config.Count + Index;
            Coupling.Count := 0;
            Coupling.Independent := Flag (Reader, Data);
            for K in 0 .. Get (Reader, Data, 3) loop
               Read_Target (Coupling);
               if Result /= No_Problem then
                  return;
               end if;
            end loop;
            Coupling.Shaped := Flag (Reader, Data);
            Signs := Flag (Reader, Data);
            Step := 0.125 * 2.0 ** Get (Reader, Data, 2);
            Read_Stream (Reader, Data, Profile, Class, Item.Config.Compact, False, Item.Work (1), Result);
            if Result /= No_Problem then
               return;
            end if;
            Fill_Noise (Item.Seed, Class, Item.Work (1));
            if Profile = Main then
               Predict (Class, Coupling.Channel, Item.Work (1));
            end if;
            Coupling.Channel.Stream := Item.Work (1);
            for List in 0 .. Lists - 1 loop
               Read_Gains (Coupling, List);
            end loop;
         end;
      end Read_Coupling_Element;

      --  Add the lines of the dependent coupling channels that go in before (or, if Shaped, after) noise shaping.
      procedure Couple_Lines (Shaped : Boolean) is
      begin
         for Coupling of Item.Couplings.all loop
            if Coupling.Present and then not Coupling.Independent and then Coupling.Shaped = Shaped then
               for Target of Coupling.Targets (1 .. Coupling.Count) loop
                  Add_Lines (Class, Coupling.Channel.Stream, Coupling.Gains, Target.List,
                             Item.States (Target.Channel).Stream.Lines);
               end loop;
            end if;
         end loop;
      end Couple_Lines;

      procedure Finish_Lines (State : in out Channel_State) is
      begin
         if State.Stream.Window.Behind.Present then
            Predict_From_Output (Item.Long_Plan, Class, State);
         end if;
      end Finish_Lines;

      procedure Shape (State : in out Channel_State) is
      begin
         Shape_Noise (Class, Profile, State.Stream.Window, State.Stream.Shapings, State.Stream.Filters,
                      State.Stream.Lines);
      end Shape;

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

      --  Only the payloads of band replication are used.
      procedure Read_Fill_Element is
         Count   : Natural := Get (Reader, Data, 4);
         Kind    : Natural;
      begin
         if Count = 15 then
            Count := Count + Get (Reader, Data, 8) - 1;
         end if;
         if Count > 0 then
            Kind := Get (Reader, Data, 4);
            if Kind in 13 | 14 then
               if Item.Extensions = null then
                  Item.Extended := True;
               elsif Latest > 0 and then not Bits.Overrun (Reader) then
                  Replication.Read
                    (Item.Extensions (Latest), (Reader => Reader, Left => 8 * Count - 4), Data, Checked => Kind = 14);
               end if;
            end if;
            Skip (Reader, Data, 4);
            Skip_Bytes (Count - 1);
         end if;
      end Read_Fill_Element;

      procedure Synthesise_Channel (State : in out Channel_State) is
      begin
         if Profile = Scalable_Rate then
            Synthesise_Bands (Item.Long_Plan, Item.Short_Plan, State);
         else
            Synthesise (Item.Long_Plan, Item.Short_Plan, State);
         end if;
      end Synthesise_Channel;

      --  Make the output from that of the channels. Independent coupling channels are mixed into it.
      procedure Replicate is
         Channels : constant Natural := Item.Wide'Length - Item.Config.Couplings;
      begin
         for K in 1 .. Item.Config.Count loop
            declare
               Extension : Replication.Element renames Item.Extensions (K);
               First     : constant Positive := Item.Config.Elements (K).First;
            begin
               if Item.Config.Elements (K).Kind = Pair then
                  Replication.Process_Pair
                    (Extension, Item.States (First).Output, Item.States (First + 1).Output,
                     Item.Wide (First), Item.Wide (First + 1));
               elsif Widened (Item.Config) then
                  Replication.Process_Stereo
                    (Extension, Item.States (First).Output, Item.Wide (1), Item.Wide (2));
               else
                  Replication.Process (Extension, Item.States (First).Output, Item.Wide (First));
               end if;
            end;
         end loop;
         for K in Item.Couplings'Range loop
            if Item.Couplings (K).Present and then Item.Couplings (K).Independent then
               Replication.Process
                 (Item.Extensions (Item.Config.Count + K), Item.Couplings (K).Channel.Output,
                  Item.Wide (Channels + K));
               for Target of Item.Couplings (K).Targets (1 .. Item.Couplings (K).Count) loop
                  for N in Item.Wide (1)'Range loop
                     Item.Wide (Target.Channel) (N) := Item.Wide (Target.Channel) (N)
                       + Item.Couplings (K).Gains (Target.List, 0, 0) * Item.Wide (Channels + K) (N);
                  end loop;
               end loop;
            end if;
         end loop;
      end Replicate;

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
      for Coupling of Item.Couplings.all loop
         Coupling.Present := False;
      end loop;
      Bits.Start (Reader, Data, From);
      loop
         case Get (Reader, Data, 3) is
            when 0      => Read_Channel_Element (Single);
            when 1      => Read_Channel_Element (Pair);
            when 2      => Read_Coupling_Element;
            when 3      => Read_Channel_Element (Low_Frequency);
            when 4      => Skip_Data_Element;
            when 5      => Check_Program;
            when 6      => Read_Fill_Element;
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
      for Coupling of Item.Couplings.all loop
         if Coupling.Present then
            Finish_Lines (Coupling.Channel);
            Shape (Coupling.Channel);
         else
            Coupling := (others => <>);
         end if;
      end loop;
      for State of Item.States.all loop
         Finish_Lines (State);
      end loop;
      Couple_Lines (Shaped => False);
      for State of Item.States.all loop
         Shape (State);
      end loop;
      Couple_Lines (Shaped => True);
      for State of Item.States.all loop
         Synthesise_Channel (State);
      end loop;
      --  An independent coupling channel is mixed as samples. A dependent one needs its output only to predict from.
      for Coupling of Item.Couplings.all loop
         if Coupling.Present and then (Coupling.Independent or else Profile = Long_Term) then
            Synthesise_Channel (Coupling.Channel);
         end if;
         if Coupling.Present and then Coupling.Independent and then Item.Wide = null then
            for Target of Coupling.Targets (1 .. Coupling.Count) loop
               for K in Line loop
                  Item.States (Target.Channel).Mixed (K) := Item.States (Target.Channel).Mixed (K)
                    + Coupling.Gains (Target.List, 0, 0) * Coupling.Channel.Output (K);
               end loop;
            end loop;
         end if;
      end loop;
      if Item.Wide /= null then
         Replicate;
      end if;
   end Decode_Raw_Block;

   procedure Decode_Block
     (Item   : in out Decoder;
      Data   : Byte_Array;
      From   : Byte_Offset;
      Next   : out Byte_Offset;
      Result : out Problem)
   is
      Found : USAC.Problem;
   begin
      if not Item.Config.Unified then
         Decode_Raw_Block (Item, Data, From, Next, Result);
      elsif Data'Last - From >= USAC_Bits.Max_Bytes then
         Next := Data'Last + 1;
         Result := Reserved_Value;
      else
         Next := Data'Last + 1;
         USAC.Decode (Item.Unified, Data (From .. Data'Last), Found);
         Result := Problem_Of (Found);
         if Result /= No_Problem then
            USAC.Reset (Item.Unified);
         end if;
      end if;
   end Decode_Block;

   procedure Examine (Config : in out Configuration; Data : Byte_Array; From : Byte_Offset) is
      Trial  : Decoder;
      Next   : Byte_Offset;
      Result : Problem;
      Wanted : Configuration := Config;
   begin
      if Config.Band_Replication = Absent
        or else (Config.Band_Replication = Present
                 and then (Config.Parametric_Stereo /= Unknown or else Output_Channels (Config) = Config.Channels))
      then
         return;
      end if;
      Trial.Initialize_For (Config);
      Trial.Decode_Block (Data, From, Next, Result);
      if Result /= No_Problem then
         return;
      elsif Config.Band_Replication = Unknown then
         if not Trial.Extended then
            return;
         end if;
         Wanted.Band_Replication := Present;
         if Wanted.Channels = 1 then
            Trial.Initialize_For (Wanted);
            Trial.Decode_Block (Data, From, Next, Result);
         end if;
      end if;
      if Widened (Wanted) and then Replication.Laid_Out (Trial.Extensions (1)) then
         Wanted.Parametric_Stereo := (if Replication.Has_Stereo (Trial.Extensions (1)) then Present else Absent);
      end if;
      Config := Wanted;
   end Examine;

end Audiolib.Internal.AAC;
