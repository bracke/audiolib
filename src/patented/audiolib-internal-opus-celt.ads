with Interfaces;
with Audiolib.Internal.Opus.CELT_Bands;
with Audiolib.Internal.Opus.CELT_Mode;
with Audiolib.Internal.Opus.Ranges;

--  The CELT decoder of Opus at 48 kHz (RFC 6716 §4.3 as updated by RFC 8251; reference: celt_decode_with_ec,
--  celt_decode_lost and the decoder controls of celt/celt.c). Output samples are interleaved and scaled to
--  -1.0 .. 1.0.
package Audiolib.Internal.Opus.CELT is

   use Interfaces;
   use CELT_Mode;

   subtype Channel_Count is Positive range 1 .. 2;

   --  The decoder state.
   type Decoder is private;

   procedure Initialize (D : out Decoder; Channels : Channel_Count);

   --  OPUS_RESET_STATE.
   procedure Reset (D : in out Decoder);

   --  CELT_SET_START_BAND, CELT_SET_END_BAND and CELT_SET_CHANNELS.
   procedure Set_Start_Band (D : in out Decoder; Band : Natural);
   procedure Set_End_Band (D : in out Decoder; Band : Positive);
   procedure Set_Stream_Channels (D : in out Decoder; Channels : Channel_Count);

   --  Whether the 180-degree phase inversion of intensity stereo is skipped (RFC 8251 §10).
   procedure Set_Phase_Inversion_Disabled (D : in out Decoder; Disabled : Boolean);

   --  Decode a frame of Length bytes from Dec into PCM (Frame_Size samples per channel); Valid is False when
   --  the frame reads past its end.
   procedure Decode
     (D          : in out Decoder;
      Dec        : in out Ranges.Decoder;
      Length     : Natural;
      PCM        : out Float_Array;
      Frame_Size : Positive;
      Valid      : out Boolean)
     with Pre => Frame_Size in 120 | 240 | 480 | 960 and then PCM'Length >= Frame_Size * Channels (D);

   --  Decode a frame with a range decoder of its own, concealing when Data holds at most one byte.
   procedure Decode
     (D          : in out Decoder;
      Data       : Byte_Array;
      PCM        : out Float_Array;
      Frame_Size : Positive;
      Valid      : out Boolean)
     with Pre => Frame_Size in 120 | 240 | 480 | 960 and then PCM'Length >= Frame_Size * Channels (D)
                 and then Data'Length <= Max_Frame_Bytes;

   --  Conceal a lost frame (celt_decode_lost).
   procedure Conceal (D : in out Decoder; PCM : out Float_Array; Frame_Size : Positive)
     with Pre => Frame_Size in 120 | 240 | 480 | 960 and then PCM'Length >= Frame_Size * Channels (D);

   function Channels (D : Decoder) return Channel_Count;

   --  The final range of the last frame decoded (OPUS_GET_FINAL_RANGE).
   function Final_Range (D : Decoder) return Unsigned_32;

private

   Buffer_Size : constant := 2_048;
   Max_Period  : constant := 1_024;
   LPC_Order   : constant := 24;
   Channel_Mem : constant := Buffer_Size + Overlap;

   subtype Decode_Memory is Float_Array (0 .. 2 * Channel_Mem - 1);

   type Decoder is record
      CC                 : Channel_Count := 1;
      Stream_Channels    : Channel_Count := 1;
      Start              : Natural := 0;
      Stop               : Natural := Bands;
      Disable_Inv        : Boolean := False;
      Rng                : Unsigned_32 := 0;
      Error              : Boolean := False;
      Last_Pitch_Index   : Natural := 0;
      Loss_Count         : Natural := 0;
      Postfilter_Period  : Natural := 0;
      Postfilter_Period_Old : Natural := 0;
      Postfilter_Gain    : Float := 0.0;
      Postfilter_Gain_Old : Float := 0.0;
      Postfilter_Tapset  : Natural := 0;
      Postfilter_Tapset_Old : Natural := 0;
      Preemph_Mem        : Float_Array (0 .. 1) := [others => 0.0];
      Mem                : Decode_Memory := [others => 0.0];
      LPC                : Float_Array (0 .. 2 * LPC_Order - 1) := [others => 0.0];
      Old_Band_E         : CELT_Bands.Energies := [others => 0.0];
      Old_Log_E          : CELT_Bands.Energies := [others => 0.0];
      Old_Log_E2         : CELT_Bands.Energies := [others => 0.0];
      Background_Log_E   : CELT_Bands.Energies := [others => 0.0];
   end record;

   function Channels (D : Decoder) return Channel_Count is (D.CC);
   function Final_Range (D : Decoder) return Unsigned_32 is (D.Rng);

end Audiolib.Internal.Opus.CELT;
