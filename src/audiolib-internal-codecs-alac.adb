with Ada.Unchecked_Conversion;
with Ada.Unchecked_Deallocation;
with Interfaces;
with Audiolib.Internal.MSB_Bits;
with Audiolib.Internal.Reads;

package body Audiolib.Internal.Codecs.ALAC is

   use Interfaces;
   use type Byte_Offset;
   use type Byte_Array;

   package D renames Audiolib.Diagnostics;
   package Bits renames Audiolib.Internal.MSB_Bits;
   subtype Samples is Buffers.Integer_Samples;

   Cookie_Bytes : constant := 24;

   --  The number of one bits that announces a value stored without coding.
   Escape_Ones : constant := 9;

   --  The order that stands for a plain running sum.
   Running_Sum : constant := 31;

   --  The prediction coefficients of one channel, the one for the newest sample first.
   type Coefficient_Array is array (0 .. 30) of Integer_64;

   --  How one channel of an element is predicted and coded.
   --  @field Twice Whether a running sum comes before the prediction.
   --  @field Shift The fractional bits of the coefficients.
   --  @field Factor The adaptation speed of the entropy code, in quarters of the stream's.
   --  @field Order The number of coefficients, or Running_Sum.
   type Channel_Setup is record
      Twice        : Boolean := False;
      Shift        : Natural range 0 .. 15 := 0;
      Factor       : Natural range 0 .. 7 := 0;
      Order        : Natural range 0 .. 31 := 0;
      Coefficients : Coefficient_Array := [others => 0];
   end record;

   type Setup_Pair is array (1 .. 2) of Channel_Setup;

   procedure Free is new Ada.Unchecked_Deallocation (Buffers.Integer_Samples, Samples_Access);

   function Signed is new Ada.Unchecked_Conversion (Unsigned_32, Integer_32);

   --  The number that the low Width bits of Value are in two's complement.
   function Wrapped (Value : Integer_64; Width : Positive) return Integer_32 is
     (Signed (Shift_Right_Arithmetic (Shift_Left (Unsigned_32'Mod (Value), 32 - Width), 32 - Width)))
     with Pre => Width <= 32, Inline;

   --  Value / 2 ** Count, rounded down.
   function Scaled (Value : Integer_64; Count : Natural) return Integer_64 is
     (if Value >= 0 then Value / 2 ** Count else -((-Value + 2 ** Count - 1) / 2 ** Count))
     with Pre => Count <= 31, Inline;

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

   --  The channels in the order of the elements, by their number: the layouts of Apple's encoder.
   function Positions_Of (Channels : Channel_Count) return Descriptions.Position_Array is
      use Descriptions;
   begin
      return
        (case Channels is
            when 1 => [Mono, others => Unassigned],
            when 2 => [Front_Left, Front_Right, others => Unassigned],
            when 3 => [Front_Center, Front_Left, Front_Right, others => Unassigned],
            when 4 => [Front_Center, Front_Left, Front_Right, Back_Center, others => Unassigned],
            when 5 => [Front_Center, Front_Left, Front_Right, Back_Left, Back_Right, others => Unassigned],
            when 6 => [Front_Center, Front_Left, Front_Right, Back_Left, Back_Right, Low_Frequency,
                       others => Unassigned],
            when 7 => [Front_Center, Front_Left, Front_Right, Back_Left, Back_Right, Back_Center, Low_Frequency,
                       others => Unassigned],
            when 8 => [Front_Center, Front_Left_Of_Center, Front_Right_Of_Center, Front_Left, Front_Right, Back_Left,
                       Back_Right, Low_Frequency, others => Unassigned],
            when others => [others => Unassigned]);
   end Positions_Of;

   procedure Parse_Setup
     (Data   : Byte_Array;
      Info   : out Stream_Info;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      At_Byte : Natural := 0;

      function Left return Integer is (Data'Length - At_Byte);

      --  Whether Data has the box Name at At_Byte.
      function Box (Name : Byte_Array) return Boolean is
        (Left >= 12
         and then Data (Data'First + Byte_Offset (At_Byte) + 4 .. Data'First + Byte_Offset (At_Byte) + 7) = Name);

      function Field (Offset : Natural) return Natural is
        (Natural (Data (Data'First + Byte_Offset (At_Byte + Offset))));

      function Bounded (Value : Unsigned_32) return Natural is
        (Natural (Unsigned_32'Min (Value, Unsigned_32 (Natural'Last))));
   begin
      Info := (others => <>);
      if Box ([16#66#, 16#72#, 16#6D#, 16#61#]) then
         At_Byte := At_Byte + 12;
      end if;
      if Box ([16#61#, 16#6C#, 16#61#, 16#63#]) then
         At_Byte := At_Byte + 12;
      elsif Left >= Cookie_Bytes + 4 and then Reads.U32_BE (Data, At_Byte) = 0 then
         --  A cookie starts with its frame length, which is not 0; the payload of a box with its version and flags.
         At_Byte := At_Byte + 4;
      end if;
      if Left < Cookie_Bytes then
         D.Add (Diags, D.Alac_Bad_Configuration, D.Error, "the ALAC configuration is shorter than 24 bytes");
         Status := Malformed;
         return;
      elsif Field (4) /= 0 then
         D.Add (Diags, D.Alac_Unsupported, D.Error, "an ALAC version other than 0");
         Status := Unsupported_Feature;
         return;
      end if;
      Info.Frame_Length := Bounded (Reads.U32_BE (Data, At_Byte));
      Info.Bits := Field (5);
      Info.Mean_Factor := Field (6);
      Info.First_Mean := Field (7);
      Info.Max_Parameter := Field (8);
      Info.Sample_Rate := Bounded (Reads.U32_BE (Data, At_Byte + 20));
      if Info.Frame_Length = 0 or else Info.Max_Parameter = 0 or else Field (9) = 0 or else Info.Sample_Rate = 0 then
         D.Add (Diags, D.Alac_Bad_Configuration, D.Error,
                "the ALAC frame length, entropy parameter, channel count or sampling rate is 0");
         Status := Malformed;
      elsif Info.Bits not in 16 | 20 | 24 | 32 then
         D.Add (Diags, D.Alac_Unsupported, D.Error, "an ALAC bit depth other than 16, 20, 24 or 32");
         Status := Unsupported_Feature;
      elsif Field (9) > 8 then
         D.Add (Diags, D.Alac_Unsupported, D.Error, "ALAC with more than 8 channels");
         Status := Unsupported_Feature;
      else
         Info.Channels := Field (9);
         Status := Ok;
      end if;
   end Parse_Setup;

   overriding procedure Finalize (Item : in out ALAC_Decoder) is
   begin
      for K in Item.Upper'Range loop
         Free (Item.Upper (K));
         Free (Item.Lower (K));
      end loop;
   end Finalize;

   overriding procedure Configure
     (Item   : in out ALAC_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Parsed : Stream_Info;
   begin
      Info := (others => <>);
      Info.Codec := Audiolib.ALAC;
      Finalize (Item);
      Parse_Setup (Config.Data, Parsed, Diags, Status);
      if Status /= Ok then
         return;
      end if;
      Status := Over_Limit;
      if Parsed.Channels > Bounds.Max_Channels then
         D.Add (Diags, D.Generic_Limit, D.Error, "the ALAC stream has more channels than Max_Channels");
         return;
      elsif Parsed.Sample_Rate > Bounds.Max_Sample_Rate then
         D.Add (Diags, D.Generic_Limit, D.Error, "the ALAC sample rate exceeds Max_Sample_Rate");
         return;
      elsif Parsed.Frame_Length > Bounds.Max_Block_Frames then
         D.Add (Diags, D.Generic_Limit, D.Error, "the ALAC frame length exceeds Max_Block_Frames");
         return;
      elsif Long_Long_Integer (Parsed.Frame_Length) * 4 * Long_Long_Integer (4 + Parsed.Channels)
        > Long_Long_Integer (Bounds.Max_Decoder_Memory)
      then
         D.Add (Diags, D.Generic_Limit, D.Error, "the ALAC decoder exceeds Max_Decoder_Memory");
         return;
      end if;
      for K in Item.Upper'Range loop
         Item.Upper (K) := new Samples'(0 .. Parsed.Frame_Length - 1 => 0);
         Item.Lower (K) := new Samples'(0 .. Parsed.Frame_Length - 1 => 0);
      end loop;
      Item.Bounds := Bounds;
      Item.Stream := Parsed;
      Info.Sample_Rate := Parsed.Sample_Rate;
      Info.Channels := Parsed.Channels;
      Info.Positions := Positions_Of (Parsed.Channels);
      Info.Kind := Descriptions.Integer_Samples;
      Info.Bits_Per_Sample := Parsed.Bits;
      Status := Ok;
   exception
      when Storage_Error =>
         Finalize (Item);
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the ALAC decoder");
         Status := Out_Of_Memory;
   end Configure;

   --  Read one entropy-coded number: ones, each worth Unit, then Parameter bits, of which the last is absent when
   --  the others are 0. Nine ones announce the number itself in Escape_Bits bits.
   procedure Read_Number
     (Input       : in out Bits.Reader;
      Packet      : Byte_Array;
      Parameter   : Positive;
      Unit        : Unsigned_32;
      Escape_Bits : Positive;
      Value       : out Unsigned_32)
     with Pre => Parameter <= 32 and then Escape_Bits <= 32, Inline
   is
      Ones       : Natural;
      High, Last : Unsigned_32;
   begin
      Bits.Read_Ones (Input, Packet, Escape_Ones, Ones);
      if Ones = Escape_Ones then
         Bits.Read (Input, Packet, Escape_Bits, Value);
         return;
      end if;
      Value := Unsigned_32 (Ones) * Unit;
      Bits.Read (Input, Packet, Parameter - 1, High);
      if High /= 0 then
         Bits.Read (Input, Packet, 1, Last);
         Value := Value + 2 * High + Last - 1;
      end if;
   end Read_Number;

   --  Read the prediction errors of one channel. Mean follows their size and selects the code; when it is small, a
   --  number of zeros follows each value. Good is False when such a run leaves the frame.
   procedure Read_Errors
     (Input  : in out Bits.Reader;
      Packet : Byte_Array;
      Stream : Stream_Info;
      Factor : Natural;
      Width  : Positive;
      Into   : out Samples;
      Good   : out Boolean)
   is
      Largest : constant Natural := Natural'Min (Stream.Max_Parameter, 31);
      Speed   : constant Unsigned_32 := Unsigned_32 (Stream.Mean_Factor * Factor / 4);
      Mean    : Unsigned_32 := Unsigned_32 (Stream.First_Mean);
      Biased  : Unsigned_32 := 0;  --  1 after a run of zeros: the next value is not 0, and one less is stored
      K       : Positive;
      Number  : Unsigned_32;
      Folded  : Unsigned_32;
      Next    : Natural := Into'First;
   begin
      Good := True;
      while Next <= Into'Last loop
         K := Positive'Min (Log_2 (Shift_Right (Mean, 9) + 3), Largest);
         Read_Number (Input, Packet, K, 2 ** K - 1, Width, Number);
         Folded := Number + Biased;
         --  Odd numbers are negative.
         Into (Next) := (if Folded mod 2 = 0 then Signed (Shift_Right (Folded, 1))
                         else Signed (-Shift_Right (Folded + 1, 1)));
         Next := Next + 1;
         Mean := (if Number > 16#FFFF# then 16#FFFF# else Speed * Folded + Mean - Shift_Right (Speed * Mean, 9));
         Biased := 0;
         if Mean < 128 and then Next <= Into'Last then
            --  Mean < 128 has at least 25 leading zeros of 32.
            K := (if Mean = 0 then 8 else 7 - Log_2 (Mean)) + Natural (Shift_Right (Mean + 16, 6));
            Read_Number (Input, Packet, K, (2 ** K - 1) and (2 ** Largest - 1), 16, Number);
            if Number > Unsigned_32 (Into'Last - Next + 1) then
               Good := False;
               Into (Next .. Into'Last) := [others => 0];
               return;
            end if;
            Into (Next .. Next + Natural (Number) - 1) := [others => 0];
            Next := Next + Natural (Number);
            Biased := (if Number >= 65_535 then 0 else 1);
            Mean := 0;
         end if;
      end loop;
   end Read_Errors;

   --  Replace each number by the sum of the numbers up to it, in Width bits.
   procedure Sum_Up (Data : in out Samples; Width : Positive) is
   begin
      for N in Data'First + 1 .. Data'Last loop
         Data (N) := Wrapped (Integer_64 (Data (N)) + Integer_64 (Data (N - 1)), Width);
      end loop;
   end Sum_Up;

   --  Replace the prediction errors in Data (from index 0) by the samples of Width bits. Every sample after the
   --  first Order + 1 is predicted from the Order samples before it, relative to the one before those; the
   --  coefficients then follow the sign of the error, from the oldest sample on, until its size is used up.
   procedure Predict (Data : in out Samples; Channel : in out Channel_Setup; Width : Positive)
     with Pre => Data'First = 0
   is
      Order  : Natural renames Channel.Order;
      Half   : constant Integer_64 := (if Channel.Shift = 0 then 0 else 2 ** (Channel.Shift - 1));
      Base   : Integer_64;
      Sum    : Integer_64;
      Error  : Integer_64;
      Offset : Integer_64;
      Step   : Integer_64;
   begin
      if Order = 0 then
         return;
      elsif Order = Running_Sum then
         Sum_Up (Data, Width);
         return;
      end if;
      Sum_Up (Data (0 .. Natural'Min (Order, Data'Last)), Width);
      for N in Order + 1 .. Data'Last loop
         Base := Integer_64 (Data (N - Order - 1));
         Sum := Half;
         for K in 0 .. Order - 1 loop
            Sum := Sum + Channel.Coefficients (K) * (Integer_64 (Data (N - 1 - K)) - Base);
         end loop;
         Error := Integer_64 (Data (N));
         Data (N) := Wrapped (Error + Base + Scaled (Integer_64 (Wrapped (Sum, 32)), Channel.Shift), Width);
         if Error /= 0 then
            Step := (if Error > 0 then 1 else -1);
            for K in reverse 0 .. Order - 1 loop
               Offset := Base - Integer_64 (Data (N - 1 - K));
               if Offset /= 0 then
                  Channel.Coefficients (K) := Integer_64
                    (Wrapped (Channel.Coefficients (K) - (if Offset > 0 then Step else -Step), 16));
                  Error := Error - Integer_64 (Order - K) * Scaled (Step * abs Offset, Channel.Shift);
               end if;
               exit when Step * Error <= 0;
            end loop;
         end if;
      end loop;
   end Predict;

   overriding procedure Decode
     (Item   : in out ALAC_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Stream  : Stream_Info renames Item.Stream;
      Input   : Bits.Reader;
      Value   : Unsigned_32;
      Frames  : Natural := Stream.Frame_Length;
      Stated  : Boolean := False;  --  whether an element has settled the number of frames
      Done    : Channel_Count := 0;
      Failure : Boolean := False;

      procedure Fail (Reason : String; Code : Status_Code := Malformed) is
      begin
         if not Failure then
            D.Add (Diags, D.Alac_Bad_Packet, D.Warning, "an ALAC packet is damaged: " & Reason);
            Status := Code;
            Failure := True;
         end if;
      end Fail;

      function Get (Count : Natural) return Natural
        with Pre => Count <= 24
      is
      begin
         Bits.Read (Input, Packet, Count, Value);
         return Natural (Value);
      end Get;

      procedure Skip_Bytes (Count : Natural) is
      begin
         for K in 1 .. Count loop
            Bits.Read (Input, Packet, 8, Value);
         end loop;
      end Skip_Bytes;

      --  Decode an element of Count channels, a single channel or a pair, into the next channels.
      procedure Decode_Element (Count : Positive) is
         Partial  : Boolean;
         Low_Bits : Natural;
         Raw      : Boolean;
         Width    : Natural;
         Weight   : Integer_64 := 0;
         Weight_Shift : Natural := 0;
         Channels : Setup_Pair;
         Good     : Boolean;
         Number   : Integer_64;
         Left     : Integer_64;
      begin
         Value := Unsigned_32 (Get (4));  --  the instance tag, which decoding does not need
         if Get (12) /= 0 then
            Fail ("reserved bits are set");
            return;
         end if;
         Partial := Get (1) = 1;
         Low_Bits := 8 * Get (2);
         Raw := Get (1) = 1;
         if Low_Bits = 24 or else (Low_Bits > 0 and then (Raw or else Stream.Bits < 24)) then
            Fail ("an invalid number of uncoded bits");
            return;
         end if;
         if Partial then
            Bits.Read (Input, Packet, 32, Value);
            if Value = 0 or else Value > Unsigned_32 (Stream.Frame_Length)
              or else (Stated and then Value /= Unsigned_32 (Frames))
            then
               Fail ("an invalid number of samples");
               return;
            end if;
            Frames := Natural (Value);
         end if;
         Stated := True;
         if Raw then
            for N in 0 .. Frames - 1 loop
               for C in 1 .. Count loop
                  Bits.Read_Signed (Input, Packet, Stream.Bits, Number);
                  Item.Upper (C) (N) := Integer_32 (Number);
               end loop;
            end loop;
         else
            --  The sum and difference of a pair need one bit more.
            Width := Stream.Bits - Low_Bits + Count - 1;
            if Width > 32 then
               Fail ("a pair of 32-bit channels without uncoded bits");
               return;
            end if;
            Weight_Shift := Get (8);
            Bits.Read_Signed (Input, Packet, 8, Weight);
            if Count = 1 then
               Weight := 0;
            elsif Weight /= 0 and then Weight_Shift > 31 then
               Fail ("an invalid weight of the channel difference");
               return;
            end if;
            for C in 1 .. Count loop
               Channels (C).Twice := Get (4) /= 0;
               Channels (C).Shift := Get (4);
               Channels (C).Factor := Get (3);
               Channels (C).Order := Get (5);
               for K in 0 .. Channels (C).Order - 1 loop
                  Bits.Read_Signed (Input, Packet, 16, Channels (C).Coefficients (K));
               end loop;
            end loop;
            if Low_Bits > 0 then
               for N in 0 .. Frames - 1 loop
                  for C in 1 .. Count loop
                     Bits.Read (Input, Packet, Low_Bits, Value);
                     Item.Lower (C) (N) := Integer_32 (Value);
                  end loop;
               end loop;
            end if;
            for C in 1 .. Count loop
               Read_Errors (Input, Packet, Stream, Channels (C).Factor, Width, Item.Upper (C) (0 .. Frames - 1), Good);
               if not Good then
                  Fail ("a run of zeros leaves the frame");
                  return;
               end if;
               if Channels (C).Twice then
                  Sum_Up (Item.Upper (C) (0 .. Frames - 1), Width);
               end if;
               Predict (Item.Upper (C) (0 .. Frames - 1), Channels (C), Width);
            end loop;
            if Weight /= 0 then
               for N in 0 .. Frames - 1 loop
                  --  The second channel holds left less right, the first a weighted mean.
                  Number := Integer_64 (Item.Upper (2) (N));
                  Left := Integer_64 (Item.Upper (1) (N)) + Number - Scaled (Weight * Number, Weight_Shift);
                  Item.Upper (1) (N) := Wrapped (Left, 32);
                  Item.Upper (2) (N) := Wrapped (Left - Number, 32);
               end loop;
            end if;
            --  Damaged packets may leave the range of the bit depth.
            for C in 1 .. Count loop
               for N in 0 .. Frames - 1 loop
                  Item.Upper (C) (N) := Wrapped
                    (Integer_64 (Item.Upper (C) (N)) * 2 ** Low_Bits
                     + (if Low_Bits > 0 then Integer_64 (Item.Lower (C) (N)) else 0), Stream.Bits);
               end loop;
            end loop;
         end if;
         if Bits.Overrun (Input) then
            Fail ("it ends early", Truncated);
            return;
         end if;
         for C in 1 .. Count loop
            Into.Put (Done + C, 0, Item.Upper (C) (0 .. Frames - 1));
         end loop;
         Done := Done + Count;
      end Decode_Element;
   begin
      Into.Clear;
      if Item.Upper (1) = null then
         Status := Invalid_State;
         return;
      elsif Packet'Length > Item.Bounds.Max_Packet_Bytes then
         D.Add (Diags, D.Generic_Limit, D.Error, "the packet exceeds Max_Packet_Bytes");
         Status := Over_Limit;
         return;
      end if;
      Into.Prepare (Stream.Channels, Stream.Frame_Length, Descriptions.Integer_Samples, Stream.Bits, Status);
      if Status /= Ok then
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the output buffer");
         return;
      end if;
      Bits.Start (Input, Packet, Packet'First);
      while Done < Stream.Channels and then not Failure loop
         case Get (3) is
            when 0 | 3 =>  --  a channel; a low frequency channel
               Decode_Element (1);
            when 1 =>  --  a pair
               if Done + 2 > Stream.Channels then
                  Fail ("more channels than the configuration states");
               else
                  Decode_Element (2);
               end if;
            when 4 =>  --  data
               declare
                  Tag     : constant Natural := Get (4);
                  Aligned : constant Boolean := Get (1) = 1;
                  Count   : Natural := Get (8);
               begin
                  pragma Assert (Tag <= 15);
                  if Count = 255 then
                     Count := Count + Get (8);
                  end if;
                  if Aligned then
                     Bits.Align (Input);
                  end if;
                  Skip_Bytes (Count);
               end;
            when 6 =>  --  filling
               declare
                  Count : Natural := Get (4);
               begin
                  if Count = 15 then
                     Count := Count + Get (8) - 1;
                  end if;
                  Skip_Bytes (Count);
               end;
            when 7 =>
               Fail ("fewer channels than the configuration states");
            when others =>
               Fail ("an element that ALAC does not define");
         end case;
         if Bits.Overrun (Input) then
            Fail ("it ends early", Truncated);
         end if;
      end loop;
      if Failure then
         Into.Clear;
      else
         Into.Set_Frames (Frames);
         Status := Ok;
      end if;
   end Decode;

   overriding procedure Reset (Item : in out ALAC_Decoder) is
   begin
      --  Every packet starts anew.
      null;
   end Reset;

end Audiolib.Internal.Codecs.ALAC;
