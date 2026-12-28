
--  AU files (.au, .snd): a header of six numbers, and the samples.
package Audiolib.Internal.Containers.CAF.AU is

   --  The reader.
   type AU_Reader is new CAF_Reader with null record;

   overriding procedure Open
     (Item   : in out AU_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

end Audiolib.Internal.Containers.CAF.AU;
