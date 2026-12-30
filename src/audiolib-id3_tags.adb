with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
with Ada.Unchecked_Deallocation;
package body Audiolib.ID3_Tags is
   use Ada.Strings.Unbounded;
   use Flac_Tags;
   use type Byte_Offset;
   package UTF renames Ada.Strings.UTF_Encoding;
   package Wide renames UTF.Wide_Wide_Strings;
   Max_Header : constant := 4 * 1_024 * 1_024;
   Zero : constant Character := ASCII.NUL;
   Bad, Unsupported, Too_Long, Invalid : exception;

   function Word (Size : Natural; Base : Positive := 128) return String is
      R : String (1 .. 4);
      N : Natural := Size;
   begin
      for I in reverse R'Range loop
         R (I) := Character'Val (N mod Base);
         N := N / Base;
      end loop;
      return R;
   end Word;

   function Code (Key : Field; Version : Positive) return String is
     (case Key is
         when Title => "TIT2", when Artist => "TPE1", when Album => "TALB", when Genre => "TCON",
         when Date => (if Version = 3 then "TYER" else "TDRC"), when Comment => "COMM", when Front_Cover => "APIC");

   procedure Walk
     (S : String; Version, Used : out Natural;
      Visit : not null access procedure (Major : Positive; Id, Frame, Payload : String))
   is
      F : constant Natural := S'First - 1;
      P : Positive := 11;
      Count : Natural := 0;
      function Size (At_Pos : Positive; Base : Positive) return Natural is
         N : Natural := 0;
      begin
         for I in At_Pos .. At_Pos + 3 loop
            declare
               B : constant Natural := Character'Pos (S (F + I));
            begin
               if B >= Base then
                  raise Bad;
               elsif N > Max_Header / Base then
                  raise Too_Long;
               end if;
               N := N * Base + B;
            end;
         end loop;
         return N;
      end Size;
   begin
      Version := 4;
      Used := 0;
      if S'Length < 3 or else S (S'First .. F + 3) /= "ID3" then
         return;
      elsif S'Length < 10 then
         raise Bad;
      end if;
      Version := Character'Pos (S (F + 4));
      if Version not in 3 .. 4 or else S (F + 5 .. F + 6) /= Zero & Zero then
         raise Unsupported;
      end if;
      Used := 10 + Size (7, 128);
      if Used > Max_Header then
         raise Too_Long;
      elsif Used > S'Length then
         raise Bad;
      end if;
      while P <= Used loop
         if S (F + P) = Zero then
            if (for some C of S (F + P .. F + Used) => C /= Zero) then
               raise Bad;
            end if;
            exit;
         end if;
         if Used - P < 9 or else (for some C of S (F + P .. F + P + 3) => C not in 'A' .. 'Z' | '0' .. '9') then
            raise Bad;
         elsif S (F + P + 8 .. F + P + 9) /= Zero & Zero then
            raise Unsupported;
         end if;
         Count := Count + 1;
         if Count > 4_096 then
            raise Too_Long;
         end if;
         declare
            N : constant Natural := Size (P + 4, (if Version = 3 then 256 else 128));
         begin
            if N = 0 or else N > Used - P - 9 then
               raise Bad;
            end if;
            Visit (Version, S (F + P .. F + P + 3), S (F + P .. F + P + 9 + N),
                   S (F + P + 10 .. F + P + 9 + N));
            P := P + 10 + N;
         end;
      end loop;
   end Walk;

   --  Manage only English comments with an empty descriptor. Preserve lyrics, translations and named comments.
   function Comment_Start (S : String) return Natural is
      F : constant Positive := S'First;
   begin
      if S'Length < 5 or else S (F + 1 .. F + 3) /= "eng" then
         return 0;
      elsif S (F) in Zero | ASCII.ETX and then S (F + 4) = Zero then
         return F + 5;
      elsif S (F) in ASCII.SOH | ASCII.STX and then S'Length >= 6 then
         if S (F + 4 .. F + 5) = Zero & Zero then
            return F + 6;
         elsif S'Length >= 8 and then S (F + 4 .. F + 5) in UTF.BOM_16BE | UTF.BOM_16LE
           and then S (F + 6 .. F + 7) = Zero & Zero
         then
            return F + 8;
         end if;
      end if;
      return 0;
   end Comment_Start;

   function Decode (Encoding : Character; S : String) return String is
      Last : Natural := S'Last;
      Step : constant Positive := (if Encoding in ASCII.SOH | ASCII.STX then 2 else 1);
      Scheme : UTF.Encoding_Scheme := UTF.UTF_8;
   begin
      for P in S'Range loop
         if (P - S'First) mod Step = 0 and then S (P) = Zero
           and then (Step = 1 or else (P < S'Last and then S (P + 1) = Zero))
         then
            Last := P - 1;
            exit;
         end if;
      end loop;
      case Encoding is
         when Zero =>
            return Wide.Encode (Wide_Wide_String'[for C of S (S'First .. Last) => Wide_Wide_Character'Val
              (Character'Pos (C))]);
         when ASCII.SOH =>
            Scheme := UTF.Encoding (S (S'First .. Last), UTF.UTF_16LE);
         when ASCII.STX => Scheme := UTF.UTF_16BE;
         when ASCII.ETX => null;
         when others => raise Bad;
      end case;
      return Wide.Encode (Wide.Decode (S (S'First .. Last), Scheme));
   end Decode;

   procedure Read
     (Source : in out Sources.Source'Class; Bytes : Byte_Count; Bounds : Limits.Limits;
      Tags : out Descriptions.Tag_Vectors.Vector; Diags : in out Diagnostics.Diagnostic_List)
   is
      type Buffer is access Byte_Array;
      procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Buffer);
      Data : Buffer;
      Last : Byte_Offset;
      Status : Status_Code;
      Version, Used, Total : Natural := 0;
      procedure Visit (Major : Positive; Id, Frame, Payload : String) is
         pragma Unreferenced (Frame);
         P : Natural := Payload'First + 1;
      begin
         if Natural (Tags.Length) >= Bounds.Max_Tags or else Payload'Length > 16_384 then
            return;
         end if;
         for K in Title .. Comment loop
            if Id = Code (K, Major) then
               if K = Comment then
                  P := Comment_Start (Payload);
               end if;
               if P > 0 then
                  declare
                     Value : constant String := Decode (Payload (Payload'First), Payload (P .. Payload'Last));
                  begin
                     if Value /= "" and then Value'Length <= Bounds.Max_Tag_Bytes
                       and then Value'Length <= Bounds.Max_Metadata_Bytes - Total
                     then
                        Tags.Append (Descriptions.Make_Tag (K'Image, Value));
                        Total := Total + Value'Length;
                     end if;
                  end;
               end if;
            end if;
         end loop;
      exception
         when UTF.Encoding_Error | Bad =>
            Diagnostics.Add (Diags, Diagnostics.Generic_Malformed, Diagnostics.Warning, "ID3 text");
      end Visit;
   begin
      Tags.Clear;
      if Bytes not in 10 .. Max_Header or else Bytes > Byte_Count (Bounds.Max_Metadata_Bytes) then
         return;
      end if;
      Data := new Byte_Array (1 .. Byte_Offset (Bytes));
      Source.Read_At (0, Data.all, Last, Status);
      if Status = Ok and then Last = Data'Last then
         declare
            S : String (1 .. Natural (Bytes)) with Import, Address => Data.all'Address;
         begin
            Walk (S, Version, Used, Visit'Access);
         end;
      end if;
      Free (Data);
   exception
      when Bad | Unsupported | Too_Long =>
         Free (Data);
         Tags.Clear;
         Diagnostics.Add (Diags, Diagnostics.Generic_Unsupported, Diagnostics.Warning, "ID3 tag layout");
      when others =>
         Free (Data);
         raise;
   end Read;

   procedure Rewrite
     (Source : String; Key : Field; Value : String;
      Header : out Unbounded_String; Consumed : out Natural;
      Status : out Status_Code; Diags : out Diagnostics.Diagnostic_List)
   is
      Version, Used : Natural := 0;
      Kept, Frames : Unbounded_String;
      Retained : Natural := 0;
      procedure Fail (St : Status_Code; Code : Diagnostics.Diagnostic_Code) is
      begin
         Status := St;
         Diagnostics.Add (Diags, Code, Detail => "ID3 edit " & St'Image);
      end Fail;
      procedure Visit (Major : Positive; Id, Frame, Payload : String) is
         P : Positive := Payload'First + 1;
      begin
         if Id in "SEEK" | "ASPI" | "SIGN" | "CHAP" | "CTOC" | "MLLT" then
            raise Unsupported;
         elsif Id = Code (Key, Major) then
            if Key = Front_Cover then
               while P <= Payload'Last and then Payload (P) /= Zero loop
                  P := P + 1;
               end loop;
               if P >= Payload'Last then
                  raise Bad;
               elsif Payload (P + 1) = ASCII.ETX then
                  return;
               end if;
            elsif Key /= Comment or else Comment_Start (Payload) /= 0 then
               return;
            end if;
         end if;
         Retained := Retained + 1;
         Append (Kept, Frame);
      end Visit;
      procedure Start_Frame (N : Positive) is
      begin
         Append (Frames, Code (Key, Version) & Word (N, (if Version = 3 then 256 else 128)) & Zero & Zero);
      end Start_Frame;
   begin
      Header := Null_Unbounded_String;
      Consumed := 0;
      Diags := Diagnostics.Empty;
      if Source'Last = Positive'Last or else Value'Length > (if Key = Front_Cover then Max_Header else 4_096) then
         raise Too_Long;
      end if;
      Walk (Source, Version, Used, Visit'Access);
      if Source'Length - Used < 4 or else Character'Pos (Source (Source'First + Used)) /= 255
        or else Character'Pos (Source (Source'First + Used + 1)) < 224
      then
         raise Bad;
      end if;
      if Retained = 4_096 and then Value /= "" then
         raise Too_Long;
      end if;
      if Key = Front_Cover and then Value /= "" then
         if Value'Length < 33 or else Value (Value'First .. Value'First + 7) /=
           Character'Val (137) & "PNG" & ASCII.CR & ASCII.LF & ASCII.SUB & ASCII.LF
         then
            raise Invalid;
         end if;
         declare
            Prefix : constant String := Zero & "image/png" & Zero & ASCII.ETX & Zero;
         begin
            Start_Frame (Prefix'Length + Value'Length);
            Append (Frames, Prefix);
            Append (Frames, Value);
         end;
      elsif Value /= "" then
         if (for some C of Value => C = Zero) or else Wide.Encode (Wide.Decode (Value)) /= Value
           or else (Version = 3 and then Key = Date
                    and then (Value'Length /= 4 or else (for some C of Value => C not in '0' .. '9')))
         then
            raise Invalid;
         end if;
         declare
            Prefix : constant String := (if Version = 3 then "" & ASCII.SOH else "" & ASCII.ETX)
              & (if Key /= Comment then "" elsif Version = 3 then "eng" & UTF.BOM_16LE & Zero & Zero else "eng" & Zero);
            Text : constant String := (if Version = 3 then Wide.Encode (Wide.Decode (Value), UTF.UTF_16LE, True)
                                       else Value);
         begin
            Start_Frame (Prefix'Length + Text'Length);
            Append (Frames, Prefix);
            Append (Frames, Text);
         end;
      end if;
      Append (Frames, Kept);
      if Length (Frames) > Max_Header - 10 then
         raise Too_Long;
      end if;
      if Length (Frames) > 0 then
         Append (Header, "ID3" & Character'Val (Version) & Zero & Zero & Word (Length (Frames)));
         Append (Header, Frames);
      end if;
      Consumed := Used;
      Status := Ok;
   exception
      when Bad => Fail (Malformed, Diagnostics.Generic_Malformed);
      when Too_Long => Fail (Over_Limit, Diagnostics.Generic_Limit);
      when Unsupported => Fail (Unsupported_Feature, Diagnostics.Generic_Unsupported);
      when Invalid | UTF.Encoding_Error => Fail (Invalid_Argument, Diagnostics.Generic_Malformed);
   end Rewrite;
end Audiolib.ID3_Tags;
