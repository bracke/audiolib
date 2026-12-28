with Interfaces;

with Audiolib.Internal.Speech_Arithmetic;

--  The narrowband AMR decoder (3GPP TS 26.090 to TS 26.093): code-excited linear prediction at 8 kHz and eight rates
--  from 4.75 to 12.2 kbit/s. A frame lasts 20 ms and gives 160 samples. The arithmetic is that of TS 26.073, whose
--  test sequences this decoder reproduces to the last bit.
package Audiolib.Internal.AMR_Narrowband is

   use Audiolib.Internal.Speech_Arithmetic;

   --  The samples of a frame.
   Frame_Samples : constant := 160;

   --  What a frame holds (TS 26.101): 0 to 7 speech at eight rates, 8 comfort noise, 15 nothing. 9 to 14 belong to
   --  the noise of other systems or are kept free, and are taken for nothing.
   subtype Frame_Kind is Natural range 0 .. 15;

   --  The bytes of a frame without the byte before it that states its kind.
   function Frame_Bytes (Kind : Frame_Kind) return Natural is
     (case Kind is
         when 0      => 12,
         when 1      => 13,
         when 2      => 15,
         when 3      => 17,
         when 4      => 19,
         when 5      => 20,
         when 6      => 26,
         when 7      => 31,
         when 8      => 5,
         when others => 0);

   --  The state of a stream.
   type State is private;

   --  Start a stream.
   procedure Start (Item : out State);

   --  Decode a frame.
   --  @param Item The stream.
   --  @param Kind What the frame holds.
   --  @param Intact Whether it arrived without errors; a damaged one is concealed.
   --  @param Data Its Frame_Bytes (Kind) bytes, in the order of TS 26.101.
   --  @param Output The samples.
   procedure Decode
     (Item   : in out State;
      Kind   : Frame_Kind;
      Intact : Boolean;
      Data   : Byte_Array;
      Output : out Words)
     with Pre => Data'Length = Frame_Bytes (Kind) and then Output'First = 0 and then Output'Last = Frame_Samples - 1;

private

   Order      : constant := 10;    --  of the prediction
   Past       : constant := 154;   --  how much of the excitation is kept: the longest lag and the filter's reach
   Start_Seed : constant := 21_845;

   subtype Pair_Row is Words (0 .. Order - 1);

   Start_Pairs : constant Pair_Row :=
     [30_000, 26_000, 21_000, 15_000, 8_000, 0, -8_000, -15_000, -21_000, -26_000];
   Start_Frequencies : constant Pair_Row :=
     [1_384, 2_077, 3_420, 5_108, 6_742, 8_122, 9_863, 11_092, 12_714, 13_701];

   type Frequency_Rows is array (Natural range <>) of Pair_Row;

   --  What the listener gets: the speech that was sent, comfort noise, or noise that fades out.
   type Reception is (Speech, Noise, Fading);

   type Comfort_Noise is record
      Shown        : Reception := Noise;
      Since_Last   : Word := 0;         --  frames since the last description of the noise
      Period       : Word := 2 ** 13;   --  one over the frames between two of them
      Loudness     : Word := 3_500;
      Old_Loudness : Word := 3_500;
      Adjustment   : Word := 0;         --  of the loudness, for the rate
      Mean_Gain    : Word := 0;         --  of the prediction
      Seed         : Interfaces.Unsigned_32 := 16#7081_6958#;
      Pairs        : Pair_Row := Start_Pairs;
      Old_Pairs    : Pair_Row := Start_Pairs;
      Latest       : Natural range 0 .. 7 := 0;
      Frequencies  : Frequency_Rows (0 .. 7) := [others => Start_Frequencies];
      Deviations   : Frequency_Rows (0 .. 7) := [others => [others => 0]];
      Loudnesses   : Words (0 .. 7) := [others => 3_500];
      Hangover     : Word := 7;
      Elapsed      : Word := Word'Last;
      Described    : Boolean := False;  --  this frame describes the noise, or repeats that there is some
      Valid        : Boolean := False;  --  and its bits can be used
      Averaged     : Boolean := False;  --  the noise is to be taken from the last eight frames of speech
      Updated      : Boolean := False;
   end record;

   type Spreading is record
      Strength : Natural range 0 .. 2 := 0;
      Code     : Word := 0;
      Onset    : Natural range 0 .. 2 := 0;
      Pitches  : Words (0 .. 4) := [others => 0];
   end record;

   --  What is forgotten as soon as there is comfort noise instead of speech.
   type Speech_Memory is record
      Excitation    : Words (-Past .. -1) := [others => 0];
      Sharpness     : Word := 0;
      Old_Lag       : Word := 40;
      Sent_Lag      : Word := 40;
      Was_Bad       : Boolean := False;
      Damage        : Natural range 0 .. 6 := 0;
      In_Noise      : Boolean := False;      --  the speaker is in a noisy place
      Unvoiced      : Word := 0;             --  frames since the last voiced one
      Pitch_Gains   : Words (0 .. 8) := [others => 0];
      Code_Gains    : Words (0 .. 6) := [others => 0];
      Changing      : Word := 0;             --  frames in which the spectrum has moved
      Steady        : Word := 0;             --  and frames since it last did for long
      Old_Residual  : Pair_Row := [others => 0];
      Old_Frequency : Pair_Row := Start_Frequencies;
      Pitches       : Words (0 .. 4) := [others => 1_640];
      Past_Pitch    : Word := 0;
      Sound_Pitch   : Word := 16_384;        --  of the last frame that arrived intact
      Codes         : Words (0 .. 4) := [others => 1];
      Past_Code     : Word := 0;
      Sound_Code    : Word := 1;
      Energies      : Words (0 .. 59) := [others => 0];
      Noise_Frames  : Word := 0;
      Seed          : Word := Start_Seed;
      Spread        : Spreading;
   end record;

   type State is record
      Speaking         : Speech_Memory;
      Old_Pairs        : Pair_Row := Start_Pairs;
      Mean_Frequency   : Pair_Row := Start_Frequencies;
      Levels           : Words (0 .. 8) := [others => 0];
      Code_Energies    : Words (0 .. 3) := [others => -14_336];
      Code_Energies_12 : Words (0 .. 3) := [others => -2_381];
      Memory           : Pair_Row := [others => 0];
      Noise            : Comfort_Noise;
      Filter_Input     : Pair_Row := [others => 0];
      Filter_Output    : Pair_Row := [others => 0];
      Emphasis         : Word := 0;
      Filter_Gain      : Word := 4_096;
      Pass_1, Pass_2   : Halves;
      In_1, In_2       : Word := 0;
      Rate             : Natural range 0 .. 7 := 0;       --  of the last frame
      At_Start         : Boolean := True;                 --  the last frame put the decoder back to its start
   end record;

end Audiolib.Internal.AMR_Narrowband;
