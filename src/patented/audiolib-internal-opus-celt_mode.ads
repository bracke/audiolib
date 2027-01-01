with Interfaces;
with Audiolib.Internal.Opus.Ranges;

--  The CELT mode of Opus: 48 kHz, 20 ms frames, 21 bands (RFC 6716 §4.3; reference: celt/modes.c,
--  celt/rate.c compute_pulse_cache, celt/quant_bands.c and the tables of celt/celt.c). The window, the band
--  logarithms and the pulse cache are computed here as the reference computes them.
package Audiolib.Internal.Opus.CELT_Mode is

   Bands      : constant := 21;
   Max_LM     : constant := 3;
   Short_Size : constant := 120;           --  the shortest MDCT, 2.5 ms
   Overlap    : constant := 120;
   Bit_Res    : constant := 3;              --  allocation counts in eighths of a bit
   Max_Fine   : constant := 8;
   Fine_Offset : constant := 21;
   QTheta_Offset : constant := 4;
   QTheta_Offset_Two_Phase : constant := 16;
   Max_Pseudo : constant := 40;
   Alloc_Vectors : constant := 11;

   type Natural_Array is array (Natural range <>) of Natural;
   type Integer_Array is array (Natural range <>) of Integer;
   type Float_Array is array (Natural range <>) of Float;

   --  The band edges in units of the shortest MDCT (eband5ms).
   E_Bands : constant Natural_Array (0 .. Bands) :=
     [0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 14, 16, 20, 24, 28, 34, 40, 48, 60, 78, 100];

   --  The allocation vectors (band_allocation, §4.3.3, Table 57), row by row.
   Band_Allocation : constant Natural_Array (0 .. Alloc_Vectors * Bands - 1) :=
     [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
      90, 80, 75, 69, 63, 56, 49, 40, 34, 29, 20, 18, 10, 0, 0, 0, 0, 0, 0, 0, 0,
      110, 100, 90, 84, 78, 71, 65, 58, 51, 45, 39, 32, 26, 20, 12, 0, 0, 0, 0, 0, 0,
      118, 110, 103, 93, 86, 80, 75, 70, 65, 59, 53, 47, 40, 31, 23, 15, 4, 0, 0, 0, 0,
      126, 119, 112, 104, 95, 89, 83, 78, 72, 66, 60, 54, 47, 39, 32, 25, 17, 12, 1, 0, 0,
      134, 127, 120, 114, 103, 97, 91, 85, 78, 72, 66, 60, 54, 47, 41, 35, 29, 23, 16, 10, 1,
      144, 137, 130, 124, 113, 107, 101, 95, 88, 82, 76, 70, 64, 57, 51, 45, 39, 33, 26, 15, 1,
      152, 145, 138, 132, 123, 117, 111, 105, 98, 92, 86, 80, 74, 67, 61, 55, 49, 43, 36, 20, 1,
      162, 155, 148, 142, 133, 127, 121, 115, 108, 102, 96, 90, 84, 77, 71, 65, 59, 53, 46, 30, 1,
      172, 165, 158, 152, 143, 137, 131, 125, 118, 112, 106, 100, 94, 87, 81, 75, 69, 63, 56, 45, 20,
      200, 200, 200, 200, 200, 200, 200, 200, 198, 193, 188, 183, 178, 173, 168, 163, 158, 153, 148, 129, 104];

   --  The Laplace parameters of coarse energy (e_prob_model): frame size, inter/intra, then 21 pairs.
   E_Prob_Model : constant Natural_Array (0 .. 4 * 2 * 42 - 1) :=
     [72, 127, 65, 129, 66, 128, 65, 128, 64, 128, 62, 128, 64, 128,
      64, 128, 92, 78, 92, 79, 92, 78, 90, 79, 116, 41, 115, 40,
      114, 40, 132, 26, 132, 26, 145, 17, 161, 12, 176, 10, 177, 11,
      24, 179, 48, 138, 54, 135, 54, 132, 53, 134, 56, 133, 55, 132,
      55, 132, 61, 114, 70, 96, 74, 88, 75, 88, 87, 74, 89, 66,
      91, 67, 100, 59, 108, 50, 120, 40, 122, 37, 97, 43, 78, 50,
      83, 78, 84, 81, 88, 75, 86, 74, 87, 71, 90, 73, 93, 74,
      93, 74, 109, 40, 114, 36, 117, 34, 117, 34, 143, 17, 145, 18,
      146, 19, 162, 12, 165, 10, 178, 7, 189, 6, 190, 8, 177, 9,
      23, 178, 54, 115, 63, 102, 66, 98, 69, 99, 74, 89, 71, 91,
      73, 91, 78, 89, 86, 80, 92, 66, 93, 64, 102, 59, 103, 60,
      104, 60, 117, 52, 123, 44, 138, 35, 133, 31, 97, 38, 77, 45,
      61, 90, 93, 60, 105, 42, 107, 41, 110, 45, 116, 38, 113, 38,
      112, 38, 124, 26, 132, 27, 136, 19, 140, 20, 155, 14, 159, 16,
      158, 18, 170, 13, 177, 10, 187, 8, 192, 6, 175, 9, 159, 10,
      21, 178, 59, 110, 71, 86, 75, 85, 84, 83, 91, 66, 88, 73,
      87, 72, 92, 75, 98, 72, 105, 58, 107, 54, 115, 52, 114, 55,
      112, 56, 129, 51, 132, 40, 150, 33, 140, 29, 98, 35, 77, 42,
      42, 121, 96, 66, 108, 43, 111, 40, 117, 44, 123, 32, 120, 36,
      119, 33, 127, 33, 134, 34, 139, 21, 147, 23, 152, 20, 158, 25,
      154, 26, 166, 21, 173, 16, 184, 13, 184, 10, 150, 13, 139, 15,
      22, 178, 63, 114, 74, 82, 84, 83, 92, 82, 103, 62, 96, 72,
      96, 67, 101, 73, 107, 72, 113, 55, 118, 52, 125, 52, 118, 52,
      117, 55, 135, 49, 137, 39, 157, 32, 145, 29, 97, 33, 77, 40];

   --  The mean band energies (eMeans), in units of 6 dB.
   E_Means : constant Float_Array (0 .. 24) :=
     [6.437500, 6.250000, 5.750000, 5.312500, 5.062500, 4.812500, 4.500000, 4.375000, 4.875000, 4.687500,
      4.562500, 4.437500, 4.875000, 4.625000, 4.312500, 4.500000, 4.375000, 4.625000, 4.750000, 4.437500,
      3.750000, 3.750000, 3.750000, 3.750000, 3.750000];

   Pred_Coef  : constant Float_Array (0 .. 3) :=
     [29_440.0 / 32_768.0, 26_112.0 / 32_768.0, 21_248.0 / 32_768.0, 16_384.0 / 32_768.0];
   Beta_Coef  : constant Float_Array (0 .. 3) :=
     [30_147.0 / 32_768.0, 22_282.0 / 32_768.0, 12_124.0 / 32_768.0, 6_554.0 / 32_768.0];
   Beta_Intra : constant Float := 4_915.0 / 32_768.0;

   Trim_ICDF         : constant Ranges.Unsigned_8_Array (0 .. 10) := [126, 124, 119, 109, 87, 41, 19, 9, 4, 2, 0];
   Spread_ICDF       : constant Ranges.Unsigned_8_Array (0 .. 3) := [25, 23, 2, 0];
   Tapset_ICDF       : constant Ranges.Unsigned_8_Array (0 .. 2) := [2, 1, 0];
   Small_Energy_ICDF : constant Ranges.Unsigned_8_Array (0 .. 2) := [2, 1, 0];

   --  What a band changes between resolution in time and in frequency (§4.3.4.5): by LM, then 4 for short blocks, 2
   --  for the second pair and 1 for the flag of the band.
   Tf_Select_Table : constant array (0 .. 3, 0 .. 7) of Integer :=
     [[0, -1, 0, -1, 0, -1, 0, -1],
      [0, -1, 0, -2, 1, 0, 1, -1],
      [0, -2, 0, -3, 2, 0, 1, -1],
      [0, -2, 0, -3, 3, 0, 1, -1]];

   --  log2 of the band widths in eighths of a bit (logN).
   function Log_N (Band : Natural) return Natural;

   --  The MDCT window (§4.3.7).
   function Window (I : Natural) return Float;

   --  The pulse cache: the offset of the entry of band Band at LM (-1 .. 3, stored shifted by one), the
   --  cached bit costs, and the caps of init_caps.
   function Cache_Index (LM_Plus_1, Band : Natural) return Integer;
   function Cache_Bits (I : Natural) return Natural;
   function Cache_Caps (I : Natural) return Natural;

   --  The number of pulses of pseudo-pulse index I (get_pulses).
   function Get_Pulses (I : Natural) return Natural is
     (if I < 8 then I else (8 + I mod 8) * 2 ** (I / 8 - 1));

   --  log2(Value) with Frac fractional bits, rounded up (log2_frac).
   function Log2_Frac (Value : Interfaces.Unsigned_32; Frac : Natural) return Natural;

end Audiolib.Internal.Opus.CELT_Mode;
