with Ada.Numerics.Long_Elementary_Functions;
with Audiolib.Internal.AAC_Tables;
with Audiolib.Internal.USAC_Tables;

package body Audiolib.Internal.USAC_Spectrum is

   use Ada.Numerics.Long_Elementary_Functions;
   use Interfaces;
   use USAC_Bits;

   package T renames Audiolib.Internal.USAC_Tables;

   procedure Make_Bands (Rate : Positive; Lines : Frame_Lines; Long, Short : out Band_Layout) is
      use AAC_Tables;
      Class : constant Rate_Class :=
        (if Rate >= 75_132 then 9 elsif Rate >= 55_426 then 10 elsif Rate >= 46_009 then 0
         elsif Rate >= 37_566 then 1 elsif Rate >= 27_713 then 2 elsif Rate >= 23_004 then 3
         elsif Rate >= 18_783 then 4 elsif Rate >= 13_856 then 5 elsif Rate >= 11_502 then 6
         elsif Rate >= 9_391 then 7 else 8);

      --  A core of 768 lines has the bands of one of 1024, cut off at its end.
      procedure Add (Result : in out Band_Layout; Edge, Last : Natural) is
      begin
         if Result.Ends (Result.Count) < Last then
            Result.Count := Result.Count + 1;
            Result.Ends (Result.Count) := Natural'Min (Edge, Last);
         end if;
      end Add;
   begin
      Long := (others => <>);
      Short := (others => <>);
      for B in 1 .. Long_Count (Class) loop
         Add (Long, Long_Bands (Class, B), Lines);
      end loop;
      for B in 1 .. Short_Count (Class) loop
         Add (Short, Short_Bands (Class, B), Lines / 8);
      end loop;
      Long.Shaping_Limit :=
        Natural'Min (Long.Count,
                     (case Class is when 0 => 40, when 1 => 42, when 2 => 51, when 3 | 4 => 47, when 5 .. 7 => 43,
                                    when 8 => 40, when 9 => 31, when 10 => 34));
      Short.Shaping_Limit :=
        Natural'Min (Short.Count, (case Class is when 0 .. 2 => 14, when 3 .. 8 => 15, when 9 => 9, when 10 => 10));
   end Make_Bands;

   procedure Read_Layout
     (Bits        : in out USAC_Bits.Reader;
      Data        : Byte_Array;
      Long_Bands  : Natural;
      Short_Bands : Natural;
      Result      : out Window_Layout;
      Valid       : out Boolean)
   is
      Bands : Natural;
   begin
      Result := (others => <>);
      Result.Kind := Window_Kind'Val (Get (Bits, Data, 2));
      Result.Shape := Window_Shape'Val (Get (Bits, Data, 1));
      Bands := Get (Bits, Data, (if Result.Kind = Eight_Short then 4 else 6));
      if Result.Kind = Eight_Short then
         for Window in 1 .. 7 loop
            if Flag (Bits, Data) then
               Result.Sizes (Result.Groups) := Result.Sizes (Result.Groups) + 1;
            else
               Result.Groups := Result.Groups + 1;
               Result.Sizes (Result.Groups) := 1;
            end if;
         end loop;
      end if;
      Valid := Bands <= (if Result.Kind = Eight_Short then Short_Bands else Long_Bands);
      Result.Bands := (if Valid then Bands else 0);
   end Read_Layout;

   procedure Fit (Context : in out Coder_Context; Lines : Positive; Reset : Boolean) is
      Before : constant Magnitude_List := Context.Sizes;
   begin
      if Reset then
         Context.Sizes := [others => 0];
      elsif Lines /= Context.Lines then
         Context.Sizes := [others => 0];
         for I in 0 .. Lines / 2 - 1 loop
            Context.Sizes (I) := Before (I * Context.Lines / Lines);
         end loop;
      end if;
      Context.Lines := Lines;
   end Fit;

   procedure Read_Window
     (Bits    : in out USAC_Bits.Reader;
      Data    : Byte_Array;
      Context : in out Coder_Context;
      Coded   : Natural;
      Levels  : out Level_List;
      Valid   : out Boolean)
   is
      Quarter : constant := 2 ** 14;
      Escape  : constant := 16;
      Pairs   : constant Natural := Context.Lines / 2;
      Before  : constant Magnitude_List := Context.Sizes;
      Now     : Magnitude_List := [others => 0];
      Low     : Natural := 0;
      High    : Natural := 4 * Quarter - 1;
      Value   : Natural;

      --  The next bit, or zero behind the end: the coder reads up to 14 bits more than it uses.
      Ahead : Natural := 0;
      function Next_Bit return Natural is
      begin
         if Left (Bits) = 0 then
            Ahead := Ahead + 1;
            return 0;
         end if;
         return Get (Bits, Data, 1);
      end Next_Bit;

      --  Narrow the interval to the part between two cumulative frequencies.
      procedure Narrow (Above, Below : Natural) is
         Width : constant Natural := High - Low + 1;
      begin
         High := Low + Width * Above / Quarter - 1;
         Low := Low + Width * Below / Quarter;
         loop
            if High < 2 * Quarter then
               null;
            elsif Low >= 2 * Quarter then
               Value := Value - 2 * Quarter;
               Low := Low - 2 * Quarter;
               High := High - 2 * Quarter;
            elsif Low >= Quarter and then High < 3 * Quarter then
               Value := Value - Quarter;
               Low := Low - Quarter;
               High := High - Quarter;
            else
               exit;
            end if;
            Low := 2 * Low;
            High := 2 * High + 1;
            Value := 2 * Value + Next_Bit;
         end loop;
      end Narrow;

      function Place return Natural is (((Value - Low + 1) * Quarter - 1) / (High - Low + 1));

      --  The model of a context: its own when it is listed, otherwise that of the range it falls in.
      function Model_Of (State : Natural) return Natural is
         First : Integer := -1;
         Last  : Natural := T.Listed_Contexts'Last;
         Mid   : Natural;
      begin
         while Last - First > 1 loop
            Mid := First + (Last - First) / 2;
            if Long_Long_Integer (State) < T.Listed_Contexts (Mid) / 256 then
               Last := Mid;
            elsif Long_Long_Integer (State) > T.Listed_Contexts (Mid) / 256 then
               First := Mid;
            else
               return Natural (T.Listed_Contexts (Mid) mod 256);
            end if;
         end loop;
         return T.Range_Models (Last);
      end Model_Of;

      State  : Natural := Before (0) * 2 ** 12;
      Index  : Natural := 0;
   begin
      Levels := [others => 0];
      Valid := True;
      Context.Sizes := [others => 0];
      Context.Sizes (0 .. Pairs - 1) := [others => 1];
      if Coded = 0 then
         return;
      end if;
      Value := 0;
      for K in 1 .. 16 loop
         Value := 2 * Value + Next_Bit;
      end loop;
      while Index < Coded / 2 loop
         State := (State / 16 + (if Index + 1 < Pairs then Before (Index + 1) else 0) * 2 ** 12) / 16 * 16
           + Now (Index - 1);
         declare
            Quiet  : constant Boolean :=
              Index > 3 and then Now (Index - 1) + Now (Index - 2) + Now (Index - 3) < 5;
            Extra  : Natural := 0;   --  the pairs of less significant bits
            Symbol : Natural;
            Model  : Natural;
            Cut    : Natural;
            A, B   : Natural;
         begin
            loop
               Model := Model_Of (State + (if Quiet then 2 ** 16 else 0) + Natural'Min (Extra, 7) * 2 ** 17);
               Cut := Place;
               Symbol := 0;
               while Symbol < Escape and then T.Pair_Models (Model, Symbol) > Cut loop
                  Symbol := Symbol + 1;
               end loop;
               Narrow ((if Symbol = 0 then Quarter else T.Pair_Models (Model, Symbol - 1)),
                       T.Pair_Models (Model, Symbol));
               exit when Symbol < Escape;
               Extra := Extra + 1;
               if Extra > 20 then
                  Valid := False;
                  return;
               end if;
            end loop;
            exit when Symbol = 0 and then Extra > 0;   --  only zeros follow
            A := Symbol mod 4;
            B := Symbol / 4;
            for K in 1 .. Extra loop
               Model := (if A = 0 then 1 elsif B = 0 then 0 else 2);
               Cut := Place;
               Symbol := 0;
               while Symbol < 3 and then T.Bit_Models (Model, Symbol) > Cut loop
                  Symbol := Symbol + 1;
               end loop;
               Narrow ((if Symbol = 0 then Quarter else T.Bit_Models (Model, Symbol - 1)),
                       T.Bit_Models (Model, Symbol));
               A := 2 * A + Symbol mod 2;
               B := 2 * B + Symbol / 2;
            end loop;
            Levels (Levels'First + 2 * Index) := A;
            Levels (Levels'First + 2 * Index + 1) := B;
            Now (Index) := Natural'Min (A + B + 1, 15);
         end;
         Index := Index + 1;
      end loop;
      for K in 0 .. Index - 1 loop
         Context.Sizes (K) := Now (K);
      end loop;
      if Ahead > 14 then
         Valid := False;
         return;
      end if;
      Skip (Bits, Ahead - 14);
      for Level of Levels (Levels'First .. Levels'First + 2 * Index - 1) loop
         if Level /= 0 and then not Flag (Bits, Data) then
            Level := -Level;
         end if;
      end loop;
      Valid := not Bits.Overrun;
   end Read_Window;

   function Random_Sign (Seed : in out Interfaces.Unsigned_32) return Long_Float is
   begin
      Seed := Seed * 69_069 + 5;
      return (if (Seed and 16#1_0000#) /= 0 then -1.0 else 1.0);
   end Random_Sign;

   --  The powers 4/3 of small levels.
   type Power_Table is array (0 .. 1_023) of Long_Float;
   function Make_Powers return Power_Table is
      Result : Power_Table;
   begin
      for I in Result'Range loop
         Result (I) := Long_Float (I) ** (4.0 / 3.0);
      end loop;
      return Result;
   end Make_Powers;
   Powers : constant Power_Table := Make_Powers;

   procedure Scale_Lines
     (Layout : Window_Layout;
      Bands  : Band_Layout;
      Size   : Positive;
      Levels : Level_List;
      Scales : Scale_Table;
      Filled : Boolean;
      Level  : Natural;
      Offset : Natural;
      Seed   : in out Interfaces.Unsigned_32;
      Lines  : out Real_Array)
   is
      Noise   : constant Long_Float := (if Level = 0 then 0.0 else 2.0 ** ((Long_Float (Level) - 14.0) / 3.0));
      Quietly : constant Natural := (if Layout.Kind = Eight_Short then 20 else 160) * Size
                                      / (if Layout.Kind = Eight_Short then 128 else 1_024);
      First   : Natural := 0;   --  the first window of the group
   begin
      Lines := [others => 0.0];
      for Group in 1 .. Layout.Groups loop
         for Band in 1 .. Layout.Bands loop
            declare
               Low   : constant Natural := Bands.Ends (Band - 1);
               High  : constant Natural := Bands.Ends (Band) - 1;
               Empty : constant Boolean :=
                 (for all W in First .. First + Layout.Sizes (Group) - 1 =>
                    (for all K in Low .. High => Levels (W * Size + K) = 0));
               Scale : constant Long_Float :=
                 2.0 ** (0.25 * Long_Float (Scales (Group, Band) - 100
                                            + (if Filled and then Empty then Offset - 16 else 0)));
               Value : Integer;
            begin
               for W in First .. First + Layout.Sizes (Group) - 1 loop
                  for K in W * Size + Low .. W * Size + High loop
                     Value := Levels (K);
                     if Value = 0 then
                        if Filled and then Low >= Quietly then
                           Lines (K) := Random_Sign (Seed) * Noise * Scale;
                        end if;
                     else
                        Lines (K) := Scale
                          * (if abs Value in Powers'Range then Powers (abs Value)
                             else Long_Float (Integer'Min (abs Value, 8_191)) ** (4.0 / 3.0));
                        if Value < 0 then
                           Lines (K) := -Lines (K);
                        end if;
                     end if;
                  end loop;
               end loop;
            end;
         end loop;
         First := First + Layout.Sizes (Group);
      end loop;
   end Scale_Lines;

   procedure Read_Shaping
     (Bits   : in out USAC_Bits.Reader;
      Data   : Byte_Array;
      Layout : Window_Layout;
      Bands  : Band_Layout;
      Result : out Shaping)
   is
      Short : constant Boolean := Layout.Kind = Eight_Short;
   begin
      Result := (Used => True, others => <>);
      for W in 0 .. Windows (Layout) - 1 loop
         declare
            Count     : constant Natural := Get (Bits, Data, (if Short then 1 else 2));
            Precision : Natural := 3;
            Top       : Natural := Bands.Count;
         begin
            if Count > 0 then
               Precision := 3 + Get (Bits, Data, 1);
            end if;
            for F in 1 .. Count loop
               declare
                  Filter : Shaping_Filter renames Result.Filters (W, F);
                  Width  : Positive;
                  Code   : Integer;
                  Reflection : Long_Float;
                  Before : Coefficient_List;
               begin
                  Filter.High := Top;
                  Top := Integer'Max (0, Top - Get (Bits, Data, (if Short then 4 else 6)));
                  Filter.Low := Top;
                  Filter.Order := Get (Bits, Data, (if Short then 3 else 4));
                  if Filter.Order > 0 then
                     Filter.Downward := Flag (Bits, Data);
                     Width := Precision - Get (Bits, Data, 1);
                     for M in 1 .. Filter.Order loop
                        Code := Get (Bits, Data, Width);
                        if Code >= 2 ** (Width - 1) then
                           Code := Code - 2 ** Width;
                        end if;
                        Reflection :=
                          Sin (Long_Float (Code) * Ada.Numerics.Pi / 2.0
                               / (Long_Float (2 ** (Precision - 1)) + (if Code >= 0 then -0.5 else 0.5)));
                        --  From reflection coefficients to the taps of a direct filter.
                        Before := Filter.Taps;
                        for I in 1 .. M - 1 loop
                           Filter.Taps (I) := Before (I) + Reflection * Before (M - I);
                        end loop;
                        Filter.Taps (M) := Reflection;
                     end loop;
                  end if;
               end;
            end loop;
         end;
      end loop;
   end Read_Shaping;

   procedure Shape
     (Item : Shaping; Layout : Window_Layout; Bands : Band_Layout; Size : Positive; Lines : in out Real_Array)
   is
      Limit : constant Natural := Natural'Min (Layout.Bands, Bands.Shaping_Limit);
   begin
      if not Item.Used then
         return;
      end if;
      for W in 0 .. Windows (Layout) - 1 loop
         for F in Item.Filters'Range (2) loop
            declare
               Filter : Shaping_Filter renames Item.Filters (W, F);
               Low    : constant Natural := Bands.Ends (Natural'Min (Filter.Low, Limit));
               Count  : constant Integer := Bands.Ends (Natural'Min (Filter.High, Limit)) - Low;
               Step   : constant Integer := (if Filter.Downward then -1 else 1);
               Place  : Integer := W * Size + (if Filter.Downward then Low + Count - 1 else Low);
               Sum    : Long_Float;
            begin
               if Filter.Order > 0 then
                  for N in 0 .. Count - 1 loop
                     Sum := Lines (Place);
                     for M in 1 .. Natural'Min (N, Filter.Order) loop
                        Sum := Sum - Filter.Taps (M) * Lines (Place - M * Step);
                     end loop;
                     Lines (Place) := Sum;
                     Place := Place + Step;
                  end loop;
               end if;
            end;
         end loop;
      end loop;
   end Shape;

   procedure Read_Stereo
     (Bits        : in out USAC_Bits.Reader;
      Data        : Byte_Array;
      Layout      : Window_Layout;
      Bands       : Natural;
      Independent : Boolean;
      Predict     : Boolean;
      Last_Real   : in out Earlier_Factors;
      Last_Other  : in out Earlier_Factors;
      Result      : out Stereo;
      Valid       : out Boolean)
   is
      In_Time   : Boolean := False;
      Real_Last : Integer;
      Else_Last : Integer;

      --  A factor: the difference from Base, coded like that of scale factors with the opposite sign.
      function Factor (Base : Integer) return Integer is
         Value : constant Integer := Base + 60 - Symbol (Bits, Data, AAC_Tables.Scale_Code);
      begin
         if Value not in -8_192 .. 8_191 then
            Valid := False;
            return 0;
         end if;
         return Value;
      end Factor;
   begin
      Valid := True;
      Result := (Kind => Stereo_Kind'Val (Get (Bits, Data, 2)), Bands => Bands, others => <>);
      case Result.Kind is
         when Apart =>
            null;
         when All_Together =>
            Result.Together := [others => [others => True]];
         when Some_Together =>
            for Group in 1 .. Layout.Groups loop
               for Band in 1 .. Bands loop
                  Result.Together (Group, Band) := Flag (Bits, Data);
               end loop;
            end loop;
         when Predicted =>
            if not Predict then
               Valid := False;
               return;
            end if;
            if Flag (Bits, Data) then
               Result.Together := [others => [others => True]];
            else
               for Group in 1 .. Layout.Groups loop
                  for Band in 1 .. Bands loop
                     Result.Together (Group, Band) :=
                       (if Band mod 2 = 1 then Flag (Bits, Data) else Result.Together (Group, Band - 1));
                  end loop;
               end loop;
            end if;
            Result.From_Sides := Flag (Bits, Data);
            Result.Quadrature := Flag (Bits, Data);
            if not Independent then
               if Result.Quadrature then
                  Result.Previous := Flag (Bits, Data);
               end if;
               In_Time := Flag (Bits, Data);
            end if;
            for Group in 1 .. Layout.Groups loop
               for Band in 1 .. Bands loop
                  if Band mod 2 = 0 then
                     Result.Real_Part (Group, Band) := Result.Real_Part (Group, Band - 1);
                     Result.Imaginary (Group, Band) := Result.Imaginary (Group, Band - 1);
                  elsif Result.Together (Group, Band) then
                     Real_Last := (if In_Time then Last_Real (Band)
                                   elsif Band > 1 then Result.Real_Part (Group, Band - 1) else 0);
                     Else_Last := (if In_Time then Last_Other (Band)
                                   elsif Band > 1 then Result.Imaginary (Group, Band - 1) else 0);
                     Result.Real_Part (Group, Band) := Factor (Real_Last);
                     if Result.Quadrature then
                        Result.Imaginary (Group, Band) := Factor (Else_Last);
                     end if;
                  end if;
               end loop;
               for Band in 1 .. Max_Bands loop
                  Last_Real (Band) := (if Band <= Bands then Result.Real_Part (Group, Band) else 0);
                  Last_Other (Band) := (if Band <= Bands then Result.Imaginary (Group, Band) else 0);
               end loop;
            end loop;
      end case;
      if Result.Kind /= Predicted then
         Last_Real := [others => 0];
         Last_Other := [others => 0];
      end if;
      Valid := Valid and then not Bits.Overrun;
   end Read_Stereo;

   procedure Join
     (Item         : Stereo;
      Layout       : Window_Layout;
      Bands        : Band_Layout;
      Size         : Positive;
      Before       : Real_Array;
      Before_Shape : Window_Shape;
      Left, Right  : in out Real_Array)
   is
      --  The sum, or with From_Sides the difference, that the prediction starts from.
      Base  : Real_Array (Left'Range) := [others => 0.0];
      Other : Real_Array (Left'Range) := [others => 0.0];   --  the sine spectrum that belongs to it

      type Seven is array (0 .. 6) of Long_Float;

      --  Add the filtered window From .. From + Size - 1 of Source to Other from To on. Lines beyond either end are
      --  the mirror image of those within. Even lines are multiplied by Even.
      procedure Add_Filtered (Source : Real_Array; From, To : Natural; Taps : Seven; Even : Long_Float) is
         Sum   : Long_Float;
         Place : Integer;
      begin
         for K in 0 .. Size - 1 loop
            Sum := 0.0;
            for Tap in Taps'Range loop
               Place := K + 3 - Tap;
               if Place < 0 then
                  Place := -1 - Place;
               elsif Place >= Size then
                  Place := 2 * Size - 1 - Place;
               end if;
               Sum := Sum + Taps (Tap) * Source (From + Place);
            end loop;
            Other (To + K) := Other (To + K) + (if K mod 2 = 0 then Even * Sum else Sum);
         end loop;
      end Add_Filtered;

      Sign  : constant Long_Float := (if Item.From_Sides then -1.0 else 1.0);
      First : Natural := 0;
   begin
      if Item.Kind = Apart then
         return;
      elsif Item.Kind = Predicted and then Item.Quadrature then
         for K in Base'Range loop
            Base (K) := 0.5 * (Left (K) + Sign * Right (K));
         end loop;
         for Group in 1 .. Layout.Groups loop
            for W in First .. First + Layout.Sizes (Group) - 1 loop
               for Band in 1 .. Item.Bands loop
                  if Item.Together (Group, Band) then
                     for K in W * Size + Bands.Ends (Band - 1) .. W * Size + Bands.Ends (Band) - 1 loop
                        Base (K) := Left (K);
                     end loop;
                  end if;
               end loop;
            end loop;
            First := First + Layout.Sizes (Group);
         end loop;
         for W in 0 .. Windows (Layout) - 1 loop
            declare
               Kind   : constant Natural :=
                 (case Layout.Kind is when Long | Eight_Short => 0, when Long_Start => 1, when Long_Stop => 2,
                                      when Stop_Start => 3);
               Rising : constant Natural := Window_Shape'Pos (if W = 0 then Before_Shape else Layout.Shape);
               Shapes : constant Natural := 2 * Rising + Window_Shape'Pos (Layout.Shape);
            begin
               Add_Filtered (Base, W * Size, W * Size, [for I in 0 .. 6 => T.Quadrature_Now (Kind, Shapes, I)], 1.0);
               if W > 0 or else Item.Previous then
                  declare
                     Taps : constant Seven := [for I in 0 .. 6 => T.Quadrature_Before (Kind >= 2, Rising, I)];
                  begin
                     if W = 0 then
                        Add_Filtered (Before, 0, 0, Taps, -1.0);
                     else
                        Add_Filtered (Base, (W - 1) * Size, W * Size, Taps, -1.0);
                     end if;
                  end;
               end if;
            end;
         end loop;
      end if;

      First := 0;
      for Group in 1 .. Layout.Groups loop
         for Band in 1 .. Item.Bands loop
            if Item.Together (Group, Band) then
               declare
                  Real_Factor  : constant Long_Float := 0.1 * Long_Float (Item.Real_Part (Group, Band));
                  Other_Factor : constant Long_Float := 0.1 * Long_Float (Item.Imaginary (Group, Band));
                  A, B         : Long_Float;
               begin
                  for W in First .. First + Layout.Sizes (Group) - 1 loop
                     for K in W * Size + Bands.Ends (Band - 1) .. W * Size + Bands.Ends (Band) - 1 loop
                        A := Left (K);
                        B := Right (K) - Real_Factor * A - Other_Factor * Other (K);
                        Left (K) := A + B;
                        Right (K) := Sign * (A - B);
                     end loop;
                  end loop;
               end;
            end if;
         end loop;
         First := First + Layout.Sizes (Group);
      end loop;
   end Join;

end Audiolib.Internal.USAC_Spectrum;
