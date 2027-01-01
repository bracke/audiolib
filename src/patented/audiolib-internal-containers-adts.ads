with Audiolib.Internal.AAC;

--  AAC in ADTS frames (.aac files; ISO/IEC 14496-3 annex 1.A).
--
--  A frame states no position, so Open walks over every frame header once. That gives the exact length and an
--  index of bounded size; seeking starts at an indexed frame and decodes one block before the target, which is all
--  the history a block needs. The random numbers of noise substitution depend on each block alone, so a seek gives
--  the samples that reading from the start gives.
package Audiolib.Internal.Containers.ADTS is

   use type Byte_Offset;

   --  An ADTS reader.
   type ADTS_Reader is new Container_Reader with private;

   overriding procedure Open
     (Item   : in out ADTS_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Read
     (Item       : in out ADTS_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code);

   overriding procedure Seek
     (Item   : in out ADTS_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding function Position (Item : ADTS_Reader) return Frame_Count;

private

   subtype Block_Number is Frame_Count;

   Cache_Bytes : constant := 32_768;

   --  The index: every Step-th ADTS frame. When it is full, every other entry goes and Step doubles.
   type Index_Entry is record
      Offset : Byte_Count := 0;
      Block  : Block_Number := 0;    --  the first raw data block of the frame
   end record;
   type Index_Table is array (0 .. 4_095) of Index_Entry;

   type ADTS_Reader is new Container_Reader with record
      Source       : Sources.Source_Access;
      Bounds       : Limits.Limits;
      First        : Internal.AAC.ADTS_Header;   --  every frame repeats its fixed fields
      Start        : Byte_Count := 0;
      Core         : Internal.AAC.Decoder;
      Channels     : Natural := 0;
      Block        : Positive := 1;              --  sample frames a raw data block gives
      History      : Positive := 1;             --  blocks decoded before the target of a seek
      Alignment    : Positive := 1;             --  which starts at a multiple of this
      Index        : Index_Table;
      Entries      : Natural := 0;
      Step         : Positive := 1;
      Total        : Block_Number := 0;
      Told         : Boolean := False;           --  Aac_Band_Replication was reported
      Failed       : Status_Code := Ok;
      --  Bytes Cache_Start .. Cache_Start + Cached - 1 of the source.
      Cache        : Byte_Array (0 .. Cache_Bytes - 1);
      Cache_Start  : Byte_Count := 0;
      Cached       : Natural := 0;
      --  The ADTS frame being decoded.
      Next_Offset  : Byte_Count := 0;            --  where the next one is looked for
      Frame_Offset : Byte_Count := 0;
      Frame        : Internal.AAC.ADTS_Header;
      Data         : Byte_Array (0 .. Internal.AAC.Max_ADTS_Frame - 1);
      Data_Next    : Byte_Offset := 0;           --  the next raw data block within Data
      Blocks_Left  : Natural := 0;
      Lost         : Boolean := False;           --  a damaged block hides where the rest of the frame starts
      Next_Block   : Block_Number := 0;          --  the block Decode_Next decodes
      --  The decoded block: frames from Taken on are still to be delivered when Holding.
      Holding      : Boolean := False;
      Silent       : Boolean := False;
      Taken        : Natural := 0;
      Delivered    : Frame_Count := 0;
   end record;

end Audiolib.Internal.Containers.ADTS;
