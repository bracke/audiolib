with Interfaces;
with Audiolib.Internal.MDCT;
with Audiolib.Internal.USAC_Bits;
with Audiolib.Internal.USAC_Spectrum;

--  The linear prediction domain of Unified Speech and Audio Coding: a frame is cut into quarters, each coded as speech
--  with an adaptive and a fixed codebook (ACELP), or one, two or four of them together by a transform whose lines are
--  shaped by the prediction filter (TCX). Corrections (FAC) cancel the aliasing where the kinds of coding meet.
--  Samples are in units of 1/32768 of full scale.
package Audiolib.Internal.USAC_Speech is

   subtype Real_Array is MDCT.Real_Array;
   subtype Frame_Lines is USAC_Spectrum.Frame_Lines;

   --  The order of the prediction filters, and a filter with its leading 1.
   Order : constant := 16;
   type Filter is array (0 .. Order) of Long_Float;

   --  The highest sampling rate of the core that speech coding allows: the longest lag grows with it.
   Max_Rate : constant := 24_000;

   --  What a correction is made of: its gain and up to 128 lines.
   type Line_List is array (0 .. 127) of Integer;
   type Correction is record
      Present : Boolean := False;
      Gain    : Natural range 0 .. 127 := 0;
      Lines   : Line_List := [others => 0];
   end record;

   --  Read Count lines of a correction, with its gain when With_Gain.
   procedure Read_Correction
     (Bits      : in out USAC_Bits.Reader;
      Data      : Byte_Array;
      Count     : Positive;
      With_Gain : Boolean;
      Result    : out Correction)
     with Pre => Count mod 8 = 0 and then Count <= 128;

   --  How a quarter is coded: as speech, or by a transform over one, two or four quarters.
   type Quarter_Mode is range 0 .. 3;

   --  The tables, which all channels share.
   type Tables is limited private;
   procedure Prepare (Item : in out Tables; Lines : Frame_Lines; Rate : Positive);

   --  Whether speech coding is possible at the prepared rate.
   function Usable (Item : Tables) return Boolean;

   --  The history of a channel.
   type State is private;

   --  Begin behind a frame of the frequency domain. Overlap is what that frame leaves for this one, before its slope;
   --  the slope is applied to it here. After_Short tells that the frame had short windows.
   procedure Enter (Item : out State; Core : Tables; Overlap : in out Real_Array; After_Short : Boolean)
     with Pre => Overlap'First = 0;

   --  Read and decode a frame. Output receives the samples to be added to Overlap: they lag by half a frame. Before
   --  holds the last quarter of the output of the frame before. Entered tells that Enter was called for this frame.
   procedure Decode
     (Item        : in out State;
      Core        : Tables;
      Bits        : in out USAC_Bits.Reader;
      Data        : Byte_Array;
      Independent : Boolean;
      Context     : in out USAC_Spectrum.Coder_Context;
      Seed        : in out Interfaces.Unsigned_32;
      Entered     : Boolean;
      After_Short : Boolean;
      Before      : Real_Array;
      Overlap     : in out Real_Array;
      Output      : out Real_Array;
      Valid       : out Boolean)
     with Pre => Overlap'First = 0 and then Output'First = 0 and then Before'First = 0;

   --  What a frame of the frequency domain needs after one of this kind: the overlap, in place of its own, the filter
   --  and the ringing for a correction when speech came last.
   procedure Leave (Item : State; Core : Tables; Overlap : out Real_Array)
     with Pre => Overlap'First = 0;

   --  Whether speech came last, so that a correction can follow.
   function Ended_In_Speech (Item : State) return Boolean;

   --  The correction in the time domain over 2 * Count samples.
   procedure Correct (Item : State; Core : Tables; Given : Correction; Count : Positive; Result : out Real_Array)
     with Pre => Result'First = 0 and then Result'Length = 2 * Count;

   --  Finish the bass postfilter over the first samples of the next frame of the frequency domain. Samples holds that
   --  frame and the overlap it leaves.
   procedure Finish_Bass (Item : in out State; Core : Tables; Short : Boolean; Samples : in out Real_Array)
     with Pre => Samples'First = 0;

private

   Sub_Frame   : constant := 64;
   Longest_Lag : constant := 411;                      --  at Max_Rate
   Reach       : constant := 17;                       --  of the lag filter
   Bass_Reach  : constant := 12;                       --  of the bass filter
   Max_Delay   : constant := 448;                      --  how far the postfilter lags behind the synthesis
   Max_Frame   : constant := 1_024;
   Max_Subs    : constant := 16;                       --  the parts of 64 samples in a frame
   Max_Before  : constant := 7;                        --  and in Max_Delay

   subtype Frequencies is Real_Array (1 .. Order);
   subtype Tail is Real_Array (0 .. 256);

   type Lag_List is array (0 .. Max_Subs + Max_Before - 1) of Natural range 0 .. 1_023;
   type Gain_List is array (0 .. Max_Subs + Max_Before - 1) of Long_Float;

   type State is record
      Last_Mode     : Integer range -2 .. 3 := -1;   --  -1 after long windows, -2 after short ones
      Old_Filter    : Filter := [0 => 1.0, others => 0.0];   --  of the last part but one
      Last_Filter   : Filter := [0 => 1.0, others => 0.0];
      Ringing       : Tail := [others => 0.0];
      Excitation    : Real_Array (-(Longest_Lag + Reach) .. -1) := [others => 0.0];
      Synthesis     : Real_Array (-(Longest_Lag + Max_Delay) .. -1) := [others => 0.0];
      Bass_Noise    : Real_Array (0 .. Bass_Reach + Sub_Frame - 1) := [others => 0.0];
      Lags          : Lag_List := [others => Sub_Frame];
      Gains         : Gain_List := [others => 0.0];
      Old_Lines     : Frequencies := [others => 0.0];   --  line spectral frequencies
      Old_Pairs     : Frequencies := [others => 0.0];   --  their cosines
      Repair_Gain   : Long_Float := 0.0;                --  of the transform-coded part before
      Repair_Curve  : Real_Array (0 .. 31) := [others => 0.0];   --  and of its low frequencies
      Threshold     : Long_Float := 0.0;                --  of the smoothed gain
      Bass_Filtered : Boolean := False;
   end record;

   type Plan_List is array (0 .. 4) of MDCT.Plan;

   type Tables is limited record
      Lines : Frame_Lines := 1_024;
      Rate  : Natural := 0;
      Plans : Plan_List;   --  for Lines, Lines / 2 and so on to Lines / 16 lines
   end record;

   function Usable (Item : Tables) return Boolean is (Item.Rate in 1 .. Max_Rate);
   function Ended_In_Speech (Item : State) return Boolean is (Item.Last_Mode = 0);

end Audiolib.Internal.USAC_Speech;
