with Audiolib.Internal.Containers.Packet_Files;

--  WavPack files (.wv): blocks one after the other, each with its place in the file.
package Audiolib.Internal.Containers.WavPack is

   --  The reader.
   type WavPack_Reader is new Packet_Files.Packet_Reader with null record;

   overriding procedure Open
     (Item   : in out WavPack_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

end Audiolib.Internal.Containers.WavPack;
