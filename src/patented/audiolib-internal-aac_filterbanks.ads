--  The complex filterbanks that spectral band replication and parametric stereo work between (ISO/IEC 14496-3 subpart
--  4, 4.6.18): 32 bands of the coded signal in, 64 bands of twice the rate out.
with Audiolib.Internal.MDCT;

package Audiolib.Internal.AAC_Filterbanks is

   subtype Real_Array is MDCT.Real_Array;

   type Complex is record
      Re, Im : Long_Float := 0.0;
   end record;

   function "+" (Left, Right : Complex) return Complex is (Left.Re + Right.Re, Left.Im + Right.Im) with Inline;
   function "-" (Left, Right : Complex) return Complex is (Left.Re - Right.Re, Left.Im - Right.Im) with Inline;
   function "*" (Left, Right : Complex) return Complex is
     (Left.Re * Right.Re - Left.Im * Right.Im, Left.Re * Right.Im + Left.Im * Right.Re) with Inline;
   function "*" (Left : Long_Float; Right : Complex) return Complex is (Left * Right.Re, Left * Right.Im) with Inline;

   --  A frame is up to 32 slots of 32 coded samples. Parametric stereo looks six slots ahead.
   Max_Slots  : constant := 32;
   Look_Ahead : constant := 6;
   Bands      : constant := 64;
   Low_Bands  : constant := 32;

   type Spectrum is array (Natural range 0 .. Max_Slots + Look_Ahead - 1, Natural range 0 .. Bands - 1) of Complex;

   subtype Low_Slot is Real_Array (0 .. Low_Bands - 1);
   subtype Slot_Samples is Real_Array (0 .. Bands - 1);

   --  The prototype filter of both, 640 taps, at a place between two of them.
   function Tap_Between (Place : Long_Float) return Long_Float
     with Pre => Place >= 0.0 and then Place < 640.0;

   --  The memory of the filter that splits.
   type Splitter is private;

   --  Split the next 32 samples, earliest first.
   procedure Split (Item : in out Splitter; Samples : Low_Slot; Re, Im : out Low_Slot);

   --  The same for the next Width samples; bands from Width on are left alone.
   subtype Split_Width is Positive range 16 .. 32 with Static_Predicate => Split_Width in 16 | 24 | 32;
   procedure Split
     (Item : in out Splitter; Width : Split_Width; Samples : Real_Array; Re, Im : in out Low_Slot)
     with Pre => Samples'Length = Width;

   --  The memory of the filter that joins.
   type Joiner is private;

   --  Join slot Slot of Data to the next 64 samples.
   procedure Join (Item : in out Joiner; Data : Spectrum; Slot : Natural; Samples : out Slot_Samples)
     with Pre => Slot < Max_Slots;

   --  The same for a slot on its own.
   type Band_Row is array (Natural range 0 .. Bands - 1) of Complex;
   procedure Join (Item : in out Joiner; Row : Band_Row; Samples : out Slot_Samples);

private

   Taps : constant := 320;
   type Splitter is record
      Past : Real_Array (0 .. Taps - 1) := [others => 0.0];   --  latest first
   end record;

   type Phase_Block is array (0 .. 2 * Bands - 1) of Long_Float;
   type Phase_Blocks is array (0 .. 9) of Phase_Block;
   type Joiner is record
      Blocks : Phase_Blocks := [others => [others => 0.0]];
      Newest : Natural range 0 .. 9 := 0;
   end record;

end Audiolib.Internal.AAC_Filterbanks;
