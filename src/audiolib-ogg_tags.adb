with Ada.Characters.Handling;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Interfaces;
with Audiolib.Internal.CRC;
with Audiolib.Internal.Ogg;

package body Audiolib.Ogg_Tags is
   use Ada.Strings.Unbounded;
   use type Interfaces.Unsigned_32, Flac_Tags.Field;
   package O renames Internal.Ogg;
   package UTF renames Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
   Bad, Too_Long : exception;

   function LE (N : Interfaces.Unsigned_32) return String is
      R : String (1 .. 4);
      V : Interfaces.Unsigned_32 := N;
   begin
      for C of R loop
         C := Character'Val (V mod 256);
         V := V / 256;
      end loop;
      return R;
   end LE;

   procedure Edit (Packet : in out Unbounded_String; Is_Opus : Boolean; Name, Value : String) is
      Magic : constant String := (if Is_Opus then "OpusTags" else ASCII.ETX & "vorbis");
      I : Positive := Magic'Length + 1;
      Count : Interfaces.Unsigned_32 := 0;
      Result : Unbounded_String;
      function Size return Natural is
         N : Interfaces.Unsigned_32 := 0;
      begin
         if I + 3 > Length (Packet) then
            raise Bad;
         end if;
         for J in reverse I .. I + 3 loop
            N := N * 256 + Character'Pos (Element (Packet, J));
         end loop;
         I := I + 4;
         if N > Interfaces.Unsigned_32 (Length (Packet) - I + 1) then
            raise Bad;
         end if;
         return Natural (N);
      end Size;
      Vendor, Total, Slot : Natural;
   begin
      if Length (Packet) < Magic'Length or else Slice (Packet, 1, Magic'Length) /= Magic then
         raise Bad;
      end if;
      Vendor := Size;
      I := I + Vendor;
      Slot := I;
      Total := Size;
      if Total > 65_534 then
         raise Too_Long;
      end if;
      Result := Unbounded_Slice (Packet, 1, I - 1);
      for J in 1 .. Total loop
         declare
            N : constant Natural := Size;
         begin
            if N < Name'Length or else Ada.Characters.Handling.To_Upper (Slice (Packet, I, I + Name'Length - 1)) /= Name
            then
               Append (Result, Unbounded_Slice (Packet, I - 4, I + N - 1));
               Count := Count + 1;
            end if;
            I := I + N;
         end;
      end loop;
      if not Is_Opus and then (I > Length (Packet) or else Character'Pos (Element (Packet, I)) mod 2 = 0) then
         raise Bad;
      end if;
      if Value /= "" then
         Append (Result, LE (Interfaces.Unsigned_32 (Name'Length + Value'Length)) & Name & Value);
         Count := Count + 1;
      end if;
      Overwrite (Result, Slot, LE (Count));
      Append (Result, Unbounded_Slice (Packet, I, Length (Packet)));
      Packet := Result;
   end Edit;

   procedure Rewrite
     (Source   : String;
      Key      : Flac_Tags.Field;
      Value    : String;
      Header   : out Unbounded_String;
      Consumed : out Natural;
      Status   : out Status_Code;
      Diags    : out Diagnostics.Diagnostic_List)
   is
      S : String (1 .. Source'Length) with Import, Address => Source'Address;
      Data : Byte_Array (1 .. Byte_Offset (Source'Length)) with Import, Address => Source'Address;
      H : O.Page_Header;
      Code : Diagnostics.Diagnostic_Code;
      Serial, Seq : Interfaces.Unsigned_32 := 0;
      Pos, Start, Stop, Rest, Used : Natural := 0;
      Pending, Is_Opus, Done : Boolean := False;
      Packet, Result : Unbounded_String;

      procedure Fail (Reason : Status_Code; Detail : Diagnostics.Diagnostic_Code := Diagnostics.Ogg_Bad_Packet) is
      begin
         Status := Reason;
         Diagnostics.Add (Diags, Detail, Detail => "Ogg edit " & Reason'Image);
      end Fail;

      --  RFC 3533. Leave at least one segment on each remaining comment page.
      --  Keep the terminating lace even when the packet length is a multiple of 255.
      procedure Rebuild is
         Page : String (1 .. O.Max_Page_Bytes);
         Raw : Byte_Array (1 .. O.Max_Page_Bytes) with Import, Address => Page'Address;
         Cursor : Positive := Start;
         Next : Positive := 1;
         Left : Natural := Length (Packet) / 255 + 1;
         Pages : constant Natural := Natural (Seq);
         N, Tail, Bytes, Last : Natural;
      begin
         if Left < Pages or else Left > Pages * 255 - (H.Segments - Used) then
            raise Too_Long;
         end if;
         Append (Result, S (1 .. Start - 1));
         for J in 1 .. Pages loop
            N := Natural'Min (255, Left - (Pages - J));
            Tail := (if J = Pages then H.Segments - Used else 0);
            Page (1 .. 22) := S (Cursor .. Cursor + 21);
            Page (23 .. 26) := [others => ASCII.NUL];
            Page (27) := Character'Val (N + Tail);
            Page (28 .. 27 + N) := [others => Character'Last];
            Bytes := N * 255;
            if J = Pages then
               Page (27 + N) := Character'Val (Length (Packet) mod 255);
               Bytes := Length (Packet) - Next + 1;
               Page (28 + N .. 27 + N + Tail) := S (Pos + 27 + Used .. Pos + H.Header_Length - 1);
            end if;
            Last := 27 + N + Tail;
            Page (Last + 1 .. Last + Bytes) := Slice (Packet, Next, Next + Bytes - 1);
            Last := Last + Bytes;
            if J = Pages then
               Page (Last + 1 .. Last + Stop - Rest) := S (Rest .. Stop - 1);
               Last := Last + Stop - Rest;
            end if;
            Page (23 .. 26) := LE (Internal.CRC.CRC_32 (Raw (1 .. Byte_Offset (Last))));
            Append (Result, Page (1 .. Last));
            Next := Next + Bytes;
            Left := Left - N;
            Cursor := Cursor + 27 + Character'Pos (S (Cursor + 26)) * 256;
         end loop;
      end Rebuild;
   begin
      Header := Null_Unbounded_String;
      Consumed := 0;
      Diags := Diagnostics.Empty;
      if S'Length > 128 * 1_024 * 1_024 or else Value'Length > 4_096 then
         raise Too_Long;
      elsif Key = Flac_Tags.Front_Cover or else (for some C of Value => C = ASCII.NUL)
        or else UTF.Encode (UTF.Decode (Value)) /= Value
      then
         Fail (Invalid_Argument);
         return;
      end if;
      Pos := 1;
      while Pos <= S'Last loop
         O.Parse_Page (Data, Byte_Offset (Pos), H, Code, Status);
         if Status /= Ok then
            Fail (Status, Code);
            return;
         end if;
         if H.Sequence /= Seq or else H.First_Page /= (Seq = 0) or else H.Continued /= Pending
           or else H.Segments = 0 or else H.Last_Page /= (Pos + O.Page_Length (H) = S'Last + 1)
         then
            raise Bad;
         end if;
         Pending := H.Lacing (H.Segments - 1) = 255;
         declare
            B : constant Positive := Pos + H.Header_Length;
            Size : Natural := 0;
         begin
            if Seq = 0 then
               Serial := H.Serial;
               Start := Pos + O.Page_Length (H);
               Is_Opus := H.Body_Length >= 19 and then S (B .. B + 7) = "OpusHead";
               if H.Segments /= 1 or else Pending or else
                 (not Is_Opus and then (H.Body_Length /= 30 or else S (B .. B + 6) /= ASCII.SOH & "vorbis"))
               then
                  raise Bad;
               end if;
            elsif H.Serial /= Serial then
               raise Bad;
            elsif not Done then
               for J in 0 .. H.Segments - 1 loop
                  Size := Size + H.Lacing (J);
                  Used := J + 1;
                  Done := H.Lacing (J) < 255;
                  exit when Done;
               end loop;
               if Size + Length (Packet) > Flac_Tags.Limit then
                  raise Too_Long;
               end if;
               Append (Packet, S (B .. B + Size - 1));
               if Done then
                  Rest := B + Size;
                  Stop := Pos + O.Page_Length (H);
                  Edit (Packet, Is_Opus, Key'Image & "=", Value);
                  Rebuild;
               end if;
            end if;
         end;
         Pos := Pos + O.Page_Length (H);
         Seq := Seq + 1;
      end loop;
      if not Done or else Pending or else Stop >= S'Last then
         raise Bad;
      end if;
      Header := Result;
      Consumed := Stop - 1;
      Status := Ok;
   exception
      when Bad => Fail (Malformed);
      when Too_Long => Fail (Over_Limit);
      when Ada.Strings.UTF_Encoding.Encoding_Error => Fail (Invalid_Argument);
   end Rewrite;
end Audiolib.Ogg_Tags;
