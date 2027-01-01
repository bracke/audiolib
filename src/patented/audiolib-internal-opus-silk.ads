with Audiolib.Internal.Opus.Ranges;
with Audiolib.Internal.Opus.SILK_Math;

--  The SILK decoder of Opus with output at 48 kHz (RFC 6716 §4.2 as updated by RFC 8251 §3, §5, §6 and §7;
--  reference: silk/dec_API.c and the decoder files of silk/). Arithmetic is the fixed-point arithmetic of the
--  reference, so the output is bit-exact.
package Audiolib.Internal.Opus.SILK is

   use SILK_Math;

   subtype Channel_Count is Positive range 1 .. 2;

   type Int_16_Array is array (Natural range <>) of Int_16;

   --  How a frame is obtained: decoded, concealed because its packet was lost, or decoded from the low
   --  bit-rate redundancy (FEC) of the next packet.
   type Loss_Kind is (Normal, Lost, Redundancy);

   --  The decoder state of both channels.
   type Decoder is private;

   --  silk_InitDecoder, with the stereo state reset of RFC 8251 §3.
   procedure Initialize (D : out Decoder);

   --  Decode one SILK frame of 10 or 20 ms (silk_Decode). Payload_Ms is the duration of the Opus frame
   --  (10, 20, 40 or 60); New_Packet starts a new Opus frame. PCM receives Samples samples per channel at
   --  48 kHz, interleaved for Output_Channels; Valid is False when the stream parameters are invalid.
   procedure Decode
     (D                 : in out Decoder;
      Dec               : in out Ranges.Decoder;
      Output_Channels   : Channel_Count;
      Internal_Channels : Channel_Count;
      Internal_Rate     : Positive;
      Payload_Ms        : Natural;
      Loss              : Loss_Kind;
      New_Packet        : Boolean;
      PCM               : out Int_16_Array;
      Samples           : out Natural;
      Valid             : out Boolean)
     with Pre => Internal_Rate in 8_000 | 12_000 | 16_000 and then PCM'Length >= 960 * Output_Channels;

   --  The pitch lag of the previous frame at 48 kHz, 0 when it was not voiced (OPUS_GET_PITCH).
   function Previous_Pitch_Lag (D : Decoder) return Natural;

