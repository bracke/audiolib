with Interfaces;
with Audiolib.PCM_Layouts;

--  RIFF WAVE files.
package Audiolib.Internal.Containers.WAV is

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
   end record;

   --  Parse a WAVEFORMATEX (PCM, IEEE float or extensible) and check it against Bounds. Status is Ok,
   --  Unsupported_Codec (another format tag or subformat), Malformed or Over_Limit.
   procedure Parse_Format
     (Data   : Byte_Array;
      Bounds : Limits.Limits;
      Result : out Format_Info;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code;
      Offset : Long_Long_Integer := -1);

private

   type WAV_Reader is new Container_Reader with record
      Source      : Sources.Source_Access;
      Format      : Format_Info;
      Data_Start  : Byte_Count := 0;
      Total       : Frame_Count := 0;
      Next        : Frame_Count := 0;
      Frame_Bytes : Positive := 1;
      Max_Block   : Positive := 1;
   end record;

end Audiolib.Internal.Containers.WAV;
