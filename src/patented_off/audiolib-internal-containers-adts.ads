--  The ADTS reader where AAC is left out (MEDIA_PATENTED_FORMATS=disabled): Open refuses every file.
package Audiolib.Internal.Containers.ADTS is

   type ADTS_Reader is new Container_Reader with null record;

   overriding procedure Open
     (Item   : in out ADTS_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Read
     (Item       : in out ADTS_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code);

   overriding procedure Seek
     (Item   : in out ADTS_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding function Position (Item : ADTS_Reader) return Frame_Count is (0);

end Audiolib.Internal.Containers.ADTS;
