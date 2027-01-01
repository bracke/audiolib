with Audiolib.Internal.Optional_Formats;

package body Audiolib.Internal.Containers.ADTS is

   overriding procedure Open
     (Item   : in out ADTS_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      pragma Unreferenced (Item, Source, Start, Bounds);
   begin
      Info := (Container => Audiolib.ADTS, Codec => Audiolib.AAC, others => <>);
      Optional_Formats.Refuse (Audiolib.AAC, Diags, Status);
   end Open;

   overriding procedure Read
     (Item       : in out ADTS_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code)
   is
      pragma Unreferenced (Item, Max_Frames);
   begin
      Into.Clear;
      Optional_Formats.Refuse (Audiolib.AAC, Diags, Status);
   end Read;

   overriding procedure Seek
     (Item   : in out ADTS_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      pragma Unreferenced (Item, Frame);
   begin
      Optional_Formats.Refuse (Audiolib.AAC, Diags, Status);
   end Seek;

end Audiolib.Internal.Containers.ADTS;
