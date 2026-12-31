with Ada.Strings.Unbounded;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Flac_Tags;
with Audiolib.Limits;

--  @summary Text metadata for Core Audio files and unfragmented MPEG-4 audio.
--  @description The caller retains the original byte stream and owns publication.
package Audiolib.Container_Tags is
   --  Read standard UTF-8 items from the movie's user data.
   --  @param Movie Contents of moov, without the box header.
   --  @param Bounds Individual and aggregate tag limits.
   --  @param Tags Destination for supported text items.
   --  @param Diags Warnings for unreadable metadata.
   procedure Read_Movie
     (Movie : Byte_Array; Bounds : Limits.Limits; Tags : in out Descriptions.Tag_Vectors.Vector;
      Diags : in out Diagnostics.Diagnostic_List);

   --  Rewrite one field, preserving the original data chunk verbatim.
   --  @param Source Complete CAF or MPEG-4 input, up to 128 MiB.
   --  @param Key Text field to change. Covers are unsupported.
   --  @param Value At most 4096 UTF-8 bytes. Empty removes the field.
   --  @param Header Replacement bytes before the media chunk.
   --  @param Trailer Replacement bytes following the media chunk.
   --  @param Offset Zero-based offset of the unchanged chunk in Source.
   --  @param Size Chunk size including its header.
   --  @param Status Ok only on a complete transformation.
   --  @param Diags Bounded diagnostics for refused inputs.
   procedure Rewrite
     (Source : String; Key : Flac_Tags.Field; Value : String;
      Header, Trailer : out Ada.Strings.Unbounded.Unbounded_String;
      Offset, Size : out Natural; Status : out Status_Code; Diags : out Diagnostics.Diagnostic_List);
end Audiolib.Container_Tags;
