with Ada.Finalization;

--  The inverse modified discrete cosine transform of Vorbis I §1.3.2 and §4.3.7, in double precision:
--
--     y (n) = sum over k in 0 .. N/2 - 1 of X (k) * cos (2 pi / N * (n + 1/2 + N/4) * (k + 1/2)),
--     n in 0 .. N - 1,
--
--  for block sizes N that are powers of two from 64 to 16384, 240 and 1920 for AAC with 960-line frames, and three
--  times a power of two from 96 to 3072 for USAC. It is computed from a DCT-IV of size N/2, which the
--  output's symmetries give, and the DCT-IV from a complex FFT of size N/4 with a twiddle before and after it
--  (docs/SPECIFICATION.md derives both steps). Direct evaluates the definition for the tests.
package Audiolib.Internal.MDCT is

   --  Real vectors.
   type Real_Array is array (Integer range <>) of Long_Float;

   --  The tables of one block size.
   type Plan is new Ada.Finalization.Limited_Controlled with private;

   --  Whether N is a block size Vorbis I allows.
   function Valid_Size (N : Natural) return Boolean is
     (N in 64 | 128 | 256 | 512 | 1_024 | 2_048 | 4_096 | 8_192);

   --  Whether N is a block size Prepare accepts: those, 16384 for WMA Pro, and 15 or 3 times a power of two for
   --  AAC.
   function Supported_Size (N : Natural) return Boolean is
     (Valid_Size (N) or else N in 16_384 | 240 | 1_920 or else N in 96 | 192 | 384 | 768 | 1_536 | 3_072);

   --  Prepare Item for block size N.
   procedure Prepare (Item : in out Plan; N : Positive)
     with Pre => Supported_Size (N);

   --  The block size Item was prepared for (0 before Prepare).
   function Size (Item : Plan) return Natural;

   --  The inverse transform of Spectrum (N/2 values) into Output (N values).
   procedure Inverse (Item : Plan; Spectrum : Real_Array; Output : out Real_Array)
     with Pre => Size (Item) > 0 and then Spectrum'Length = Size (Item) / 2
                 and then Output'Length = Size (Item);

   --  The transform that Inverse undoes: X (k) = sum over n in 0 .. N - 1 of x (n) * cos (2 pi / N * (n + 1/2 + N/4)
   --  * (k + 1/2)). Windowed blocks that overlap by half give the sound back times N / 4.
   procedure Forward (Item : Plan; Input : Real_Array; Spectrum : out Real_Array)
     with Pre => Size (Item) > 0 and then Spectrum'Length = Size (Item) / 2
                 and then Input'Length = Size (Item);

   --  The definition, evaluated directly (O (N**2)), for tests.
   procedure Direct (Spectrum : Real_Array; Output : out Real_Array)
     with Pre => Output'Length = 2 * Spectrum'Length;

private

   type Real_Access is access Real_Array;

   type Plan is new Ada.Finalization.Limited_Controlled with record
      N          : Natural := 0;
      Twiddle_Re : Real_Access;   --  exp (-i pi (k + 1/8) / M), k in 0 .. M/2 - 1, M = N/2
      Twiddle_Im : Real_Access;
      Root_Re    : Real_Access;   --  exp (-2 pi i j / (M/2)), j in 0 .. M/4 - 1
      Root_Im    : Real_Access;
   end record;

   overriding procedure Finalize (Item : in out Plan);

   function Size (Item : Plan) return Natural is (Item.N);

end Audiolib.Internal.MDCT;
