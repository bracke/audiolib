with Audiolib.Internal.Speech_Arithmetic;

--  The wideband AMR decoder (AMR-WB, ITU-T G.722.2; 3GPP TS 26.190 to TS 26.193): code-excited linear prediction at
--  12.8 kHz, with the band above 6.4 kHz made from noise. A frame lasts 20 ms and gives 320 samples at 16 kHz. The
--  arithmetic is that of TS 26.173, whose test sequences this decoder reproduces to the last bit.
package Audiolib.Internal.AMR_Wideband is

   use Audiolib.Internal.Speech_Arithmetic;

   --  The samples of a frame.
   Frame_Samples : constant := 320;

   --  What a frame holds (TS 26.201): 0 to 8 speech at nine rates, 9 comfort noise, 14 a lost frame, 15 nothing.
   --  10 to 13 are kept free, and are taken for nothing.
   subtype Frame_Kind is Natural range 0 .. 15;

   --  The bytes of a frame without the byte before it that states its kind.
   function Frame_Bytes (Kind : Frame_Kind) return Natural is
     (case Kind is
         when 0      => 17,
         when 1      => 23,
         when 2      => 32,
         when 3      => 36,
         when 4      => 40,
         when 5      => 46,
         when 6      => 50,
         when 7      => 58,
         when 8      => 60,
         when 9      => 5,
         when others => 0);

   --  The state of a stream.
   type State is private;

   --  Start a stream, or go on in one behind frames that were passed over: the noise of the upper band is drawn from
   --  a generator that every frame moves on by the same amount.
   --  @param Item The stream.
   --  @param Passed How many frames were passed over.
   procedure Start (Item : out State; Passed : Natural := 0);

   --  Decode a frame.
   --  @param Item The stream.
   --  @param Kind What the frame holds.
   --  @param Intact Whether it arrived without errors; a damaged one is concealed.
   --  @param Data Its Frame_Bytes (Kind) bytes, in the order of TS 26.201.
   --  @param Output The samples.
   procedure Decode
     (Item   : in out State;
      Kind   : Frame_Kind;
      Intact : Boolean;
      Data   : Byte_Array;
      Output : out Words)
     with Pre => Data'Length = Frame_Bytes (Kind) and then Output'First = 0 and then Output'Last = Frame_Samples - 1;

   --  The pulses of a track: positions 0 to 15, 16 more when the pulse is negative.
   type Pulses is array (0 .. 5) of Natural range 0 .. 31;

   --  Read Count pulses from the lowest bits of Index (TS 26.190, 5.8.2); USAC codes them alike.
   --  @param Index The bits.
   --  @param Width The bits of a position.
   --  @param First Added to every position.
   --  @param Count How many.
   --  @param Into Receives them from Place on.
   --  @param Place Where the next one goes; moved on.
   procedure Read_Pulses
     (Index : Natural; Width, First : Natural; Count : Positive; Into : in out Pulses; Place : in out Natural);

