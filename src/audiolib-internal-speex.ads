with Interfaces;

--  The Speex decoder: code-excited linear prediction in bands of 4 kHz (the Speex manual, sections 8 to 10). A frame
--  lasts 20 ms; the lower band is coded alone, and up to two layers add the band above, joined by mirror filters.
package Audiolib.Internal.Speex is

   --  How many bands a stream has.
   --  @enum Narrow 8 kHz.
   --  @enum Wide 16 kHz, the usual rate.
   --  @enum Ultra_Wide 32 kHz, the usual rate.
   type Band_Mode is (Narrow, Wide, Ultra_Wide);

   --  The sample frames of a frame.
   function Frame_Size (Mode : Band_Mode) return Positive is (160 * 2 ** Band_Mode'Pos (Mode));

   --  How far decoded sound lags the coded one, in sample frames.
   function Decoder_Delay (Mode : Band_Mode) return Positive is (40 * 2 ** Band_Mode'Pos (Mode));

   --  How much libspeex's encoder prepends, in sample frames.
   function Encoder_Delay (Mode : Band_Mode) return Positive is
     (case Mode is when Narrow => 40, when Wide => 143, when Ultra_Wide => 349);

   --  Decoded samples, or what excites them.
   type Signal is array (Natural range <>) of Long_Float;

   --  What reading a frame came to.
   --  @enum Decoded A frame was decoded.
   --  @enum No_More The packet holds no further frame.
   --  @enum Damaged The packet names a mode that does not exist, or ends within a frame.
   type Outcome is (Decoded, No_More, Damaged);

   --  The place of the next bit in a packet.
   type Cursor is private;

   --  The state of a stream.
   type State is private;

   --  Start a stream.
   procedure Start (Item : out State; Mode : Band_Mode);

   --  Decode the next frame of a packet.
   --  @param Item The stream.
   --  @param Data The packet.
   --  @param Place Where the frame starts; moved behind it.
   --  @param Output The samples of one channel, full scale at 32768.
   --  @param Result What was found; Output is only set when Decoded.
   procedure Decode
     (Item   : in out State;
      Data   : Byte_Array;
      Place  : in out Cursor;
      Output : out Signal;
      Result : out Outcome)
     with Pre => Output'First = 0;

   --  Spread the channel just decoded over two, as the stream asks (intensity stereo).
   --  @param Item The stream.
   --  @param Mono The channel.
   --  @param Left Receives the left one.
   --  @param Right Receives the right one.
   procedure To_Stereo (Item : in out State; Mono : Signal; Left, Right : out Signal)
     with Pre => Left'First = Mono'First and then Left'Last = Mono'Last
                 and then Right'First = Mono'First and then Right'Last = Mono'Last;

private

   type Cursor is record
      Bit     : Long_Long_Integer := 0;
      Overrun : Boolean := False;
   end record;

   Low_Order  : constant := 10;
   High_Order : constant := 8;

   --  The excitation of the frame starts at 0; what came before it lies below. The six samples behind it stay zero.
   Oldest : constant := -334;
   type Excitation_History is array (Integer range Oldest .. 165) of Long_Float;

   type Low_Band is record
      First       : Boolean := True;
      Excite      : Excitation_History := [others => 0.0];
      Old_Pairs   : Signal (0 .. Low_Order - 1) := [others => 0.0];
      Predictor   : Signal (0 .. Low_Order - 1) := [others => 0.0];
      Memory      : Signal (0 .. Low_Order - 1) := [others => 0.0];
      High_Pass   : Signal (0 .. 1) := [others => 0.0];
      Middle_Gain : Signal (0 .. 3) := [others => 0.0];    --  of the filter at 4 kHz, per subframe
      Seed        : Interfaces.Unsigned_32 := 1_000;
      Quiet       : Boolean := False;                      --  comfort noise, until speech returns
      Voice_1     : Long_Float := 0.0;
      Voice_2     : Long_Float := 0.0;
      Voice_Mean  : Long_Float := 0.0;
      Voice_Next  : Integer := 0;
   end record;

   type High_Band is record
      First       : Boolean := True;
      Excite      : Signal (0 .. 79) := [others => 0.0];   --  of the subframe before
      Old_Pairs   : Signal (0 .. High_Order - 1) := [others => 0.0];
      Predictor   : Signal (0 .. High_Order - 1) := [others => 0.0];
      Memory      : Signal (0 .. High_Order - 1) := [others => 0.0];
      Middle_Gain : Signal (0 .. 3) := [others => 0.0];
      Loudness    : Long_Float := 0.0;                     --  of the last frame, for comfort noise
      Seed        : Interfaces.Unsigned_32 := 1_000;
      Low_Past    : Signal (0 .. 31) := [others => 0.0];   --  what the joining filter still needs, newest first
      High_Past   : Signal (0 .. 31) := [others => 0.0];
   end record;

   type High_Bands is array (1 .. 2) of High_Band;

   type State is record
      Mode         : Band_Mode := Narrow;
      Low          : Low_Band;
      High         : High_Bands;
      Balance      : Long_Float := 1.0;
      Energy_Ratio : Long_Float := 0.5;
      Smooth_Left  : Long_Float := 1.0;
      Smooth_Right : Long_Float := 1.0;
   end record;

end Audiolib.Internal.Speex;
