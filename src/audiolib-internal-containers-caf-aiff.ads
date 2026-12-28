
--  AIFF and AIFF-C files, read as the Core Audio files that followed them once their chunks are found.
package Audiolib.Internal.Containers.CAF.AIFF is

   --  The reader.
   type AIFF_Reader is new CAF_Reader with null record;

   overriding procedure Open
     (Item   : in out AIFF_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

end Audiolib.Internal.Containers.CAF.AIFF;
