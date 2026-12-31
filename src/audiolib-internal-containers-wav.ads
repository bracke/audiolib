with Interfaces;
with Audiolib.Internal.ADPCM;
with Audiolib.Internal.Reads;
with Audiolib.PCM_Layouts;

--  RIFF WAVE files.
package Audiolib.Internal.Containers.WAV is

   use type Byte_Offset;

   --  A WAVE reader.
   type WAV_Reader is new Container_Reader with private;

   overriding procedure Open
     (Item   : in out WAV_Reader;
      Source : not null Sources.Source_Access;
      Start  : Byte_Count;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Read
     (Item       : in out WAV_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code);

   overriding procedure Seek
     (Item   : in out WAV_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding function Position (Item : WAV_Reader) return Frame_Count;

   --  The result of parsing a WAVEFORMATEX structure (a "fmt " chunk or a codec private).
   type Format_Info is record
      Codec       : Codec_Id := Unknown_Codec;
      Format_Tag  : Natural := 0;
      Channels    : Channel_Count := 0;
      Sample_Rate : Natural := 0;
      Block_Align : Natural := 0;
      Layout      : Audiolib.PCM_Layouts.Layout;
      Mask_Known  : Boolean := False;
      Mask        : Interfaces.Unsigned_32 := 0;
      --  The data is a stream of MPEG audio, AC-3 or AAC frames, cut without regard to them; Layout is not set. Bytes
      --  Setup_First .. Setup_Last of the format are the AudioSpecificConfig of AAC.
      Framed      : Boolean := False;
      Setup_First : Byte_Offset := 0;
      Setup_Last  : Byte_Offset := -1;
      --  Of ADPCM, how the data is cut into blocks; Layout is not set.
      Blocks      : Internal.ADPCM.Block_Format;
   end record;

   --  Parse a WAVEFORMATEX (PCM, IEEE float, ADPCM, MPEG audio, AC-3, AAC, or extensible) and check it against Bounds.
   --  Status is Ok, Unsupported_Codec (another format tag or subformat), Malformed or Over_Limit.
   procedure Parse_Format
     (Data   : Byte_Array;
      Bounds : Limits.Limits;
      Result : out Format_Info;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code;
      Offset : Long_Long_Integer := -1);

private

   --  The bytes Start .. Start + Length - 1 of another source.
   type Part_Source is limited new Sources.Source with record
      Whole  : Sources.Source_Access;
      Start  : Byte_Count := 0;
      Length : Byte_Count := 0;
   end record;

   overriding function Size_Known (Item : Part_Source) return Boolean is (True);

   overriding function Size (Item : Part_Source) return Byte_Count is (Item.Length);

   overriding procedure Read_At
     (Item   : in out Part_Source;
      Offset : Byte_Count;
      Into   : out Byte_Array;
      Last   : out Byte_Offset;
      Status : out Status_Code);

   type WAV_Reader is new Container_Reader with record
      Source      : Sources.Source_Access;
      Format      : Format_Info;
      Data_Start  : Byte_Count := 0;
      Total       : Frame_Count := 0;
      Next        : Frame_Count := 0;
      Frame_Bytes : Positive := 1;
      Max_Block   : Positive := 1;
      --  A stream of frames is read by the reader of such streams, from the data chunk alone.
      Data_Part   : aliased Part_Source;
      Framed      : Reader_Access;
      --  ADPCM: Block holds the decoded block Held, or none when Held is negative.
      Data_Size   : Byte_Count := 0;
      Past        : Internal.ADPCM.State;
      Block       : Buffers.Buffer;
      Held        : Frame_Count'Base := -1;
      Bytes       : Reads.Byte_Block;  --  room for the bytes of the samples read
   end record;

   overriding procedure Finalize (Item : in out WAV_Reader);

end Audiolib.Internal.Containers.WAV;
