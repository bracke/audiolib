with Ada.Unchecked_Conversion;
with Ada.Unchecked_Deallocation;
with Interfaces;
with Audiolib.Internal.CRC;
with Audiolib.Internal.LSB_Bits;
with Audiolib.Internal.Reads;

package body Audiolib.Internal.Codecs.TTA is

   use Interfaces;
   use Audiolib.Internal.Reads;
   use type Byte_Offset;

   package D renames Audiolib.Diagnostics;
   package Bits renames Audiolib.Internal.LSB_Bits;

   procedure Free is new Ada.Unchecked_Deallocation (Buffers.Integer_Samples, Samples_Access);

   function Signed is new Ada.Unchecked_Conversion (Unsigned_32, Integer_32);
   function Raw is new Ada.Unchecked_Conversion (Integer_32, Unsigned_32);

   --  The largest parameter of the entropy code that can be read.
   Max_Parameter : constant := 25;

   --  A parameter follows the running sum of the values: it grows above Bound (K + 1) and shrinks below Bound (K).
   function Bound (K : Natural) return Unsigned_32 is
     (if K >= 27 then 16#8000_0000# else Shift_Left (1, K + 4));

   type Parameter is record
      K   : Natural := 10;
      Sum : Unsigned_32 := Bound (10);
   end record;

   type Taps is array (0 .. 7) of Unsigned_32;

   --  The adaptive filter of a channel. Arithmetic is modulo 2**32.
   type Filter is record
      Weights : Taps := [others => 0];
      Steps   : Taps := [others => 0];
      Past    : Taps := [others => 0];
      Error   : Integer_32 := 0;
   end record;

   type Channel_State is record
      Short, Long : Parameter;
      Adaptive    : Filter;
      Last        : Integer_32 := 0;
   end record;

   type Channel_States is array (Positive range <>) of Channel_State;

   procedure Adapt (Item : in out Parameter; Value : Unsigned_32) with Inline is
   begin
      Item.Sum := Item.Sum + Value - Shift_Right (Item.Sum, 4);
      if Item.K > 0 and then Item.Sum < Bound (Item.K) then
         Item.K := Item.K - 1;
      elsif Item.Sum > Bound (Item.K + 1) then
         Item.K := Item.K + 1;
      end if;
   end Adapt;

   --  Add what the filter predicts to Value, the prediction error.
   procedure Run (Item : in out Filter; Shift : Positive; Value : in out Integer_32) with Inline is
      Sum : Unsigned_32 := Shift_Left (1, Shift - 1);
      P   : Taps renames Item.Past;
      S   : Taps renames Item.Steps;
   begin
      if Item.Error < 0 then
         for K in Taps'Range loop
            Item.Weights (K) := Item.Weights (K) - S (K);
         end loop;
      elsif Item.Error > 0 then
         for K in Taps'Range loop
            Item.Weights (K) := Item.Weights (K) + S (K);
         end loop;
      end if;
      for K in Taps'Range loop
         Sum := Sum + P (K) * Item.Weights (K);
      end loop;
      S (0 .. 3) := S (1 .. 4);
      P (0 .. 3) := P (1 .. 4);
      --  The steps are the signs of the past values, times 1, 2, 2 and 4.
      S (4) := Shift_Right_Arithmetic (P (4), 30) or 1;
      S (5) := (Shift_Right_Arithmetic (P (5), 30) or 2) and not 1;
      S (6) := (Shift_Right_Arithmetic (P (6), 30) or 2) and not 1;
      S (7) := (Shift_Right_Arithmetic (P (7), 30) or 4) and not 3;
      Item.Error := Value;
      Sum := Raw (Value) + Shift_Right_Arithmetic (Sum, Shift);
      Value := Signed (Sum);
      P (4) := -P (5);
      P (5) := -P (6);
      P (6) := Sum - P (7);
      P (7) := Sum;
      P (5) := P (5) + P (6);
      P (4) := P (4) + P (5);
   end Run;

   procedure Parse_Header
     (Data   : Byte_Array;
      Bounds : Limits.Limits;
      Info   : out Stream_Info;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Rate   : Unsigned_32;
      Format : Natural;
      Length : Unsigned_64;

      procedure Fail (Code : D.Diagnostic_Code; Because : Status_Code; Detail : String) is
      begin
         D.Add (Diags, Code, D.Error, Detail);
         Status := Because;
      end Fail;
   begin
      Info := (others => <>);
      Status := Ok;
      if Data'Length < Header_Bytes or else Four_CC (Data, 0) /= "TTA1" then
         Fail (D.Tta_Bad_Header, Malformed, "not a TTA header");
         return;
      elsif CRC.CRC_32_Reflected (Data (Data'First .. Data'First + 17)) /= U32_LE (Data, 18) then
         Fail (D.Tta_Bad_Header, Integrity_Error, "the checksum of the TTA header differs");
         return;
      end if;
      Format := Natural (U16_LE (Data, 4));
      Rate := U32_LE (Data, 10);
      Info.Bits := Natural (U16_LE (Data, 8));
      Info.Total := Frame_Count (U32_LE (Data, 14));
      if Format = 2 then
         Fail (D.Tta_Unsupported, Unsupported_Feature, "an encrypted TTA stream");
      elsif Format /= 1 or else U16_LE (Data, 6) = 0 or else Rate = 0 or else Info.Bits = 0 then
         Fail (D.Tta_Bad_Header, Malformed, "a TTA format, channel count, rate or bit depth that is not defined");
      elsif Natural (U16_LE (Data, 6)) > Natural (Bounds.Max_Channels) then
         Fail (D.Generic_Limit, Over_Limit, "the TTA stream has more channels than Max_Channels");
      elsif Rate > Unsigned_32 (Bounds.Max_Sample_Rate) then
         Fail (D.Generic_Limit, Over_Limit, "the TTA sample rate exceeds Max_Sample_Rate");
      elsif Info.Bits > 24 then
         Fail (D.Tta_Unsupported, Unsupported_Feature, "TTA samples of more than 24 bits");
      end if;
      if Status /= Ok then
         return;
      end if;
      Info.Channels := Channel_Count (U16_LE (Data, 6));
      Info.Sample_Rate := Natural (Rate);
      Length := Unsigned_64 (Rate) * 256 / 245;
      if Length > Unsigned_64 (Bounds.Max_Block_Frames) then
         Fail (D.Generic_Limit, Over_Limit, "the TTA frame length exceeds Max_Block_Frames");
      elsif Length * Unsigned_64 (Info.Channels) * 4 > Unsigned_64 (Bounds.Max_Decoder_Memory) then
         Fail (D.Generic_Limit, Over_Limit, "the TTA decoder exceeds Max_Decoder_Memory");
      else
         Info.Frame_Length := Natural (Length);
      end if;
   end Parse_Header;

   function Make_Header (Channels, Bits, Sample_Rate : Natural) return Byte_Array is
      Result : Byte_Array (1 .. Header_Bytes) := [16#54#, 16#54#, 16#41#, 16#31#, 1, others => 0];

      procedure Put (First : Byte_Offset; Value : Unsigned_32; Length : Positive) is
      begin
         for K in 0 .. Length - 1 loop
            Result (First + Byte_Offset (K)) := Byte (Shift_Right (Value, 8 * K) and 16#FF#);
         end loop;
      end Put;
   begin
      Put (7, Unsigned_32 (Channels), 2);
      Put (9, Unsigned_32 (Bits), 2);
      Put (11, Unsigned_32 (Sample_Rate), 4);
      Put (19, CRC.CRC_32_Reflected (Result (1 .. 18)), 4);
      return Result;
   end Make_Header;

   overriding procedure Finalize (Item : in out TTA_Decoder) is
   begin
      Free (Item.Samples);
   end Finalize;

   overriding procedure Configure
     (Item   : in out TTA_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      Info := (others => <>);
      Info.Codec := Audiolib.TTA;
      Finalize (Item);
      Parse_Header (Config.Data, Bounds, Item.Stream, Diags, Status);
      if Status /= Ok then
         return;
      end if;
      Item.Samples := new Buffers.Integer_Samples'(0 .. Item.Stream.Frame_Length * Item.Stream.Channels - 1 => 0);
      Info.Sample_Rate := Item.Stream.Sample_Rate;
      Info.Channels := Item.Stream.Channels;
      Info.Positions := Descriptions.Default_Positions (Info.Channels);
      Info.Kind := Descriptions.Integer_Samples;
      Info.Bits_Per_Sample := Item.Stream.Bits;
   exception
      when Storage_Error =>
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the TTA decoder");
         Status := Out_Of_Memory;
   end Configure;

   overriding procedure Decode
     (Item   : in out TTA_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Stream   : Stream_Info renames Item.Stream;
      Width    : constant Positive := (Stream.Bits + 7) / 8;
      Shift    : constant Positive := (if Width = 2 then 9 else 10);
      Slope    : constant Positive := (if Width = 1 then 4 else 5);
      --  The length of the last frame, or 0 when it is not known.
      Last     : constant Natural :=
        (if Stream.Total = 0 then 0 else Natural (Stream.Total mod Frame_Count (Stream.Frame_Length)));
      States   : Channel_States (1 .. Stream.Channels);
      Input    : Bits.Reader;
      Frames   : Natural := 0;
      --  Where the last byte of the coded samples was reached: they may end here or behind.
      Reached  : Integer := -1;
      Left     : Long_Long_Integer;
      Valid    : Boolean := True;

      procedure Fail (Code : D.Diagnostic_Code; Because : Status_Code; Detail : String) is
      begin
         D.Add (Diags, Code, D.Warning, Detail);
         Into.Clear;
         Status := Because;
      end Fail;

      --  Decode the next sample of a channel.
      procedure Read_Sample (Data : Byte_Array; State : in out Channel_State; Value : out Integer_32) with Inline is
         Ones, K : Natural;
         Low     : Unsigned_32;
         Number  : Unsigned_32;
         Long    : Boolean;
      begin
         Value := 0;
         Bits.Read_Ones (Input, Data, Natural'Last, Ones);
         Long := Ones > 0;
         K := (if Long then State.Long.K else State.Short.K);
         if Long then
            Ones := Ones - 1;
         end if;
         if Bits.Overrun (Input) or else K > Max_Parameter or else Ones > Natural'Last / 2 ** K then
            Valid := False;
            return;
         end if;
         Bits.Read (Input, Data, K, Low);
         if Bits.Overrun (Input) then
            Valid := False;
            return;
         end if;
         Number := Shift_Left (Unsigned_32 (Ones), K) + Low;
         if Long then
            Adapt (State.Long, Number);
            Number := Number + (if State.Short.K > 31 then 0 else Shift_Left (1, State.Short.K));
         end if;
         Adapt (State.Short, Number);
         --  Even numbers are not positive.
         Value := Signed (if (Number and 1) = 1 then 1 + Shift_Right (Number, 1) else -Shift_Right (Number, 1));
         Run (State.Adaptive, Shift, Value);
         Value := Signed
           (Raw (Value) + Unsigned_32
              (Shift_Right_Arithmetic (Unsigned_64'Mod (Integer_64 (State.Last) * (2 ** Slope - 1)), Slope)
               and 16#FFFF_FFFF#));
         State.Last := Value;
      end Read_Sample;
   begin
      Into.Clear;
      if Packet'Length < 5 then
         Fail (D.Tta_Bad_Frame, Malformed, "a TTA frame shorter than its checksum");
         return;
      elsif CRC.CRC_32_Reflected (Packet (Packet'First .. Packet'Last - 4)) /= U32_LE (Packet, Packet'Length - 4) then
         Fail (D.Tta_Bad_Frame, Integrity_Error, "the checksum of a TTA frame differs");
         return;
      end if;
      declare
         Data : Byte_Array renames Packet (Packet'First .. Packet'Last - 4);
      begin
         Bits.Start (Input, Data, Data'First);
         while Frames < Stream.Frame_Length loop
            Left := Bits.Bits_Left (Input, Data);
            if Left < 8 then
               if Reached < 0 then
                  Reached := Frames;
               end if;
               exit when Left = 0 or else (Last > 0 and then Frames = Last);
            end if;
            declare
               Values : array (1 .. Stream.Channels) of Integer_32;
            begin
               for C in Values'Range loop
                  Read_Sample (Data, States (C), Values (C));
                  exit when not Valid;
               end loop;
               exit when not Valid;
               --  The last channel is the difference to the one before plus half of that; so back to the first.
               if Stream.Channels > 1 then
                  Values (Values'Last) := Signed (Raw (Values (Values'Last)) + Raw (Values (Values'Last - 1) / 2));
                  for C in reverse 1 .. Values'Last - 1 loop
                     Values (C) := Signed (Raw (Values (C + 1)) - Raw (Values (C)));
                  end loop;
               end if;
               for C in Values'Range loop
                  Item.Samples ((C - 1) * Stream.Frame_Length + Frames) := Signed
                    (Shift_Right_Arithmetic (Shift_Left (Raw (Values (C)), 32 - Stream.Bits), 32 - Stream.Bits));
               end loop;
            end;
            Frames := Frames + 1;
         end loop;
      end;
      if not Valid then
         if Reached < 0 then
            Fail (D.Tta_Bad_Frame, Malformed, "a TTA frame ends too early");
            return;
         end if;
         --  The padding of the last byte does not give a whole sample.
         Frames := Reached;
      end if;
      Into.Prepare (Stream.Channels, Frames, Descriptions.Integer_Samples, Stream.Bits, Status);
      if Status /= Ok then
         return;
      end if;
      for C in 1 .. Stream.Channels loop
         declare
            First : constant Natural := (C - 1) * Stream.Frame_Length;
         begin
            Into.Put (C, 0, Item.Samples (First .. First + Frames - 1));
         end;
      end loop;
      Into.Set_Frames (Frames);
   end Decode;

   overriding procedure Reset (Item : in out TTA_Decoder) is
      pragma Unreferenced (Item);
   begin
      null;  --  every frame starts afresh
   end Reset;

end Audiolib.Internal.Codecs.TTA;
