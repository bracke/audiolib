with Audiolib.Internal.MLP;

--  Access units of MLP and Dolby TrueHD without a container (.mlp and .thd files).
--
--  Decoding can start at a unit with a major sync, of which there is one every few milliseconds. Units state no
--  position, so Open walks over all headers once. That gives the exact length and an index of bounded size; seeking
--  decodes from the last major sync before the target.
package Audiolib.Internal.Containers.MLP is

   use type Byte_Offset;

   --  A reader of MLP and TrueHD units.
   type MLP_Reader is new Container_Reader with private;

   overriding procedure Open
     (Item   : in out MLP_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Read
     (Item       : in out MLP_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code);

   overriding procedure Seek
     (Item   : in out MLP_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding function Position (Item : MLP_Reader) return Frame_Count;

private

   Cache_Bytes : constant := 65_536;

   --  A unit. Last says that it may end a stream and then has fewer samples than others.
   type Unit_Info is record
      Offset : Byte_Count := 0;
      Length : Natural := 0;
      Major  : Boolean := False;
      Last   : Boolean := False;
   end record;

   --  The index: every Step-th unit with a major sync. When it is full, every other entry goes and Step doubles.
   type Index_Entry is record
      Offset : Byte_Count := 0;
      Frame  : Frame_Count := 0;
   end record;
   type Index_Table is array (0 .. 4_095) of Index_Entry;

   type MLP_Reader is new Container_Reader with record
      Source      : Sources.Source_Access;
      Start       : Byte_Count := 0;
      Stream      : Internal.MLP.Stream_Info;
      Units       : Internal.MLP.Decoder;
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
      --  The decoded unit: samples Taken .. Held - 1 are still to be delivered, those from Filled on as silence.
      Held        : Natural := 0;
      Filled      : Natural := 0;
      Taken       : Natural := 0;
      Delivered   : Frame_Count := 0;
   end record;

end Audiolib.Internal.Containers.MLP;
