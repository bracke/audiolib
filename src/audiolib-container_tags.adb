with Ada.Characters.Handling;
with Ada.Unchecked_Deallocation;
with Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
package body Audiolib.Container_Tags is
   use Ada.Strings.Unbounded;
   use Flac_Tags;
   package UTF renames Ada.Strings.UTF_Encoding.Wide_Wide_Strings;
   Bad, Unsupported, Too_Long : exception;
   Zero : constant Character := ASCII.NUL;
   Copyright : constant Character := Character'Val (169);
   Limit : constant := 16 * 2 ** 20;
   subtype Code is String (1 .. 4);
   subtype Text_Field is Field range Title .. Comment;
   Codes : constant array (Text_Field) of Code :=
     [Title => Copyright & "nam", Artist => Copyright & "ART", Album => Copyright & "alb",
      Genre => Copyright & "gen", Date => Copyright & "day", Comment => Copyright & "cmt"];

   function BE (N : Natural) return String is
      R : Code;
      V : Natural := N;
   begin
      for I in reverse R'Range loop
         R (I) := Character'Val (V mod 256);
         V := V / 256;
      end loop;
      return R;
   end BE;

   function Number (S : String; P : Positive) return Natural is
      V : Natural := 0;
   begin
      if P > S'Last - 3 or else Character'Pos (S (P)) > 127 then
         raise Bad;
      end if;
      for I in P .. P + 3 loop
         V := V * 256 + Character'Pos (S (I));
      end loop;
      return V;
   end Number;

   type Span is record
      First : Positive := 1;
      Last : Natural := 0;
   end record;

   function Empty (B : Span) return Boolean is (B.First > B.Last);

   function Take (S : String; P : in out Positive; Last : Natural; CAF : Boolean := False) return Span is
      First : constant Positive := P;
      N : Natural;
   begin
      if Last - P < (if CAF then 11 else 7) then
         raise Bad;
      end if;
      if CAF then
         if Number (S, P + 4) /= 0 then
            raise Unsupported;
         end if;
         N := Number (S, P + 8);
         if N > Last - P - 11 then
            raise Bad;
         end if;
         P := P + 12 + N;
      else
         N := Number (S, P);
         if N < 8 or else N > Last - P + 1 then
            raise Bad;
         end if;
         P := P + N;
      end if;
      return (First, P - 1);
   end Take;

   function Kind (S : String; B : Span) return Code is (S (B.First + 4 .. B.First + 7));

   function Find (S : String; First : Positive; Last : Natural; Id : Code) return Span is
      P : Positive := First;
      Result : Span;
      Count : Natural := 0;
   begin
      while P <= Last loop
         declare
            B : constant Span := Take (S, P, Last);
         begin
            Count := Count + 1;
            if Count > 65_536 then
               raise Too_Long;
            elsif Kind (S, B) = Id then
               if not Empty (Result) then
                  raise Unsupported;
               end if;
               Result := B;
            end if;
         end;
      end loop;
      return Result;
   end Find;

   procedure Locate (S : String; First : Positive; Last : Natural; User, Meta, Items : out Span) is
      Handler : Span;
   begin
      User := Find (S, First, Last, "udta");
      Meta := (others => <>);
      Items := (others => <>);
      if Empty (User) then
         return;
      end if;
      Meta := Find (S, User.First + 8, User.Last, "meta");
      if Empty (Meta) then
         return;
      end if;
      if Meta.Last - Meta.First < 11 or else Number (S, Meta.First + 8) /= 0 then
         raise Unsupported;
      end if;
      Handler := Find (S, Meta.First + 12, Meta.Last, "hdlr");
      if Handler.Last - Handler.First < 19 or else S (Handler.First + 16 .. Handler.First + 19) /= "mdir" then
         raise Unsupported;
      end if;
      Items := Find (S, Meta.First + 12, Meta.Last, "ilst");
      if Items.Last - Items.First > Limit then
         raise Too_Long;
      end if;
   end Locate;

   function Payload (S : String; B : Span; Cover : Boolean := False) return Positive is
      P : Positive := B.First + 8;
      Data : constant Span := Take (S, P, B.Last);
   begin
      if Data.Last /= B.Last or else Kind (S, Data) /= "data" or else Data.Last - Data.First < 15
        or else (if Cover then Number (S, Data.First + 8) not in 13 | 14 else Number (S, Data.First + 8) /= 1)
        or else Number (S, Data.First + 12) /= 0
      then
         raise Unsupported;
      end if;
      return Data.First + 16;
   end Payload;

   procedure Read_Movie
     (Movie : Byte_Array; Bounds : Limits.Limits; Tags : in out Descriptions.Tag_Vectors.Vector;
      Diags : in out Diagnostics.Diagnostic_List)
   is
      S : String (1 .. Movie'Length) with Import, Address => Movie'Address;
      User, Meta, Items : Span;
      P : Positive;
      Sum, Count : Natural := 0;
   begin
      if Movie'Length > Limit then
         return;
      end if;
      Locate (S, 1, S'Last, User, Meta, Items);
      P := Items.First + 8;
      while P <= Items.Last loop
         declare
            B : constant Span := Take (S, P, Items.Last);
         begin
            Count := Count + 1;
            if Count > 65_536 then
               raise Too_Long;
            end if;
            for K in Text_Field loop
               if Kind (S, B) = Codes (K) then
                  declare
                     V : String renames S (Payload (S, B) .. B.Last);
                  begin
                     if V'Length > Natural'Min (4_096, Bounds.Max_Tag_Bytes)
                       or else V'Length > Bounds.Max_Metadata_Bytes - Sum
                       or else Natural (Tags.Length) >= Bounds.Max_Tags
                     then
                        raise Too_Long;
                     end if;
                     if V /= "" and then UTF.Encode (UTF.Decode (V)) = V then
                        Tags.Append (Descriptions.Make_Tag (K'Image, V));
                        Sum := Sum + V'Length;
                     end if;
                  end;
               end if;
            end loop;
         end;
      end loop;
   exception
      when Bad | Unsupported | Too_Long | Ada.Strings.UTF_Encoding.Encoding_Error =>
         Diagnostics.Add (Diags, Diagnostics.Generic_Unsupported, Diagnostics.Warning, "MP4 text metadata");
   end Read_Movie;

   procedure Read_Source
     (Source : in out Sources.Source'Class; Bounds : Limits.Limits;
      Tags : in out Descriptions.Tag_Vectors.Vector; Diags : in out Diagnostics.Diagnostic_List)
   is
      use type Byte_Offset;
      type Buffer is access Byte_Array;
      procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Buffer);
      Data : Buffer;
      Header : Byte_Array (1 .. 8);
      Raw : String (1 .. 8) with Import, Address => Header'Address;
      Last : Byte_Offset;
      Status : Status_Code;
      P : Byte_Count := 0;
      N : Natural;
   begin
      if not Source.Size_Known then
         return;
      end if;
      for I in 1 .. 65_536 loop
         exit when Source.Size - P < 8;
         Source.Read_At (P, Header, Last, Status);
         exit when Status /= Ok or else Last /= Header'Last;
         N := Number (Raw, 1);
         exit when N < 8 or else Byte_Count (N) > Source.Size - P;
         if Raw (5 .. 8) = "moov" then
            exit when N - 8 > Natural'Min (Limit, Bounds.Max_Metadata_Bytes);
            Data := new Byte_Array (1 .. Byte_Offset (N - 8));
            Source.Read_At (P + 8, Data.all, Last, Status);
            if Status = Ok and then Last = Data'Last then
               Read_Movie (Data.all, Bounds, Tags, Diags);
            end if;
            Free (Data);
            return;
         end if;
         P := P + Byte_Count (N);
      end loop;
   exception
      when Bad =>
         Free (Data);
         Diagnostics.Add (Diags, Diagnostics.Generic_Malformed, Diagnostics.Warning, "MP4 box size");
      when others =>
         Free (Data);
         raise;
   end Read_Source;

   procedure Rewrite
     (Source : String; Key : Flac_Tags.Field; Value : String;
      Header, Trailer : out Unbounded_String;
      Offset, Size : out Natural; Status : out Status_Code; Diags : out Diagnostics.Diagnostic_List)
   is
      S : String (1 .. Source'Length) with Import, Address => Source'Address;
      Media : Span;
      Cover : constant Boolean := Key = Front_Cover;
      Found_Cover : Boolean := False;
      PNG : constant String := Character'Val (137) & "PNG" & BE (16#0D0A1A0A#);
      Head, Tail : Unbounded_String;
      procedure Fail (Reason : Status_Code) is
      begin
         Status := Reason;
         Diagnostics.Add (Diags, Diagnostics.Generic_Unsupported, Detail => "container tag edit " & Reason'Image);
      end Fail;
      procedure Put (Data : String) is
      begin
         if Data'Length > Limit - Length (Head) - Length (Tail) then
            raise Too_Long;
         end if;
         if Empty (Media) then
            Append (Head, Data);
         else
            Append (Tail, Data);
         end if;
      end Put;

      procedure Core_Audio is
         P : Positive := 9;
         Count, Pairs : Natural := 0;
         Seen : Boolean := False;
         Kept : Unbounded_String;
         procedure Strings (B : Span) is
            At_Byte : Positive := B.First + 16;
            function End_Of (First : Positive) return Positive is
               I : Positive := First;
            begin
               while I <= B.Last and then S (I) /= Zero loop
                  I := I + 1;
               end loop;
               if I > B.Last or else I - First > 4_096 then
                  raise Bad;
               end if;
               return I;
            end End_Of;
         begin
            if Seen or else B.Last - B.First not in 15 .. 1_048_587 then
               raise Unsupported;
            end if;
            Seen := True;
            for I in 1 .. Number (S, B.First + 12) loop
               if I > 256 then
                  raise Too_Long;
               end if;
               declare
                  Stop : constant Positive := End_Of (At_Byte);
                  Last : constant Positive := End_Of (Stop + 1);
                  Name : constant String := Ada.Characters.Handling.To_Upper (S (At_Byte .. Stop - 1));
               begin
                  if Name = "" then
                     raise Bad;
                  elsif Name /= Key'Image and then not (Key = Date and Name = "YEAR") then
                     Append (Kept, S (At_Byte .. Last));
                     Pairs := Pairs + 1;
                  end if;
                  At_Byte := Last + 1;
               end;
            end loop;
            if At_Byte /= B.Last + 1 then
               raise Bad;
            end if;
         end Strings;
      begin
         if S'Length < 52 or else S (5 .. 8) /= BE (65_536) or else S (9 .. 12) /= "desc" then
            raise Bad;
         end if;
         Put (S (1 .. 8));
         while P <= S'Last loop
            declare
               B : constant Span := Take (S, P, S'Last, True);
               Id : constant Code := S (B.First .. B.First + 3);
            begin
               Count := Count + 1;
               if Count > 65_536 then
                  raise Too_Long;
               elsif Id = "desc" and then (Count /= 1 or else P /= 53) then
                  raise Bad;
               elsif Id = "data" then
                  if not Empty (Media) or else B.Last - B.First < 16 then
                     raise Bad;
                  end if;
                  Media := B;
               elsif Cover and then Id = "uuid" and then B.Last - B.First >= 27
                 and then S (B.First + 12 .. B.First + 27) = CAF_Cover_Id
               then
                  if Found_Cover then
                     raise Unsupported;
                  end if;
                  Found_Cover := True;
               elsif Id = "info" and then not Cover then
                  Strings (B);
               else
                  Put (S (B.First .. B.Last));
               end if;
            end;
         end loop;
         if Cover then
            if Value /= "" then
               Put ("uuid" & BE (0) & BE (16 + Value'Length) & CAF_Cover_Id);
               Put (Value);
            end if;
            return;
         elsif Value /= "" then
            Append (Kept, Ada.Characters.Handling.To_Lower (Key'Image) & Zero & Value & Zero);
            Pairs := Pairs + 1;
         end if;
         if Pairs > 256 or else Length (Kept) > 2 ** 20 - 4 then
            raise Too_Long;
         elsif Pairs > 0 then
            Put ("info" & BE (0) & BE (4 + Length (Kept)) & BE (Pairs));
            Append (Tail, Kept);
         end if;
      end Core_Audio;

      procedure MPEG_4 is
         Target : constant Code := (if Cover then "covr" else Codes (Key));
         Movie, User, Meta, Items : Span;
         P : Positive := 1;
         Count : Natural := 0;
         Content : Unbounded_String;
         --  Wrap a replacement in its original siblings without interpreting their payloads.
         procedure Wrap (Outer, Inner : Span; Id : Code) is
            Result : Unbounded_String;
         begin
            if Empty (Outer) then
               if Id = "meta" then
                  Append (Result, BE (0) & BE (33) & "hdlr" & BE (0) & BE (0) & "mdir" & "appl"
                          & BE (0) & BE (0) & Zero);
               end if;
            else
               Append (Result, S (Outer.First + 8 .. (if Empty (Inner) then Outer.Last else Inner.First - 1)));
            end if;
            Append (Result, Content);
            if not Empty (Inner) then
               Append (Result, S (Inner.Last + 1 .. Outer.Last));
            end if;
            Content := BE (Length (Result) + 8) & Id & Result;
         end Wrap;
      begin
         while P <= S'Last loop
            declare
               B : constant Span := Take (S, P, S'Last);
               Id : constant Code := Kind (S, B);
            begin
               Count := Count + 1;
               if Count > 65_536 then
                  raise Too_Long;
               elsif Id = "mdat" and then Empty (Media) and then P > B.First + 8 then
                  Media := B;
               elsif Id = "moov" and then Empty (Movie) then
                  Movie := B;
                  if P - B.First > Limit then
                     raise Too_Long;
                  end if;
                  --  Keep absolute media offsets unchanged, even for fast-start files.
                  if Empty (Media) then
                     Put (BE (P - B.First) & "free");
                     Append (Head, (P - B.First - 8) * Zero);
                  end if;
               elsif Id in "free" | "skip" | "wide" or else (Id = "ftyp" and Count = 1) then
                  Put (S (B.First .. B.Last));
               else
                  raise Unsupported;
               end if;
            end;
         end loop;
         if Empty (Movie) or else Empty (Media) or else
           not Empty (Find (S, Movie.First + 8, Movie.Last, "mvex"))
         then
            raise Unsupported;
         end if;
         Locate (S, Movie.First + 8, Movie.Last, User, Meta, Items);
         P := Items.First + 8;
         while P <= Items.Last loop
            declare
               B : constant Span := Take (S, P, Items.Last);
            begin
               Count := Count + 1;
               if Count > 65_536 then
                  raise Too_Long;
               elsif Kind (S, B) /= Target then
                  Append (Content, S (B.First .. B.Last));
               elsif Payload (S, B, Cover) > B.Last + 1 or else (Cover and Found_Cover) then
                  raise Unsupported;
               elsif Cover then
                  Found_Cover := True;
               end if;
            end;
         end loop;
         if Value /= "" then
            Append (Content, BE (24 + Value'Length) & Target & BE (16 + Value'Length)
                    & "data" & BE (if Cover then 14 else 1) & BE (0));
            Append (Content, Value);
         end if;
         Content := BE (Length (Content) + 8) & "ilst" & Content;
         Wrap (Meta, Items, "meta");
         Wrap (User, Meta, "udta");
         Wrap (Movie, User, "moov");
         Append (Tail, Content);
      end MPEG_4;
   begin
      Header := Null_Unbounded_String;
      Trailer := Null_Unbounded_String;
      Offset := 0;
      Size := 0;
      if Value'Length > (if Cover then 4 * 2 ** 20 else 4_096) or else S'Length > 128 * 2 ** 20 then
         raise Too_Long;
      elsif (if Cover then Value /= "" and then
               (Value'Length < 8 or else Value (Value'First .. Value'First + 7) /= PNG)
             else (for some C of Value => C = Zero) or else UTF.Encode (UTF.Decode (Value)) /= Value)
      then
         Fail (Invalid_Argument);
         return;
      elsif S'Length >= 4 and then S (1 .. 4) = "caff" then
         Core_Audio;
      elsif S'Length >= 8 and then S (5 .. 8) = "ftyp" then
         MPEG_4;
      else
         raise Unsupported;
      end if;
      if Empty (Media) then
         raise Bad;
      elsif Length (Head) + Length (Tail) > Limit then
         raise Too_Long;
      end if;
      Offset := Media.First - 1;
      Size := Media.Last - Offset;
      Header := Head;
      Trailer := Tail;
      Status := Ok;
   exception
      when Bad => Fail (Malformed);
      when Too_Long => Fail (Over_Limit);
      when Unsupported => Fail (Unsupported_Feature);
      when Ada.Strings.UTF_Encoding.Encoding_Error => Fail (Invalid_Argument);
      when Storage_Error => Fail (Out_Of_Memory);
   end Rewrite;
end Audiolib.Container_Tags;
