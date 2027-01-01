with Audiolib.Internal.AAC_Filterbanks;

--  How spectral band replication divides the spectrum: which bands are made, from which they are copied, and which of
--  them share a level, a floor of noise or a limit.
package Audiolib.Internal.AAC_Band_Layouts is

   --  The bands of the output, 0 .. 63; 64 is the end of the last.
   subtype Band_Border is Natural range 0 .. AAC_Filterbanks.Bands;
   subtype Band is Band_Border range 0 .. AAC_Filterbanks.Bands - 1;
   Max_Steps : constant := 56;
   type Border_List is array (0 .. Max_Steps) of Band_Border;

   --  A layout has room for this many copied pieces, floors of noise and groups of bands.
   Max_Patches : constant := 6;
   Max_Floors  : constant := 5;
   type Patch_List is array (1 .. Max_Patches) of Band_Border;

   --  How the bands are laid out.
   --  @field First The first band made, and Width how many there are.
   --  @field Lowest The first band that may be made; those below are copied from.
   --  @field Fine, Coarse, Floors, Limits The borders of the groups of bands that share a level (finely or coarsely
   --  resolved), a noise floor, or a limit of the gain.
   --  @field Patches The pieces copied: how many bands from which one on.
   type Layout is record
      First        : Band_Border := 32;
      Width        : Band_Border := 0;
      Lowest       : Band_Border := 32;
      Fine         : Border_List := [others => 0];
      Fine_Count   : Natural range 0 .. Max_Steps := 0;
      Coarse       : Border_List := [others => 0];
      Coarse_Count : Natural range 0 .. Max_Steps := 0;
      Floors       : Border_List := [others => 0];
      Floor_Count  : Natural range 0 .. 5 := 0;
      Limits       : Border_List := [others => 0];
      Limit_Count  : Natural range 0 .. Max_Steps := 0;
      Patches      : Natural range 0 .. Max_Patches := 0;
      Patch_Size   : Patch_List := [others => 0];
      Patch_From   : Patch_List := [others => 0];
   end record;

   --  What the header of a payload says.
   type Header is record
      Coarse_Levels : Boolean := False;
      Start_Code    : Natural range 0 .. 15 := 0;
      Stop_Code     : Natural range 0 .. 15 := 0;
      Skipped       : Natural range 0 .. 15 := 0;
      Scale         : Natural range 0 .. 3 := 2;
      Altered       : Boolean := True;
      Floor_Density : Natural range 0 .. 3 := 2;
      Limit_Density : Natural range 0 .. 3 := 2;
      Limit_Gain    : Natural range 0 .. 3 := 2;
      Each_Band     : Boolean := True;
      Sudden        : Boolean := True;
   end record;

   --  Which rates, widths and steps are allowed: those of AAC, or of Unified Speech and Audio Coding, which has rules
   --  of its own for output at four times the coded rate.
   type Rule_Set is (AAC, Unified, Unified_Quadruple);

   --  Lay out the bands as Head says, for output of Rate samples a second. Not Valid when it asks for something
   --  impossible.
   procedure Make_Layout (Head : Header; Rate : Positive; Rules : Rule_Set; Item : out Layout; Valid : out Boolean);

   --  Where the gain is limited together: the coarse borders and those of the patches, thinned out.
   procedure Make_Limits (Item : in out Layout; Density : Natural);

end Audiolib.Internal.AAC_Band_Layouts;
