with Audiolib.Internal.MDCT;

--  Sound at another sample rate: every new sample is a weighted sum of the old ones around its time, the weights being
--  a sine quotient under a window. Frequencies that the slower rate cannot hold are taken out.
package Audiolib.Internal.Resampling is

   subtype Real_Array is MDCT.Real_Array;

   --  One channel.
   type Converter is private;

   procedure Start (Item : out Converter; From, To : Positive);

   --  How many samples there are at the new rate for Count at the old one, rounded up.
   function Converted (Item : Converter; Count : Long_Long_Integer) return Long_Long_Integer;

   --  Take Input, which follows what was given before, and give the samples that can be told by now. They go to Output
   --  up to Last; it has to have room for Most_Output (Item, Input'Length).
   procedure Convert (Item : in out Converter; Input : Real_Array; Output : in out Real_Array; Last : out Integer);

   function Most_Output (Item : Converter; Count : Natural) return Natural;

   --  The silence to give after the last sample so that all of the sound comes out.
   function Tail (Item : Converter) return Natural;

private

   Reach : constant := 24;           --  the zeros of the sine quotient on each side
   Steps : constant := 512;          --  the table's entries between two of them
   Room  : constant := 16_384;

   subtype History is Real_Array (0 .. Room - 1);

   type Converter is record
      From, To : Positive := 48_000;
      Cut      : Long_Float := 1.0;             --  the highest frequency kept, of half the old rate
      Side     : Positive := Reach;             --  the old samples on each side
      Held     : History := [others => 0.0];
      Count    : Natural := 0;                  --  samples in Held
      First    : Long_Long_Integer := 0;        --  the number of the first one in it
      Next     : Long_Long_Integer := 0;        --  the number of the next new sample
   end record;

end Audiolib.Internal.Resampling;
