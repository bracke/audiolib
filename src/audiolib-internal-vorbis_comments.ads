with Interfaces;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Limits;

--  Vorbis comments (RFC 9639 §8.6; Vorbis I §5): a vendor string and NAME=value fields, lengths little-endian.
package Audiolib.Internal.Vorbis_Comments is

   --  Parse a comment body into Info.Vendor and Info.Tags within the limits. Mask_Known and Mask report a
   --  WAVEFORMATEXTENSIBLE_CHANNEL_MASK field. Fields beyond the limits are skipped with a warning; a length
   --  that leaves the body is Malformed (Comment_Malformed). Context names the structure in diagnostics.
   procedure Parse
     (Data       : Byte_Array;
      Bounds     : Limits.Limits;
      Context    : String;
      Info       : in out Descriptions.Description;
      Mask_Known : out Boolean;
      Mask       : out Interfaces.Unsigned_32;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code);

end Audiolib.Internal.Vorbis_Comments;
