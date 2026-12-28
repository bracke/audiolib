with Audiolib.Internal.Containers.Packet_Files;

--  TTA files (.tta): a header, the sizes of the frames, and the frames.
package Audiolib.Internal.Containers.TTA is

   --  The reader.
   type TTA_Reader is new Packet_Files.Packet_Reader with null record;

   overriding procedure Open
     (Item   : in out TTA_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

end Audiolib.Internal.Containers.TTA;
