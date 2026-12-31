with Ada.Strings.Unbounded;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Flac_Tags;
with Audiolib.Limits;
with Audiolib.Sources;

--  @summary Text and artwork for Core Audio files and unfragmented MPEG-4 audio.
--  @description The caller retains the original byte stream and owns publication.
package Audiolib.Container_Tags is
   --  CAF custom chunk f0cacb7a-701e-4d12-8551-c321fa0330d8 holds a PNG front cover.
   CAF_Cover_Id : constant String :=
     [Character'Val (240), Character'Val (202), Character'Val (203), Character'Val (122),
      Character'Val (112), Character'Val (30), Character'Val (77), Character'Val (18),
      Character'Val (133), Character'Val (81), Character'Val (195), Character'Val (33),
      Character'Val (250), Character'Val (3), Character'Val (48), Character'Val (216)];

   --  Read standard UTF-8 items from the movie's user data.
   --  @param Movie Contents of moov, without the box header.
   --  @param Bounds Individual and aggregate tag limits.
   --  @param Tags Destination for supported text items.
   --  @param Diags Warnings for unreadable metadata.
   procedure Read_Movie
     (Movie : Byte_Array; Bounds : Limits.Limits; Tags : in out Descriptions.Tag_Vectors.Vector;
      Diags : in out Diagnostics.Diagnostic_List);

   --  Read movie text for tracks decoded through an external demultiplexer.
   --  @param Source Caller-owned seekable input. Media payloads are skipped.
   --  @param Bounds Metadata and tag limits.
   --  @param Tags Destination for supported text items.
   --  @param Diags Bounded warnings for damaged input.
   procedure Read_Source
     (Source : in out Sources.Source'Class; Bounds : Limits.Limits;
      Tags : in out Descriptions.Tag_Vectors.Vector; Diags : in out Diagnostics.Diagnostic_List);

   --  Rewrite one field, preserving the original data chunk verbatim.
   --  @param Source Complete CAF or MPEG-4 input, up to 128 MiB.
   --  @param Key Text field or a single front cover.
   --  @param Value Up to 4096 UTF-8 bytes or a caller-validated PNG up to 4 MiB. Empty removes the field.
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
