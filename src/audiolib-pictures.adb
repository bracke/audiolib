with Ada.Characters.Handling;
with Ada.Strings.Fixed;
with Ada.Streams;
with Ada.Unchecked_Deallocation;
with Audiolib.Container_Tags;
package body Audiolib.Pictures is
   Limit : constant := 4_194_304;
   type Buffer is access Audiolib.Byte_Array;
   procedure Free is new Ada.Unchecked_Deallocation (Audiolib.Byte_Array, Buffer);
   procedure Embedded
     (File : in out Audiolib.Sources.Source'Class;
      Receive : not null access procedure (Data : Audiolib.Byte_Array; Accepted : out Boolean)) is
      use Ada.Streams;
      In_Callback : Boolean := False;
      Accepted : Boolean := False;
      Data : Buffer;
      Last : Audiolib.Byte_Offset;
      Status : Audiolib.Status_Code;
      function Num (At_Byte, Count : Positive; Base : Positive := 256) return Natural is
         N : Natural := 0;
      begin
         for I in At_Byte .. At_Byte + Count - 1 loop
            declare
               B : constant Natural := Natural (Data (Stream_Element_Offset (I)));
            begin
               if B >= Base then
                  raise Constraint_Error;
               end if;
               N := N * Base + B;
            end;
         end loop;
         return N;
      end Num;
      procedure Extract (First, Size : Positive) is
      begin
         declare
            Image : Audiolib.Byte_Array renames
              Data (Stream_Element_Offset (First) .. Stream_Element_Offset (First + Size - 1));
         begin
            In_Callback := True;
            Receive (Image, Accepted);
            In_Callback := False;
         end;
      end Extract;
      function Tag (Pos : Positive; Name : String) return Boolean is
        (Pos + Name'Length - 1 <= Natural (Last) and then
         (for all I in Name'Range => Num (Pos + I - Name'First, 1) = Character'Pos (Name (I))));

      --  Hand over the image of a FLAC picture block in Data (First .. Stop), when its lengths fit.
      procedure Picture (First : Positive; Stop : Natural) is
         --  The four bytes at At_Byte as a length, or more than there is.
         function Length_At (At_Byte : Positive) return Natural is
           (if At_Byte > Stop - 3 or else Num (At_Byte, 1) >= 128 then Natural'Last else Num (At_Byte, 4));
         At_Byte : Natural := First + 4;
         Size    : Natural;
      begin
         --  The kind of the picture, its MIME type, a description, four numbers, and the image.
         for Part in 1 .. 2 loop
            Size := (if Stop < 4 then Natural'Last else Length_At (At_Byte));
            if Size > Stop - At_Byte - 3 then
               return;
            end if;
            At_Byte := At_Byte + 4 + Size;
         end loop;
         if At_Byte > Stop - 19 then
            return;
         end if;
         At_Byte := At_Byte + 16;
         Size := Length_At (At_Byte);
         if Size in 1 .. Stop - At_Byte - 3 then
            Extract (At_Byte + 4, Size);
         end if;
      end Picture;

      --  Go from one metadata block to the next; each picture is read by itself.
      procedure Flac is
         --  What Flac_Tags writes at most, and room for a description.
         Largest : constant := 8_388_608 + 65_536;
         At_Pos  : Audiolib.Byte_Count := 4;
         Kind    : Natural;
         Size    : Stream_Element_Offset;
      begin
         while File.Size - At_Pos >= 4 loop
            File.Read_At (At_Pos, Data (1 .. 4), Last, Status);
            exit when Status /= Audiolib.Ok or else Natural (Last) /= 4;
            Kind := Num (1, 1);
            Size := Stream_Element_Offset (Num (2, 3));
            exit when Audiolib.Byte_Count (Size) > File.Size - At_Pos - 4;
            if Kind mod 128 = 6 and then Size in 1 .. Largest then
               if Size > Data'Length then
                  Free (Data);
                  Data := new Audiolib.Byte_Array (1 .. Size);
               end if;
               File.Read_At (At_Pos + 4, Data (1 .. Size), Last, Status);
               exit when Status /= Audiolib.Ok or else Stream_Element_Offset (Last) /= Size;
               Picture (1, Natural (Size));
            end if;
            exit when Accepted or else Kind >= 128;
            At_Pos := At_Pos + 4 + Audiolib.Byte_Count (Size);
         end loop;
      end Flac;

      --  Skip large media payloads by seeking from one atom header to the next.
      procedure MP4 is
         subtype Offset is Audiolib.Byte_Count;
         Remaining : Natural := 4_096;
         procedure Walk (Start, Stop : Offset; Depth : Natural; Parent : String) is
            At_Pos : Offset := Start;
            Size, Header : Offset;
            Name : String (1 .. 4);
         begin
            while Stop - At_Pos >= 8 and then Remaining > 0 and then not Accepted loop
               Remaining := Remaining - 1;
               File.Read_At (At_Pos, Data (1 .. 8), Last, Status);
               exit when Status /= Audiolib.Ok or else Natural (Last) /= 8;
               Header := 8;
               Size := Offset (Num (1, 2)) * 65_536 + Offset (Num (3, 2));
               for I in Name'Range loop
                  Name (I) := Character'Val (Num (4 + I, 1));
               end loop;
               if Size = 1 then
                  Header := 16;
                  File.Read_At (At_Pos + 8, Data (1 .. 8), Last, Status);
                  exit when Status /= Audiolib.Ok or else Natural (Last) /= 8;
                  Size := 0;
                  for I in 1 .. 8 loop
                     Size := Size * 256 + Offset (Num (I, 1));
                  end loop;
               elsif Size = 0 then
                  Size := Stop - At_Pos;
               end if;
               exit when Size < Header or else Size > Stop - At_Pos;
               if Name = "data" and then Parent = "covr" and then Size > Header + 8
                 and then Size - Header - 8 <= Limit
               then
                  declare
                     N : constant Stream_Element_Offset := Stream_Element_Offset (Size - Header - 8);
                  begin
                     File.Read_At (At_Pos + Header + 8, Data (1 .. N), Last, Status);
                     if Status = Audiolib.Ok and then Stream_Element_Offset (Last) = N then
                        Extract (1, Positive (N));
                     end if;
                  end;
               elsif Depth < 8 and Name in "moov" | "udta" | "meta" | "ilst" | "covr" then
                  if Name = "meta" then
                     Header := Header + 4;
                  end if;
                  if Size > Header then
                     Walk (At_Pos + Header, At_Pos + Size, Depth + 1, Name);
                  end if;
               end if;
               At_Pos := At_Pos + Size;
            end loop;
         end Walk;
      begin
         Walk (0, File.Size, 0, "");
      end MP4;

      procedure Core_Audio is
         Pos : Byte_Count := 8;
         N : Byte_Count;
      begin
         for I in 1 .. 65_536 loop
            exit when File.Size - Pos < 12;
            File.Read_At (Pos, Data (1 .. 12), Last, Status);
            exit when Status /= Ok or else Last /= 12;
            N := 0;
            for J in 5 .. 12 loop
               N := N * 256 + Byte_Count (Num (J, 1));
            end loop;
            Pos := Pos + 12;
            exit when N > File.Size - Pos;
            if Tag (1, "uuid") and then N in 17 .. Limit + 16 then
               File.Read_At (Pos, Data (1 .. 16), Last, Status);
               exit when Status /= Ok or else Last /= 16;
               if Tag (1, Container_Tags.CAF_Cover_Id) then
                  File.Read_At (Pos + 16, Data (1 .. Byte_Offset (N - 16)), Last, Status);
                  if Status = Ok and then Last = Byte_Offset (N - 16) then
                     Extract (1, Positive (Last));
                  end if;
                  return;
               end if;
            end if;
            Pos := Pos + N;
         end loop;
      end Core_Audio;

      procedure Comments (First, Stop : Positive) is
         Pos : Positive := First;
         function Length_Field return Natural is
            N : Natural := 0;
         begin
            for I in reverse 0 .. 3 loop
               N := N * 256 + Num (Pos + I, 1);
            end loop;
            Pos := Pos + 4;
            return N;
         end Length_Field;
         Key : constant String := "METADATA_BLOCK_PICTURE=";
         Alphabet : constant String := "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
         Len, Count, Bits, Acc, Out_Pos : Natural := 0;
      begin
         Len := Length_Field;
         Pos := Pos + Len;
         Count := Length_Field;
         for I in 1 .. Natural'Min (Count, 65_536) loop
            exit when Pos + 4 > Stop;
            Len := Length_Field;
            exit when Len > Stop - Pos;
            if Len > Key'Length and then
              (for all K in Key'Range =>
                 Ada.Characters.Handling.To_Upper (Character'Val (Num (Pos + K - 1, 1))) = Key (K))
            then
               --  The picture replaces the beginning of the packet; it is shorter than its code, so what follows stays.
               Bits := 0;
               Acc := 0;
               Out_Pos := 0;
               for K in Pos + Key'Length .. Pos + Len - 1 loop
                  declare
                     C : constant Character := Character'Val (Num (K, 1));
                     V : constant Natural := Ada.Strings.Fixed.Index (Alphabet, String'(1 => C));
                  begin
                     exit when C = '=';
                     if V = 0 then
                        Out_Pos := 0;
                        exit;
                     end if;
                     Acc := Acc * 64 + V - 1;
                     Bits := Bits + 6;
                     if Bits >= 8 then
                        Bits := Bits - 8;
                        Out_Pos := Out_Pos + 1;
                        Data (Stream_Element_Offset (Out_Pos)) := Stream_Element (Acc / 2 ** Bits);
                        Acc := Acc mod 2 ** Bits;
                     end if;
                  end;
               end loop;
               Picture (1, Out_Pos);
               exit when Accepted;
            end if;
            Pos := Pos + Len;
         end loop;
      end Comments;

      --  Reassemble packets in place, stripping page headers and lacing tables.
      procedure Ogg is
         Page, Pos, Segments, N, Used : Natural := 0;
         Lacing : array (1 .. 255) of Natural;
      begin
         Page := 1;
         while Tag (Page, "OggS") loop
            Segments := Num (Page + 26, 1);
            Pos := Page + 27 + Segments;
            --  In-place packet assembly can overwrite later entries of this page's table.
            if Pos > Natural (Last) + 1 then
               return;
            end if;
            for I in 1 .. Segments loop
               Lacing (I) := Num (Page + 26 + I, 1);
            end loop;
            for I in 1 .. Segments loop
               N := Lacing (I);
               if Pos + N > Natural (Last) + 1 then
                  return;
               end if;
               for J in 1 .. N loop
                  Data (Stream_Element_Offset (Used + J)) := Data (Stream_Element_Offset (Pos + J - 1));
               end loop;
               Used := Used + N;
               Pos := Pos + N;
               if N < 255 then
                  if Used >= 7 and then Num (1, 1) = 3 and then Tag (2, "vorbis") then
                     Comments (8, Used + 1);
                     return;
                  elsif Used >= 8 and then Tag (1, "OpusTags") then
                     Comments (9, Used + 1);
                     return;
                  end if;
                  Used := 0;
               end if;
            end loop;
            Page := Pos;
         end loop;
      end Ogg;

      procedure Parse is
         Pos, Len, Stop, Behind, J, Encoding, Step : Natural;
      begin
         if Tag (5, "ftyp") then
            MP4;
         elsif Tag (1, "caff") then
            Core_Audio;
         elsif Tag (1, "OggS") then
            Ogg;
         elsif Tag (1, "fLaC") then
            Flac;
         elsif Num (1, 3) = 16#494433# and then Num (4, 1) in 3 .. 4 and then Num (6, 1) = 0 then
            Pos := 11;
            Stop := Natural'Min (Natural (Last) + 1, Pos + Num (7, 4, 128));
            while Pos + 10 <= Stop loop
               Len := Num (Pos + 4, 4, (if Num (4, 1) = 4 then 128 else 256));
               exit when Len = 0 or else Pos + 10 + Len > Stop;
               if Num (Pos, 4) = 16#41504943# and then Num (Pos + 9, 1) = 0 then
                  Encoding := Num (Pos + 10, 1);
                  Step := (if Encoding in 1 .. 2 then 2 else 1);
                  J := Pos + 11;
                  Behind := Pos + 10 + Len;
                  while J < Behind and then Num (J, 1) /= 0 loop
                     J := J + 1;
                  end loop;
                  J := J + 2;
                  while J + Step <= Behind and then Num (J, Step) /= 0 loop
                     J := J + Step;
                  end loop;
                  J := J + Step;
                  if J < Behind then
                     Extract (J, Behind - J);
                     exit when Accepted;
                  end if;
               end if;
               Pos := Pos + 10 + Len;
            end loop;
         end if;
      end Parse;
   begin
      if not File.Size_Known or else File.Size < 8 then
         return;
      end if;
      Data := new Audiolib.Byte_Array (1 .. Stream_Element_Offset (Audiolib.Byte_Count'Min (File.Size, Limit)));
      File.Read_At (0, Data.all, Last, Status);
      if Status = Audiolib.Ok and then Natural (Last) = Data'Length then
         Parse;
      end if;
      Free (Data);
   exception
      when Constraint_Error =>
         Free (Data);
         if In_Callback then
            raise;
         end if;
      when others =>
         Free (Data);
         raise;
   end Embedded;

end Audiolib.Pictures;
