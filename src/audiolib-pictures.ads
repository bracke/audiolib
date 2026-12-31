with Audiolib.Sources;

package Audiolib.Pictures is
   --  @summary
   --  Bounded encoded artwork discovery on seekable sources. No image decoder is required.
   --  @description
   --  Unknown source sizes, incomplete tags and unrecognized layouts may yield no image.
   --  Exceptions from the callback propagate after the scratch buffer is released.

   --  Scan ID3, FLAC, Ogg comments and MP4 atoms within a four MiB buffer; FLAC pictures may have eight MiB.
   --  @param File Caller-owned random access audio source.
   --  @param Receive Inspect borrowed Data bytes during the call, of one picture after the other. Set Accepted to stop
   --  searching.
   procedure Embedded
     (File : in out Audiolib.Sources.Source'Class;
      Receive : not null access procedure (Data : Audiolib.Byte_Array; Accepted : out Boolean));
end Audiolib.Pictures;
