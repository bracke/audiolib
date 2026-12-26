with Interfaces;
with Audiolib.Internal.Opus.CELT;
with Audiolib.Internal.Opus.CELT_Mode;
with Audiolib.Internal.Opus.Packets;
with Audiolib.Internal.Opus.SILK;

--  The decoder of one elementary Opus stream at 48 kHz (RFC 6716 §4 as updated by RFC 8251; reference:
--  opus_decode_frame, opus_decode_native and the decoder controls of src/opus_decoder.c, float build).
--  Samples are interleaved and scaled to -1.0 .. 1.0.
package Audiolib.Internal.Opus.Elementary is

   use Interfaces;

   subtype Channel_Count is Positive range 1 .. 2;

   subtype Float_Array is CELT_Mode.Float_Array;

   --  The most samples per channel a packet decodes to (120 ms).
   Max_Packet_Samples : constant := 5_760;

   --  Why a packet was not decoded.
   type Decode_Status is (OK, Invalid_Packet, Buffer_Too_Small);

   type Decoder is private;

   --  opus_decoder_init at 48 kHz.
   procedure Initialize (D : out Decoder; Channels : Channel_Count);

   --  OPUS_RESET_STATE.
   procedure Reset (D : in out Decoder);

   --  OPUS_SET_PHASE_INVERSION_DISABLED (RFC 8251 §10).
   procedure Set_Phase_Inversion_Disabled (D : in out Decoder; Disabled : Boolean);

   --  Decode the packet (opus_decode_native without FEC). Samples receives the samples per channel; Consumed
   --  the bytes of the packet, which differs from Packet'Length only for self-delimited framing; Problem why
   --  the packet was malformed.
   procedure Decode
     (D              : in out Decoder;
      Packet         : Byte_Array;
      Self_Delimited : Boolean;
      PCM            : out Float_Array;
      Samples        : out Natural;
      Consumed       : out Natural;
      Status         : out Decode_Status;
      Problem        : out Packets.Violation)
     with Pre => Packet'Length > 0 and then PCM'Length >= Max_Packet_Samples * Channels (D);

   --  Conceal a lost packet of at most Frame_Size samples per channel (opus_decode_native with no data); no
   --  more than the duration of the last frame decoded is concealed, and Samples receives the count.
   procedure Conceal (D : in out Decoder; PCM : out Float_Array; Frame_Size : Positive; Samples : out Natural)
     with Pre => Frame_Size mod 120 = 0 and then Frame_Size <= Max_Packet_Samples
                 and then PCM'Length >= Frame_Size * Channels (D);

   function Channels (D : Decoder) return Channel_Count;

   --  The final range of the last packet decoded (OPUS_GET_FINAL_RANGE).
   function Final_Range (D : Decoder) return Unsigned_32;

   --  The pitch lag of the last frame at 48 kHz, 0 when it was not voiced (OPUS_GET_PITCH).
   function Pitch (D : Decoder) return Natural;

private

   type Mode_State is (None, SILK_Only, Hybrid, CELT_Only);

   type Decoder is record
      Channels          : Channel_Count := 1;
      SILK_Decoder      : SILK.Decoder;
      CELT_Decoder      : CELT.Decoder;
      Internal_Channels : Channel_Count := 1;
      Internal_Rate     : Positive := 16_000;
      Stream_Channels   : Channel_Count := 1;
      Bandwidth         : Packets.Bandwidth_Kind := Packets.Narrowband;
      Mode              : Mode_State := None;
      Prev_Mode         : Mode_State := None;
      Frame_Size        : Positive := 120;
      Prev_Redundancy   : Boolean := False;
      Range_Final       : Unsigned_32 := 0;
   end record;

   function Channels (D : Decoder) return Channel_Count is (D.Channels);
   function Final_Range (D : Decoder) return Unsigned_32 is (D.Range_Final);

end Audiolib.Internal.Opus.Elementary;
