package body Audiolib.Internal.Encoders is

   procedure Continue
     (Item : in out Sound_Encoder; Final : Boolean; Output : in out Bit_Writers.Writer; Done : out Boolean)
   is
      pragma Unreferenced (Item, Final, Output);
   begin
      Done := True;
   end Continue;

end Audiolib.Internal.Encoders;
