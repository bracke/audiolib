package body Audiolib.Internal.Opus.Packets is

   use type Byte_Offset;

   function Info (TOC : Byte) return TOC_Info is
      T      : constant Natural := Natural (TOC);
      Config : constant Natural := T / 8;
      Result : TOC_Info;
   begin
      Result.Config := Config;
      Result.Stereo := (T / 4) mod 2 = 1;
      Result.Code := T mod 4;
      if Config >= 16 then
         Result.Mode := CELT_Only;
         Result.Bandwidth :=
           (case (Config - 16) / 4 is when 0 => Narrowband, when 1 => Wideband, when 2 => Superwideband,
               when others => Fullband);
         Result.Samples := 120 * 2 ** (Config mod 4);
      elsif Config >= 12 then
         Result.Mode := Hybrid;
         Result.Bandwidth := (if Config >= 14 then Fullband else Superwideband);
         Result.Samples := (if Config mod 2 = 1 then 960 else 480);
      else
         Result.Mode := SILK_Only;
         Result.Bandwidth := (case Config / 4 is when 0 => Narrowband, when 1 => Mediumband, when others => Wideband);
         Result.Samples := (case Config mod 4 is when 0 => 480, when 1 => 960, when 2 => 1_920, when others => 2_880);
      end if;
      return Result;
   end Info;

   procedure Parse (Data : Byte_Array; Self_Delimited : Boolean; Result : out Packet_Info; Problem : out Violation)
   is
      --  Offsets are relative to Data'First.
      Pos       : Natural := 0;
      Len       : Integer;
      Last_Size : Integer;
      CBR       : Boolean := False;
      Sizes     : array (1 .. Max_Frames) of Integer := [others => 0];
      Count     : Natural;

      function At_Pos (K : Natural) return Natural is (Natural (Data (Data'First + Byte_Offset (K))));

      --  A frame length of §3.2.1 at Pos: 1 or 2 bytes; Bytes 0 when Len does not hold it.
      procedure Size_At (Value : out Integer; Bytes : out Natural) is
      begin
         if Len < 1 then
            Value := -1;
            Bytes := 0;
         elsif At_Pos (Pos) < 252 then
            Value := At_Pos (Pos);
            Bytes := 1;
         elsif Len < 2 then
            Value := -1;
            Bytes := 0;
         else
            Value := 4 * At_Pos (Pos + 1) + At_Pos (Pos);
            Bytes := 2;
         end if;
      end Size_At;

      Bytes : Natural;
   begin
      Result := (others => <>);
      Problem := None;
      if Data'Length < 1 then
         Problem := R1_Empty;
         return;
      end if;
      Result.TOC := Info (Data (Data'First));
      Pos := 1;
      Len := Data'Length - 1;
      Last_Size := Len;
      case Result.TOC.Code is
         when 0 =>
            Count := 1;
         when 1 =>
            Count := 2;
            CBR := True;
            if not Self_Delimited then
               if Len mod 2 = 1 then
                  Problem := R3_Odd_Code_1;
                  return;
               end if;
               Sizes (1) := Len / 2;
               Last_Size := Len / 2;
            end if;
         when 2 =>
            Count := 2;
            Size_At (Sizes (1), Bytes);
            Len := Len - Bytes;
            if Sizes (1) < 0 or else Sizes (1) > Len then
               Problem := R4_Code_2_Length;
               return;
            end if;
            Pos := Pos + Bytes;
            Last_Size := Len - Sizes (1);
         when 3 =>
            if Len < 1 then
               Problem := R6_CBR_Length;
               return;
            end if;
            declare
               Ch : constant Natural := At_Pos (Pos);
            begin
               Pos := Pos + 1;
               Count := Ch mod 64;
               if Count = 0 or else Result.TOC.Samples * Count > 5_760 then
                  Problem := R5_Over_120_ms;
                  return;
               end if;
               Len := Len - 1;
               if (Ch / 64) mod 2 = 1 then
                  --  Padding (RFC 8251 §4: the length is decremented directly).
                  loop
                     if Len <= 0 then
                        Problem := Padding_Overflow;
                        return;
                     end if;
                     declare
                        P : constant Natural := At_Pos (Pos);
                     begin
                        Pos := Pos + 1;
                        Len := Len - 1;
                        Len := Len - (if P = 255 then 254 else P);
                        exit when P /= 255;
                     end;
                  end loop;
               end if;
               if Len < 0 then
                  Problem := Padding_Overflow;
                  return;
               end if;
               CBR := Ch < 128;
               if not CBR then
                  Last_Size := Len;
                  for I in 1 .. Count - 1 loop
                     Size_At (Sizes (I), Bytes);
                     Len := Len - Bytes;
                     if Sizes (I) < 0 or else Sizes (I) > Len then
                        Problem := R7_VBR_Lengths;
                        return;
                     end if;
                     Pos := Pos + Bytes;
                     Last_Size := Last_Size - Bytes - Sizes (I);
                  end loop;
                  if Last_Size < 0 then
                     Problem := R7_VBR_Lengths;
                     return;
                  end if;
               elsif not Self_Delimited then
                  Last_Size := Len / Count;
                  if Last_Size * Count /= Len then
                     Problem := R6_CBR_Length;
                     return;
                  end if;
                  for I in 1 .. Count - 1 loop
                     Sizes (I) := Last_Size;
                  end loop;
               end if;
            end;
      end case;
      if Self_Delimited then
         Size_At (Sizes (Count), Bytes);
         Len := Len - Bytes;
         if Sizes (Count) < 0 or else Sizes (Count) > Len then
            Problem := R7_VBR_Lengths;
            return;
         end if;
         Pos := Pos + Bytes;
         if CBR then
            if Sizes (Count) * Count > Len then
               Problem := R6_CBR_Length;
               return;
            end if;
            for I in 1 .. Count - 1 loop
               Sizes (I) := Sizes (Count);
            end loop;
         elsif Bytes + Sizes (Count) > Last_Size then
            --  Last_Size still holds the bytes of this length field (RFC 6716 Appendix B).
            Problem := R7_VBR_Lengths;
            return;
         end if;
      else
         if Last_Size > Max_Frame_Bytes then
            Problem := R2_Frame_Too_Long;
            return;
         end if;
         Sizes (Count) := Last_Size;
      end if;
      for I in 1 .. Count loop
         if Sizes (I) > Max_Frame_Bytes then
            Problem := R2_Frame_Too_Long;
            return;
         end if;
         Result.Frames (I) := (First => Pos, Length => Sizes (I));
         Pos := Pos + Sizes (I);
      end loop;
      Result.Count := Count;
      Result.Packet_End := Pos;
   end Parse;

   function Samples (Data : Byte_Array) return Natural is
      P       : Packet_Info;
      Problem : Violation;
   begin
      Parse (Data, False, P, Problem);
      return (if Problem = None then P.Count * P.TOC.Samples else 0);
   end Samples;

end Audiolib.Internal.Opus.Packets;
