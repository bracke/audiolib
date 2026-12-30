with Audiolib.Internal.MDCT;

--  A model of hearing for the lossy encoders: how much noise a sound hides in each band of its spectrum.
package Audiolib.Internal.Encoders.Hearing is

   subtype Real_Array is MDCT.Real_Array;

   --  The place of a frequency on the scale of hearing, 0 to about 24.
   function Bark (Frequency : Long_Float) return Long_Float;

   --  The energy of a line, of a spectrum of Lines lines, that is just heard in silence. The loudest sound a sample
   --  can hold is taken to be 96 decibels loud; a full-scale line has about Lines ** 2 * Full ** 2.
   function Silence (Frequency : Long_Float; Lines : Positive; Full : Long_Float) return Long_Float;

   --  The bands of a spectrum, all arrays with the bounds of Energy.
   --  Energy is that of the lines, Logs the sum of the natural logarithms of each line's, Widths their number, Middles
   --  the frequency in the middle, Quiet the energy that is heard in silence. Allowed becomes the noise that is
   --  hidden, Flat whether the band sounds like noise itself.
   type Flags is array (Integer range <>) of Boolean;
   procedure Hide
     (Energy, Logs, Widths, Middles, Quiet : Real_Array;
      Allowed                              : out Real_Array;
      Flat                                 : out Flags)
     with Pre => Logs'First = Energy'First and then Logs'Last = Energy'Last and then Widths'First = Energy'First
       and then Widths'Last = Energy'Last and then Middles'First = Energy'First and then Middles'Last = Energy'Last
       and then Quiet'First = Energy'First and then Quiet'Last = Energy'Last and then Allowed'First = Energy'First
       and then Allowed'Last = Energy'Last and then Flat'First = Energy'First and then Flat'Last = Energy'Last;

   --  Finds sudden rises in a channel, in parts of 128 samples.
   Part_Length : constant := 128;
   type Listener is record
      Level : Long_Float := 0.0;    --  the running energy that a part is compared with
      High  : Long_Float := 0.0;    --  the state of a high pass
      Last  : Long_Float := 0.0;
   end record;

   --  Whether Part, the next samples, rises suddenly. Full scale is 1.0.
   procedure Follow (Item : in out Listener; Part : Real_Array; Sudden : out Boolean);

end Audiolib.Internal.Encoders.Hearing;
