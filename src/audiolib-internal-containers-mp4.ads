with Ada.Containers.Vectors;
with Audiolib.Internal.AAC;
with Audiolib.Internal.Codecs;

--  AAC in ISO BMFF and QuickTime files (.m4a, .mp4, .mov; ISO/IEC 14496-12, -14 and -3 section 1.6): the first sound
--  track of the movie, an mp4a sample entry whose esds descriptor holds an AudioSpecificConfig. And AMR in 3GP files
--  (.3gp; 3GPP TS 26.244): samr and sawb sample entries.
--
--  Open reads the movie box whole (at most Max_Metadata_Bytes) and the track's sample table into a list of packets,
--  each its place and size. The track's edit list, as encoders write it, leaves out the encoder's priming frames
--  at the start and the padding at the end: its first edit with media is applied. Seeking decodes the blocks a block
--  needs before it (one for AAC-LC), so a seek gives the samples that reading from the start gives. Fragmented files
--  (movie fragments) are not read.
package Audiolib.Internal.Containers.MP4 is

   --  An MP4 reader.
   type MP4_Reader is new Container_Reader with private;

   overriding procedure Open
     (Item   : in out MP4_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Read
     (Item       : in out MP4_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code);

   overriding procedure Seek
     (Item   : in out MP4_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding function Position (Item : MP4_Reader) return Frame_Count;

private

   --  Where a packet lies in the source.
   type Packet_Place is record
      Offset : Byte_Count := 0;
      Size   : Natural := 0;
   end record;

   package Place_Vectors is new Ada.Containers.Vectors (Natural, Packet_Place);

   type Bytes_Access is access Byte_Array;

   type MP4_Reader is new Container_Reader with record
      Source   : Sources.Source_Access;
      Core     : Internal.AAC.Decoder;
      Channels : Natural := 0;
      Block    : Positive := Internal.AAC.Frame_Length;   --  frames of each packet
      History  : Positive := 1;                          --  blocks decoded before the target of a seek
      Alignment : Positive := 1;                         --  which starts at a multiple of this
      Unified  : Boolean := False;                       --  not every packet can be started at
      Packets  : Place_Vectors.Vector;
      --  AMR is decoded by Speech into Voice; every other track by Core.
      Speech   : Codecs.Decoder_Access;
      Voice    : Buffers.Buffer;
      Bytes    : Bytes_Access;                           --  room for the largest packet
      --  The frames the edit list leaves out at the start, the frames presented and the next of them.
      Latency  : Natural := 0;                           --  frames that the decoded sound lags behind its blocks
      Skipped  : Frame_Count := 0;
      Total    : Frame_Count := 0;
      Next     : Frame_Count := 0;
      --  The packet decoded last, or none when Held is negative; Silent when it was damaged.
      Held     : Integer := -1;
      Silent   : Boolean := False;
      Told     : Boolean := False;                       --  Aac_Band_Replication was reported
      Failed   : Status_Code := Ok;
   end record;

   overriding procedure Finalize (Item : in out MP4_Reader);

end Audiolib.Internal.Containers.MP4;
