with Ada.Containers.Vectors;
with Audiolib.Internal.Codecs;
with Audiolib.Internal.Reads;
with Audiolib.PCM_Layouts;

--  Core Audio files (.caf) with linear PCM, IMA ADPCM or ALAC, as Apple's published ALAC sources define them.
package Audiolib.Internal.Containers.CAF is

   --  A Core Audio file reader.
   type CAF_Reader is new Container_Reader with private;

   overriding procedure Open
     (Item   : in out CAF_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Read
     (Item       : in out CAF_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code);

   overriding procedure Seek
     (Item   : in out CAF_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding function Position (Item : CAF_Reader) return Frame_Count;

private

   --  Where each packet ends, counted from the first byte of audio data.
   package End_Vectors is new Ada.Containers.Vectors (Natural, Byte_Count);

   type CAF_Reader is new Container_Reader with record
      Source       : Sources.Source_Access;
      Data_Start   : Byte_Count := 0;
      --  The frames the file asks to leave out at the start, the frames presented and the next of them.
      Skipped      : Frame_Count := 0;
      Total        : Frame_Count := 0;
      Next         : Frame_Count := 0;
      --  Linear PCM.
      Layout       : Audiolib.PCM_Layouts.Layout;
      Channels     : Channel_Count := 0;
      Frame_Bytes  : Positive := 1;
      Max_Block    : Positive := 1;
      --  ALAC and ADPCM: Core is null for PCM. Block holds the decoded packet Held, or none when Held is negative.
      --  Ends is of ALAC; the packets of ADPCM all have Packet_Bytes bytes, which is 0 for ALAC.
      Core         : Codecs.Decoder_Access;
      Ends         : End_Vectors.Vector;
      Packet_Frames : Positive := 1;
      Packet_Bytes : Natural := 0;
      Bits         : Natural := 0;
      Block        : Buffers.Buffer;
      Held         : Integer := -1;
      Bytes        : Reads.Byte_Block;  --  room for the bytes of a packet or of samples
   end record;

   overriding procedure Finalize (Item : in out CAF_Reader);

   --  For the readers of files whose sound is stored the same way.

   --  Forget an earlier file.
   procedure Restart (Item : in out CAF_Reader'Class; Source : not null Sources.Source_Access);

   --  Set up Size bytes of samples from Data_Start on. Info has the channels and the rate.
   procedure Set_Up_Samples
     (Item   : in out CAF_Reader'Class;
      Layout : Audiolib.PCM_Layouts.Layout;
      Size   : Byte_Count;
      Bounds : Limits.Limits;
      Info   : in out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
     with Pre => Audiolib.PCM_Layouts.Valid (Layout) and then Info.Channels > 0;

   --  Set up Size bytes of ima4 packets from Data_Start on.
   procedure Set_Up_ADPCM
     (Item   : in out CAF_Reader'Class;
      Size   : Byte_Count;
      Bounds : Limits.Limits;
      Info   : in out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
     with Pre => Info.Channels > 0;

   --  The last step of opening: take over and state the channels and the length.
   procedure Finish_Opening (Item : in out CAF_Reader'Class; Info : in out Descriptions.Description);

end Audiolib.Internal.Containers.CAF;
