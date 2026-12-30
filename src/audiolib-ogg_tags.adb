with Audiolib.Internal.Front_Picture;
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
   Bad, Too_Long, Invalid : exception;
   Picture_Key : constant String := "METADATA_BLOCK_PICTURE=";
   Alphabet : constant String := "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

   --  Encode the FLAC picture block in bounded chunks (RFC 4648 section 4).
   procedure Add_Cover (Result : in out Unbounded_String; PNG : String) is
      Prefix : constant String := Internal.Front_Picture (PNG);
      Buffer : String (1 .. 8_192);
      Used, Bits, Acc : Natural := 0;
      procedure Emit (C : Character) is
      begin
         Used := Used + 1;
         Buffer (Used) := C;
         if Used = Buffer'Last then
            Append (Result, Buffer);
            Used := 0;
         end if;
      end Emit;
      procedure Feed (Bytes : String) is
      begin
         for C of Bytes loop
            Acc := Acc * 256 + Character'Pos (C);
            Bits := Bits + 8;
            while Bits >= 6 loop
               Bits := Bits - 6;
               Emit (Alphabet (1 + Acc / 2 ** Bits));
               Acc := Acc mod 2 ** Bits;
            end loop;
         end loop;
      end Feed;
   begin
      if Prefix = "" then
         raise Invalid;
      end if;
      Feed (Prefix);
      Feed (PNG);
      if Bits > 0 then
         Emit (Alphabet (1 + Acc * 2 ** (6 - Bits)));
         while Used mod 4 /= 0 loop
            Emit ('=');
         end loop;
      end if;
      Append (Result, Buffer (1 .. Used));
   end Add_Cover;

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
      --  The first 32 bits of the decoded FLAC block are its picture type.
      function Front (First, N : Natural) return Boolean is
         Kind : Long_Long_Integer := 0;
      begin
         if N < 6 then
            raise Bad;
         end if;
         for K in First .. First + 5 loop
            declare
               C : constant Character := Element (Packet, K);
               J : Natural := 1;
            begin
               while J <= Alphabet'Last and then Alphabet (J) /= C loop
                  J := J + 1;
               end loop;
               if J > Alphabet'Last then
                  raise Bad;
               end if;
               Kind := Kind * 64 + Long_Long_Integer (J - 1);
            end;
         end loop;
         return Kind / 16 = 3;
      end Front;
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
      --  Put the front cover ahead of other images for first-picture readers.
      if Value /= "" then
         declare
            At_Size : constant Natural := Length (Result) + 1;
         begin
            Append (Result, LE (0) & Name);
            if Name = Picture_Key then
               Add_Cover (Result, Value);
            else
               Append (Result, Value);
            end if;
            Overwrite (Result, At_Size, LE (Interfaces.Unsigned_32 (Length (Result) - At_Size - 3)));
            Count := 1;
         end;
      end if;
      for J in 1 .. Total loop
         declare
            N : constant Natural := Size;
         begin
            if N < Name'Length or else Ada.Characters.Handling.To_Upper (Slice (Packet, I, I + Name'Length - 1)) /= Name
              or else (Name = Picture_Key and then not Front (I + Name'Length, N - Name'Length))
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
      Serial, Seq, Shift : Interfaces.Unsigned_32 := 0;
      Pos, Start, Stop, Rest, Used : Natural := 0;
      Pending, Is_Opus, Done : Boolean := False;
      Packet, Result : Unbounded_String;

      procedure Fail (Reason : Status_Code; Detail : Diagnostics.Diagnostic_Code := Diagnostics.Ogg_Bad_Packet) is
      begin
         Status := Reason;
         Diagnostics.Add (Diags, Detail, Detail => "Ogg edit " & Reason'Image);
      end Fail;

      procedure Publish_Page (Page : in out String) is
         Raw : Byte_Array (1 .. Byte_Offset (Page'Length)) with Import, Address => Page'Address;
      begin
         Page (Page'First + 22 .. Page'First + 25) := [others => ASCII.NUL];
         Page (Page'First + 22 .. Page'First + 25) := LE (Internal.CRC.CRC_32 (Raw));
         Append (Result, Page);
      end Publish_Page;

      --  RFC 3533. Leave at least one segment on each remaining comment page.
      --  Keep the terminating lace even when the packet length is a multiple of 255.
      procedure Rebuild is
         Page : String (1 .. O.Max_Page_Bytes);
         Next : Positive := 1;
         Left : Natural := Length (Packet) / 255 + 1;
         Minimum : constant Natural := (Left + H.Segments - Used + 254) / 255;
         Pages : constant Natural :=
           (if Key = Flac_Tags.Front_Cover then Minimum else Natural (Seq));
         N, Tail, Bytes, Last : Natural;
      begin
         if Left < Pages or else Left > Pages * 255 - (H.Segments - Used) then
            raise Too_Long;
         end if;
         Shift := Interfaces.Unsigned_32 (Pages) - Seq;
         Append (Result, S (1 .. Start - 1));
         for J in 1 .. Pages loop
            N := Natural'Min (255, Left - (Pages - J));
            Tail := (if J = Pages then H.Segments - Used else 0);
            Page (1 .. 22) := S (Pos .. Pos + 21);
            Page (6) := (if J = 1 then ASCII.NUL else ASCII.SOH);
            if J /= Pages then
               Page (7 .. 14) := [others => Character'Last];
            end if;
            Page (19 .. 22) := LE (Interfaces.Unsigned_32 (J));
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
            Publish_Page (Page (1 .. Last));
            Next := Next + Bytes;
            Left := Left - N;
         end loop;
      end Rebuild;
   begin
      Header := Null_Unbounded_String;
      Consumed := 0;
      Diags := Diagnostics.Empty;
      if S'Length > 128 * 1_024 * 1_024 or else Value'Length >
        (if Key = Flac_Tags.Front_Cover then 3 * 1_024 * 1_024 else 4_096)
      then
         raise Too_Long;
      elsif Key /= Flac_Tags.Front_Cover and then
        ((for some C of Value => C = ASCII.NUL) or else UTF.Encode (UTF.Decode (Value)) /= Value)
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
                  Edit (Packet, Is_Opus, (if Key = Flac_Tags.Front_Cover then Picture_Key else Key'Image & "="),
                        Value);
                  Rebuild;
                  if Key = Flac_Tags.Front_Cover and then Length (Result) > 4_194_304 then
                     raise Too_Long;
                  end if;
               end if;
            elsif Shift /= 0 then
               --  Recompute only sequence and CRC. Lacing, granules and payload remain identical.
               declare
                  Page : String (1 .. O.Page_Length (H)) := S (Pos .. Pos + O.Page_Length (H) - 1);
               begin
                  Page (19 .. 22) := LE (Seq + Shift);
                  Publish_Page (Page);
               end;
            end if;
         end;
         Pos := Pos + O.Page_Length (H);
         Seq := Seq + 1;
      end loop;
      if not Done or else Pending or else Stop >= S'Last then
         raise Bad;
      end if;
      Header := Result;
      Consumed := (if Shift = 0 then Stop - 1 else S'Length);
      Status := Ok;
   exception
      when Bad => Fail (Malformed);
      when Too_Long => Fail (Over_Limit);
      when Invalid | Ada.Strings.UTF_Encoding.Encoding_Error => Fail (Invalid_Argument);
   end Rewrite;
end Audiolib.Ogg_Tags;
