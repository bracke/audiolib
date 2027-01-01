package body Audiolib.Internal.AMR_Wideband is

   procedure Start (Item : out State; Passed : Natural := 0) is
      pragma Unreferenced (Passed);
   begin
      Item := (null record);
   end Start;

   procedure Decode
     (Item   : in out State;
      Kind   : Frame_Kind;
      Intact : Boolean;
      Data   : Byte_Array;
      Output : out Words)
   is
      pragma Unreferenced (Item, Kind, Intact, Data);
   begin
      Output := [others => 0];
   end Decode;

end Audiolib.Internal.AMR_Wideband;
