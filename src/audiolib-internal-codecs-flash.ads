with Audiolib.Internal.Flash_Sound;

--  Packets of the sound formats that only Flash has: its ADPCM, and Nellymoser Asao.
package Audiolib.Internal.Codecs.Flash is

   --  Nellymoser when the configuration names it, otherwise ADPCM.
   type Flash_Decoder is new Packet_Decoder with private;

   overriding procedure Configure
     (Item   : in out Flash_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Decode
     (Item   : in out Flash_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Reset (Item : in out Flash_Decoder);

private

   type Flash_Decoder is new Packet_Decoder with record
      Nellymoser : Boolean := False;
      Channels   : Channel_Index := 1;
      Past       : Flash_Sound.Nellymoser_State;
      Max_Frames : Positive := 1;
      Max_Bytes  : Positive := 1;
   end record;

end Audiolib.Internal.Codecs.Flash;
