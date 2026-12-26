with Audiolib.Internal.Opus.SILK_Math;
with Audiolib.Internal.Opus.Ranges;

package body Audiolib.Internal.Opus.Elementary is

   use type Byte_Offset;

   F20  : constant := 960;
   F5   : constant := 240;
   F2_5 : constant := 120;

   --  The result of a frame: the samples decoded, or why none were.
   type Frame_Result is (Frame_OK, Frame_Bad_Argument, Frame_Invalid, Frame_Internal_Error);

   No_Data : constant Byte_Array (1 .. 0) := [others => 0];

   procedure Initialize (D : out Decoder; Channels : Channel_Count) is
   begin
      D := (others => <>);
      D.Channels := Channels;
      D.Stream_Channels := Channels;
      SILK.Initialize (D.SILK_Decoder);
      CELT.Initialize (D.CELT_Decoder, Channels);
      --  A mono decoder downmixes intensity stereo, where the phase inversion would cancel energy.
      CELT.Set_Phase_Inversion_Disabled (D.CELT_Decoder, Channels = 1);
      D.Prev_Mode := None;
      D.Frame_Size := 48_000 / 400;
   end Initialize;

   procedure Reset (D : in out Decoder) is
   begin
      D.Stream_Channels := D.Channels;
      D.Bandwidth := Packets.Narrowband;
      D.Mode := None;
      D.Prev_Mode := None;
      D.Prev_Redundancy := False;
      D.Range_Final := 0;
      CELT.Reset (D.CELT_Decoder);
      SILK.Initialize (D.SILK_Decoder);
      D.Frame_Size := 48_000 / 400;
   end Reset;

   procedure Set_Phase_Inversion_Disabled (D : in out Decoder; Disabled : Boolean) is
   begin
      CELT.Set_Phase_Inversion_Disabled (D.CELT_Decoder, Disabled);
   end Set_Phase_Inversion_Disabled;

   function Pitch (D : Decoder) return Natural is (SILK.Previous_Pitch_Lag (D.SILK_Decoder));

   --  smooth_fade: Overlap samples of PCM from PCM_First become W * In_2 + (1 - W) * In_1 with W the squared
   --  CELT window; the other input is Other from Other_First, and it is In_2 when Other_Is_Second.
   procedure Smooth_Fade
     (PCM             : in out Float_Array;
      PCM_First       : Natural;
      Other           : Float_Array;
      Other_First     : Natural;
      Other_Is_Second : Boolean;
      Channels        : Channel_Count)
   is
      W     : Float;
      In_1  : Float;
      In_2  : Float;
      Index : Natural;
   begin
      for C in 0 .. Channels - 1 loop
         for I in 0 .. F2_5 - 1 loop
            W := CELT_Mode.Window (I) * CELT_Mode.Window (I);
            Index := I * Channels + C;
            if Other_Is_Second then
               In_1 := PCM (PCM_First + Index);
               In_2 := Other (Other_First + Index);
            else
               In_1 := Other (Other_First + Index);
               In_2 := PCM (PCM_First + Index);
            end if;
            PCM (PCM_First + Index) := W * In_2 + (1.0 - W) * In_1;
         end loop;
      end loop;
   end Smooth_Fade;

   function To_Mode (Mode : Packets.Mode_Kind) return Mode_State is
     (case Mode is
         when Packets.SILK_Only => SILK_Only,
         when Packets.Hybrid    => Hybrid,
         when Packets.CELT_Only => CELT_Only);

   --  opus_decode_frame. Data holds the frame; it is treated as lost when it holds at most one byte.
   procedure Decode_Frame
     (D             : in out Decoder;
      Data          : Byte_Array;
      PCM           : in out Float_Array;
      First         : Natural;
      Frame_Size_In : Natural;
      Samples       : out Natural;
      Result        : out Frame_Result)
   is
      Channels         : constant Channel_Count := D.Channels;
      Frame_Size       : Natural := Frame_Size_In;
      Length           : Integer := Data'Length;
      Present          : Boolean := Data'Length > 1;
      Audio_Size       : Natural;
      Mode             : Mode_State;
      Dec              : Ranges.Decoder;
      Transition       : Boolean := False;
      PCM_Transition   : Float_Array (0 .. 2 * F5 - 1) := [others => 0.0];
      Redundant_Audio  : Float_Array (0 .. 2 * F5 - 1) := [others => 0.0];
      PCM_SILK         : SILK.Int_16_Array (0 .. 2 * Max_Packet_Samples - 1) := [others => 0];
      SILK_Frame       : SILK.Int_16_Array (0 .. 2 * F20 - 1);
      Redundancy       : Boolean := False;
      Redundancy_Bytes : Integer := 0;
      CELT_To_SILK     : Boolean := False;
      Redundant_Range  : Unsigned_32 := 0;
      Start_Band       : Natural := 0;
      CELT_Valid       : Boolean := True;
      Valid            : Boolean;
      Inner_Samples    : Natural;
      Inner_Result     : Frame_Result;
   begin
      Samples := 0;
      Result := Frame_OK;
      if Frame_Size < F2_5 then
         Result := Frame_Bad_Argument;
         return;
      end if;

      if Length <= 1 then
         Present := False;
         Frame_Size := Natural'Min (Frame_Size, D.Frame_Size);
      end if;

      if Present then
         Audio_Size := D.Frame_Size;
         Mode := D.Mode;
         Ranges.Start (Dec, Data);
      else
         Audio_Size := Frame_Size;
         if D.Prev_Mode = None then
            PCM (First .. First + Audio_Size * Channels - 1) := [others => 0.0];
            Samples := Audio_Size;
            return;
         end if;
         Mode := D.Prev_Mode;
      end if;

      --  Concealment of CELT and hybrid frames of more than 20 ms takes several calls.
      if not Present and then Frame_Size > F20 and then Mode /= SILK_Only then
         declare
            Done : Natural := 0;
         begin
            loop
               Decode_Frame (D, No_Data, PCM, First + Done * Channels, F20, Inner_Samples, Inner_Result);
               if Inner_Result /= Frame_OK or else Inner_Samples /= F20 then
                  Result := Frame_Internal_Error;
                  return;
               end if;
               Done := Done + F20;
               exit when Done >= Frame_Size;
            end loop;
            Samples := Frame_Size;
            return;
         end;
      end if;

      if Present and then D.Prev_Mode /= None
        and then ((Mode = CELT_Only and then D.Prev_Mode /= CELT_Only and then not D.Prev_Redundancy)
                  or else (Mode /= CELT_Only and then D.Prev_Mode = CELT_Only))
      then
         Transition := True;
         if Mode = CELT_Only then
            Decode_Frame (D, No_Data, PCM_Transition, 0, Natural'Min (F5, Audio_Size), Inner_Samples, Inner_Result);
         end if;
      end if;

      if Audio_Size > Frame_Size then
         Result := Frame_Bad_Argument;
         return;
      end if;
      Frame_Size := Audio_Size;

      --  SILK.
      if Mode /= CELT_Only then
         declare
            Decoded  : Natural := 0;
            Position : Natural := 0;
            Count    : Natural;
         begin
            if D.Prev_Mode = CELT_Only then
               SILK.Initialize (D.SILK_Decoder);
            end if;
            if Present then
               D.Internal_Channels := D.Stream_Channels;
               if Mode = SILK_Only then
                  D.Internal_Rate := (case D.Bandwidth is
                                         when Packets.Narrowband => 8_000,
                                         when Packets.Mediumband => 12_000,
                                         when others             => 16_000);
               else
                  D.Internal_Rate := 16_000;
               end if;
            end if;
            loop
               SILK.Decode
                 (D.SILK_Decoder, Dec,
                  Output_Channels   => Channels,
                  Internal_Channels => D.Internal_Channels,
                  Internal_Rate     => D.Internal_Rate,
                  Payload_Ms        => Natural'Max (10, 1_000 * Audio_Size / 48_000),
                  Loss              => (if Present then SILK.Normal else SILK.Lost),
                  New_Packet        => Decoded = 0,
                  PCM               => SILK_Frame,
                  Samples           => Count,
                  Valid             => Valid);
               if not Valid then
                  if not Present then
                     Count := Frame_Size;
                     SILK_Frame := [others => 0];
                  else
                     Result := Frame_Invalid;
                     return;
                  end if;
               end if;
               PCM_SILK (Position .. Position + Count * Channels - 1) := SILK_Frame (0 .. Count * Channels - 1);
               Position := Position + Count * Channels;
               Decoded := Decoded + Count;
               exit when Decoded >= Frame_Size;
            end loop;
         end;
      end if;

      if Mode /= CELT_Only and then Present
        and then Ranges.Tell (Dec) + 17 + (if D.Mode = Hybrid then 20 else 0) <= 8 * Length
      then
         Redundancy := (if Mode = Hybrid then Ranges.Bit_Log_P (Dec, 12) else True);
         if Redundancy then
            CELT_To_SILK := Ranges.Bit_Log_P (Dec, 1);
            if Mode = Hybrid then
               Redundancy_Bytes := Integer (Ranges.Uniform (Dec, 256)) + 2;
            else
               Redundancy_Bytes := Length - (Ranges.Tell (Dec) + 7) / 8;
            end if;
            Length := Length - Redundancy_Bytes;
            if Length * 8 < Ranges.Tell (Dec) then
               Length := 0;
               Redundancy_Bytes := 0;
               Redundancy := False;
            end if;
            Ranges.Shrink (Dec, Redundancy_Bytes);
         end if;
      end if;
      if Mode /= CELT_Only then
         Start_Band := 17;
      end if;

      CELT.Set_End_Band (D.CELT_Decoder, (case D.Bandwidth is
                                             when Packets.Narrowband                     => 13,
                                             when Packets.Mediumband | Packets.Wideband => 17,
                                             when Packets.Superwideband                  => 19,
                                             when Packets.Fullband                       => 21));
      CELT.Set_Stream_Channels (D.CELT_Decoder, D.Stream_Channels);

      if Redundancy then
         Transition := False;
      end if;

      if Transition and then Mode /= CELT_Only then
         Decode_Frame (D, No_Data, PCM_Transition, 0, Natural'Min (F5, Audio_Size), Inner_Samples, Inner_Result);
      end if;

      --  The 5 ms redundant CELT frame of a CELT to SILK transition.
      if Redundancy and then CELT_To_SILK then
         CELT.Set_Start_Band (D.CELT_Decoder, 0);
         CELT.Decode (D.CELT_Decoder, Data (Data'First + Byte_Offset (Length) ..
                                             Data'First + Byte_Offset (Length + Redundancy_Bytes) - 1),
                      Redundant_Audio, F5, Valid);
         Redundant_Range := CELT.Final_Range (D.CELT_Decoder);
      end if;

      CELT.Set_Start_Band (D.CELT_Decoder, Start_Band);

      if Mode /= SILK_Only then
         if Mode /= D.Prev_Mode and then D.Prev_Mode /= None and then not D.Prev_Redundancy then
            CELT.Reset (D.CELT_Decoder);
         end if;
         declare
            Part : Float_Array (0 .. Natural'Min (F20, Frame_Size) * Channels - 1);
         begin
            CELT.Decode (D.CELT_Decoder, Dec, (if Present then Length else 0), Part, Natural'Min (F20, Frame_Size),
                         CELT_Valid);
            PCM (First .. First + Part'Length - 1) := Part;
         end;
      else
         PCM (First .. First + Frame_Size * Channels - 1) := [others => 0.0];
         --  A hybrid to SILK transition lets the CELT MDCT fade out by decoding a silence frame.
         if D.Prev_Mode = Hybrid and then not (Redundancy and then CELT_To_SILK and then D.Prev_Redundancy) then
            declare
               Silence : constant Byte_Array (1 .. 2) := [16#FF#, 16#FF#];
               Part    : Float_Array (0 .. F2_5 * Channels - 1);
            begin
               CELT.Set_Start_Band (D.CELT_Decoder, 0);
               CELT.Decode (D.CELT_Decoder, Silence, Part, F2_5, Valid);
               PCM (First .. First + Part'Length - 1) := Part;
            end;
         end if;
      end if;

      if Mode /= CELT_Only then
         for I in 0 .. Frame_Size * Channels - 1 loop
            PCM (First + I) := PCM (First + I) + Float (Long_Float (PCM_SILK (I)) * (1.0 / 32_768.0));
         end loop;
      end if;

      --  The 5 ms redundant CELT frame of a SILK to CELT transition.
      if Redundancy and then not CELT_To_SILK then
         CELT.Reset (D.CELT_Decoder);
         CELT.Set_Start_Band (D.CELT_Decoder, 0);
         CELT.Decode (D.CELT_Decoder, Data (Data'First + Byte_Offset (Length) ..
                                             Data'First + Byte_Offset (Length + Redundancy_Bytes) - 1),
                      Redundant_Audio, F5, Valid);
         Redundant_Range := CELT.Final_Range (D.CELT_Decoder);
         Smooth_Fade (PCM, First + Channels * (Frame_Size - F2_5), Redundant_Audio, Channels * F2_5,
                      Other_Is_Second => True, Channels => Channels);
      end if;
      if Redundancy and then CELT_To_SILK then
         PCM (First .. First + Channels * F2_5 - 1) := Redundant_Audio (0 .. Channels * F2_5 - 1);
         Smooth_Fade (PCM, First + Channels * F2_5, Redundant_Audio, Channels * F2_5,
                      Other_Is_Second => False, Channels => Channels);
      end if;
      if Transition then
         if Audio_Size >= F5 then
            PCM (First .. First + Channels * F2_5 - 1) := PCM_Transition (0 .. Channels * F2_5 - 1);
            Smooth_Fade (PCM, First + Channels * F2_5, PCM_Transition, Channels * F2_5,
                         Other_Is_Second => False, Channels => Channels);
         else
            Smooth_Fade (PCM, First, PCM_Transition, 0, Other_Is_Second => False, Channels => Channels);
         end if;
      end if;

      if Length <= 1 then
         D.Range_Final := 0;
      else
         D.Range_Final := Ranges.Final_Range (Dec) xor Redundant_Range;
      end if;

      D.Prev_Mode := Mode;
      D.Prev_Redundancy := Redundancy and then not CELT_To_SILK;
      if not CELT_Valid then
         Result := Frame_Internal_Error;
         return;
      end if;
      Samples := Audio_Size;
   end Decode_Frame;

   procedure Decode
     (D              : in out Decoder;
      Packet         : Byte_Array;
      Self_Delimited : Boolean;
      PCM            : out Float_Array;
      Samples        : out Natural;
      Consumed       : out Natural;
      Status         : out Decode_Status;
      Problem        : out Packets.Violation)
   is
      use type Packets.Violation;
      TOC      : constant Packets.TOC_Info := Packets.Info (Packet (Packet'First));
      Info     : Packets.Packet_Info;
      Decoded  : Natural := 0;
      Count    : Natural;
      Result   : Frame_Result;
   begin
      PCM := [others => 0.0];
      Samples := 0;
      Consumed := 0;
      Status := OK;

      D.Mode := To_Mode (TOC.Mode);
      D.Bandwidth := TOC.Bandwidth;
      D.Frame_Size := TOC.Samples;
      D.Stream_Channels := (if TOC.Stereo then 2 else 1);

      Packets.Parse (Packet, Self_Delimited, Info, Problem);
      if Problem /= Packets.None then
         Status := Invalid_Packet;
         return;
      end if;
      if Info.Count * D.Frame_Size > Max_Packet_Samples then
         Status := Buffer_Too_Small;
         return;
      end if;

      for K in 1 .. Info.Count loop
         begin
            Decode_Frame
              (D,
               Packet (Packet'First + Byte_Offset (Info.Frames (K).First) ..
                       Packet'First + Byte_Offset (Info.Frames (K).First + Info.Frames (K).Length) - 1),
               PCM, PCM'First + Decoded * D.Channels, Max_Packet_Samples - Decoded, Count, Result);
         exception
            when SILK_Math.Stream_Overflow =>
               --  A damaged frame drove the SILK arithmetic out of its defined range; its state is unusable.
               Reset (D);
               Result := Frame_Invalid;
         end;
         if Result /= Frame_OK then
            Status := Invalid_Packet;
            PCM := [others => 0.0];
            Samples := 0;
            return;
         end if;
         Decoded := Decoded + Count;
      end loop;
      Samples := Decoded;
      Consumed := (if Self_Delimited then Info.Packet_End else Packet'Length);
   end Decode;

   procedure Conceal (D : in out Decoder; PCM : out Float_Array; Frame_Size : Positive; Samples : out Natural) is
      Result : Frame_Result;
   begin
      PCM := [others => 0.0];
      begin
         Decode_Frame (D, No_Data, PCM, PCM'First, Frame_Size, Samples, Result);
      exception
         when SILK_Math.Stream_Overflow =>
            Reset (D);
            Result := Frame_Invalid;
      end;
      if Result /= Frame_OK then
         PCM := [others => 0.0];
         Samples := 0;
      end if;
   end Conceal;

end Audiolib.Internal.Opus.Elementary;
