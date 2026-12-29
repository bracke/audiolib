with Audiolib.Internal.AAC_Band_Layouts;
with Audiolib.Internal.AAC_Filterbanks;

--  The harmonic transposer of Unified Speech and Audio Coding (ISO/IEC 23003-3, 7.5.4): the bands above the coded ones
--  made by stretching the coded signal two, three and four times in frequency, so that overtones stay in tune.
package Audiolib.Internal.USAC_Transposer is

   use AAC_Band_Layouts;
   use AAC_Filterbanks;

   --  A frame has up to 64 slots.
   Max_Slots : constant := 64;
   type Low_Rows is array (Natural range <>, Natural range <>) of Complex;
   type Full_Rows is array (Natural range <>) of Band_Row;

   --  The band where each stretch begins, the last being the end; zero where there is none.
   type Edge_List is array (0 .. 5) of Band_Border;

   --  The edges for a layout. Quadruple is for output at four times the coded rate, Largest the greatest stretch.
   procedure Find_Edges
     (Bands : Layout; Quadruple : Boolean; Edges : out Edge_List; Largest : out Positive);

   --  What is kept from frame to frame.
   type State is private;

   --  Prepare for a layout and frames of Slots slots, of which Low_Count bands are coded. The signal is kept.
   procedure Set_Layout (Item : in out State; Bands : Layout; Slots, Low_Count : Positive);

   --  Make the slots of a frame, from Data (First_Out) on, out of the coded slots from Low (First) on. Pitch is that of
   --  the signal, or 0.
   procedure Apply
     (Item      : in out State;
      Low       : Low_Rows;
      First     : Natural;
      Pitch     : Natural;
      Data      : in out Full_Rows;
      First_Out : Natural);

private

   Max_Size : constant := 20;                      --  the most bands joined again
   Window   : constant := 13;                      --  slots around one that is stretched
   Middle   : constant := 6;
   Max_In   : constant := Max_Slots / 2 + Window - 1;

   type In_Rows is array (0 .. Max_In - 1) of Band_Row;
   type Out_Rows is array (0 .. 2 * Max_In - 1) of Band_Row;

   --  @field Size The bands joined again, from From on; twice as many come out, twice as narrow.
   --  @field Last_Joined The joined samples of the last slot before.
   --  @field Phases, Past The memory of the two filters, latest first.
   type State is record
      Edges       : Edge_List := [others => 0];
      Largest     : Positive := 4;
      Size        : Positive range 1 .. Max_Size := 4;
      From        : Natural range 0 .. 32 := 0;
      First       : Band_Border := 32;
      Last        : Band_Border := 32;
      Slots       : Positive range 2 .. Max_Slots := 32;
      Quadruple   : Boolean := False;
      Last_Joined : Real_Array (0 .. Max_Size - 1) := [others => 0.0];
      Phases      : Real_Array (0 .. 20 * Max_Size - 1) := [others => 0.0];
      Past        : Real_Array (0 .. 20 * Max_Size - 1) := [others => 0.0];
      Join_Window : Real_Array (0 .. 10 * Max_Size - 1) := [others => 0.0];
      Part_Window : Real_Array (0 .. 20 * Max_Size - 1) := [others => 0.0];
      Input       : In_Rows;
      Output      : Out_Rows;
   end record;

end Audiolib.Internal.USAC_Transposer;
