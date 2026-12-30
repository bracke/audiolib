package body Audiolib.Internal.Encoders.ALAC is

   use Interfaces;

   procedure Free is new Ada.Unchecked_Deallocation (Buffers.Integer_Samples, Samples_Access);

   function Shift_Right_Arithmetic (Value : Integer_64; Amount : Natural) return Integer_64
     with Import, Convention => Intrinsic;
   function Shift_Left (Value : Integer_64; Amount : Natural) return Integer_64
     with Import, Convention => Intrinsic;

   --  The constants of the entropy code, as in the configuration.
   First_Mean    : constant := 10;
   Mean_Factor   : constant := 40;
   Max_Parameter : constant := 14;

   --  The fractional bits of the prediction weights, and the first weights.
   Weight_Bits : constant := 9;
   First_Weights : constant Weight_Array := [160, -190, 170, -130, others => 0];

   --  The number of one bits that announces a value stored without coding.
   Escape_Ones : constant := 9;

   --  The number that the low Width bits of Value are in two's complement.
   function Wrapped (Value : Integer_64; Width : Positive) return Integer_64 is
     (Shift_Right_Arithmetic (Shift_Left (Value, 64 - Width), 64 - Width))
     with Inline;

   overriding procedure Finalize (Item : in out ALAC_Encoder) is
   begin
      for K in Room_Pair'Range loop
         Free (Item.Upper (K));
         Free (Item.Lower (K));
         for O in Order_Choice loop
            Free (Item.Errors (O) (K));
         end loop;
      end loop;
   end Finalize;

   overriding procedure Configure (Item : in out ALAC_Encoder; Want : Plan) is
      Last : constant Natural := Want.Block_Frames - 1;
   begin
      Finalize (Item);
      Item.Want := Want;
      for K in Room_Pair'Range loop
         Item.Upper (K) := new Buffers.Integer_Samples'(0 .. Last => 0);
         Item.Lower (K) := new Buffers.Integer_Samples'(0 .. Last => 0);
         for O in Order_Choice loop
            Item.Errors (O) (K) := new Buffers.Integer_Samples'(0 .. Last => 0);
         end loop;
      end loop;
      Item.Weights := [others => [others => First_Weights]];
      Item.Largest := 0;
      Item.Bytes := 0;
      Item.Total := 0;
   end Configure;

   --  Write what prediction leaves of the samples Data, of Width bits, into Into. Weights follow the sound as they do
   --  in the decoder.
   procedure Predict
     (Data    : Buffers.Integer_Samples;
      Order   : Positive;
      Width   : Positive;
      Weights : in out Weight_Array;
      Into    : out Buffers.Integer_Samples)
   is
      Base, Sum, Error, Offset, Step : Integer_64;
   begin
      Into (0) := Data (0);
      for N in 1 .. Natural'Min (Order, Data'Last) loop
         Into (N) := Integer_32 (Wrapped (Integer_64 (Data (N)) - Integer_64 (Data (N - 1)), Width));
      end loop;
      for N in Order + 1 .. Data'Last loop
         Base := Integer_64 (Data (N - Order - 1));
         Sum := 2 ** (Weight_Bits - 1);
         for K in 0 .. Order - 1 loop
            Sum := Sum + Weights (K) * (Integer_64 (Data (N - 1 - K)) - Base);
         end loop;
         Error := Wrapped
           (Integer_64 (Data (N)) - Base - Shift_Right_Arithmetic (Wrapped (Sum, 32), Weight_Bits), Width);
         Into (N) := Integer_32 (Error);
         if Error /= 0 then
            Step := (if Error > 0 then 1 else -1);
            for K in reverse 0 .. Order - 1 loop
               Offset := Base - Integer_64 (Data (N - 1 - K));
               if Offset /= 0 then
                  Weights (K) := Wrapped (Weights (K) - (if Offset > 0 then Step else -Step), 16);
                  Error := Error - Integer_64 (Order - K) * Shift_Right_Arithmetic (Step * abs Offset, Weight_Bits);
               end if;
               exit when Step * Error <= 0;
            end loop;
         end if;
      end loop;
   end Predict;

   --  The position of the highest one bit of Value.
   function Log_2 (Value : Unsigned_32) return Natural
     with Pre => Value > 0
   is
      Left   : Unsigned_32 := Value;
      Result : Natural := 0;
   begin
      while Left > 1 loop
         Left := Shift_Right (Left, 1);
         Result := Result + 1;
      end loop;
      return Result;
   end Log_2;

   --  Write a number: how many times it holds Unit in ones, then the rest in Parameter bits, of which the last is
   --  absent when the rest is 0. Numbers of nine Units and more are written in Escape_Bits bits.
   procedure Put_Number
     (Value : Unsigned_32; Parameter : Positive; Unit : Unsigned_32; Escape_Bits : Positive;
      Output : in out Bit_Writers.Writer)
   is
      Ones : constant Unsigned_32 := Value / Unit;
      Rest : constant Unsigned_32 := Value mod Unit;
   begin
      if Ones >= Escape_Ones then
         Output.Put_Run (Escape_Ones, One => True);
         Output.Put (Unsigned_64 (Value), Escape_Bits);
         return;
      end if;
      Output.Put_Run (Natural (Ones), One => True);
      Output.Put (0, 1);
      if Rest = 0 then
         Output.Put (0, Parameter - 1);
      else
         Output.Put (Unsigned_64 (Rest + 1), Parameter);
      end if;
   end Put_Number;

   --  Write the errors Data of Width bits.
   procedure Put_Errors
     (Data : Buffers.Integer_Samples; Width : Positive; Output : in out Bit_Writers.Writer)
   is
      Mean   : Unsigned_32 := First_Mean;
      Biased : Unsigned_32 := 0;  --  1 after a run of zeros: the next value is not 0, and one less is stored
      K      : Positive;
      Number : Unsigned_32;
      Folded : Unsigned_32;
      Next   : Natural := Data'First;
      Run    : Natural;
   begin
      while Next <= Data'Last loop
         K := Positive'Min (Log_2 (Shift_Right (Mean, 9) + 3), Max_Parameter);
         --  Odd numbers are negative.
         Folded := (if Data (Next) >= 0 then 2 * Unsigned_32 (Data (Next))
                    else Unsigned_32 (2 * abs Integer_64 (Data (Next)) - 1));
         Number := Folded - Biased;
         Put_Number (Number, K, 2 ** K - 1, Width, Output);
         Next := Next + 1;
         Mean := (if Number > 16#FFFF# then 16#FFFF#
                  else Mean_Factor * Folded + Mean - Shift_Right (Mean_Factor * Mean, 9));
         Biased := 0;
         if Mean < 128 and then Next <= Data'Last then
            K := (if Mean = 0 then 8 else 7 - Log_2 (Mean)) + Natural (Shift_Right (Mean + 16, 6));
            Run := 0;
            while Run < 65_535 and then Next + Run <= Data'Last and then Data (Next + Run) = 0 loop
               Run := Run + 1;
            end loop;
            Put_Number (Unsigned_32 (Run), K, (2 ** K - 1) and (2 ** Max_Parameter - 1), 16, Output);
            Next := Next + Run;
            Biased := (if Run >= 65_535 then 0 else 1);
            Mean := 0;
         end if;
      end loop;
   end Put_Errors;

   Weight_Shift : constant := 2;

   --  How to code an element.
   type Element_Plan is record
      Weight   : Integer_64 := 0;
      Low_Bits : Natural := 0;
      Cost     : Long_Long_Integer := Long_Long_Integer'Last;
   end record;

   type Order_Pair is array (1 .. 2) of Order_Choice;

   --  Split the samples of the channels First .. First + Count - 1 as Choice says: Upper gets the two signals, Lower
   --  the uncoded bits.
   procedure Split
     (Item : in out ALAC_Encoder; Input : Channel_Rooms; First : Channel_Index; Count : Positive; Frames : Positive;
      Choice : Element_Plan)
   is
      High : array (1 .. 2) of Integer_64 := [others => 0];
      Gap  : Integer_64;
   begin
      for N in 0 .. Frames - 1 loop
         for C in 1 .. Count loop
            High (C) := Integer_64 (Input (First + C - 1).Integers (N));
            Item.Lower (C) (N) := Integer_32 (High (C) mod 2 ** Choice.Low_Bits);
            High (C) := Shift_Right_Arithmetic (High (C), Choice.Low_Bits);
         end loop;
         if Choice.Weight /= 0 then
            Gap := High (1) - High (2);
            High (1) := High (2) + Shift_Right_Arithmetic (Choice.Weight * Gap, Weight_Shift);
            High (2) := Gap;
         end if;
         for C in 1 .. Count loop
            Item.Upper (C) (N) := Integer_32 (High (C));
         end loop;
      end loop;
   end Split;

   --  Write the element of the channels from First on, a single channel or a pair.
   procedure Encode_Element
     (Item : in out ALAC_Encoder; Input : Channel_Rooms; First : Channel_Index; Count : Positive; Frames : Positive;
      Output : in out Bit_Writers.Writer)
   is
      Bits    : Positive renames Item.Want.Bits;
      Partial : constant Boolean := Frames /= Item.Want.Block_Frames;
      Best    : Element_Plan;
      Chosen  : Order_Pair := [others => Eight];
      After   : array (1 .. 2) of Weights_By_Order;
      Raw     : constant Long_Long_Integer :=
        Long_Long_Integer (Frames) * Long_Long_Integer (Count) * Long_Long_Integer (Bits);

      function Width_Of (Choice : Element_Plan) return Positive is (Bits - Choice.Low_Bits + Count - 1);

      --  Predict the signals of Choice and say what coding them takes.
      procedure Measure (Choice : in out Element_Plan; Into : out Order_Pair) is
         Counter : Bit_Writers.Writer;
         Least   : Long_Long_Integer;
      begin
         Split (Item, Input, First, Count, Frames, Choice);
         Choice.Cost := 16 + Long_Long_Integer (Frames) * Long_Long_Integer (Count * Choice.Low_Bits);
         Into := [others => Eight];
         for C in 1 .. Count loop
            After (C) := Item.Weights (First + C - 1);
            Least := Long_Long_Integer'Last;
            for O in reverse Order_Choice loop
               Predict (Item.Upper (C) (0 .. Frames - 1), Orders (O), Width_Of (Choice), After (C) (O),
                        Item.Errors (O) (C) (0 .. Frames - 1));
               Counter.Start (Count_Only => True);
               Put_Errors (Item.Errors (O) (C) (0 .. Frames - 1), Width_Of (Choice), Counter);
               if Counter.Length_In_Bits + Long_Long_Integer (16 * Orders (O) + 16) < Least then
                  Least := Counter.Length_In_Bits + Long_Long_Integer (16 * Orders (O) + 16);
                  Into (C) := O;
               end if;
               exit when Item.Want.Effort = Fast;
            end loop;
            Choice.Cost := Choice.Cost + Least;
         end loop;
      end Measure;

      Tried : Element_Plan;
   begin
      Output.Put (0, 4 + 12);
      Output.Put (Boolean'Pos (Partial), 1);
      for Low in 0 .. 2 loop
         --  Depths of 24 bits are tried with and without uncoded bits, larger ones have two bytes of them.
         if (Bits <= 20 and then Low = 0) or else (Bits = 24 and then Low <= 1) or else (Bits = 32 and then Low = 2)
         then
            for W in Integer_64 range 0 .. (if Count = 1 then 0 else 4) loop
               if Item.Want.Effort /= Fast or else W in 0 | 2 then
                  Tried := (Weight => W, Low_Bits => 8 * Low, Cost => 0);
                  declare
                     Orders_Tried : Order_Pair;
                  begin
                     Measure (Tried, Orders_Tried);
                     if Tried.Cost < Best.Cost then
                        Best := Tried;
                        Chosen := Orders_Tried;
                     end if;
                  end;
               end if;
            end loop;
         end if;
      end loop;
      if Best.Cost >= Raw then
         Output.Put (0, 2);
         Output.Put (1, 1);
         if Partial then
            Output.Put (Unsigned_64 (Frames), 32);
         end if;
         for N in 0 .. Frames - 1 loop
            for C in 1 .. Count loop
               Output.Put_Signed (Integer_64 (Input (First + C - 1).Integers (N)), Bits);
            end loop;
         end loop;
         return;
      end if;
      Output.Put (Unsigned_64 (Best.Low_Bits / 8), 2);
      Output.Put (0, 1);
      if Partial then
         Output.Put (Unsigned_64 (Frames), 32);
      end if;
      declare
         Same : Order_Pair;
      begin
         --  The signals of the plan chosen last may be those of another.
         Measure (Best, Same);
         pragma Assert (Same = Chosen);
      end;
      Output.Put (Weight_Shift, 8);
      Output.Put_Signed (Best.Weight, 8);
      for C in 1 .. Count loop
         Output.Put (0, 4);
         Output.Put (Weight_Bits, 4);
         Output.Put (4, 3);
         Output.Put (Unsigned_64 (Orders (Chosen (C))), 5);
         for K in 0 .. Orders (Chosen (C)) - 1 loop
            Output.Put_Signed (Item.Weights (First + C - 1) (Chosen (C)) (K), 16);
         end loop;
      end loop;
      if Best.Low_Bits > 0 then
         for N in 0 .. Frames - 1 loop
            for C in 1 .. Count loop
               Output.Put (Unsigned_64 (Item.Lower (C) (N)), Best.Low_Bits);
            end loop;
         end loop;
      end if;
      for C in 1 .. Count loop
         Put_Errors (Item.Errors (Chosen (C)) (C) (0 .. Frames - 1), Width_Of (Best), Output);
         Item.Weights (First + C - 1) := After (C);
      end loop;
   end Encode_Element;

   overriding procedure Encode
     (Item   : in out ALAC_Encoder;
      Input  : Channel_Rooms;
      Frames : Positive;
      Output : in out Bit_Writers.Writer)
   is
      --  The elements by the number of channels: C a single channel, P a pair, L the low frequencies.
      Elements : constant String :=
        (case Input'Length is
            when 1 => "C", when 2 => "P", when 3 => "CP", when 4 => "CPC", when 5 => "CPP", when 6 => "CPPL",
            when 7 => "CPPCL", when others => "CPPPL");
      Next : Channel_Index := Input'First;
      Size : Natural;
   begin
      for E of Elements loop
         Output.Put ((case E is when 'C' => 0, when 'P' => 1, when others => 3), 3);
         Encode_Element (Item, Input, Next, (if E = 'P' then 2 else 1), Frames, Output);
         Next := Next + (if E = 'P' then 2 else 1);
      end loop;
      Output.Put (7, 3);
      Output.Align;
      Size := Natural (Output.Length_In_Bits / 8);
      Item.Largest := Natural'Max (Item.Largest, Size);
      Item.Bytes := Item.Bytes + Long_Long_Integer (Size);
      Item.Total := Item.Total + Frame_Count (Frames);
   end Encode;

   overriding function Setup (Item : ALAC_Encoder) return Byte_Array is
      Result : Bit_Writers.Writer;
      Rate   : constant Long_Long_Integer :=
        (if Item.Total = 0 then 0
         else Long_Long_Integer (Long_Long_Float (Item.Bytes) * 8.0 * Long_Long_Float (Item.Want.Sample_Rate)
                                 / Long_Long_Float (Item.Total)));
   begin
      Result.Put (Unsigned_64 (Item.Want.Block_Frames), 32);
      Result.Put (0, 8);
      Result.Put (Unsigned_64 (Item.Want.Bits), 8);
      Result.Put (Mean_Factor, 8);
      Result.Put (First_Mean, 8);
      Result.Put (Max_Parameter, 8);
      Result.Put (Unsigned_64 (Item.Want.Channels), 8);
      Result.Put (255, 16);
      Result.Put (Unsigned_64 (Item.Largest), 32);
      Result.Put (Unsigned_64 (Long_Long_Integer'Min (Rate, 2 ** 32 - 1)), 32);
      Result.Put (Unsigned_64 (Item.Want.Sample_Rate), 32);
      return Result.Data;
   end Setup;

end Audiolib.Internal.Encoders.ALAC;
