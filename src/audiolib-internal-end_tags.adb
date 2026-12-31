with Ada.Characters.Handling;
with Interfaces;
with Audiolib.Internal.Reads;
with Audiolib.Internal.Text;

package body Audiolib.Internal.End_Tags is

   use Audiolib.Internal.Reads;
   use type Byte;
   use type Byte_Offset;
   use type Interfaces.Unsigned_32;

   package D renames Audiolib.Diagnostics;

   APE_Footer : constant := 32;
   ID3_Bytes  : constant := 128;

   --  The most bytes of an APE tag that are read; longer ones hold pictures.
   Max_Tag : constant := 2 ** 20;

   --  The names Vorbis comments use, which the other readers give.
   function Common_Name (Name : String) return String is
      Upper : constant String := Ada.Characters.Handling.To_Upper (Name);
   begin
      return (if Upper = "TRACK" then "TRACKNUMBER" elsif Upper = "YEAR" then "DATE" else Upper);
   end Common_Name;

   procedure Read
     (Source : in out Sources.Source'Class;
      Bounds : Limits.Limits;
      Info   : in out Descriptions.Description;
      Finish : out Byte_Count;
      Diags  : in out Diagnostics.Diagnostic_List)
   is
      Got    : Natural;
      Status : Status_Code;
      Old    : Byte_Array (0 .. ID3_Bytes - 1) := [others => 0];
      Footer : Byte_Array (0 .. APE_Footer - 1);
      Has_Old, Has_APE : Boolean := False;
      Total  : Natural := 0;

      procedure Add (Name : String; Raw : Byte_Array) is
         Changed, Cut : Boolean;
         Value : constant String := Text.Sanitise (Raw, Bounds.Max_Tag_Bytes, Changed, Cut);
      begin
         if Natural (Info.Tags.Length) >= Bounds.Max_Tags or else Total + Value'Length > Bounds.Max_Metadata_Bytes then
            D.Add (Diags, D.Tag_Limit, D.Warning, "further tags were skipped");
            return;
         elsif Changed then
            D.Add (Diags, D.Invalid_Utf8_Replaced, D.Warning, "a tag at the end of the file");
         end if;
         if Cut then
            D.Add (Diags, D.Field_Truncated, D.Warning, "a tag at the end of the file");
         end if;
         Info.Tags.Append (Descriptions.Make_Tag (Name, Value));
         Total := Total + Value'Length;
      end Add;

      --  A field of ID3 version 1: Latin-1, filled up with zeros or blanks.
      procedure Add_Old (Name : String; First, Last : Byte_Offset) is
         Stop : Byte_Offset := First - 1;
         Wide : Byte_Array (0 .. 2 * (Last - First + 1) - 1);
         Used : Byte_Offset := 0;
      begin
         for K in First .. Last loop
            exit when Old (K) = 0;
            if Old (K) /= 32 then
               Stop := K;
            end if;
         end loop;
         for K in First .. Stop loop
            if Old (K) < 128 then
               Wide (Used) := Old (K);
               Used := Used + 1;
            else
               Wide (Used) := 16#C0# + Old (K) / 64;
               Wide (Used + 1) := 128 + Old (K) mod 64;
               Used := Used + 2;
            end if;
         end loop;
         if Used > 0 then
            Add (Name, Wide (0 .. Used - 1));
         end if;
      end Add_Old;

      --  The items of an APE tag: value size, flags, a name that ends with a zero, and the value.
      procedure Read_Items (Data : Byte_Array; Count : Interfaces.Unsigned_32) is
         Place : Byte_Offset := Data'First;
         Stop  : Byte_Offset;
         Size  : Byte_Count;
         Left  : Interfaces.Unsigned_32 := Count;
      begin
         while Left > 0 and then Data'Last - Place >= 10 loop
            Size := Byte_Count (U32_LE (Data, Natural (Place - Data'First)));
            Stop := Place + 8;
            while Stop <= Data'Last and then Data (Stop) in 32 .. 126 loop
               Stop := Stop + 1;
            end loop;
            if Stop > Data'Last or else Data (Stop) /= 0 or else Stop - Place - 8 not in 2 .. 255
              or else Size > Byte_Count (Data'Last - Stop)
            then
               D.Add (Diags, D.Generic_Malformed, D.Warning, "a damaged item ends the APE tag");
               return;
            end if;
            --  Text only; two bits of the flags tell it from binary items and links.
            if (U32_LE (Data, Natural (Place - Data'First) + 4) and 6) = 0 then
               declare
                  Name : String (1 .. Natural (Stop - Place - 8));
               begin
                  for K in Name'Range loop
                     Name (K) := Character'Val (Data (Place + 7 + Byte_Offset (K)));
                  end loop;
                  Add (Common_Name (Name), Data (Stop + 1 .. Stop + Byte_Offset (Size)));
               end;
            end if;
            Place := Stop + 1 + Byte_Offset (Size);
            Left := Left - 1;
         end loop;
      end Read_Items;
   begin
      Finish := Source.Size;
      if Finish >= ID3_Bytes then
         Read_Exact (Source, Finish - ID3_Bytes, Old, Got, Diags, Status);
         Has_Old := Status = Ok and then Four_CC (Old, 0) (1 .. 3) = "TAG";
         if Has_Old then
            Finish := Finish - ID3_Bytes;
         end if;
      end if;
      if Finish >= APE_Footer then
         Read_Exact (Source, Finish - APE_Footer, Footer, Got, Diags, Status);
         if Status = Ok and then Four_CC (Footer, 0) = "APET" and then Four_CC (Footer, 4) = "AGEX" then
            declare
               --  The items and the footer; a header, when there is one, has as many bytes as the footer.
               Size   : constant Byte_Count := Byte_Count (U32_LE (Footer, 12));
               Header : constant Byte_Count := (if (U32_LE (Footer, 20) and 16#8000_0000#) /= 0 then APE_Footer else 0);
            begin
               if Size < APE_Footer or else Size + Header > Finish then
                  D.Add (Diags, D.Generic_Malformed, D.Warning, "an APE tag of impossible size");
               elsif Size > Max_Tag then
                  D.Add (Diags, D.Tag_Limit, D.Warning, "an APE tag above 1 MiB was skipped");
                  Finish := Finish - Size - Header;
                  Has_APE := True;
               else
                  declare
                     Held : Byte_Block;
                     Stop : constant Byte_Offset := Byte_Offset (Size - APE_Footer) - 1;
                  begin
                     Held.Reserve (Size);
                     Read_Exact (Source, Finish - Size, Held.Data (0 .. Stop), Got, Diags, Status);
                     if Status = Ok then
                        Read_Items (Held.Data (0 .. Stop), U32_LE (Footer, 16));
                     end if;
                  end;
                  Finish := Finish - Size - Header;
                  Has_APE := True;
               end if;
            end;
         end if;
      end if;
      if Has_Old and then not Has_APE then
         Add_Old ("TITLE", 3, 32);
         Add_Old ("ARTIST", 33, 62);
         Add_Old ("ALBUM", 63, 92);
         Add_Old ("DATE", 93, 96);
         Add_Old ("COMMENT", 97, (if Old (125) = 0 then 124 else 126));
         if Old (125) = 0 and then Old (126) /= 0 then
            declare
               Image : constant String := Old (126)'Image;
            begin
               Info.Tags.Append (Descriptions.Make_Tag ("TRACKNUMBER", Image (Image'First + 1 .. Image'Last)));
            end;
         end if;
      end if;
   end Read;

end Audiolib.Internal.End_Tags;