private

   Order      : constant := 16;    --  of the prediction
   High_Order : constant := 20;    --  of the prediction at 16 kHz
   Past       : constant := 248;   --  how much of the excitation is kept: the longest lag and the filter's reach
   Start_Seed : constant := 21_845;

   subtype Pair_Row is Words (0 .. Order - 1);

   Start_Pairs : constant Pair_Row :=
     [32_138, 30_274, 27_246, 23_170, 18_205, 12_540, 6_393, 0, -6_393, -12_540, -18_205, -23_170, -27_246, -30_274,
      -32_138, 1_475];
   Start_Frequencies : constant Pair_Row :=
     [1_024, 2_048, 3_072, 4_096, 5_120, 6_144, 7_168, 8_192, 9_216, 10_240, 11_264, 12_288, 13_312, 14_336, 15_360,
      3_840];

   type Frequency_Rows is array (Natural range <>) of Pair_Row;

   --  What the listener gets: the speech that was sent, comfort noise, or noise that fades out.
   type Reception is (Speech, Noise, Fading);

   type Comfort_Noise is record
      Shown         : Reception := Speech;
      Since_Last    : Word := 0;         --  frames since the last description of the noise
      Period        : Word := 2 ** 13;   --  one over the frames between two of them
      Loudness      : Word := 3_500;
      Old_Loudness  : Word := 3_500;
      Seed          : Word := Start_Seed;
      Latest        : Natural range 0 .. 7 := 0;
      Frequency     : Pair_Row := Start_Frequencies;
      Old_Frequency : Pair_Row := Start_Frequencies;
      Frequencies   : Frequency_Rows (0 .. 7) := [others => Start_Frequencies];
      Loudnesses    : Words (0 .. 7) := [others => 437];
      Hangover      : Word := 7;
      Elapsed       : Word := Word'Last;
      Described     : Boolean := False;  --  this frame describes the noise, or repeats that there is some
      Valid         : Boolean := False;  --  and its bits can be used
      Averaged      : Boolean := False;  --  the noise is to be taken from the last eight frames of speech
      Updated       : Boolean := False;
      Dither_Seed   : Word := Start_Seed;
      Dithered      : Boolean := False;
      Quiet_Frames  : Word := 0;
   end record;

   type Gain_History is record
      Energy      : Words (0 .. 3) := [others => -14_336];
      Pitch       : Word := 0;
      Code        : Word := 0;
      Last_Code   : Word := 0;
      Pitches     : Words (0 .. 4) := [others => 0];
      Codes       : Words (0 .. 4) := [others => 0];
      Sound_Pitch : Words (0 .. 4) := [others => 0];   --  of frames that arrived intact
   end record;

   type Spreading is record
      Strength : Natural range 0 .. 2 := 0;
      Code     : Word := 0;
      Pitches  : Words (0 .. 5) := [others => 0];
   end record;

   type Second_Order is record
      Out_2, Out_1 : Halves;
      In_1, In_2   : Word := 0;
   end record;

   type State is record
      Excitation     : Words (-Past .. -1) := [others => 0];
      Old_Residual   : Pair_Row := [others => 0];
      Old_Lag        : Word := 64;
      First          : Boolean := True;
      Code_Threshold : Long := 0;
      Tilt           : Word := 0;
      Spread         : Spreading;
      Scale_Now      : Integer := 8;
      Scales         : Words (0 .. 3) := [others => 8];
      Gains          : Gain_History;
      Lags           : Words (0 .. 4) := [others => 64];
      Old_Pairs      : Pair_Row := Start_Pairs;
      Old_Frequency  : Pair_Row := Start_Frequencies;
      Frequencies    : Frequency_Rows (0 .. 2) := [others => Start_Frequencies];
      Up_Past        : Words (0 .. 23) := [others => 0];
      Pass_50        : Second_Order;
      Pass_400       : Second_Order;
      Band_Past      : Words (0 .. 29) := [others => 0];
      Low_Past       : Words (0 .. 29) := [others => 0];
      Emphasis       : Word := 0;
      Code_Seed      : Word := Start_Seed;
      High_Seed      : Word := Start_Seed;
      Lag_Seed       : Word := Start_Seed;
      Damage         : Natural range 0 .. 6 := 0;
      Was_Bad        : Boolean := False;
      High_Memory    : Words (-High_Order .. -1) := [others => 0];
      Memory_Upper   : Words (-Order .. -1) := [others => 0];
      Memory_Lower   : Words (-Order .. -1) := [others => 0];
      Quiet_Frames   : Word := 0;
      Noise          : Comfort_Noise;
      Rate           : Natural range 0 .. 8 := 0;       --  of the last frame of speech
      At_Start       : Boolean := True;                 --  the last frame put the decoder back to its start
   end record;

end Audiolib.Internal.AMR_Wideband;
