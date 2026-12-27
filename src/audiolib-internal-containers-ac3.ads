with Audiolib.Internal.AC3;
with Audiolib.Internal.Codecs.AC3;

--  AC-3 and Enhanced AC-3 frames without a container (.ac3 and .eac3 files).
--
--  A frame states no position, so Open walks over every frame header once. That gives the exact length and an
--  index of bounded size; seeking starts at an indexed access unit and decodes one unit before the target, which is
--  all the history a unit needs. The noise of a unit depends on the unit alone, so a seek gives the samples that
--  reading from the start gives.
package Audiolib.Internal.Containers.AC3 is

   use type Byte_Offset;

   --  A reader of AC-3 and Enhanced AC-3 frames.
   type AC3_Reader is new Container_Reader with private;

   overriding procedure Open
     (Item   : in out AC3_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Read
     (Item       : in out AC3_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code);

   overriding procedure Seek
     (Item   : in out AC3_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding function Position (Item : AC3_Reader) return Frame_Count;

private

   Cache_Bytes : constant := 32_768;

   --  The bytes of a unit that count: independent substream 0 and its dependent substreams.
   Unit_Bytes : constant := Internal.AC3.Max_Frame * (Internal.AC3.Max_Dependents + 1);

   --  An access unit: Bytes of its Length bytes belong to the programme that is decoded.
   type Unit_Info is record
      Offset : Byte_Count := 0;
      Bytes  : Natural := 0;
      Length : Byte_Count := 0;
      Frames : Natural := 0;
   end record;

   --  The index: every Step-th unit. When it is full, every other entry goes and Step doubles.
   type Index_Entry is record
      Offset : Byte_Count := 0;
      Frame  : Frame_Count := 0;
   end record;
   type Index_Table is array (0 .. 4_095) of Index_Entry;

   type AC3_Reader is new Container_Reader with record
      Source      : Sources.Source_Access;
      Start       : Byte_Count := 0;
      Stream      : Internal.Codecs.AC3.Stream_Info;
      First       : Internal.AC3.Frame_Header;
      Core        : Internal.AC3.Decoder;
      Index       : Index_Table;
      Entries     : Natural := 0;
      Step        : Positive := 1;
      Total       : Frame_Count := 0;
      Failed      : Status_Code := Ok;
      --  Bytes Cache_Start .. Cache_Start + Cached - 1 of the source.
      Cache       : Byte_Array (0 .. Cache_Bytes - 1);
      Cache_Start : Byte_Count := 0;
      Cached      : Natural := 0;
      Next_Offset : Byte_Count := 0;   --  where the next unit is looked for
      --  The decoded unit: frames Taken .. Held - 1 are still to be delivered.
      Held        : Natural := 0;
      Taken       : Natural := 0;
      Silent      : Boolean := False;
      Routes      : Internal.Codecs.AC3.Routing := [others => 0];
      Delivered   : Frame_Count := 0;
   end record;

end Audiolib.Internal.Containers.AC3;
