with Interfaces;
with Audiolib.Diagnostics;

--  Ogg pages (RFC 3533 §6): the 27-byte header, the segment table and the CRC-32 over the page with the
--  checksum field taken as zero.
package Audiolib.Internal.Ogg is

   use type Byte_Offset;

   --  The longest page: 27 + 255 header bytes and 255 * 255 body bytes.
   Max_Page_Bytes : constant := 27 + 255 + 255 * 255;

   --  The granule position of a page on which no packet ends.
   No_Granule : constant Interfaces.Unsigned_64 := Interfaces.Unsigned_64'Last;

   type Lacing_Array is array (0 .. 254) of Natural;

   --  A parsed page header.
   --  @field Continued The first packet continues one from the previous page.
   --  @field First_Page Beginning of stream.
   --  @field Last_Page End of stream.
   --  @field Granule The granule position (No_Granule when no packet ends on the page).
   --  @field Serial The bitstream serial number.
   --  @field Sequence The page sequence number.
   --  @field Segments The segment count.
   --  @field Lacing The lacing values.
   --  @field Header_Length 27 plus the segment count.
   --  @field Body_Length The sum of the lacing values.
   type Page_Header is record
      Continued     : Boolean := False;
      First_Page    : Boolean := False;
      Last_Page     : Boolean := False;
      Granule       : Interfaces.Unsigned_64 := 0;
      Serial        : Interfaces.Unsigned_32 := 0;
      Sequence      : Interfaces.Unsigned_32 := 0;
      Segments      : Natural := 0;
      Lacing        : Lacing_Array := [others => 0];
      Header_Length : Natural := 27;
      Body_Length   : Natural := 0;
   end record;

   --  Whether Data holds the capture pattern "OggS" at From.
   function Is_Capture (Data : Byte_Array; From : Byte_Offset) return Boolean;

   --  Parse and check the page that starts at From in Data. Status: Ok; Truncated when Data ends inside the
   --  page; Malformed (no capture pattern, a version other than 0, undefined header flags: Code tells which);
   --  Integrity_Error when the CRC-32 differs.
   procedure Parse_Page
     (Data   : Byte_Array;
      From   : Byte_Offset;
      Header : out Page_Header;
      Code   : out Diagnostics.Diagnostic_Code;
      Status : out Status_Code)
     with Pre => From >= Data'First;

   --  The page length, header and body.
   function Page_Length (Header : Page_Header) return Natural is (Header.Header_Length + Header.Body_Length);

end Audiolib.Internal.Ogg;
