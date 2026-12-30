with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
package body Audiolib.Wav_Tags is
   use Ada.Strings.Unbounded;
   use Flac_Tags;
   Bad, Too_Long : exception;

   function LE (Value : Natural) return String is
      V : Natural := Value;
      Result : String (1 .. 4);
   begin
      for C of Result loop
         C := Character'Val (V mod 256);
         V := V / 256;
      end loop;
      return Result;
   end LE;

   procedure Rewrite
     (Source  : String;
      Key     : Flac_Tags.Field;
      Value   : String;
      Header  : out Unbounded_String;
      Trailer : out Unbounded_String;
      Offset  : out Natural;
      Size    : out Natural;
      Status  : out Status_Code;
      Diags   : out Diagnostics.Diagnostic_List)
   is
      Name : constant String := (case Key is
         when Title => "INAM", when Artist => "IART", when Album => "IPRD",
         when Date => "ICRD", when Genre => "IGNR", when Comment => "ICMT", when Front_Cover => "");
      Head, Tail : Unbounded_String;
      First : constant Positive := Source'First;
      P : Positive := First;
      Count, Samples, Start : Natural := 0;
      Format : Boolean := False;
      procedure Fail (Code : Status_Code) is
      begin
         Status := Code;
         Diagnostics.Add (Diags, Diagnostics.Wav_Bad_Chunk, Detail => "WAVE edit " & Code'Image);
      end Fail;
      function Length_At (Pos : Positive) return Natural is
         V : Long_Long_Integer := 0;
      begin
         for I in reverse Pos .. Pos + 3 loop
            V := V * 256 + Character'Pos (Source (I));
         end loop;
         if V > Long_Long_Integer (Source'Length) then
            raise Bad;
         end if;
         return Natural (V);
      end Length_At;
      function Checked_Size (Pos, Last : Natural) return Natural is
         N : Natural;
      begin
         Count := Count + 1;
         if Count > 65_536 then
            raise Too_Long;
         end if;
         if Last - Pos < 7 or else (for some C of Source (Pos .. Pos + 3) => C not in ' ' .. '~') then
            raise Bad;
         end if;
         N := Length_At (Pos + 4);
         if N + N mod 2 > Last - Pos - 7 then
            raise Bad;
         end if;
         return N;
      end Checked_Size;
      procedure Put (Bytes : String) is
      begin
         if Bytes'Length > Limit - Length (Head) - Length (Tail) then
            raise Too_Long;
         end if;
         if Samples = 0 then
            Append (Head, Bytes);
         else
            Append (Tail, Bytes);
         end if;
      end Put;
      procedure Copy_Info (Pos : Positive; Last : Natural) is
         Cursor : Positive := Pos;
         Kept : Unbounded_String;
      begin
         while Cursor <= Last loop
            declare
               N : constant Natural := Checked_Size (Cursor, Last);
               Next : constant Positive := Cursor + 8 + N + N mod 2;
            begin
               if Source (Cursor .. Cursor + 3) /= Name then
                  Append (Kept, Source (Cursor .. Next - 1));
               end if;
               Cursor := Next;
            end;
         end loop;
         if Length (Kept) > 0 then
            Put ("LIST" & LE (4 + Length (Kept)) & "INFO");
            Put (To_String (Kept));
         end if;
      end Copy_Info;
   begin
      Header := Null_Unbounded_String;
      Trailer := Null_Unbounded_String;
      Offset := 0;
      Size := 0;
      Diags := Diagnostics.Empty;
      if Source'Length > 128 * 1_024 * 1_024 or else Source'Last = Positive'Last or else Value'Length > 4_096 then
         raise Too_Long;
      elsif Source'Length < 12 or else Source (First .. First + 3) /= "RIFF"
        or else Source (First + 8 .. First + 11) /= "WAVE"
      then
         Fail (Unsupported_Container);
         return;
      elsif Key = Front_Cover then
         Fail (Unsupported_Feature);
         return;
      elsif (for some C of Value => C = ASCII.NUL) or else
        Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Encode
          (Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Decode (Value)) /= Value
      then
         Fail (Invalid_Argument);
         return;
      elsif Length_At (First + 4) /= Source'Length - 8 then
         raise Bad;
      end if;
      Put (Source (First .. First + 11));
      P := First + 12;
      while P <= Source'Last loop
         declare
            N : constant Natural := Checked_Size (P, Source'Last);
            Next : constant Positive := P + 8 + N + N mod 2;
            Id : constant String := Source (P .. P + 3);
         begin
            if Id = "data" then
               if not Format or else Samples /= 0 or else N = 0 then
                  raise Bad;
               end if;
               if Value /= "" then
                  declare
                     L : constant Positive := Value'Length + 1;
                  begin
                     Put ("LIST" & LE (12 + L + L mod 2) & "INFO" & Name & LE (L));
                     Put (Value);
                     Put (String'(1 .. 1 + L mod 2 => ASCII.NUL));
                  end;
               end if;
               Put (Source (P .. P + 7));
               Samples := N;
               Start := P + 8 - First;
               Put (Source (P + 8 + N .. Next - 1));
            elsif N > Limit then
               raise Too_Long;
            elsif Id = "LIST" and then N < 4 then
               raise Bad;
            elsif Id = "LIST" and then Source (P + 8 .. P + 11) = "INFO" then
               Copy_Info (P + 12, P + 7 + N);
            else
               if Id = "fmt " then
                  if Format or else N < 16 then
                     raise Bad;
                  end if;
                  Format := True;
               end if;
               Put (Source (P .. Next - 1));
            end if;
            P := Next;
         end;
      end loop;
      if Samples = 0 then
         raise Bad;
      end if;
      Replace_Slice (Head, 5, 8, LE (Length (Head) + Samples + Length (Tail) - 8));
      Header := Head;
      Trailer := Tail;
      Offset := Start;
      Size := Samples;
      Status := Ok;
   exception
      when Bad => Fail (Malformed);
      when Too_Long => Fail (Over_Limit);
      when Ada.Strings.UTF_Encoding.Encoding_Error => Fail (Invalid_Argument);
   end Rewrite;
end Audiolib.Wav_Tags;
