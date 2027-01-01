with Audiolib.Internal.MLP;

--  The packet decoder of MLP and Dolby TrueHD. A packet holds one or more access units, as the blocks of Matroska and
--  the samples of ISO BMFF do. What the stream gives comes from the first unit when that is given as the setup, or else
--  from the container's rate and channel count; a dmlp box is not needed and not read.
package Audiolib.Internal.Codecs.MLP is

   subtype Stream_Info is Internal.MLP.Stream_Info;

   --  Read the setup Data of a stream. Sample_Rate, Channels and Bits are the container's, or 0; Compare asks for a
   --  warning when they differ from the stream's.
   procedure Parse_Setup
     (Data        : Byte_Array;
      TrueHD      : Boolean;
      Sample_Rate : Natural;
      Channels    : Natural;
      Bits        : Natural;
      Compare     : Boolean;
      Info        : out Stream_Info;
      Diags       : in out Diagnostics.Diagnostic_List;
      Status      : out Status_Code);

   type MLP_Decoder is new Packet_Decoder with private;

   overriding procedure Configure
     (Item   : in out MLP_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Decode
     (Item   : in out MLP_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Reset (Item : in out MLP_Decoder);

   --  Check a stream against Bounds and describe its output.
   procedure Describe
     (Stream : Stream_Info;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   --  Report why the setup or the first unit cannot be used.
   procedure Report_Configuration
     (Problem : Internal.MLP.Failure; Diags : in out Diagnostics.Diagnostic_List; Status : out Status_Code)
     with Pre => Internal.MLP."/=" (Problem, Internal.MLP.Nothing);

   --  Report why a unit has no output, as a warning.
   procedure Report_Unit
     (Problem : Internal.MLP.Failure;
      Text    : String;
      Diags   : in out Diagnostics.Diagnostic_List;
      Status  : out Status_Code;
      Offset  : Long_Long_Integer := -1)
     with Pre => Internal.MLP."/=" (Problem, Internal.MLP.Nothing);

   --  Report that the encoder's checksum over the sound is not that of the decoded sound.
   procedure Report_Check (Diags : in out Diagnostics.Diagnostic_List; Offset : Long_Long_Integer := -1);

   --  Whether two streams give the same rate, bits, channels and length of units.
   function Same_Output (Left, Right : Stream_Info) return Boolean;

private

   type MLP_Decoder is new Packet_Decoder with record
      Units      : Internal.MLP.Decoder;
      Stream     : Stream_Info;
      Guessed    : Boolean := False;       --  whether the positions are only the usual ones of the channel count
      Assumed    : Boolean := False;       --  whether 24 bits are described without having seen the stream
      Ready      : Boolean := False;
      Max_Packet : Natural := 0;
      Max_Frames : Natural := 0;
   end record;

end Audiolib.Internal.Codecs.MLP;
