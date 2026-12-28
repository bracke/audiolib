with Interfaces;

--  The integer arithmetic of DTS: lossless sound is the difference from a core decoded with exactly these operations,
--  so that every rounding here is part of the format. Samples have 24 bits.
package Audiolib.Internal.DTS_Fixed is

   subtype Number is Interfaces.Integer_32;
   subtype Wide is Interfaces.Integer_64;

   use type Interfaces.Integer_32;
   use type Interfaces.Integer_64;

   type Numbers is array (Natural range <>) of Number;

   --  X kept within 24 bits.
   function Clip (X : Wide) return Number is
     (if X > 2 ** 23 - 1 then 2 ** 23 - 1 elsif X < -2 ** 23 then -2 ** 23 else Number (X));

   --  X kept within 32 bits. Only damaged streams go beyond.
   function Limit (X : Wide) return Number is
     (if X > Wide (Number'Last) then Number'Last elsif X < Wide (Number'First) then Number'First else Number (X));

   --  X / 2 ** Bits, rounded to the nearest and halves up.
   function Rounded (X : Wide; Bits : Natural) return Wide
     with Pre => Bits <= 40 and then abs X < 2 ** 62, Inline;

   --  X / 2 ** Bits, rounded down.
   function Shifted (X : Wide; Bits : Natural) return Wide is
     (if X >= 0 then X / 2 ** Bits else -((2 ** Bits - 1 - X) / 2 ** Bits))
     with Pre => Bits <= 40 and then abs X < 2 ** 62;

   --  A * B / 2 ** Bits, rounded in the same way.
   function Product (A, B : Number; Bits : Natural) return Number is
     (Limit (Rounded (Wide (A) * Wide (B), Bits)));

   --  Quantised sample Value times Step (in units of 2 ** -22) times Factor.
   type Scale is private;
   function Scaling (Step, Factor : Natural) return Scale;
   function Scaled (Value : Number; By : Scale) return Number with Inline;

   --  The number of subbands: 32, or 64 for the doubled sampling rate.
   type Width is (Narrow, Broad);

   --  What the synthesis filter of a channel remembers.
   type Memory is private;

   Silent : constant Memory;

   --  Turn one sample of each subband into as many output samples. Perfect chooses the filter of the 32 subbands.
   procedure Synthesize
     (Past : in out Memory; Bands : Numbers; Kind : Width; Perfect : Boolean; Into : out Numbers)
     with Pre => Bands'First = 0 and then Into'First = 0 and then Into'Length = Bands'Length
                 and then Bands'Length = (if Kind = Narrow then 32 else 64);

   --  Samples K of 0 .. 63 between the low frequency samples: Newest is Recent (0), and Recent (7) the oldest.
   subtype Low_History is Numbers (0 .. 7);
   function Low_Sample (Recent : Low_History; K : Natural) return Number with Pre => K <= 63;

private

   type Scale is record
      Factor : Wide := 0;
      Bits   : Natural range 0 .. 22 := 22;
   end record;

   --  Broad filters use all of it, narrow ones the first half. Start is where the newest values stand.
   type Memory is record
      Values : Numbers (0 .. 1_023) := [others => 0];
      Carry  : Numbers (0 .. 63) := [others => 0];
      Start  : Natural range 0 .. 1_023 := 0;
   end record;

   Silent : constant Memory := (others => <>);

end Audiolib.Internal.DTS_Fixed;
