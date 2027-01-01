with Audiolib.Internal.Opus.Range_Encoders;

--  Writing the shapes of the bands, the reverse of Quant_All_Bands. What the decoder makes of them is not worked out:
--  no choice depends on it.
package Audiolib.Internal.Opus.CELT_Bands.Shapes is

   --  Write the shapes of all bands of X, whose bands have the length 1. Amplitudes are those the shapes had, for bands
   --  whose channels share one.
   procedure Write
     (Start, Stop  : Natural;
      X            : Spectrum;
      Amplitudes   : Energies;
      C            : Positive;
      Pulses       : Band_Integers;
      Short_Blocks : Boolean;
      Spread       : Natural;
      Dual_Stereo  : Boolean;
      Intensity    : Natural;
      Tf_Res       : Band_Integers;
      Total_Bits   : Integer;
      Balance      : Integer;
      Enc          : in out Range_Encoders.Encoder;
      LM           : Natural;
      Coded_Bands  : Natural);

end Audiolib.Internal.Opus.CELT_Bands.Shapes;
