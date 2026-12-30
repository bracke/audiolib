with Ada.Strings.Unbounded;
with Audiolib.Diagnostics;
with Audiolib.Flac_Tags;

--  @summary Non-destructive RIFF/WAVE LIST/INFO text transformations.
--  @description The caller supplies and retains the complete source. No filesystem operations.
package Audiolib.Wav_Tags is
   --  Replace one text field across INFO lists. Keep all other subchunks and their padding.
   --  @param Source A single RIFF WAVE stream with one fmt and one nonempty data chunk.
   --  @param Key Text field. Front_Cover is unsupported in LIST/INFO.
   --  @param Value At most 4096 UTF-8 bytes. Empty removes the field.
   --  @param Header Replacement bytes before the original sample payload.
   --  @param Trailer Replacement bytes following the payload, including any data pad.
   --  @param Offset Zero-based start of the unchanged sample payload in Source.
   --  @param Size Exact length of that payload, excluding padding.
   --  @param Status Ok only when all chunks were checked and both outputs are complete.
   --  @param Diags Bounded diagnostics on failure.
   procedure Rewrite
     (Source  : String;
      Key     : Flac_Tags.Field;
      Value   : String;
      Header  : out Ada.Strings.Unbounded.Unbounded_String;
      Trailer : out Ada.Strings.Unbounded.Unbounded_String;
      Offset  : out Natural;
      Size    : out Natural;
      Status  : out Status_Code;
      Diags   : out Diagnostics.Diagnostic_List);
end Audiolib.Wav_Tags;
