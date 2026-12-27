with Ada.Strings.Unbounded;
with Interfaces;
with Audiolib_Fixtures.AAC;

package body Audiolib_Fixtures.AC3 is

   use Ada.Strings.Unbounded;
   use Interfaces;
   use type Ada.Streams.Stream_Element_Offset;

   procedure Seal (Data : in out Byte_Array) is
      Value : Unsigned_16 := 0;
   begin
      for K in Data'First + 2 .. Data'Last - 2 loop
         Value := Value xor Shift_Left (Unsigned_16 (Data (K)), 8);
         for Bit in 1 .. 8 loop
            Value := (if (Value and 16#8000#) /= 0 then Shift_Left (Value, 1) xor 16#8005# else Shift_Left (Value, 1));
         end loop;
      end loop;
      Data (Data'Last - 1) := Byte (Shift_Right (Value, 8));
      Data (Data'Last) := Byte (Value and 255);
   end Seal;

   --  The frame of Bytes bytes that starts with Bits, filled up with alternating bits.
   function Finish (Bits : Unbounded_String; Bytes : Positive) return Byte_Array is
      Head   : constant Byte_Array :=
        AAC.From_Bits (To_String (Bits) & [for K in 1 .. (-Length (Bits)) mod 8 => (if K mod 2 = 1 then '1' else '0')]);
      Result : Byte_Array (1 .. Ada.Streams.Stream_Element_Offset (Bytes)) :=
        [others => (if Length (Bits) mod 2 = 0 then 2#10101010# else 2#01010101#)];
   begin
      Result (1 .. Head'Length) := Head;
      Seal (Result);
      return Result;
   end Finish;

   function Random_Frame (Item : Shape; Seed : Positive) return Byte_Array is
      Bits  : Unbounded_String;
      State : Unsigned_64 := Unsigned_64 (Seed) * 16#9E37_79B9_7F4A_7C15#;

      --  A random number in 0 .. Limit - 1.
      function Pick (Limit : Positive) return Natural is
      begin
         State := State xor Shift_Left (State, 13);
         State := State xor Shift_Right (State, 7);
         State := State xor Shift_Left (State, 17);
         return Natural (Shift_Right (State, 13) mod Unsigned_64 (Limit));
      end Pick;

      function One_In (Count : Positive) return Boolean is (Pick (Count) = 0);

      procedure Put (Value : Natural; Width : Positive) is
      begin
         Append (Bits, AAC.Bits (Value, Width));
      end Put;

      procedure Put (Value : Boolean) is
      begin
         Append (Bits, (if Value then '1' else '0'));
      end Put;

      --  Width random bits.
      procedure Put_Random (Width : Positive) is
      begin
         for K in 1 .. Width loop
            Put (One_In (2));
         end loop;
      end Put_Random;

      --  A flag, and Width random bits when it is set.
      procedure Put_Optional (Width : Positive) is
         Present : constant Boolean := One_In (3);
      begin
         Put (Present);
         if Present then
            Put_Random (Width);
         end if;
      end Put_Optional;

      --  A length field of Width bits and that many bytes plus Extra.
      procedure Put_Bytes (Width : Positive; Extra : Natural) is
         Count : constant Natural := Pick (5);
      begin
         Put (Count, Width);
         if Count + Extra > 0 then
            Put_Random (8 * (Count + Extra));
         end if;
      end Put_Bytes;

      Mode : Natural renames Item.Mode;
      Low  : Boolean renames Item.Low_Frequency;
      Full : constant Positive := (case Mode is when 1 => 1, when 0 | 2 => 2, when 3 | 4 => 3, when 5 | 6 => 4,
                                   when others => 5);
      Twin : constant Positive := (if Mode = 0 then 2 else 1);
      Last : constant Natural := Item.Blocks - 1;

      Bytes : constant Positive :=
        (if Item.Enhanced then 3_200
         else (case Item.Rate_Code is when 0 => 2_560, when 1 => 2_786, when others => 3_840));

      type Flags is array (Positive range <>) of Boolean;
      type Block_Flags is array (0 .. 5) of Boolean;
      type Strategies is array (0 .. 5, 0 .. 6) of Natural;   --  channel 0 is the coupling channel, 6 the LFE

      New_Coupling : Block_Flags := [others => False];
      Coupling     : Block_Flags := [others => False];
      Plan         : Strategies := [others => [others => 0]];

      Coupled      : Flags (1 .. 5) := [others => False];
      Told         : Flags (1 .. 5) := [others => False];     --  coupling coordinates were sent
      Leaks        : Boolean := False;
      Phases       : Boolean := False;
      Couple_Begin : Natural := 0;
      Couple_End   : Natural := 0;                            --  the last sub-band
      Couple_Bands : Natural := 0;
      Start_Bin    : Natural := 0;
      Stop_Bin     : Natural := 0;
      Matrix_Bands : Natural := 4;                            --  of rematrixing under coupling
      Finer        : Boolean := False;                        --  enhanced coupling
      Structure    : Flags (1 .. 21) := [9 | 11 | 13 | 15 .. 17 | 19 .. 21 => True, others => False];
      Wide         : constant Boolean := Item.Extended and then Item.Enhanced;
      Extend_Begin : constant Natural := 4 + Pick (4);        --  the code spxbegf, for sub-bands 6, 7, 9, 11
      Extend_Sub   : constant Natural := (if Extend_Begin < 6 then Extend_Begin + 2 else 2 * Extend_Begin - 3);
      Extend_End   : constant Natural := 5 + Pick (3);        --  the code spxendf, for sub-bands 13, 15, 17
      Extend_Last  : constant Natural := 2 * Extend_End + 3;
      Extend_Bands : Natural := 1;
      Ends         : array (1 .. 5) of Natural := [others => 0];

      Has_Delta : array (0 .. 5) of Boolean := [others => False];

      Models, Switches, Fast_Gains, Deltas, Skips : Boolean := True;
      Offsets      : Natural := 2;

      procedure Put_Exponents (Groups, Channel : Natural) is
         Value : Integer := 6 + Pick (8);
         Code  : Natural;
         Step  : Integer;
      begin
         if Channel = 0 then
            Put (Value / 2, 4);
            Value := Value / 2 * 2;
         else
            Put (Value, 4);
         end if;
         for G in 1 .. Groups loop
            Code := 0;
            for K in 1 .. 3 loop
               Step := Pick (5) - 2;
               if Value + Step not in 3 .. 18 then
                  Step := 0;
               end if;
               Value := Value + Step;
               Code := 5 * Code + Step + 2;
            end loop;
            Put (Code, 7);
         end loop;
         if Channel in 1 .. 5 then
            Put (Pick (4), 2);
         end if;
      end Put_Exponents;

      procedure Put_Delta (Coupling_Channel : Boolean) is
         Segments : constant Positive := 1 + Pick (3);
      begin
         Put (Segments - 1, 3);
         for K in 1 .. Segments loop
            Put ((if Coupling_Channel and then K = 1 then 28 + Pick (4) else Pick (7)), 5);
            Put (1 + Pick (4), 4);
            Put (Pick (8), 3);
         end loop;
      end Put_Delta;

      procedure Put_AC3_Information is
      begin
         Put (16#0B77#, 16);
         Put (0, 16);
         Put (Item.Rate_Code, 2);
         Put (36, 6);
         Put (8, 5);
         Put (0, 3);
         Put (Mode, 3);
         if Mode mod 2 = 1 and then Mode /= 1 then
            Put (Pick (3), 2);
         end if;
         if Mode >= 4 then
            Put (Pick (3), 2);
         end if;
         if Mode = 2 then
            Put (Pick (3), 2);
         end if;
         Put (Low);
         for K in 1 .. Twin loop
            Put (1 + Pick (31), 5);
            Put_Optional (8);
            Put_Optional (8);
            Put_Optional (7);
         end loop;
         Put (Pick (4), 2);
         Put_Optional (14);
         Put_Optional (14);
         Put (True);
         Put_Bytes (6, 1);
      end Put_AC3_Information;

      procedure Put_Enhanced_Information is
         Mixing : constant Boolean := One_In (2);
         Info   : constant Boolean := One_In (2);
      begin
         Put (16#0B77#, 16);
         Put ((if Item.Dependent then 1 else 0), 2);
         Put (0, 3);
         Put (Bytes / 2 - 1, 11);
         Put (Item.Rate_Code, 2);
         Put ((case Item.Blocks is when 1 => 0, when 2 => 1, when 3 => 2, when others => 3), 2);
         Put (Mode, 3);
         Put (Low);
         Put (16, 5);
         for K in 1 .. Twin loop
            Put (1 + Pick (31), 5);
            Put_Optional (8);
         end loop;
         if Item.Dependent then
            Put (Item.Map /= 0);
            if Item.Map /= 0 then
               Put (Item.Map, 16);
            end if;
         end if;
         Put (Mixing);
         if Mixing then
            if Mode > 2 then
               Put_Random (2 + (if Mode mod 2 = 1 then 6 else 0) + (if Mode >= 4 then 6 else 0));
            end if;
            if Low then
               Put_Optional (5);
            end if;
         end if;
         if Mixing and then not Item.Dependent then
            for K in 1 .. Twin loop
               Put_Optional (6);
            end loop;
            Put_Optional (6);
            case Pick (4) is
               when 0      => Put (0, 2);
               when 1      =>
                  Put (1, 2);
                  Put_Random (5);
               when 2      =>
                  Put (2, 2);
                  Put_Random (12);
               when others =>
                  Put (3, 2);
                  Put_Bytes (5, 2);
            end case;
            if Mode < 2 then
               for K in 1 .. Twin loop
                  Put_Optional (14);
               end loop;
            end if;
            if One_In (2) then
               Put (True);
               for K in 1 .. (if Item.Blocks = 1 then 0 else Item.Blocks) loop
                  Put_Optional (5);
               end loop;
               if Item.Blocks = 1 then
                  Put_Random (5);
               end if;
            else
               Put (False);
            end if;
         end if;
         Put (Info);
         if Info then
            Put_Random (5 + (if Mode = 2 then 4 elsif Mode >= 6 then 2 else 0));
            for K in 1 .. Twin loop
               Put_Optional (8);
            end loop;
            Put (False);
         end if;
         if Item.Blocks /= 6 and then not Item.Dependent then
            Put (False);
         end if;
         Put (True);
         Put_Bytes (6, 1);
      end Put_Enhanced_Information;

      procedure Put_Audio_Frame is
      begin
         if Item.Blocks = 6 then
            Put (True);
            Put (False);
         end if;
         Offsets := (if Item.Common then 0 elsif Item.Blocks = 1 then Pick (3) else 1 + Pick (2));
         Models := One_In (2);
         Switches := Item.Switched;
         Fast_Gains := One_In (2);
         Deltas := One_In (2);
         Skips := One_In (2);
         Put (Offsets, 2);
         Put (False);
         Put (Switches);
         Put (True);
         Put (Models);
         Put (Fast_Gains);
         Put (Deltas);
         Put (Skips);
         Put (Wide);
         if Mode > 1 then
            for B in 0 .. Last loop
               if B > 0 then
                  Put (New_Coupling (B));
               end if;
               if New_Coupling (B) then
                  Put (Coupling (B));
               end if;
            end loop;
         end if;
         for B in 0 .. Last loop
            for C in 0 .. Full loop
               if C > 0 or else Coupling (B) then
                  Put (Plan (B, C), 2);
               end if;
            end loop;
         end loop;
         if Low then
            for B in 0 .. Last loop
               Put (Plan (B, 6), 1);
            end loop;
         end if;
         if Item.Dependent then
            null;
         elsif Item.Blocks = 6 then
            Put_Random (5 * Full);
         else
            Put (False);
         end if;
         if Offsets = 0 then
            Put (24 + Pick (8), 6);
            Put (Pick (16), 4);
         end if;
         if Wide then
            for C in 1 .. Full loop
               Put_Optional (5);
            end loop;
         end if;
         if Item.Blocks > 1 then
            Put (False);
         end if;
      end Put_Audio_Frame;

      procedure Put_Extension (B : Natural) is
      begin
         if B > 0 then
            Put (False);
         else
            Put (Wide);
            if Wide then
               if Mode /= 1 then
                  for C in 1 .. Full loop
                     Put (True);
                  end loop;
               end if;
               Put (Pick (3), 2);
               Put (Extend_Begin, 3);
               Put (Extend_End, 3);
               Put (True);
               Extend_Bands := 1;
               for K in Extend_Sub + 1 .. Extend_Last - 1 loop
                  if K = Extend_Last - 1 or else One_In (2) then
                     Put (True);
                  else
                     Put (False);
                     Extend_Bands := Extend_Bands + 1;
                  end if;
               end loop;
            end if;
         end if;
         if Wide then
            for C in 1 .. Full loop
               if B > 0 then
                  Put (True);
               end if;
               Put (31, 5);   --  no noise
               Put (Pick (2), 2);
               for K in 1 .. Extend_Bands loop
                  Put (2 + Pick (5), 4);
                  Put (Pick (4), 2);
               end loop;
            end loop;
         end if;
      end Put_Extension;

      --  The range and the bands of enhanced coupling.
      procedure Put_Finer_Range is
         Fixed : constant Boolean := Item.Amplitude < 32;
         Code  : constant Natural := (if Fixed then 0 elsif Wide then Pick (7) else Pick (16));
         First : constant Natural := (if Code < 3 then 2 * Code elsif Code < 13 then Code + 2 else 2 * Code - 10);
         Least : constant Natural := Integer'Max (0, First - 6);
         Stop  : constant Natural := (if Wide then Extend_Sub + 3 else 7 + Least + Pick (16 - Least));

         function Bin (Sub : Natural) return Natural is (if Sub < 4 then 13 + 6 * Sub else 12 * Sub - 11);

         Explicit : constant Boolean := not One_In (4);
      begin
         Put (Code, 4);
         if not Wide then
            Put (Stop - 7, 4);
         end if;
         Put (Explicit);
         Couple_Bands := 1;
         for K in First + 1 .. Stop - 1 loop
            if Explicit and then K >= 9 then
               Structure (K) := One_In (2);
               Put (Structure (K));
            end if;
            Couple_Bands := Couple_Bands + Boolean'Pos (not Structure (K));
         end loop;
         Start_Bin := Bin (First);
         Stop_Bin := Bin (Stop);
         Matrix_Bands := (if Code < 3 then Code elsif Code < 5 then 3 else 4);
      end Put_Finer_Range;

      --  The range and the bands of a frame that can be said in both ways: sub-band K of standard coupling is
      --  sub-band K + 4 of enhanced coupling.
      procedure Put_Twin_Range is
         Joined : Boolean;
      begin
         Couple_Begin := Pick (if Wide then 3 else 9);
         Couple_End := (if Wide then Extend_Sub - 2 else Natural'Max (Natural'Max (2, Couple_Begin), 4 + Pick (14)));
         Put ((if not Finer then Couple_Begin elsif Couple_Begin = 0 then 2 else Couple_Begin + 2), 4);
         if not Wide then
            Put (Couple_End - 2, 4);
         end if;
         Put (True);
         Couple_Bands := 1;
         for K in Couple_Begin + 1 .. Couple_End loop
            Joined := K > 4 and then One_In (2);
            if K > 4 or else not Finer then
               Put (Joined);
            end if;
            Couple_Bands := Couple_Bands + Boolean'Pos (not Joined);
         end loop;
      end Put_Twin_Range;

      --  An amplitude of enhanced coupling, said in either way.
      procedure Put_Amplitude is
         Code : constant Natural := (if Item.Amplitude < 32 then Item.Amplitude else Pick (32));
      begin
         if Finer then
            Put (Code, 5);
         elsif Code = 0 or else Code = 31 then
            Put ((if Code = 0 then 2 else 15), 4);
            Put (0, 4);
         else
            Put (3 + (Code - 1) / 4, 4);
            Put ((case Code mod 4 is when 1 => 11, when 2 => 7, when 3 => 3, when others => 0), 4);
         end if;
      end Put_Amplitude;

      --  The coordinates of a frame that is not of the Standard kind.
      procedure Put_Amplitudes (B : Natural) is
         Later    : Boolean := False;
         Reserved : Boolean;
         Now      : Boolean;
      begin
         if Finer then
            Put (True);
         end if;
         for C in 1 .. Full loop
            if Coupled (C) then
               Now := not Told (C) or else New_Coupling (B) or else One_In (3);
               Reserved := Later and then (not Told (C) or else C mod 2 = 0);
               if Told (C) then
                  Put (Now);
                  if Finer and then Later then
                     Put (Reserved);
                  end if;
               end if;
               if Now then
                  if not Finer then
                     Put (0, 2);
                  end if;
                  for K in 1 .. Couple_Bands loop
                     Put_Amplitude;
                  end loop;
               end if;
               if Finer and then Reserved then
                  for K in 2 .. Couple_Bands loop
                     Put (16#155#, 9);
                  end loop;
               end if;
               if Finer and then Later then
                  Put (True);
               end if;
               Told (C) := True;
               Later := True;
            end if;
         end loop;
      end Put_Amplitudes;

      procedure Put_Coupling (B : Natural) is
         Sent : Boolean := False;
      begin
         if not Item.Enhanced then
            Put (New_Coupling (B));
            if New_Coupling (B) then
               Put (Coupling (B));
            end if;
         end if;
         if New_Coupling (B) and then not Coupling (B) then
            Coupled := [others => False];
            Told := [others => False];
            Leaks := False;
            Phases := False;
         elsif New_Coupling (B) then
            Finer := Item.Coupling = Enhanced_Twin
              or else (Item.Coupling = Any and then (Item.Amplitude < 32 or else Pick (4) > 0));
            if Item.Enhanced then
               Put (Finer);
            end if;
            for C in 1 .. Full loop
               Coupled (C) := Mode = 2 or else C <= 2 or else One_In (2);
               if not (Item.Enhanced and then Mode = 2) then
                  Put (Coupled (C));
               end if;
               Told (C) := Told (C) and then Coupled (C);
            end loop;
            if Item.Coupling = Standard then
               Phases := Mode = 2 and then One_In (2);
            else
               Phases := False;
            end if;
            if Mode = 2 and then not Finer then
               Put (Phases);
            end if;
            if Item.Coupling = Any and then Finer then
               Put_Finer_Range;
            elsif Item.Coupling /= Standard then
               Put_Twin_Range;
            else
               Couple_Begin := Pick (if Wide then 3 else 9);
               Put (Couple_Begin, 4);
               if Wide then
                  Couple_End := Extend_Sub - 2;
               else
                  Couple_End := Natural'Max (Couple_Begin, 4 + Pick (14));
                  if Couple_End < 2 then
                     Couple_End := 2;
                  end if;
                  Put (Couple_End - 2, 4);
               end if;
               if Item.Enhanced then
                  Put (True);
               end if;
               Couple_Bands := 1;
               for K in Couple_Begin + 1 .. Couple_End loop
                  if One_In (2) then
                     Put (True);
                  else
                     Put (False);
                     Couple_Bands := Couple_Bands + 1;
                  end if;
               end loop;
            end if;
            if not (Item.Coupling = Any and then Finer) then
               Start_Bin := 37 + 12 * Couple_Begin;
               Stop_Bin := 49 + 12 * Couple_End;
               Matrix_Bands := (if Couple_Begin = 0 then 2 elsif Couple_Begin < 3 then 3 else 4);
            end if;
         end if;
         if Coupling (B) and then Item.Coupling /= Standard then
            Put_Amplitudes (B);
         elsif Coupling (B) then
            for C in 1 .. Full loop
               if Coupled (C) then
                  declare
                     Now : constant Boolean := not Told (C) or else New_Coupling (B) or else One_In (3);
                  begin
                     if not Item.Enhanced or else Told (C) then
                        Put (Now);
                     end if;
                     if Now then
                        Told (C) := True;
                        Sent := Sent or else C <= 2;
                        Put (Pick (2), 2);
                        for K in 1 .. Couple_Bands loop
                           Put ((if One_In (9) then 15 else Pick (6)), 4);
                           Put (Pick (16), 4);
                        end loop;
                     end if;
                  end;
               end if;
            end loop;
            if Phases and then Sent then
               Put_Random (Couple_Bands);
            end if;
         end if;
      end Put_Coupling;

      procedure Put_Allocation (B : Natural) is
         Now : Boolean;
      begin
         if Models then
            Now := B = 0 or else One_In (3);
            Put (Now);
            if Now then
               Put_Random (11);
            end if;
         end if;
         if Item.Enhanced then
            if Offsets > 0 then
               Now := B = 0 or else B = Last or else (New_Coupling (B) and then Coupling (B));
               if B > 0 then
                  Put (Now);
               end if;
               if Now then
                  Put ((if B = Last then 24 + Pick (8) else 0), 6);
                  for C in 0 .. 6 loop
                     if (if Offsets = 1 then C = 0 else (C = 0 and then Coupling (B)) or else C in 1 .. Full
                         or else (C = 6 and then Low))
                     then
                        Put ((if B = Last then Pick (16) else 0), 4);
                     end if;
                  end loop;
               end if;
            end if;
            if Fast_Gains then
               Now := One_In (2);
               Put (Now);
               if Now then
                  Put_Random (3 * (Full + Boolean'Pos (Coupling (B)) + Boolean'Pos (Low)));
               end if;
            end if;
            if not Item.Dependent then
               Put_Optional (10);
            end if;
         else
            Now := B = 0 or else B = Last or else (New_Coupling (B) and then Coupling (B));
            Put (Now);
            if Now then
               Put ((if B = Last then 24 + Pick (8) else 0), 6);
               for K in 1 .. Full + Boolean'Pos (Coupling (B)) + Boolean'Pos (Low) loop
                  Put ((if B = Last then Pick (16) else 0), 4);
                  Put_Random (3);
               end loop;
            end if;
         end if;
         if Coupling (B) then
            Now := not Leaks or else New_Coupling (B) or else One_In (3);
            if not Item.Enhanced or else Leaks then
               Put (Now);
            end if;
            if Now then
               Put_Random (6);
            end if;
            Leaks := True;
         end if;
         if Deltas then
            Now := One_In (2);
            Put (Now);
            if Now then
               declare
                  Kinds : array (0 .. 5) of Natural := [others => 0];
               begin
                  for C in 0 .. Full loop
                     if C > 0 or else Coupling (B) then
                        Kinds (C) :=
                          (if C = 0 and then Item.Common then 2
                           elsif Has_Delta (C) and then not New_Coupling (B) then Pick (3)
                           else 1 + Pick (2));
                        Has_Delta (C) := Kinds (C) = 1 or else (Kinds (C) = 0 and then Has_Delta (C));
                        Put (Kinds (C), 2);
                     end if;
                  end loop;
                  for C in 0 .. Full loop
                     if Kinds (C) = 1 then
                        Put_Delta (C = 0);
                     end if;
                  end loop;
               end;
            end if;
         end if;
         if Skips then
            Now := One_In (3);
            Put (Now);
            if Now then
               Put_Bytes (9, 0);
            end if;
         end if;
      end Put_Allocation;

      procedure Put_Block (B : Natural) is
         Bands : Natural;
         Code  : Natural;
      begin
         if Switches then
            for C in 1 .. Full loop
               Put (Item.Switched and then One_In (3));
            end loop;
         end if;
         for C in 1 .. Full loop
            Put (False);   --  no dither
         end loop;
         for K in 1 .. Twin loop
            if not Item.Steady and then One_In (3) then
               Put (True);
               Put ((if One_In (2) then Pick (32) else 192 + Pick (64)), 8);
            else
               Put (False);
            end if;
         end loop;
         if Item.Enhanced then
            Put_Extension (B);
         end if;
         Put_Coupling (B);
         if Mode = 2 then
            if B > 0 or else not Item.Enhanced then
               Put (True);
            end if;
            Bands := (if Coupling (B) then Matrix_Bands
                      elsif Wide and then Extend_Sub < 4 then 3
                      else 4);
            if Bands > 0 then
               Put_Random (Bands);
            end if;
         end if;
         if not Item.Enhanced then
            for C in (if Coupling (B) then 0 else 1) .. Full loop
               Put (Plan (B, C), 2);
            end loop;
            if Low then
               Put (Plan (B, 6), 1);
            end if;
         end if;
         for C in 1 .. Full loop
            if Plan (B, C) /= 0 then
               if Coupled (C) then
                  Ends (C) := Start_Bin;
               elsif Wide then
                  Ends (C) := 25 + 12 * Extend_Sub;
               else
                  Code := 20 + Pick (41);
                  Put (Code, 6);
                  Ends (C) := 73 + 3 * Code;
               end if;
            end if;
         end loop;
         if Coupling (B) and then Plan (B, 0) /= 0 then
            Put_Exponents
              ((Stop_Bin - Start_Bin) / (case Plan (B, 0) is when 1 => 3, when 2 => 6, when others => 12),
               0);
         end if;
         for C in 1 .. Full loop
            case Plan (B, C) is
               when 0      => null;
               when 1      => Put_Exponents ((Ends (C) - 1) / 3, C);
               when 2      => Put_Exponents ((Ends (C) + 2) / 6, C);
               when others => Put_Exponents ((Ends (C) + 8) / 12, C);
            end case;
         end loop;
         if Low and then Plan (B, 6) /= 0 then
            Put_Exponents (2, 6);
         end if;
         Put_Allocation (B);
      end Put_Block;
   begin
      for B in 0 .. Last loop
         New_Coupling (B) := (if Mode < 2 then B = 0 and then not Item.Enhanced else B = 0 or else One_In (3));
         Coupling (B) :=
           (if Mode < 2 then False
            elsif New_Coupling (B) then Item.Coupling /= Standard or else Pick (3) > 0
            else Coupling (B - 1));
         for C in 0 .. Full loop
            Plan (B, C) :=
              (if New_Coupling (B) or else B = 0 then 1 + Pick (3) elsif One_In (3) then 1 + Pick (3) else 0);
         end loop;
         Plan (B, 6) := (if B = 0 or else One_In (3) then 1 else 0);
      end loop;
      if Item.Enhanced then
         Put_Enhanced_Information;
         Put_Audio_Frame;
      else
         Put_AC3_Information;
         Switches := True;
      end if;
      for B in 0 .. Last loop
         Put_Block (B);
      end loop;
      return Finish (Bits, Bytes);
   end Random_Frame;

   function Random_Stream (Item : Shape; Seed : Positive; Count : Positive) return Byte_Array is
      Result : Builder;
   begin
      for K in 1 .. Count loop
         Result.Bytes (Random_Frame (Item, 1_000 * Seed + K));
      end loop;
      return Result.To_Array;
   end Random_Stream;

end Audiolib_Fixtures.AC3;
