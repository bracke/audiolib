with Audiolib.Internal.ADPCM;

--  Packets of one or more ADPCM blocks. The setup is the WAVEFORMATEX, or nothing for the ima4 of QuickTime.
package Audiolib.Internal.Codecs.ADPCM is

   --  An ADPCM packet decoder.
   type ADPCM_Decoder is new Packet_Decoder with private;

   --  Report what is wrong with a WAVEFORMATEX.
   procedure Report
     (Fault  : Internal.ADPCM.Problem;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code;
      Offset : Long_Long_Integer := -1);

   --  Check a block format against the limits.
   procedure Check_Limits
     (Format : Internal.ADPCM.Block_Format;
      Bounds : Limits.Limits;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Configure
     (Item   : in out ADPCM_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   --  A block whose header is damaged gives silence; a packet that ends inside a block, what is there of it.
   overriding procedure Decode
     (Item   : in out ADPCM_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Reset (Item : in out ADPCM_Decoder);

private

   type ADPCM_Decoder is new Packet_Decoder with record
      Format     : Internal.ADPCM.Block_Format;
      Past       : Internal.ADPCM.State;
      Max_Frames : Positive := 1;
      Max_Bytes  : Positive := 1;
   end record;

end Audiolib.Internal.Codecs.ADPCM;
