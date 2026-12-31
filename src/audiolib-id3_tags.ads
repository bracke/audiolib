with Ada.Strings.Unbounded;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Flac_Tags;
with Audiolib.Limits;
with Audiolib.Sources;

--  @summary Bounded MPEG audio ID3v2.3 and ID3v2.4 metadata.
--  @description Plain frames only. Preserve unedited frames in their original encoding.
package Audiolib.ID3_Tags is
   --  Read the leading tag identified by the MPEG detector. Malformed metadata does not prevent playback.
   --  @param Source Caller-owned random access input.
   --  @param Bytes Size of the leading tag including its header.
   --  @param Bounds Reader metadata limits.
   --  @param Tags Output text fields in UTF-8.
   --  @param Diags Bounded warnings for unreadable tags.
   procedure Read
     (Source : in out Sources.Source'Class; Bytes : Byte_Count; Bounds : Limits.Limits;
      Tags : out Descriptions.Tag_Vectors.Vector; Diags : in out Diagnostics.Diagnostic_List);

   --  Replace one field in the leading tag. All other frames are kept unchanged.
   --  @param Source Original MPEG stream including any existing leading ID3 tag.
   --  @param Key One field to replace, or front cover only for APIC.
   --  @param Value UTF-8 text or caller-validated PNG. Empty removes the field.
   --  @param Header Replacement tag, empty when all frames were removed.
   --  @param Consumed Original tag size. Copy all subsequent bytes verbatim.
   --  @param Status Ok only for supported input and a complete transformation.
   --  @param Diags Bounded diagnostics on failure.
   procedure Rewrite
     (Source : String; Key : Flac_Tags.Field; Value : String;
      Header : out Ada.Strings.Unbounded.Unbounded_String; Consumed : out Natural;
      Status : out Status_Code; Diags : out Diagnostics.Diagnostic_List);
end Audiolib.ID3_Tags;
