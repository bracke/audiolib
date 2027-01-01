--  How this audiolib was built. There are two of this file, chosen by the scenario variable MEDIA_PATENTED_FORMATS:
--  this one, for "disabled", and the one in src/patented.
package Audiolib.Internal.Build_Options
  with Preelaborate
is
   --  Whether the formats are there that valid patents may cover: src/patented is part of this build.
   Patented_Formats : constant Boolean := False;

end Audiolib.Internal.Build_Options;
