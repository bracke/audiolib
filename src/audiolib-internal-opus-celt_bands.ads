with Interfaces;
with Audiolib.Internal.Opus.CELT_Mode;
with Audiolib.Internal.Opus.Ranges;

--  CELT bit allocation, band energies and the shape of each band (RFC 6716 §4.3.2 to §4.3.6 as updated by
--  RFC 8251 §8 and §9; reference: celt/rate.c, celt/quant_bands.c, celt/bands.c, celt/vq.c, celt/cwrs.c).
--  Floating point, as the reference built without FIXED_POINT.
package Audiolib.Internal.Opus.CELT_Bands is

   use Interfaces;
   use CELT_Mode;

   Max_N : constant := 960;   --  coefficients of one channel in a 20 ms frame

   subtype Band_Index is Natural range 0 .. Bands - 1;
   type Band_Integers is array (Band_Index) of Integer;

   --  Band energies of two channels, channel C band I at C * Bands + I.
   subtype Energies is Float_Array (0 .. 2 * Bands - 1);

   --  Normalised spectra of two channels, channel C at C * Max_N.
   subtype Spectrum is Float_Array (0 .. 2 * Max_N - 1);

   type Collapse_Array is array (0 .. 2 * Bands - 1) of Unsigned_8;

   --  The caps of each band (init_caps).
   procedure Init_Caps (Cap : out Band_Integers; LM, C : Natural);

   --  The allocation (compute_allocation, decoder side): returns the number of coded bands.
   procedure Compute_Allocation
     (Start, Stop    : Natural;
      Offsets, Cap   : Band_Integers;
      Alloc_Trim     : Natural;
      Intensity      : out Natural;
      Dual_Stereo    : out Boolean;
      Total          : Integer;
      Balance        : out Integer;
      Pulses         : out Band_Integers;
      Fine_Quant     : out Band_Integers;
      Fine_Priority  : out Band_Integers;
      C, LM          : Natural;
      Dec            : in out Ranges.Decoder;
      Coded_Bands    : out Natural);

   procedure Unquant_Coarse_Energy
     (Start, Stop : Natural; Old : in out Energies; Intra : Boolean; Dec : in out Ranges.Decoder; C, LM : Natural);

   procedure Unquant_Fine_Energy
     (Start, Stop : Natural; Old : in out Energies; Fine_Quant : Band_Integers; Dec : in out Ranges.Decoder;
      C : Natural);

   procedure Unquant_Energy_Finalise
     (Start, Stop   : Natural;
      Old           : in out Energies;
      Fine_Quant    : Band_Integers;
      Fine_Priority : Band_Integers;
      Bits_Left     : Integer;
      Dec           : in out Ranges.Decoder;
      C             : Natural);

   --  Linear band amplitudes from the log energies, RFC 8251 §8 cap included (log2Amp).
   procedure Log2_Amp (Start, Stop : Natural; Amp : out Energies; Old : Energies; C : Natural);

   --  Decode the shapes of all bands into X (channel 0) and, when C = 2, Y (quant_all_bands).
   procedure Quant_All_Bands
     (Start, Stop    : Natural;
      X              : in out Spectrum;
      C              : Natural;
      Collapse_Masks : out Collapse_Array;
      Pulses         : Band_Integers;
      Short_Blocks   : Boolean;
      Spread         : Natural;
      Dual_Stereo    : Boolean;
      Intensity      : Natural;
      Tf_Res         : Band_Integers;
      Total_Bits     : Integer;
      Balance        : Integer;
      Dec            : in out Ranges.Decoder;
      LM             : Natural;
      Coded_Bands    : Natural;
      Seed           : in out Unsigned_32;
      Disable_Inv    : Boolean);

   procedure Anti_Collapse
     (X              : in out Spectrum;
      Collapse_Masks : Collapse_Array;
      LM, C          : Natural;
      Start, Stop    : Natural;
      Log_E, Prev1_Log_E, Prev2_Log_E : Energies;
      Pulses         : Band_Integers;
      Seed           : Unsigned_32);

   --  Scale the normalised spectra by the band amplitudes into Freq (denormalise_bands).
   procedure Denormalise_Bands
     (X : Spectrum; Freq : out Spectrum; Amp : Energies; Stop : Natural; C, M : Natural);

   --  The linear congruential generator of CELT.
   function LCG (Seed : Unsigned_32) return Unsigned_32 is (1_664_525 * Seed + 1_013_904_223);

   --  Normalise X (First .. First + N - 1) to the norm Gain (renormalise_vector).
   procedure Renormalise (X : in out Float_Array; First, N : Natural; Gain : Float);

end Audiolib.Internal.Opus.CELT_Bands;
