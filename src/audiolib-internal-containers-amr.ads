with Audiolib.Internal.Containers.Packet_Files;

--  AMR files (.amr, .awb; RFC 4867 section 5): a mark that names the codec, with several channels their number, and
--  the frames. A frame states only its own length, so Open walks over all of them once.
package Audiolib.Internal.Containers.AMR is

   --  The mark every one of these files starts with.
   Mark : constant String := "#!AMR";

   --  The reader.
   type AMR_Reader is new Packet_Files.Packet_Reader with null record;

   overriding procedure Open
     (Item   : in out AMR_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

end Audiolib.Internal.Containers.AMR;
