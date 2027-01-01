package body Audiolib.Internal.Optional_Formats is

   procedure Refuse (Codec : Codec_Id; Diags : in out Diagnostics.Diagnostic_List; Status : out Status_Code) is
   begin
      Diagnostics.Add (Diags, Diagnostics.Generic_Unsupported, Diagnostics.Error,
                       Codec_Image (Codec) & " is not part of this build of audiolib");
      Status := Unsupported_Codec;
   end Refuse;

end Audiolib.Internal.Optional_Formats;
