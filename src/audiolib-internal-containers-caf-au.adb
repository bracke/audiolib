with Interfaces;
with Audiolib.Internal.Reads;
with Audiolib.Internal.Text;

package body Audiolib.Internal.Containers.CAF.AU is

   use Interfaces;
   use Audiolib.Internal.Reads;

   package D renames Audiolib.Diagnostics;
   package P renames Audiolib.PCM_Layouts;

   overriding procedure Open
     (Item   : in out AU_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      pragma Unreferenced (Start);  --  Detection finds AU only at the start of the source.
      Head   : Byte_Array (0 .. 23);
      Got    : Natural;
      First  : Byte_Count;
      Size   : Byte_Count;
      Layout : P.Layout := (P.Signed_Integer, 16, 16, P.Big_Endian);

      procedure Fail (Code : D.Diagnostic_Code; Because : Status_Code; Detail : String) is
      begin
         D.Add (Diags, Code, D.Error, Detail);
         Status := Because;
      end Fail;
   begin
      Restart (Item, Source);
      Info := (others => <>);
      Info.Container := Audiolib.AU;
      Read_Exact (Source.all, 0, Head, Got, Diags, Status);
      if Status /= Ok then
         return;
      elsif Four_CC (Head, 0) /= ".snd" then
         Fail (D.Au_Bad_Header, Malformed, "not an AU file");
         return;
      elsif not Source.Size_Known then
         Fail (D.Au_Unsupported_Format, Unsupported_Feature, "an AU file from a source of unknown size");
         return;
      elsif Source.Size > Bounds.Max_Input_Bytes then
         Fail (D.Source_Too_Large, Over_Limit, "the source exceeds Max_Input_Bytes");
         return;
      end if;
      First := Byte_Count (U32_BE (Head, 4));
      if First < Head'Length or else First > Source.Size or else U32_BE (Head, 16) = 0 or else U32_BE (Head, 20) = 0
      then
         Fail (D.Au_Bad_Header, Malformed, "a header size, sample rate or channel count that is not usable");
         return;
      elsif U32_BE (Head, 16) > Unsigned_32 (Bounds.Max_Sample_Rate)
        or else U32_BE (Head, 20) > Unsigned_32 (Bounds.Max_Channels)
      then
         Fail (D.Generic_Limit, Over_Limit, "the channels or the sample rate exceed their limit");
         return;
      end if;
      Info.Sample_Rate := Natural (U32_BE (Head, 16));
      Info.Channels := Channel_Count (U32_BE (Head, 20));
      case U32_BE (Head, 12) is
         when 1      => Layout := (P.Mu_Law, 8, 8, P.Big_Endian);
         when 2      => Layout := (P.Signed_Integer, 8, 8, P.Big_Endian);
         when 3      => null;
         when 4      => Layout := (P.Signed_Integer, 24, 24, P.Big_Endian);
         when 5      => Layout := (P.Signed_Integer, 32, 32, P.Big_Endian);
         when 6      => Layout := (P.IEEE_Float, 32, 32, P.Big_Endian);
         when 7      => Layout := (P.IEEE_Float, 64, 64, P.Big_Endian);
         when 27     => Layout := (P.A_Law, 8, 8, P.Big_Endian);
         when others =>
            Info.Codec := Audiolib.Other_Codec;
            Fail (D.Au_Unsupported_Format, Unsupported_Codec, "an AU encoding other than PCM, A-law and mu-law");
            return;
      end case;
      --  The size may be unknown: 16#FFFF_FFFF#.
      Size := Byte_Count (U32_BE (Head, 8));
      if Size > Source.Size - First then
         if Size /= 16#FFFF_FFFF# then
            D.Add (Diags, D.Au_Truncated, D.Warning, "the file ends before its samples do");
         end if;
         Size := Source.Size - First;
      end if;
      --  Text may stand between the header and the samples, filled up with zeros.
      if First > Head'Length then
         declare
            Bytes : Byte_Array
              (1 .. Byte_Offset (Byte_Count'Min (First - Head'Length, Byte_Count (Bounds.Max_Tag_Bytes))));
            Changed, Cut : Boolean;
         begin
            Read_Exact (Source.all, Head'Length, Bytes, Got, Diags, Status);
            if Status /= Ok then
               return;
            end if;
            declare
               Value : constant String := Text.Sanitise (Bytes, Bounds.Max_Tag_Bytes, Changed, Cut);
            begin
               if Value /= "" and then not Changed and then Bounds.Max_Tags > 0 then
                  Info.Tags.Append (Descriptions.Make_Tag ("COMMENT", Value));
               end if;
            end;
         end;
      end if;
      Item.Data_Start := First;
      Set_Up_Samples (Item, Layout, Size, Bounds, Info, Diags, Status);
      if Status = Ok then
         Finish_Opening (Item, Info);
      end if;
   end Open;

end Audiolib.Internal.Containers.CAF.AU;
