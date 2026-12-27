with Audiolib.Internal.MPEG_Audio;

--  Raw MPEG audio streams (.mp3, .mp2 and .mp1 files; ISO/IEC 11172-3 and 13818-3).
--
--  A frame states no position, so Open walks over every frame header once. That gives the exact length and an index of
--  bounded size. A seek starts decoding as many frames before the target as its data and history can come from, so it
--  gives exactly the samples that reading from the start gives.
--
--  Encoders put a frame without sound at the start that holds a "Xing" or "Info" header; it is not decoded. With the
--  extension that LAME introduced it tells how many samples the encoder added at both ends, which are left out.
package Audiolib.Internal.Containers.MPEG_Audio is

   use type Byte_Offset;

   --  An MPEG audio stream reader.
   type MPEG_Reader is new Container_Reader with private;

   overriding procedure Open
     (Item   : in out MPEG_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Read
     (Item       : in out MPEG_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code);

   overriding procedure Seek
     (Item   : in out MPEG_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding function Position (Item : MPEG_Reader) return Frame_Count;

private

   package M renames Audiolib.Internal.MPEG_Audio;

   Cache_Bytes : constant := 32_768;

   --  A frame: its Bytes with header and padding.
   type Unit_Info is record
      Offset : Byte_Count := 0;
      Header : M.Frame_Header;
      Bytes  : Natural := 0;
   end record;

   --  The index: the offset of every Step-th frame. When it is full, every other entry goes and Step doubles.
   type Index_Table is array (0 .. 4_095) of Byte_Count;

   type MPEG_Reader is new Container_Reader with record
      Source       : Sources.Source_Access;
      First        : M.Frame_Header;
      Free_Bytes   : Natural := 0;          --  of a free-format frame without its padding
      Core         : M.Decoder;
      Channels     : Positive := 1;
      Index        : Index_Table := [others => 0];
      Entries      : Natural := 0;
      Step         : Frame_Count := 1;
      Units        : Frame_Count := 0;      --  frames of the stream
      Least_Data   : Natural := M.Max_Frame;   --  the fewest bytes of main data in a frame
      Skipped      : Frame_Count := 0;      --  samples left out at the start
      Total        : Frame_Count := 0;      --  samples delivered in all
      --  Bytes Cache_Start .. Cache_Start + Cached - 1 of the source.
      Cache        : Byte_Array (0 .. Cache_Bytes - 1);
      Cache_Start  : Byte_Count := 0;
      Cached       : Natural := 0;
      Next_Offset  : Byte_Count := 0;       --  where the next frame is looked for
      --  The decoded frame: samples Taken .. Held - 1 are still to be delivered.
      Current      : M.Frame_Header;
      Held         : Natural := 0;
      Taken        : Natural := 0;
      Silent       : Boolean := False;
      Delivered    : Frame_Count := 0;
   end record;

end Audiolib.Internal.Containers.MPEG_Audio;
