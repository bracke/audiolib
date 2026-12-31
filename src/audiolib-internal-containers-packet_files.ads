with Ada.Containers.Vectors;
with Audiolib.Internal.Codecs;
with Audiolib.Internal.Reads;

--  What the readers of files made of packets have in common: a table of the packets, reading and seeking through it.
package Audiolib.Internal.Containers.Packet_Files is

   --  A packet of the file.
   type Packet_Place is record
      First  : Frame_Count := 0;  --  the first sample frame it gives
      Offset : Byte_Count := 0;
      Bytes  : Natural := 0;
   end record;

   package Place_Vectors is new Ada.Containers.Vectors (Natural, Packet_Place);

   --  A reader whose Open fills the table, configures Core and calls Finish.
   type Packet_Reader is abstract new Container_Reader with record
      Source   : Sources.Source_Access;
      Core     : Codecs.Decoder_Access;
      Places   : Place_Vectors.Vector;
      Total    : Frame_Count := 0;
      Next     : Frame_Count := 0;
      --  The packets the decoder needs before the one wanted after a jump; 0 when each stands alone.
      History  : Natural := 0;
      Bad_Code : Diagnostics.Diagnostic_Code := Diagnostics.Generic_Malformed;
      --  Block holds the decoded packet Held, or none when Held is negative; Followed is the last packet decoded.
      Block    : Buffers.Buffer;
      Held     : Integer := -1;
      Followed : Integer := -1;
      Failure  : Status_Code := Ok;  --  of packet Held
      Bytes    : Reads.Byte_Block;   --  room for a packet's bytes
   end record;

   overriding procedure Read
     (Item       : in out Packet_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code);

   overriding procedure Seek
     (Item   : in out Packet_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding function Position (Item : Packet_Reader) return Frame_Count is (Item.Next);

   overriding procedure Finalize (Item : in out Packet_Reader);

   --  Forget an earlier file.
   procedure Restart (Item : in out Packet_Reader; Source : not null Sources.Source_Access);

   --  Check that the source has a known size within Bounds.
   procedure Check_Source
     (Source : Sources.Source'Class;
      Bounds : Limits.Limits;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

end Audiolib.Internal.Containers.Packet_Files;
