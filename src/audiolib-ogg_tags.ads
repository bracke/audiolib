with Ada.Strings.Unbounded;
with Audiolib.Diagnostics;
with Audiolib.Flac_Tags;

--  @summary In-memory Ogg Opus and Vorbis text edits.
--  @description Retains the page count, granules, vendor, other fields and all subsequent packets.
package Audiolib.Ogg_Tags is
   --  Replace all occurrences of a text field in a single logical stream.
   --  @param Source Complete checksummed stream up to 128 MiB with a separate identification page.
   --  @param Key Text field to replace. Front_Cover is unsupported.
   --  @param Value UTF-8 text up to 4096 bytes. Empty removes the field.
   --  @param Header Replacement prefix. Append original bytes starting at zero-based offset Consumed.
   --  @param Consumed Original prefix length, zero on failure.
   --  @param Status Ok on success, Over_Limit if the new packet cannot fit the original page count.
   --  @param Diags Bounded failure details.
   procedure Rewrite
     (Source   : String;
      Key      : Flac_Tags.Field;
      Value    : String;
      Header   : out Ada.Strings.Unbounded.Unbounded_String;
      Consumed : out Natural;
      Status   : out Status_Code;
      Diags    : out Diagnostics.Diagnostic_List);
end Audiolib.Ogg_Tags;
