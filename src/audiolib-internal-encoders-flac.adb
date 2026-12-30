with Ada.Numerics.Long_Elementary_Functions;
with Audiolib.Internal.CRC;

package body Audiolib.Internal.Encoders.FLAC is

   use Interfaces;
   use type Byte_Offset;

   procedure Free is new Ada.Unchecked_Deallocation (Signal, Signal_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Buffers.Float_Samples, Values_Access);

   function Shift_Right_Arithmetic (Value : Integer_64; Amount : Natural) return Integer_64
     with Import, Convention => Intrinsic;

   type Channel_Pair is array (1 .. 2) of Natural;

   --  The bits of a linear predictor's weights.
   Precision : constant := 14;

   --  Every sample of a residual fits 32 bits, without the smallest number of them (RFC 9639 section 9.2.7.3).
   Most_Residual : constant := 2 ** 31 - 1;

   overriding procedure Finalize (Item : in out FLAC_Encoder) is
   begin
      Free (Item.Work);
      Free (Item.Residual);
      Free (Item.Window);
   end Finalize;

   overriding procedure Configure (Item : in out FLAC_Encoder; Want : Plan) is
   begin
      Finalize (Item);
      Item.Want := Want;
      --  Up to four signals of a pair: left, right, middle and side.
      Item.Work := new Signal (0 .. 4 * Want.Block_Frames - 1);
      Item.Residual := new Signal (0 .. Want.Block_Frames - 1);
      Item.Window := new Buffers.Float_Samples (0 .. Want.Block_Frames - 1);
      Item.Digest := GNAT.MD5.Initial_Context;
      Item.Number := 0;
      Item.Total := 0;
      Item.Min_Frame := 0;
      Item.Max_Frame := 0;
   end Configure;

   --  The difference of the samples X from Order on and what Choice predicts for them. Good is False when one of them
   --  is too large.
   procedure Take_Residual (X : Signal; Choice : Subframe; Into : in out Signal; Good : out Boolean) is
      Sum : Integer_64;
   begin
      Good := False;
      for N in Choice.Order .. X'Length - 1 loop
         Sum := 0;
         for K in 1 .. Choice.Order loop
            Sum := Sum + Choice.Weights (K) * X (X'First + N - K);
         end loop;
         Sum := X (X'First + N) - Shift_Right_Arithmetic (Sum, Choice.Shift);
         if abs Sum > Most_Residual then
            return;
         end if;
         Into (N) := Sum;
      end loop;
      Good := True;
   end Take_Residual;

   --  Numbers without a sign, from the one nearest to zero on (section 9.2.7.3).
   function Folded (Value : Integer_64) return Unsigned_64 is
     (if Value >= 0 then 2 * Unsigned_64 (Value) else 2 * Unsigned_64 (-Value) - 1)
     with Inline;

   --  Choose the partitions and their Rice parameters for the residual R (Choice.Order .. Count - 1).
   procedure Choose_Partitions (R : Signal; Count : Positive; Choice : in out Subframe; Bits : out Long_Long_Integer)
   is
      type Sum_Array is array (0 .. 2 ** Max_Partition_Order - 1) of Unsigned_64;
      Sums     : Sum_Array := [others => 0];
      Finest   : Natural := 0;
      Tried    : Parameter_Array := [others => 0];
      Total    : Long_Long_Integer;

      --  The bits of Number samples whose folded sum is Sum.
      function Cost (Sum : Unsigned_64; Number, Parameter : Natural) return Long_Long_Integer is
        (Long_Long_Integer (Number) * Long_Long_Integer (Parameter + 1)
         + Long_Long_Integer (Shift_Right (Sum, Parameter)));
   begin
      while Finest < Max_Partition_Order and then Count mod 2 ** (Finest + 1) = 0
        and then Count / 2 ** (Finest + 1) > Choice.Order
      loop
         Finest := Finest + 1;
      end loop;
      declare
         Size : constant Positive := Count / 2 ** Finest;
      begin
         for P in 0 .. 2 ** Finest - 1 loop
            for N in Integer'Max (P * Size, Choice.Order) .. (P + 1) * Size - 1 loop
               Sums (P) := Sums (P) + Folded (R (N));
            end loop;
         end loop;
      end;
      Bits := Long_Long_Integer'Last;
      for Order in reverse 0 .. Finest loop
         Total := 6;
         declare
            Size   : constant Positive := Count / 2 ** Order;
            Longer : Boolean := False;
         begin
            for P in 0 .. 2 ** Order - 1 loop
               declare
                  Number : constant Natural := (if P = 0 then Size - Choice.Order else Size);
                  K      : Natural := 0;
                  Best   : Long_Long_Integer;
               begin
                  while K < 30 and then Shift_Right (Sums (P), K + 1) > Unsigned_64 (Number) loop
                     K := K + 1;
                  end loop;
                  Best := Cost (Sums (P), Number, K);
                  Tried (P) := K;
                  if K < 30 and then Cost (Sums (P), Number, K + 1) < Best then
                     Best := Cost (Sums (P), Number, K + 1);
                     Tried (P) := K + 1;
                  elsif K > 0 and then Cost (Sums (P), Number, K - 1) < Best then
                     Best := Cost (Sums (P), Number, K - 1);
                     Tried (P) := K - 1;
                  end if;
                  Longer := Longer or else Tried (P) > 14;
                  Total := Total + 4 + Best;
               end;
            end loop;
            if Longer then
               Total := Total + 2 ** Order;
            end if;
         end;
         if Total < Bits then
            Bits := Total;
            Choice.Partition_Order := Order;
            Choice.Parameters := Tried;
         end if;
         if Order > 0 then
            for P in 0 .. 2 ** (Order - 1) - 1 loop
               Sums (P) := Sums (2 * P) + Sums (2 * P + 1);
            end loop;
         end if;
      end loop;
   end Choose_Partitions;

   Fixed_Weights : constant array (0 .. 4) of Coefficients :=
     [[others => 0], [1, others => 0], [2, -1, others => 0], [3, -3, 1, others => 0], [4, -6, 4, -1, others => 0]];

   --  Find a cheap way to code the samples X of Width bits. X loses the low bits that are zero in all of them.
   procedure Choose (Item : in out FLAC_Encoder; X : in out Signal; Width : Positive; Result : out Subframe) is
      Count  : constant Positive := X'Length;
      Used   : Unsigned_64 := 0;
      Size   : Positive;

      --  Take Choice when it is cheaper than Result.
      procedure Try (Choice : in out Subframe) is
         Good : Boolean;
         Bits : Long_Long_Integer;
      begin
         if Choice.Order >= Count then
            return;
         end if;
         Take_Residual (X, Choice, Item.Residual.all, Good);
         if Good then
            Choose_Partitions (Item.Residual.all, Count, Choice, Bits);
            Choice.Wasted := Result.Wasted;
            Choice.Cost := 8 + Long_Long_Integer (Choice.Wasted) + Long_Long_Integer (Choice.Order) * Long_Long_Integer
              (Size + (if Choice.Kind = Linear then Precision else 0)) + (if Choice.Kind = Linear then 9 else 0) + Bits;
            if Choice.Cost < Result.Cost then
               Result := Choice;
            end if;
         end if;
      end Try;

      type Real_Array is array (0 .. Max_Order) of Long_Float;
      type Weight_Table is array (1 .. Max_Order, 1 .. Max_Order) of Long_Float;

      --  Predictors from the sound under Window, which is Item.Window.
      procedure Try_Linear is
         use Ada.Numerics.Long_Elementary_Functions;
         Most   : constant Natural := Natural'Min (Max_Order, Count - 1);
         Sum    : Real_Array := [others => 0.0];
         Table  : Weight_Table := [others => [others => 0.0]];
         Errors : Real_Array := [others => 0.0];
         Last   : Natural := 0;

         --  Bring the weights of Order into whole numbers and try them.
         procedure Try_Order (Order : Positive) is
            Choice  : Subframe;
            Largest : Long_Float := 0.0;
            Shift   : Natural := 0;
            Carry   : Long_Float := 0.0;
            Whole   : Long_Float;
            Limit   : constant Long_Float := 2.0 ** (Precision - 1) - 1.0;
         begin
            Choice.Kind := Linear;
            Choice.Order := Order;
            for K in 1 .. Order loop
               Largest := Long_Float'Max (Largest, abs Table (Order, K));
            end loop;
            if Largest <= 0.0 then
               return;
            end if;
            while Shift < 15 and then Largest * 2.0 ** (Shift + 1) <= Limit loop
               Shift := Shift + 1;
            end loop;
            Choice.Shift := Shift;
            for K in 1 .. Order loop
               Carry := Carry + Table (Order, K) * 2.0 ** Shift;
               Whole := Long_Float'Max (-Limit, Long_Float'Min (Limit, Long_Float'Rounding (Carry)));
               Carry := Carry - Whole;
               --  What the limits took away is lost rather than carried on.
               Carry := Long_Float'Max (-1.0, Long_Float'Min (1.0, Carry));
               Choice.Weights (K) := Integer_64 (Whole);
            end loop;
            Try (Choice);
         end Try_Order;
      begin
         for K in 0 .. Most loop
            for N in K .. Count - 1 loop
               Sum (K) := Sum (K) + Item.Window (N) * Long_Float (X (X'First + N))
                 * Item.Window (N - K) * Long_Float (X (X'First + N - K));
            end loop;
         end loop;
         if Sum (0) <= 0.0 then
            return;
         end if;
         --  Levinson and Durbin's recursion.
         Errors (0) := Sum (0);
         for Order in 1 .. Most loop
            declare
               Reflection : Long_Float := Sum (Order);
            begin
               for K in 1 .. Order - 1 loop
                  Reflection := Reflection - Table (Order - 1, K) * Sum (Order - K);
               end loop;
               Reflection := Reflection / Errors (Order - 1);
               exit when abs Reflection >= 1.0;
               Table (Order, Order) := Reflection;
               for K in 1 .. Order - 1 loop
                  Table (Order, K) := Table (Order - 1, K) - Reflection * Table (Order - 1, Order - K);
               end loop;
               Errors (Order) := Errors (Order - 1) * (1.0 - Reflection * Reflection);
               exit when Errors (Order) <= 0.0;
               Last := Order;
            end;
         end loop;
         if Last = 0 then
            return;
         elsif Item.Want.Effort = Best then
            for Order in 1 .. Last loop
               Try_Order (Order);
            end loop;
         else
            declare
               Least    : Long_Float := Long_Float'Last;
               Expected : Long_Float;
               Chosen   : Positive := 1;
            begin
               for Order in 1 .. Last loop
                  Expected := 0.5 * Long_Float (Count) * Log (Long_Float'Max (Errors (Order), 1.0E-9), 2.0)
                    + Long_Float (Order * (Size + Precision));
                  if Expected < Least then
                     Least := Expected;
                     Chosen := Order;
                  end if;
               end loop;
               Try_Order (Chosen);
            end;
         end if;
      end Try_Linear;
   begin
      Result := (others => <>);
      if (for all N in X'Range => X (N) = X (X'First)) then
         Result.Kind := Constant_Value;
         Result.Cost := 8 + Long_Long_Integer (Width);
         return;
      end if;
      for V of X loop
         Used := Used or Unsigned_64'Mod (V);
      end loop;
      while (Used and 1) = 0 loop
         Used := Shift_Right (Used, 1);
         Result.Wasted := Result.Wasted + 1;
      end loop;
      if Result.Wasted > 0 then
         for V of X loop
            V := Shift_Right_Arithmetic (V, Result.Wasted);
         end loop;
      end if;
      Size := Width - Result.Wasted;
      Result.Cost := 8 + Long_Long_Integer (Result.Wasted) + Long_Long_Integer (Count) * Long_Long_Integer (Size);
      for Order in Fixed_Weights'Range loop
         declare
            Choice : Subframe;
         begin
            Choice.Kind := Fixed;
            Choice.Order := Order;
            Choice.Weights := Fixed_Weights (Order);
            Try (Choice);
         end;
      end loop;
      if Item.Want.Effort > Fast and then Count > 32 then
         declare
            use Ada.Numerics;
            use Ada.Numerics.Long_Elementary_Functions;
            Middle : constant Long_Float := Long_Float (Count - 1) / 2.0;
            Edge   : constant Positive := Positive'Max (1, Count / 4);
         begin
            --  Flat, with a quarter at each end that rises and falls as a cosine.
            for N in 0 .. Count - 1 loop
               declare
                  From_End : constant Natural := Natural'Min (N, Count - 1 - N);
               begin
                  Item.Window (N) := (if From_End >= Edge then 1.0
                                      else 0.5 - 0.5 * Cos (Pi * Long_Float (From_End) / Long_Float (Edge)));
               end;
            end loop;
            Try_Linear;
            if Item.Want.Effort = Best then
               --  A parabola.
               for N in 0 .. Count - 1 loop
                  Item.Window (N) := 1.0 - ((Long_Float (N) - Middle) / (Middle + 1.0)) ** 2;
               end loop;
               Try_Linear;
            end if;
         end;
      end if;
   end Choose;

   --  Write the samples X, of Width bits and without the bits that Choice calls wasted.
   procedure Write
     (Item : in out FLAC_Encoder; X : Signal; Width : Positive; Choice : Subframe;
      Output : in out Bit_Writers.Writer)
   is
      Size : constant Positive := Width - Choice.Wasted;
      Good : Boolean;
   begin
      Output.Put (0, 1);
      Output.Put ((case Choice.Kind is
                      when Constant_Value => 0,
                      when Verbatim => 1,
                      when Fixed => 8 + Unsigned_64 (Choice.Order),
                      when Linear => 31 + Unsigned_64 (Choice.Order)), 6);
      if Choice.Wasted = 0 then
         Output.Put (0, 1);
      else
         Output.Put (1, 1);
         Output.Put_Run (Choice.Wasted - 1, One => False);
         Output.Put (1, 1);
      end if;
      case Choice.Kind is
         when Constant_Value =>
            Output.Put_Signed (X (X'First), Size);
            return;
         when Verbatim =>
            for V of X loop
               Output.Put_Signed (V, Size);
            end loop;
            return;
         when Fixed | Linear =>
            for K in 0 .. Choice.Order - 1 loop
               Output.Put_Signed (X (X'First + K), Size);
            end loop;
      end case;
      if Choice.Kind = Linear then
         Output.Put (Precision - 1, 4);
         Output.Put_Signed (Integer_64 (Choice.Shift), 5);
         for K in 1 .. Choice.Order loop
            Output.Put_Signed (Choice.Weights (K), Precision);
         end loop;
      end if;
      Take_Residual (X, Choice, Item.Residual.all, Good);
      pragma Assert (Good);
      declare
         Parts  : constant Positive := 2 ** Choice.Partition_Order;
         Longer : constant Boolean := (for some P in 0 .. Parts - 1 => Choice.Parameters (P) > 14);
         Length : constant Positive := X'Length / Parts;
         K      : Natural;
         Value  : Unsigned_64;
         High   : Unsigned_64;
      begin
         Output.Put (Boolean'Pos (Longer), 2);
         Output.Put (Unsigned_64 (Choice.Partition_Order), 4);
         for P in 0 .. Parts - 1 loop
            K := Choice.Parameters (P);
            Output.Put (Unsigned_64 (K), (if Longer then 5 else 4));
            for N in Integer'Max (P * Length, Choice.Order) .. (P + 1) * Length - 1 loop
               Value := Folded (Item.Residual (N));
               High := Shift_Right (Value, K);
               if High + Unsigned_64 (K) < 56 then
                  Output.Put (Shift_Left (1, K) or (Value and (Shift_Left (1, K) - 1)), Natural (High) + K + 1);
               else
                  Output.Put_Run (Natural (High), One => False);
                  Output.Put (Shift_Left (1, K) or (Value and (Shift_Left (1, K) - 1)), K + 1);
               end if;
            end loop;
         end loop;
      end;
   end Write;

   --  A frame number, coded as UTF-8 codes characters but up to 36 bits (section 9.1.5).
   procedure Put_Number (Value : Unsigned_64; Output : in out Bit_Writers.Writer) is
      More : Natural := 1;
   begin
      if Value < 128 then
         Output.Put (Value, 8);
         return;
      end if;
      while Shift_Right (Value, 6 * More + 6 - More) /= 0 loop
         More := More + 1;
      end loop;
      Output.Put_Run (More + 1, One => True);
      Output.Put (Shift_Right (Value, 6 * More), 7 - More);
      for K in reverse 0 .. More - 1 loop
         Output.Put (2, 2);
         Output.Put (Shift_Right (Value, 6 * K), 6);
      end loop;
   end Put_Number;

   --  Feed the samples to the checksum of STREAMINFO.
   procedure Digest_Samples (Item : in out FLAC_Encoder; Input : Channel_Rooms; Frames : Positive) is
      Size  : constant Positive := (Item.Want.Bits + 7) / 8;
      Bytes : Byte_Array (1 .. 4_096);
      Used  : Byte_Offset := 0;
      Word  : Unsigned_32;
   begin
      for F in 0 .. Frames - 1 loop
         for C in Input'Range loop
            Word := Unsigned_32'Mod (Input (C).Integers (F));
            for K in 0 .. Size - 1 loop
               Used := Used + 1;
               Bytes (Used) := Byte (Shift_Right (Word, 8 * K) and 16#FF#);
            end loop;
            if Used > Bytes'Last - 4 then
               GNAT.MD5.Update (Item.Digest, Bytes (1 .. Used));
               Used := 0;
            end if;
         end loop;
      end loop;
      GNAT.MD5.Update (Item.Digest, Bytes (1 .. Used));
   end Digest_Samples;

   overriding procedure Encode
     (Item   : in out FLAC_Encoder;
      Input  : Channel_Rooms;
      Frames : Positive;
      Output : in out Bit_Writers.Writer)
   is
      Rate       : constant Positive := Item.Want.Sample_Rate;
      Block_Code : constant Natural :=
        (case Frames is
            when 192 => 1, when 576 => 2, when 1_152 => 3, when 2_304 => 4, when 4_608 => 5,
            when 256 => 8, when 512 => 9, when 1_024 => 10, when 2_048 => 11, when 4_096 => 12, when 8_192 => 13,
            when 16_384 => 14, when 32_768 => 15,
            when others => (if Frames <= 256 then 6 else 7));
      Rate_Code  : constant Natural :=
        (case Rate is
            when 88_200 => 1, when 176_400 => 2, when 192_000 => 3, when 8_000 => 4, when 16_000 => 5,
            when 22_050 => 6, when 24_000 => 7, when 32_000 => 8, when 44_100 => 9, when 48_000 => 10,
            when 96_000 => 11,
            when others => (if Rate mod 1_000 = 0 and then Rate <= 255_000 then 12
                            elsif Rate <= 65_535 then 13
                            elsif Rate mod 10 = 0 and then Rate <= 655_350 then 14 else 0));
      Bits_Code  : constant Natural :=
        (case Item.Want.Bits is
            when 8 => 1, when 12 => 2, when 16 => 4, when 20 => 5, when 24 => 6, when 32 => 7, when others => 0);
      Bits       : constant Positive := Item.Want.Bits;

      --  The samples of signal S of a pair, or of the first.
      function First_Of (S : Natural) return Natural is (S * Frames);

      procedure Load (S : Natural; C : Channel_Index) is
      begin
         for N in 0 .. Frames - 1 loop
            Item.Work (First_Of (S) + N) := Integer_64 (Input (C).Integers (N));
         end loop;
      end Load;

      procedure Put_Header (Assignment : Natural) is
      begin
         Output.Put (16#FFF8#, 16);
         Output.Put (Unsigned_64 (Block_Code), 4);
         Output.Put (Unsigned_64 (Rate_Code), 4);
         Output.Put (Unsigned_64 (Assignment), 4);
         Output.Put (Unsigned_64 (Bits_Code), 3);
         Output.Put (0, 1);
         Put_Number (Item.Number, Output);
         if Block_Code in 6 .. 7 then
            Output.Put (Unsigned_64 (Frames - 1), (if Block_Code = 6 then 8 else 16));
         end if;
         case Rate_Code is
            when 12 => Output.Put (Unsigned_64 (Rate / 1_000), 8);
            when 13 => Output.Put (Unsigned_64 (Rate), 16);
            when 14 => Output.Put (Unsigned_64 (Rate / 10), 16);
            when others => null;
         end case;
         Output.Put (Unsigned_64 (Internal.CRC.CRC_8 (Output.Data)), 8);
      end Put_Header;

      Choices : array (0 .. 3) of Subframe;
   begin
      Digest_Samples (Item, Input, Frames);
      if Input'Length = 2 then
         Load (0, Input'First);
         Load (1, Input'Last);
         for N in 0 .. Frames - 1 loop
            declare
               Left  : constant Integer_64 := Item.Work (First_Of (0) + N);
               Right : constant Integer_64 := Item.Work (First_Of (1) + N);
            begin
               Item.Work (First_Of (2) + N) := Shift_Right_Arithmetic (Left + Right, 1);
               Item.Work (First_Of (3) + N) := Left - Right;
            end;
         end loop;
         for S in Choices'Range loop
            Choose (Item, Item.Work (First_Of (S) .. First_Of (S) + Frames - 1), (if S = 3 then Bits + 1 else Bits),
                    Choices (S));
         end loop;
         declare
            Assignment    : Natural := 1;
            First, Second : Natural;
            Least         : Long_Long_Integer := Choices (0).Cost + Choices (1).Cost;
         begin
            First := 0;
            Second := 1;
            if Choices (0).Cost + Choices (3).Cost < Least then
               Least := Choices (0).Cost + Choices (3).Cost;
               Assignment := 8;
               Second := 3;
            end if;
            if Choices (3).Cost + Choices (1).Cost < Least then
               Least := Choices (3).Cost + Choices (1).Cost;
               Assignment := 9;
               First := 3;
               Second := 1;
            end if;
            if Choices (2).Cost + Choices (3).Cost < Least then
               Assignment := 10;
               First := 2;
               Second := 3;
            end if;
            Put_Header (Assignment);
            for S of Channel_Pair'(First, Second) loop
               Write (Item, Item.Work (First_Of (S) .. First_Of (S) + Frames - 1),
                      (if S = 3 then Bits + 1 else Bits), Choices (S), Output);
            end loop;
         end;
      else
         Put_Header (Input'Length - 1);
         for C in Input'Range loop
            Load (0, C);
            Choose (Item, Item.Work (0 .. Frames - 1), Bits, Choices (0));
            Write (Item, Item.Work (0 .. Frames - 1), Bits, Choices (0), Output);
         end loop;
      end if;
      Output.Align;
      Output.Put (Unsigned_64 (Internal.CRC.CRC_16 (Output.Data)), 16);
      declare
         Size : constant Natural := Natural (Output.Length_In_Bits / 8);
      begin
         Item.Min_Frame := (if Item.Min_Frame = 0 then Size else Natural'Min (Item.Min_Frame, Size));
         Item.Max_Frame := Natural'Max (Item.Max_Frame, Size);
      end;
      Item.Number := Item.Number + 1;
      Item.Total := Item.Total + Frame_Count (Frames);
   end Encode;

   overriding function Setup (Item : FLAC_Encoder) return Byte_Array is
      Vendor  : constant String := "audiolib";
      Digits_16 : constant String := "0123456789ABCDEF";
      Result  : Bit_Writers.Writer;

      function Frame_Size (Size : Natural) return Unsigned_64 is
        (if Size < 2 ** 24 then Unsigned_64 (Size) else 0);

      procedure Put_Little (Value : Natural) is
      begin
         for K in 0 .. 3 loop
            Result.Put (Shift_Right (Unsigned_64 (Value), 8 * K), 8);
         end loop;
      end Put_Little;

      procedure Put_Text (Text : String) is
      begin
         for C of Text loop
            Result.Put (Character'Pos (C), 8);
         end loop;
      end Put_Text;
   begin
      Put_Text ("fLaC");
      Result.Put ((if Item.Want.Mask_Known then 0 else 16#80#), 8);
      Result.Put (34, 24);
      Result.Put (Unsigned_64 (Item.Want.Block_Frames), 16);
      Result.Put (Unsigned_64 (Item.Want.Block_Frames), 16);
      Result.Put (Frame_Size (Item.Min_Frame), 24);
      Result.Put (Frame_Size (Item.Max_Frame), 24);
      Result.Put (Unsigned_64 (Item.Want.Sample_Rate), 20);
      Result.Put (Unsigned_64 (Item.Want.Channels - 1), 3);
      Result.Put (Unsigned_64 (Item.Want.Bits - 1), 5);
      Result.Put ((if Item.Total < 2 ** 36 then Unsigned_64 (Item.Total) else 0), 36);
      if Item.Total = 0 then
         Result.Put_Run (128, One => False);
      else
         declare
            Digest : constant GNAT.MD5.Binary_Message_Digest := GNAT.MD5.Digest (Item.Digest);
         begin
            for B of Digest loop
               Result.Put (Unsigned_64 (B), 8);
            end loop;
         end;
      end if;
      if Item.Want.Mask_Known then
         declare
            Name  : constant String := "WAVEFORMATEXTENSIBLE_CHANNEL_MASK=0x";
            Left  : Natural := Item.Want.Mask;
            Image : String (1 .. 8);
         begin
            for K in reverse Image'Range loop
               Image (K) := Digits_16 (Left mod 16 + 1);
               Left := Left / 16;
            end loop;
            Result.Put (16#84#, 8);
            Result.Put (Unsigned_64 (4 + Vendor'Length + 4 + 4 + Name'Length + Image'Length), 24);
            Put_Little (Vendor'Length);
            Put_Text (Vendor);
            Put_Little (1);
            Put_Little (Name'Length + Image'Length);
            Put_Text (Name & Image);
         end;
      end if;
      return Result.Data;
   end Setup;

end Audiolib.Internal.Encoders.FLAC;
