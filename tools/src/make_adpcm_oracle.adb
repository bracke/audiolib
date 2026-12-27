with Ada.Command_Line;
with Ada.Directories;
with Ada.Streams;
with Ada.Text_IO;
with GNAT.SHA256;
with Project_Tools.Processes;
with Audiolib_Fixtures.ADPCM;
with Audiolib_Tool_Support;

--  The ADPCM evidence from FFmpeg (docs/TESTING.md). For each case of Audiolib_Fixtures.ADPCM this writes its blocks
--  into a file, has FFmpeg's decoder read it and compares the samples with those the fixture computed: exactly for
--  Microsoft ADPCM and ima4, and within Tolerance for IMA ADPCM in WAVE, where FFmpeg multiplies once instead of adding
--  the shifted steps of the IMA document. Then it prints the digest of the blocks for the case table. With --check it
--  only verifies the digests, without FFmpeg.
procedure Make_ADPCM_Oracle is

   use type Ada.Streams.Stream_Element_Offset;
   use type Audiolib_Fixtures.ADPCM.Variant;

   package Processes renames Project_Tools.Processes;
   package ADPCM renames Audiolib_Fixtures.ADPCM;

   subtype Byte_Array is Audiolib_Fixtures.Byte_Array;

   Tolerance : constant := 64;

   Scratch  : constant String := Audiolib_Tool_Support.Root & "/tests/fixtures/generated";
   Check    : constant Boolean :=
     Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--check";
   Failures : Natural := 0;

   procedure Fail (Message : String) is
   begin
      Ada.Text_IO.Put_Line ("make_adpcm_oracle: " & Message);
      Failures := Failures + 1;
   end Fail;

   procedure Compare (Item : ADPCM.Case_Info) is
      Stream  : constant String :=
        Scratch & "/adpcm_case" & (if Item.Shape.Kind = ADPCM.QuickTime then ".caf" else ".wav");
      PCM     : constant String := Scratch & "/adpcm_case.s16";
      Frames  : constant Positive := Item.Shape.Blocks * ADPCM.Block_Frames (Item.Shape);
      Args    : Processes.Argument_Vectors.Vector;
      Blocks  : Audiolib_Fixtures.Builder;
      Samples : ADPCM.Sample_Array (1 .. Item.Shape.Channels, 0 .. Frames - 1);
      Largest : Natural := 0;

      procedure Add (Value : String) is
      begin
         Args.Append (Processes.Argument (Value));
      end Add;
   begin
      ADPCM.Write (Item.Shape, Blocks, Samples);
      Audiolib_Tool_Support.Write_Bytes (Stream, ADPCM.File (Item.Shape));
      Add ("-hide_banner");
      Add ("-loglevel");
      Add ("error");
      Add ("-y");
      Add ("-i");
      Add (Stream);
      Add ("-f");
      Add ("s16le");
      Add (PCM);
      if Processes.Run_Status ("decode " & Item.Name.all, Scratch, Processes.Locate_Command ("ffmpeg"), Args) /= 0 then
         Fail ("FFmpeg could not decode " & Item.Name.all);
         return;
      end if;
      declare
         Got   : constant Byte_Array := Audiolib_Tool_Support.Read_Bytes (PCM);
         Place : Ada.Streams.Stream_Element_Offset := Got'First;
         Value : Integer;
      begin
         if Got'Length /= 2 * Frames * Item.Shape.Channels then
            Fail ("FFmpeg gives another number of samples for " & Item.Name.all);
            return;
         end if;
         for N in 0 .. Frames - 1 loop
            for C in 1 .. Item.Shape.Channels loop
               Value := Integer (Got (Place)) + 256 * Integer (Got (Place + 1));
               Place := Place + 2;
               if Value > 32_767 then
                  Value := Value - 65_536;
               end if;
               Largest := Natural'Max (Largest, abs (Value - Integer (Samples (C, N))));
            end loop;
         end loop;
      end;
      Ada.Text_IO.Put_Line (Item.Name.all & ": largest difference" & Largest'Image);
      if Largest > (if Item.Shape.Kind = ADPCM.DVI then Tolerance else 0) then
         Fail ("FFmpeg gives other samples for " & Item.Name.all);
      end if;
   end Compare;
begin
   if not Check then
      Ada.Directories.Create_Path (Scratch);
   end if;
   for Item of ADPCM.Cases loop
      if not Check then
         Compare (Item);
      end if;
      declare
         Digest : constant String := GNAT.SHA256.Digest (ADPCM.Blocks (Item.Shape));
      begin
         if Digest /= Item.Digest.all then
            Fail (Item.Name.all & " has the digest " & Digest);
         end if;
      end;
   end loop;
   if Failures > 0 then
      Ada.Text_IO.Put_Line ("make_adpcm_oracle:" & Failures'Image & " failures");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   else
      Ada.Text_IO.Put_Line ("make_adpcm_oracle: every case as recorded");
   end if;
end Make_ADPCM_Oracle;
