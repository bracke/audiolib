with Ada.Numerics.Long_Elementary_Functions;

package body Audiolib.Internal.WMA_Sound is

   procedure Make_Window (Into : out MDCT.Real_Array) is
      Step : constant Long_Float := Ada.Numerics.Pi / (2.0 * Long_Float (Into'Length));
   begin
      for K in Into'Range loop
         Into (K) := Ada.Numerics.Long_Elementary_Functions.Sin (Step * (Long_Float (K - Into'First) + 0.5));
      end loop;
   end Make_Window;

end Audiolib.Internal.WMA_Sound;
