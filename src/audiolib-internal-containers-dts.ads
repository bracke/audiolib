with Audiolib.Internal.Codecs.DTS;
with Audiolib.Internal.DTS;
with Audiolib.Internal.DTS_Frames;

--  DTS frames without a container (.dts files), and DTS-HD files (.dtshd), whose chunk STRMDATA holds them.
--
--  A frame is a core with the extension substreams behind it, or substreams alone. It states no position, so Open
--  walks over every frame header once. That gives the exact length and an index of bounded size; seeking starts at an
--  indexed frame and decodes the frames before the target that its filters and predictors remember.
package Audiolib.Internal.Containers.DTS is

   use type Byte_Offset;

   --  A reader of DTS frames.
   type DTS_Reader is new Container_Reader with private;

   overriding procedure Open
     (Item   : in out DTS_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Read
     (Item       : in out DTS_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code);

   overriding procedure Seek
     (Item   : in out DTS_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding function Position (Item : DTS_Reader) return Frame_Count;

private

   Cache_Bytes : constant := 65_536;

   type Bytes_Access is access Byte_Array;

   --  A frame: Length includes its extension substreams.
   type Unit_Info is record
      Offset : Byte_Count := 0;
      Length : Byte_Count := 0;
      Frames : Natural := 0;
   end record;

   --  The index: every Step-th frame. When it is full, every other entry goes and Step doubles.
   type Index_Entry is record
      Offset : Byte_Count := 0;
      Frame  : Frame_Count := 0;
   end record;
   type Index_Table is array (0 .. 4_095) of Index_Entry;

   type DTS_Reader is new Container_Reader with record
      Source      : Sources.Source_Access;
      Start       : Byte_Count := 0;
      Finish      : Byte_Count := Byte_Count'Last;   --  the first byte that is not part of the stream
      Stream      : Internal.Codecs.DTS.Stream_Info;
      First       : Internal.DTS.Frame_Header;
      Has_Core    : Boolean := True;               --  whether the stream's frames have one; First describes it
      Frames      : Internal.DTS_Frames.Decoder;
      Longest     : Natural := 0;                  --  the most bytes that a frame may have
      Bytes       : Bytes_Access;                  --  the frame that is decoded
      Index       : Index_Table;
      Entries     : Natural := 0;
      Step        : Positive := 1;
      Total       : Frame_Count := 0;              --  the frames given out
      Skip        : Frame_Count := 0;              --  the frames of the encoder's delay before these
      Length      : Frame_Count := 0;              --  the frames of the sound that was encoded, or 0
      Length_Rate : Natural := 0;                  --  the sampling rate of both
      Failed      : Status_Code := Ok;
      --  Bytes Cache_Start .. Cache_Start + Cached - 1 of the source.
      Cache       : Byte_Array (0 .. Cache_Bytes - 1);
      Cache_Start : Byte_Count := 0;
      Cached      : Natural := 0;
      Next_Offset : Byte_Count := 0;   --  where the next frame is looked for
      --  The decoded frame: samples Taken .. Held - 1 are still to be delivered.
      Held        : Natural := 0;
      Taken       : Natural := 0;
      Silent      : Boolean := False;
      Delivered   : Frame_Count := 0;
   end record;

   overriding procedure Finalize (Item : in out DTS_Reader);

end Audiolib.Internal.Containers.DTS;
