with Audiolib.Internal.Opus.CELT_Mode;

--  The inverse MDCT of CELT with its windowed overlap (RFC 6716 §4.3.7; reference: clt_mdct_backward of
--  celt/mdct.c), over an unscaled inverse complex DFT of size N / 4 computed by mixed radix 2, 3 and 5.
package Audiolib.Internal.Opus.CELT_MDCT is

   use CELT_Mode;

   --  Inverse transform of the N / 2 coefficients Input (First + Stride * K), N = 1920 / 2 ** Shift, into
   --  Output (Base - (N / 2 - Overlap) / 2 ..), adding into the overlapping part as the reference does.
   procedure Backward
     (Input  : Float_Array;
      First  : Natural;
      Stride : Positive;
      Output : in out Float_Array;
      Base   : Integer;
      Shift  : Natural)
     with Pre => Shift <= Max_LM;

   --  The transform that Backward undoes, of the N / 2 + Overlap samples of Input from First, into the N / 2
   --  coefficients Output (Base + Stride * K).
   procedure Forward
     (Input  : Float_Array;
      First  : Natural;
      Output : in out Float_Array;
      Base   : Natural;
      Stride : Positive;
      Shift  : Natural)
     with Pre => Shift <= Max_LM;

end Audiolib.Internal.Opus.CELT_MDCT;
