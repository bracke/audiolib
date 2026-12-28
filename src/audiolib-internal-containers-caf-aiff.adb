with Interfaces;
with Audiolib.Internal.Reads;
with Audiolib.Internal.Text;

package body Audiolib.Internal.Containers.CAF.AIFF is

   use Interfaces;
   use Audiolib.Internal.Reads;
   use type Byte_Offset;

   package D renames Audiolib.Diagnostics;
   package P renames Audiolib.PCM_Layouts;

   Max_Chunks : constant := 65_536;

   --  The tag a text chunk becomes, or nothing.
   function Tag_Name (Id : String) return String is
     (if Id = "NAME" then "TITLE" elsif Id = "AUTH" then "ARTIST" elsif Id = "(c) " then "COPYRIGHT"
      elsif Id = "ANNO" then "COMMENT" else "");

   overriding procedure Open
     (Item   : in out AIFF_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      pragma Unreferenced (Start);  --  Detection finds AIFF only at the start of the source.
      Head      : Byte_Array (0 .. 11);
      Got       : Natural;
      Finish    : Byte_Count;
      Place     : Byte_Count := 12;
      Chunks    : Natural := 0;
      Described : Boolean := False;
      Have_Data : Boolean := False;
      Data_Size : Byte_Count := 0;
      Stated    : Frame_Count := 0;
      Width     : Natural := 0;
      Kind      : String (1 .. 4) := "NONE";
      Mask      : Unsigned_32 := 0;

      procedure Fail (Code : D.Diagnostic_Code; Because : Status_Code; Detail : String) is
      begin
         D.Add (Diags, Code, D.Error, Detail, Long_Long_Integer (Place));
         Status := Because;
      end Fail;

      --  The rate is a floating-point number of 80 bits: an exponent of 15 bits and a mantissa of 64.
      procedure Take_Description (Bytes : Byte_Array) is
         Exponent : constant Integer := Integer (U16_BE (Bytes, 8)) - 16_383;
         Mantissa : constant Unsigned_64 := U64_BE (Bytes, 10);
         Channels : constant Natural := Natural (U16_BE (Bytes, 0));
         Whole    : Unsigned_64;
      begin
         if Exponent not in 0 .. 30 or else Mantissa < 2 ** 63 then
            Fail (D.Aiff_Bad_Format, Malformed, "the sample rate is not usable");
            return;
         elsif Channels = 0 then
            Fail (D.Aiff_Bad_Format, Malformed, "no channels");
            return;
         elsif Channels > Natural (Bounds.Max_Channels) then
            Fail (D.Generic_Limit, Over_Limit, "more channels than Max_Channels");
            return;
         end if;
         --  Early Macintosh files have rates such as 22254.5454.
         Whole := Shift_Right (Mantissa, 63 - Exponent);
         if Shift_Left (Whole, 63 - Exponent) /= Mantissa then
            Whole := Whole + (Shift_Right (Mantissa, 62 - Exponent) and 1);
            D.Add (Diags, D.Aiff_Rate_Rounded, D.Warning, "the sample rate was rounded to a whole number");
         end if;
         if Whole > Unsigned_64 (Bounds.Max_Sample_Rate) then
            Fail (D.Generic_Limit, Over_Limit, "a sample rate above Max_Sample_Rate");
            return;
         end if;
         Info.Channels := Channel_Count (Channels);
         Info.Sample_Rate := Natural (Whole);
         Stated := Frame_Count (U32_BE (Bytes, 2));
         Width := Natural (U16_BE (Bytes, 6));
         if Bytes'Length >= 22 and then Four_CC (Head, 8) = "AIFC" then
            Kind := Four_CC (Bytes, 18);
         end if;
         Described := True;
      end Take_Description;

      procedure Take_Text (Name : String; Size : Byte_Count) is
         Bytes : Byte_Array (1 .. Byte_Offset (Byte_Count'Min (Size, Byte_Count (Bounds.Max_Tag_Bytes))));
         Changed, Cut : Boolean;
      begin
         if Bytes'Length = 0 then
            return;
         elsif Natural (Info.Tags.Length) >= Bounds.Max_Tags then
            D.Add (Diags, D.Tag_Limit, D.Warning, "further text chunks were skipped");
            return;
         end if;
         Read_Exact (Source.all, Place + 8, Bytes, Got, Diags, Status);
         if Status /= Ok then
            return;
         end if;
         declare
            Value : constant String := Text.Sanitise (Bytes, Bounds.Max_Tag_Bytes, Changed, Cut);
         begin
            if Changed then
               D.Add (Diags, D.Invalid_Utf8_Replaced, D.Warning, "a text chunk");
            end if;
            if Cut or else Size > Bytes'Length then
               D.Add (Diags, D.Field_Truncated, D.Warning, "a text chunk");
            end if;
            Info.Tags.Append (Descriptions.Make_Tag (Name, Value));
         end;
      end Take_Text;

      --  Set up the samples from the compression type.
      procedure Set_Up is
         Bytes  : constant Natural := (Width + 7) / 8;
         Layout : P.Layout := (Kind => P.Signed_Integer, Container_Bits => 8 * Natural'Max (1, Bytes),
                               Valid_Bits => Natural'Max (1, Width), Order => P.Big_Endian);
      begin
         if Kind = "ima4" then
            Set_Up_ADPCM (Item, Data_Size, Bounds, Info, Diags, Status);
            return;
         elsif Kind in "fl32" | "FL32" then
            Layout := (P.IEEE_Float, 32, 32, P.Big_Endian);
         elsif Kind in "fl64" | "FL64" then
            Layout := (P.IEEE_Float, 64, 64, P.Big_Endian);
         elsif Kind in "alaw" | "ALAW" then
            Layout := (P.A_Law, 8, 8, P.Big_Endian);
         elsif Kind in "ulaw" | "ULAW" then
            Layout := (P.Mu_Law, 8, 8, P.Big_Endian);
         elsif Kind = "in24" then
            Layout := (P.Signed_Integer, 24, 24, P.Big_Endian);
         elsif Kind = "in32" then
            Layout := (P.Signed_Integer, 32, 32, P.Big_Endian);
         elsif Kind in "NONE" | "twos" | "sowt" | "raw " then
            if Width not in 1 .. 32 then
               Fail (D.Aiff_Bad_Format, Malformed, "a sample size that is not 1 to 32 bits");
               return;
            end if;
            if Kind = "sowt" then
               Layout.Order := P.Little_Endian;
            elsif Kind = "raw " then
               Layout.Kind := P.Unsigned_Integer;
            end if;
         else
            Info.Codec := Audiolib.Other_Codec;
            Fail (D.Aiff_Unsupported_Format, Unsupported_Codec,
                  "an AIFF-C compression other than PCM, A-law, mu-law and ima4");
            return;
         end if;
         Set_Up_Samples (Item, Layout, Data_Size, Bounds, Info, Diags, Status);
         if Status = Ok and then Stated < Item.Total then
            Item.Total := Stated;
         end if;
      end Set_Up;
   begin
      Restart (Item, Source);
      Info := (others => <>);
      Info.Container := Audiolib.AIFF;
      Read_Exact (Source.all, 0, Head, Got, Diags, Status);
      if Status /= Ok then
         return;
      elsif Four_CC (Head, 0) /= "FORM" or else Four_CC (Head, 8) not in "AIFF" | "AIFC" then
         Fail (D.Aiff_Bad_Chunk, Malformed, "not an AIFF file");
         return;
      elsif not Source.Size_Known then
         Fail (D.Aiff_Unsupported_Format, Unsupported_Feature, "an AIFF file from a source of unknown size");
         return;
      elsif Source.Size > Bounds.Max_Input_Bytes then
         Fail (D.Source_Too_Large, Over_Limit, "the source exceeds Max_Input_Bytes");
         return;
      end if;
      --  The size of the whole is often wrong; the chunks are followed to the end of the file.
      Finish := Source.Size;
      while Finish - Place >= 8 loop
         Chunks := Chunks + 1;
         if Chunks > Max_Chunks then
            Fail (D.Generic_Limit, Over_Limit, "more than 65536 chunks");
            return;
         end if;
         Read_Exact (Source.all, Place, Head (0 .. 7), Got, Diags, Status);
         if Status /= Ok then
            return;
         end if;
         declare
            Id   : constant String := Four_CC (Head, 0);
            Size : Byte_Count := Byte_Count (U32_BE (Head, 4));
         begin
            if Size > Finish - Place - 8 then
               D.Add (Diags, D.Aiff_Chunk_Overflow, D.Warning, "a chunk extends beyond the file",
                      Long_Long_Integer (Place));
               exit when Id /= "SSND";
               Size := Finish - Place - 8;
            end if;
            if Id = "COMM" and then not Described then
               declare
                  Bytes : Byte_Array (0 .. Byte_Offset (Byte_Count'Min (Size, 22)) - 1);
               begin
                  if Size < 18 then
                     Fail (D.Aiff_Bad_Chunk, Malformed, "a COMM chunk of fewer than 18 bytes");
                     return;
                  end if;
                  --  Head keeps the form type, which tells whether there is a compression type.
                  Read_Exact (Source.all, 8, Head (8 .. 11), Got, Diags, Status);
                  if Status = Ok then
                     Read_Exact (Source.all, Place + 8, Bytes, Got, Diags, Status);
                  end if;
                  if Status = Ok then
                     Take_Description (Bytes);
                  end if;
               end;
            elsif Id = "SSND" and then not Have_Data then
               declare
                  Bytes : Byte_Array (0 .. 7);
                  Skip  : Byte_Count;
               begin
                  if Size < 8 then
                     Fail (D.Aiff_Bad_Chunk, Malformed, "an SSND chunk of fewer than 8 bytes");
                     return;
                  end if;
                  Read_Exact (Source.all, Place + 8, Bytes, Got, Diags, Status);
                  if Status = Ok then
                     Skip := Byte_Count (U32_BE (Bytes, 0));
                     if Skip > Size - 8 then
                        Fail (D.Aiff_Bad_Chunk, Malformed, "the samples start behind their chunk");
                        return;
                     end if;
                     Item.Data_Start := Place + 16 + Skip;
                     Data_Size := Size - 8 - Skip;
                     Have_Data := True;
                  end if;
               end;
            elsif Id = "CHAN" and then Size >= 12 then
               declare
                  Bytes : Byte_Array (0 .. 7);
               begin
                  Read_Exact (Source.all, Place + 8, Bytes, Got, Diags, Status);
                  if Status = Ok and then U32_BE (Bytes, 0) = 16#0001_0000# then
                     Mask := U32_BE (Bytes, 4);
                  end if;
               end;
            elsif Tag_Name (Id) /= "" then
               Take_Text (Tag_Name (Id), Size);
            end if;
            if Status /= Ok then
               return;
            end if;
            Place := Place + 8 + Size + Size mod 2;
            exit when Place > Finish;
         end;
      end loop;
      if not Described then
         Fail (D.Aiff_Bad_Chunk, Malformed, "no COMM chunk");
         return;
      elsif not Have_Data and then Stated > 0 then
         Fail (D.Aiff_Bad_Chunk, Malformed, "no SSND chunk");
         return;
      end if;
      Set_Up;
      if Status /= Ok then
         return;
      end if;
      if Mask /= 0 then
         Info.Channel_Mask_Known := True;
         Info.Channel_Mask := Mask;
         Info.Positions := Descriptions.Positions_Of_Mask (Mask, Info.Channels);
      end if;
      Finish_Opening (Item, Info);
   end Open;

end Audiolib.Internal.Containers.CAF.AIFF;
