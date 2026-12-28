with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Limits;
with Audiolib.Sources;

--  Tags at the end of a file: APE tags (version 1 and 2) and ID3 version 1.
package Audiolib.Internal.End_Tags is

   --  Append the tags at the end of a source of known size to Info, and say where they start. An ID3 version 1 tag is
   --  read when there is no APE tag. Damaged tags are left out with a warning; a failing source gives no tags.
   procedure Read
     (Source : in out Sources.Source'Class;
      Bounds : Limits.Limits;
      Info   : in out Descriptions.Description;
      Finish : out Byte_Count;
      Diags  : in out Diagnostics.Diagnostic_List);

end Audiolib.Internal.End_Tags;
