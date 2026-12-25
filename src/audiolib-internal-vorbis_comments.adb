with Ada.Characters.Handling;
with Ada.Strings.Unbounded;
with Audiolib.Internal.Reads;
with Audiolib.Internal.Text;

package body Audiolib.Internal.Vorbis_Comments is

   use type Byte;
   use type Byte_Offset;
   package D renames Audiolib.Diagnostics;

   --  The value of a hexadecimal mask "0x...", or False.
   procedure Hex_Mask (Text : String; Value : out Interfaces.Unsigned_32; Valid : out Boolean) is
      V : Interfaces.Unsigned_64 := 0;
      use type Interfaces.Unsigned_64;
   begin
      Value := 0;
      Valid := False;
      if Text'Length < 3 or else Text'Length > 10
        or else Text (Text'First .. Text'First + 1) not in "0x" | "0X"
      then
         return;
      end if;
      for C of Text (Text'First + 2 .. Text'Last) loop
         case C is
            when '0' .. '9' => V := V * 16 + Character'Pos (C) - Character'Pos ('0');
            when 'a' .. 'f' => V := V * 16 + Character'Pos (C) - Character'Pos ('a') + 10;
            when 'A' .. 'F' => V := V * 16 + Character'Pos (C) - Character'Pos ('A') + 10;
            when others => return;
         end case;
      end loop;
      Value := Interfaces.Unsigned_32 (V);
      Valid := True;
   end Hex_Mask;

   procedure Parse
     (Data       : Byte_Array;
      Bounds     : Limits.Limits;
      Context    : String;
      Info       : in out Descriptions.Description;
      Mask_Known : out Boolean;
      Mask       : out Interfaces.Unsigned_32;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code)
   is
      Pos       : Byte_Offset := Data'First;
      Count     : Interfaces.Unsigned_32;
      Tag_Bytes : Natural := 0;
      Full      : Boolean := False;
      Changed, Cut : Boolean;

      function Remaining return Byte_Offset is (Data'Last - Pos + 1);

      procedure Bad (Why : String) is
      begin
         D.Add (Diags, D.Comment_Malformed, D.Error, Context & ": " & Why);
         Status := Malformed;
      end Bad;

      function Length_At return Byte_Offset is
        (Byte_Offset (Reads.U32_LE (Data, Natural (Pos - Data'First))));
   begin
      Mask_Known := False;
      Mask := 0;
      if Remaining < 4 then
         Bad ("no vendor length");
         return;
      end if;
      declare
         Vendor_Length : constant Byte_Offset := Length_At;
      begin
         Pos := Pos + 4;
         if Vendor_Length > Remaining then
            Bad ("the vendor string leaves the block");
            return;
         end if;
         declare
            Vendor : constant String :=
              Text.Sanitise (Data (Pos .. Pos + Vendor_Length - 1), Bounds.Max_Tag_Bytes, Changed, Cut);
         begin
            Info.Vendor := Ada.Strings.Unbounded.To_Unbounded_String (Vendor);
            if Changed then
               D.Add (Diags, D.Invalid_Utf8_Replaced, D.Warning, Context & " vendor");
            end if;
            if Cut then
               D.Add (Diags, D.Field_Truncated, D.Warning, Context & " vendor");
            end if;
         end;
         Pos := Pos + Vendor_Length;
      end;
      if Remaining < 4 then
         Bad ("no field count");
         return;
      end if;
      Count := Reads.U32_LE (Data, Natural (Pos - Data'First));
      Pos := Pos + 4;
      --  Each field needs at least its four length bytes.
      if Byte_Offset (Count) > Remaining / 4 then
         Bad ("the field count" & Count'Image & " exceeds what the block can hold");
         return;
      end if;
      for Field in 1 .. Count loop
         if Remaining < 4 then
            Bad ("field" & Field'Image & " has no length");
            return;
         end if;
         declare
            Length : constant Byte_Offset := Length_At;
         begin
            Pos := Pos + 4;
            if Length > Remaining then
               Bad ("field" & Field'Image & " leaves the block");
               return;
            end if;
            declare
               Raw   : Byte_Array renames Data (Pos .. Pos + Length - 1);
               Equal : Byte_Offset := 0;
            begin
               for K in Raw'Range loop
                  if Raw (K) = Character'Pos ('=') then
                     Equal := K;
                     exit;
                  end if;
               end loop;
               if Equal = 0 or else Equal = Raw'First
                 or else (for some K in Raw'First .. Equal - 1 => Raw (K) not in 16#20# .. 16#7E#)
               then
                  D.Add (Diags, D.Comment_Malformed, D.Warning, Context & ": field" & Field'Image
                         & " has no valid NAME=");
               elsif not Full then
                  declare
                     Name  : String (1 .. Natural (Equal - Raw'First));
                     Value : constant String :=
                       Text.Sanitise (Raw (Equal + 1 .. Raw'Last), Bounds.Max_Tag_Bytes, Changed, Cut);
                  begin
                     for K in Name'Range loop
                        Name (K) := Character'Val (Raw (Raw'First + Byte_Offset (K - 1)));
                     end loop;
                     if Ada.Characters.Handling.To_Upper (Name) = "WAVEFORMATEXTENSIBLE_CHANNEL_MASK" then
                        declare
                           Valid : Boolean;
                        begin
                           Hex_Mask (Value, Mask, Valid);
                           Mask_Known := Valid;
                           if not Valid then
                              Mask := 0;
                              D.Add (Diags, D.Comment_Malformed, D.Warning, Context & ": an unreadable channel mask");
                           end if;
                        end;
                     end if;
                     if Natural (Info.Tags.Length) >= Bounds.Max_Tags
                       or else Tag_Bytes + Name'Length + Value'Length > Bounds.Max_Metadata_Bytes
                     then
                        D.Add (Diags, D.Tag_Limit, D.Warning, Context & ": further fields were skipped");
                        Full := True;
                     else
                        if Changed then
                           D.Add (Diags, D.Invalid_Utf8_Replaced, D.Warning, Context & " " & Name);
                        end if;
                        if Cut then
                           D.Add (Diags, D.Field_Truncated, D.Warning, Context & " " & Name);
                        end if;
                        Info.Tags.Append (Descriptions.Make_Tag (Name, Value));
                        Tag_Bytes := Tag_Bytes + Name'Length + Value'Length;
                     end if;
                  end;
               end if;
            end;
            Pos := Pos + Length;
         end;
      end loop;
      Status := Ok;
   end Parse;

end Audiolib.Internal.Vorbis_Comments;
