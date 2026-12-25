with Audiolib.Buffers;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Limits;
with Audiolib.Sources;

--  The interface every container reader implements.
package Audiolib.Internal.Containers is

   --  A reader of one container format.
   type Container_Reader is abstract tagged limited null record;

   --  A reader allocated for a stream.
   type Reader_Access is access Container_Reader'Class;

   --  Parse the headers of Source and describe the stream.
   procedure Open
     (Item   : in out Container_Reader;
      Source : not null Sources.Source_Access;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is abstract;

   --  Decode up to Max_Frames frames from the position into Into (prepared by the reader). End_Of_Stream
   --  with no frames at the end.
   procedure Read
     (Item       : in out Container_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code) is abstract;

   --  Move to an exact frame (0 .. total frames).
   procedure Seek
     (Item   : in out Container_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is abstract;

   --  The next frame Read delivers.
   function Position (Item : Container_Reader) return Frame_Count is abstract;

end Audiolib.Internal.Containers;
