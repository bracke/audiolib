with GNAT.MD5;
with Interfaces;
with Audiolib.Internal.FLAC;

--  Native FLAC streams (RFC 9639): "fLaC", metadata blocks and frames, or a stream that starts at a frame
--  header. Frames are verified with their CRCs and the decoded audio with the STREAMINFO MD5.
package Audiolib.Internal.Containers.FLAC is

   --  The reader.
   type FLAC_Reader is new Container_Reader with private;

   overriding procedure Open
     (Item   : in out FLAC_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Read
     (Item       : in out FLAC_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code);

   overriding procedure Seek
     (Item   : in out FLAC_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding function Position (Item : FLAC_Reader) return Frame_Count;

   --  The FLAC default speaker positions of 1 to 8 channels (RFC 9639 §9.1.3).
   function Default_Positions (Channels : Channel_Count) return Descriptions.Position_Array;

private

   type Byte_Array_Access is access Byte_Array;
   type Samples_Access is access Buffers.Integer_Samples;

   type Seek_Point is record
      Sample : Frame_Count := 0;
      Offset : Byte_Count := 0;
   end record;
   type Seek_Points is array (Positive range <>) of Seek_Point;
   type Seek_Points_Access is access Seek_Points;

   type FLAC_Reader is new Container_Reader with record
      Source       : Sources.Source_Access;
      Bounds       : Limits.Limits;
      Stream       : Internal.FLAC.Stream_Info;
      Raw_Frames   : Boolean := False;        --  no fLaC signature and no metadata
      Audio_Start  : Byte_Count := 0;
      Size         : Byte_Count := 0;
      Size_Known   : Boolean := False;
      Base_Number  : Interfaces.Unsigned_64 := 0;  --  the coded position of the first frame
      Cache        : Byte_Array_Access;
      Cache_Start  : Byte_Count := 0;
      Cache_Length : Natural := 0;
      Work         : Internal.FLAC.Work_Area;
      Scratch      : Samples_Access;
      Block        : Natural := 0;            --  samples of the decoded block in Work
      Taken        : Natural := 0;            --  of them already delivered
      Next_Offset  : Byte_Count := 0;         --  where the next frame header is expected
      Decoded      : Frame_Count := 0;        --  samples decoded before the block in Work
      Last_Small   : Boolean := False;        --  the previous frame had fewer than 16 samples
      Failed       : Status_Code := Ok;       --  a status that ends the stream
      Finished     : Boolean := False;        --  the end checks were reported
      MD5_Active   : Boolean := False;        --  decoding linearly from the first frame, without loss
      MD5          : GNAT.MD5.Context := GNAT.MD5.Initial_Context;
      MD5_Bytes    : Byte_Array_Access;
      Table        : Seek_Points_Access;
   end record;

   overriding procedure Finalize (Item : in out FLAC_Reader);

end Audiolib.Internal.Containers.FLAC;
