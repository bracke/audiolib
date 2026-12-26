with Audiolib.Internal.CRC;
with Audiolib.Internal.Reads;

package body Audiolib.Internal.Ogg is

   use Interfaces;
   use type Byte;
   use type Byte_Array;
   package D renames Audiolib.Diagnostics;

   function Is_Capture (Data : Byte_Array; From : Byte_Offset) return Boolean is
     (From >= Data'First and then From + 3 <= Data'Last
      and then Data (From .. From + 3) = [16#4F#, 16#67#, 16#67#, 16#53#]);

   procedure Parse_Page
     (Data   : Byte_Array;
      From   : Byte_Offset;
      Header : out Page_Header;
      Code   : out Diagnostics.Diagnostic_Code;
      Status : out Status_Code)
   is
      Available : constant Byte_Offset := (if From > Data'Last then 0 else Data'Last - From + 1);
      Flags     : Byte;
   begin
      Header := (others => <>);
      Code := D.No_Diagnostic;
      if Available < 27 then
         Code := D.Generic_Truncated;
         Status := Truncated;
         return;
      elsif not Is_Capture (Data, From) then
         Code := D.Ogg_Lost_Sync;
         Status := Malformed;
         return;
      elsif Data (From + 4) /= 0 then
         Code := D.Ogg_Bad_Page;
         Status := Malformed;
         return;
      end if;
      Flags := Data (From + 5);
      if Flags > 7 then
         Code := D.Ogg_Bad_Page;
         Status := Malformed;
         return;
      end if;
      Header.Continued := (Flags and 1) /= 0;
      Header.First_Page := (Flags and 2) /= 0;
      Header.Last_Page := (Flags and 4) /= 0;
      declare
         Offset : constant Natural := Natural (From - Data'First);
      begin
         Header.Granule := Shift_Left (Unsigned_64 (Reads.U32_LE (Data, Offset + 10)), 32)
           or Unsigned_64 (Reads.U32_LE (Data, Offset + 6));
         Header.Serial := Reads.U32_LE (Data, Offset + 14);
         Header.Sequence := Reads.U32_LE (Data, Offset + 18);
      end;
      Header.Segments := Natural (Data (From + 26));
      Header.Header_Length := 27 + Header.Segments;
      if Available < Byte_Offset (Header.Header_Length) then
         Code := D.Generic_Truncated;
         Status := Truncated;
         return;
      end if;
      for K in 0 .. Header.Segments - 1 loop
         Header.Lacing (K) := Natural (Data (From + 27 + Byte_Offset (K)));
         Header.Body_Length := Header.Body_Length + Header.Lacing (K);
      end loop;
      if Available < Byte_Offset (Page_Length (Header)) then
         Code := D.Generic_Truncated;
         Status := Truncated;
         return;
      end if;
      declare
         Stored  : constant Unsigned_32 := Reads.U32_LE (Data, Natural (From - Data'First) + 22);
         Partial : Unsigned_32 := CRC.CRC_32 (Data (From .. From + 21));
      begin
         Partial := CRC.CRC_32 ([0, 0, 0, 0], Partial);
         Partial := CRC.CRC_32 (Data (From + 26 .. From + Byte_Offset (Page_Length (Header)) - 1), Partial);
         if Partial /= Stored then
            Code := D.Ogg_Page_Crc;
            Status := Integrity_Error;
            return;
         end if;
      end;
      Status := Ok;
   end Parse_Page;

end Audiolib.Internal.Ogg;