private

   Max_LPC_Order        : constant := 16;
   LTP_Order            : constant := 5;
   Max_Subframes        : constant := 4;
   Max_Frame_Length     : constant := 320;
   Max_Subframe_Length  : constant := 80;
   Max_Frames_Per_Packet : constant := 3;
   Out_Buffer_Length    : constant := Max_Frame_Length + 2 * Max_Subframe_Length;

   type Int_32_Array is array (Natural range <>) of Int_32;
   type Flag_Array is array (0 .. Max_Frames_Per_Packet - 1) of Boolean;

   type Side_Indices is record
      Gains           : Int_32_Array (0 .. Max_Subframes - 1) := [others => 0];
      LTP             : Int_32_Array (0 .. Max_Subframes - 1) := [others => 0];
      NLSF            : Int_32_Array (0 .. Max_LPC_Order) := [others => 0];
      Lag             : Int_32 := 0;
      Contour         : Int_32 := 0;
      Signal_Type     : Int_32 := 0;
      Quant_Offset    : Int_32 := 0;
      NLSF_Interp_Q2  : Int_32 := 0;
      PER             : Int_32 := 0;
      LTP_Scale       : Int_32 := 0;
      Seed            : Int_32 := 0;
   end record;

   type PLC_State is record
      Pitch_L_Q8         : Int_32 := 0;
      LTP_Coef_Q14       : Int_32_Array (0 .. LTP_Order - 1) := [others => 0];
      Prev_LPC_Q12       : Int_32_Array (0 .. Max_LPC_Order - 1) := [others => 0];
      Last_Frame_Lost    : Boolean := False;
      Rand_Seed          : Int_32 := 0;
      Rand_Scale_Q14     : Int_32 := 0;
      Conc_Energy        : Int_32 := 0;
      Conc_Energy_Shift  : Natural := 0;
      Prev_LTP_Scale_Q14 : Int_32 := 0;
      Prev_Gain_Q16      : Int_32_Array (0 .. 1) := [others => 0];
      Fs_kHz             : Natural := 0;
      Subframes          : Natural := 0;
      Subframe_Length    : Natural := 0;
   end record;

   type CNG_State is record
      Exc_Buf_Q14    : Int_32_Array (0 .. Max_Frame_Length - 1) := [others => 0];
      Smth_NLSF_Q15  : Int_32_Array (0 .. Max_LPC_Order - 1) := [others => 0];
      Synth_State    : Int_32_Array (0 .. Max_LPC_Order - 1) := [others => 0];
      Smth_Gain_Q16  : Int_32 := 0;
      Rand_Seed      : Int_32 := 0;
      Fs_kHz         : Natural := 0;
   end record;

   FIR_Order : constant := 8;

   type Resampler_State is record
      IIR          : Int_32_Array (0 .. 5) := [others => 0];
      FIR          : Int_32_Array (0 .. FIR_Order - 1) := [others => 0];
      Delay_Buffer : Int_32_Array (0 .. 47) := [others => 0];
      Batch_Size   : Natural := 0;
      Inv_Ratio    : Int_32 := 0;
      Fs_In_kHz    : Natural := 0;
      Input_Delay  : Natural := 0;
   end record;

   type Channel_State is record
      Prev_Gain_Q16           : Int_32 := 0;
      Exc_Q14                 : Int_32_Array (0 .. Max_Frame_Length - 1) := [others => 0];
      LPC_State_Q14           : Int_32_Array (0 .. Max_LPC_Order - 1) := [others => 0];
      Out_Buffer              : Int_32_Array (0 .. Out_Buffer_Length - 1) := [others => 0];
      Lag_Prev                : Int_32 := 0;
      Last_Gain_Index         : Int_32 := 0;
      Fs_kHz                  : Natural := 0;
      Fs_API_Hz               : Natural := 0;
      Subframes               : Natural := 0;
      Frame_Length            : Natural := 0;
      Subframe_Length         : Natural := 0;
      LTP_Memory_Length       : Natural := 0;
      LPC_Order               : Natural := 0;
      Prev_NLSF_Q15           : Int_32_Array (0 .. Max_LPC_Order - 1) := [others => 0];
      First_Frame_After_Reset : Boolean := False;
      Frames_Decoded          : Natural := 0;
      Frames_Per_Packet       : Natural := 0;
      EC_Prev_Signal_Type     : Int_32 := 0;
      EC_Prev_Lag_Index       : Int_32 := 0;
      VAD_Flags               : Flag_Array := [others => False];
      LBRR_Flag               : Boolean := False;
      LBRR_Flags              : Flag_Array := [others => False];
      Resampler               : Resampler_State;
      Indices                 : Side_Indices;
      CNG                     : CNG_State;
      Loss_Count              : Natural := 0;
      Prev_Signal_Type        : Int_32 := 0;
      PLC                     : PLC_State;
   end record;

   type Channel_States is array (0 .. 1) of Channel_State;

   type Stereo_State is record
      Pred_Prev_Q13 : Int_32_Array (0 .. 1) := [others => 0];
      Mid           : Int_32_Array (0 .. 1) := [others => 0];
      Side          : Int_32_Array (0 .. 1) := [others => 0];
   end record;

   type Decoder is record
      Channels                : Channel_States;
      Stereo                  : Stereo_State;
      API_Channels            : Natural := 0;
      Internal_Channels       : Natural := 0;
      Prev_Decode_Only_Middle : Boolean := False;
      Prev_Pitch_Lag          : Natural := 0;
   end record;

   function Previous_Pitch_Lag (D : Decoder) return Natural is (D.Prev_Pitch_Lag);

end Audiolib.Internal.Opus.SILK;
