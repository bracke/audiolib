with Ada.Strings.Unbounded;
with Audiolib.Diagnostics;

--  @summary Lossless native FLAC metadata transformation.
--  @description Operates on a bounded prefix. No file operations or audio encoding.
package Audiolib.Flac_Tags is
   --  A metadata field that can be replaced.
   --  @enum Title Track title.
   --  @enum Artist Artist credit.
   --  @enum Album Album name.
   --  @enum Genre Genre name.
   --  @enum Date Recording date.
   --  @enum Comment Free text.
   --  @enum Front_Cover PNG front cover.
   type Field is (Title, Artist, Album, Genre, Date, Comment, Front_Cover);

   --  Maximum input and output metadata bytes, including the marker.
   Limit : constant := 16 * 1_024 * 1_024;

   --  Replace all occurrences of one field. Preserve vendor, unrelated entries and opaque blocks.
   --  @param Prefix Native FLAC bytes beginning at the marker through at least the last metadata block.
   --  @param Key Field to replace.
   --  @param Value UTF-8 text up to 4096 bytes or a validated PNG up to 8 MiB. Empty removes the field.
   --  @param Header Replacement prefix on success. Append original bytes starting at offset Consumed.
   --  @param Consumed Number of original bytes replaced.
   --  @param Status Ok only when the replacement is complete.
   --  @param Diags Bounded failure details.
   procedure Rewrite
     (Prefix   : String;
      Key      : Field;
      Value    : String;
      Header   : out Ada.Strings.Unbounded.Unbounded_String;
      Consumed : out Natural;
      Status   : out Status_Code;
      Diags    : out Diagnostics.Diagnostic_List);
end Audiolib.Flac_Tags;
