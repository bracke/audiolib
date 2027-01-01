with Audiolib.Internal.DTS_Express_Tables;

package body Audiolib.Fixture_Express_Codes is

   function Express_Code
     (From : Audiolib_Fixtures.DTS_Express.Book; Number : Positive) return Audiolib_Fixtures.DTS_Express.Code_Row
   is
      package E renames Audiolib.Internal.DTS_Express_Tables;
      package F renames Audiolib_Fixtures.DTS_Express;

      function Row (Table : E.Code_Book) return F.Code_Row is
        (if Number > Table'Length then (others => <>)
         else (Value  => Table (Number).Value, Length => Table (Number).Length, Beyond => Table (Number).Beyond));
   begin
      return
        (case From is
            when F.Group_0          => Row (E.Group_0),
            when F.Group_1          => Row (E.Group_1),
            when F.Group_2          => Row (E.Group_2),
            when F.Group_3          => Row (E.Group_3),
            when F.Group_4          => Row (E.Group_4),
            when F.Tone_Scale       => Row (E.Tone_Scale),
            when F.Amplitude_Change => Row (E.Amplitude_Change),
            when F.Phase_Change     => Row (E.Phase_Change),
            when F.First_Residue    => Row (E.First_Residue),
            when F.Residue_Distance => Row (E.Residue_Distance),
            when F.Residue_Scale    => Row (E.Residue_Scale),
            when F.Average_Grid     => Row (E.Average_Grid),
            when F.Stereo_Grid      => Row (E.Stereo_Grid),
            when F.Second_Grid      => Row (E.Second_Grid),
            when F.Third_Grid       => Row (E.Third_Grid),
            when F.Samples          => Row (E.Samples));
   end Express_Code;

end Audiolib.Fixture_Express_Codes;
