with Ada.Characters.Handling;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
package body Audiolib.Flac_Tags is
   use Ada.Strings.Unbounded;
   Bad, Too_Long, Invalid : exception;

   function Word (N : Natural; Little : Boolean := False; Size : Positive := 4) return String is
      R : String (1 .. Size);
      V : Natural := N;
   begin
      for I in R'Range loop
         R (if Little then I else Size + 1 - I) := Character'Val (V mod 256);
         V := V / 256;
      end loop;
      return R;
   end Word;

   function Number (S : String; Little : Boolean := False) return Natural is
      V : Long_Long_Integer := 0;
   begin
      for I in 0 .. S'Length - 1 loop
         V := V * 256 + Character'Pos (S (if Little then S'Last - I else S'First + I));
      end loop;
      if V > Long_Long_Integer (Natural'Last) then
         raise Too_Long;
      end if;
      return Natural (V);
   end Number;

   procedure Rewrite
     (Prefix   : String;
      Key      : Field;
      Value    : String;
      Header   : out Unbounded_String;
      Consumed : out Natural;
      Status   : out Status_Code;
      Diags    : out Diagnostics.Diagnostic_List)
   is
      S : String renames Prefix;
      V : String renames Value;
      P : Positive := 5;
      F : constant Natural := V'First - 1;
      Result : Unbounded_String := To_Unbounded_String ("fLaC");
      Last_Block : Positive := 1;
      Found : Boolean := False;
      procedure Fail (Code : Status_Code) is
      begin
         Status := Code;
         Diagnostics.Add (Diags, Diagnostics.Flac_Bad_Metadata, Detail => "FLAC edit " & Code'Image);
      end Fail;
      procedure Block (Kind, Size : Natural) is
      begin
         if Size > Limit - Length (Result) - 4 then
            raise Too_Long;
         end if;
         Last_Block := Length (Result) + 1;
         Append (Result, Character'Val (Kind) & Word (Size, Size => 3));
      end Block;
      procedure Comments (Data : String) is
         I : Positive := Data'First;
         Fields, Vendor : Unbounded_String;
         Count : Natural := 0;
         function Read_Size return Natural is
            At_Byte : constant Positive := I;
         begin
            if I > Data'Last - 3 then
               raise Bad;
            end if;
            I := I + 4;
            return Number (Data (At_Byte .. At_Byte + 3), True);
         end Read_Size;
         procedure Keep (Item : String) is
         begin
            Append (Fields, Word (Item'Length, True));
            Append (Fields, Item);
            Count := Count + 1;
         end Keep;
         L : Natural := Read_Size;
         Name : constant String := Key'Image & "=";
      begin
         if L > Data'Last - I + 1 then
            raise Bad;
         end if;
         Append (Vendor, Data (I .. I + L - 1));
         I := I + L;
         L := Read_Size;
         if L > 65_534 then
            raise Too_Long;
         end if;
         for J in 1 .. L loop
            declare
               N : constant Natural := Read_Size;
            begin
               if N > Data'Last - I + 1 then
                  raise Bad;
               end if;
               if N < Name'Length or else Ada.Characters.Handling.To_Upper
                 (Data (I .. I + Name'Length - 1)) /= Name
               then
                  Keep (Data (I .. I + N - 1));
               end if;
               I := I + N;
            end;
         end loop;
         if I /= Data'Last + 1 then
            raise Bad;
         end if;
         if V /= "" then
            Keep (Name & V);
         end if;
         Block (4, 8 + Length (Vendor) + Length (Fields));
         Append (Result, Word (Length (Vendor), True));
         Append (Result, Vendor);
         Append (Result, Word (Count, True));
         Append (Result, Fields);
      end Comments;
   begin
      Header := Null_Unbounded_String;
      Consumed := 0;
      Diags := Diagnostics.Empty;
      if S'Last >= Positive'Last - 4 or else S'Length > Limit
        or else V'Length > (if Key = Front_Cover then Limit / 2 else 4_096)
      then
         raise Too_Long;
      elsif S'Length < 4 or else S (S'First .. S'First + 3) /= "fLaC" then
         Fail (Unsupported_Container);
         return;
      end if;
      if Key /= Front_Cover then
         if (for some C of V => C = ASCII.NUL) or else
           Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Encode
             (Ada.Strings.UTF_Encoding.Wide_Wide_Strings.Decode (V)) /= V
         then
            raise Invalid;
         end if;
      end if;
      P := S'First + 4;
      loop
         if P > S'Last - 3 then
            raise Bad;
         end if;
         declare
            Code : constant Natural := Character'Pos (S (P));
            Kind : constant Natural := Code mod 128;
            N : constant Natural := Number (S (P + 1 .. P + 3));
         begin
            if (P = S'First + 4) /= (Kind = 0) or else (Kind = 0 and N /= 34) or else Kind > 6
              or else N > S'Last - P - 3
            then
               raise Bad;
            end if;
            P := P + 4;
            if Kind = 4 and Key /= Front_Cover then
               if Found then
                  raise Bad;
               end if;
               Found := True;
               Comments (S (P .. P + N - 1));
            elsif Kind = 6 and N < 4 then
               raise Bad;
            elsif Kind /= 6 or else Key /= Front_Cover or else S (P .. P + 3) /= Word (3) then
               Block (Kind, N);
               Append (Result, S (P .. P + N - 1));
            end if;
            P := P + N;
            exit when Code >= 128;
         end;
      end loop;
      if Key = Front_Cover and V /= "" then
         if V'Length < 33 or else V (F + 1 .. F + 8) /= Character'Val (137) & "PNG" & ASCII.CR & ASCII.LF &
           ASCII.SUB & ASCII.LF or else V (F + 13 .. F + 16) /= "IHDR"
           or else V (F + 26) not in ASCII.STX | ASCII.ACK
           or else Character'Pos (V (F + 25)) /= 8 or else Number (V (F + 17 .. F + 20)) not in 1 .. 8_192
           or else Number (V (F + 21 .. F + 24)) not in 1 .. 8_192
         then
            raise Invalid;
         end if;
         Block (6, 41 + V'Length);
         Append (Result, Word (3) & Word (9) & "image/png" & Word (0) & V (F + 17 .. F + 24) &
                  Word (if V (F + 26) = ASCII.STX then 24 else 32) & Word (0) & Word (V'Length));
         Append (Result, V);
      elsif Key /= Front_Cover and not Found and V /= "" then
         Comments (Word (8, True) & "Audiolib" & Word (0));
      end if;
      Replace_Element (Result, Last_Block, Character'Val (128 + Character'Pos (Element (Result, Last_Block))));
      Header := Result;
      Consumed := P - S'First;
      Status := Ok;
   exception
      when Bad => Fail (Malformed);
      when Too_Long => Fail (Over_Limit);
      when Invalid | Ada.Strings.UTF_Encoding.Encoding_Error => Fail (Invalid_Argument);
   end Rewrite;
end Audiolib.Flac_Tags;
