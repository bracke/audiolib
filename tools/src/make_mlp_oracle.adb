with Ada.Command_Line;
with Ada.Streams;
with Ada.Text_IO;
with GNAT.SHA256;
with Project_Tools.Processes;
with Audiolib_Fixtures.MLP;
with Audiolib_Tool_Support;

--  The MLP and TrueHD evidence from FFmpeg (docs/TESTING.md). For each case of Audiolib_Fixtures.MLP this has FFmpeg's
--  decoder read the stream, and prints the digests of the stream and of the samples for the case table. With --check it
--  only verifies the digests of the streams, without FFmpeg.
procedure Make_MLP_Oracle is

   use type Ada.Streams.Stream_Element;
   use type Ada.Streams.Stream_Element_Offset;

   package Processes renames Project_Tools.Processes;
   package Coded renames Audiolib_Fixtures.MLP;

   subtype Byte_Array is Audiolib_Fixtures.Byte_Array;

   Scratch  : constant String := Audiolib_Tool_Support.Root & "/tests/fixtures/generated";
   Check    : constant Boolean :=
     Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--check";
   Failures : Natural := 0;

   procedure Compare (Item : Coded.Case_Info) is
      Data : constant Byte_Array := Coded.Stream (Item.Item, Item.Seed, Item.Units);
      Kind : constant String := (if Item.Item.TrueHD then "truehd" else "mlp");
      File : constant String := Scratch & "/mlp_case." & Kind;
      PCM  : constant String := Scratch & "/mlp_case.s32";
      Args : Processes.Argument_Vectors.Vector;

      procedure Add (Value : String) is
      begin
         Args.Append (Processes.Argument (Value));
      end Add;
   begin
      if Check then
         if GNAT.SHA256.Digest (Data) /= Item.Digest.all then
            Ada.Text_IO.Put_Line ("make_mlp_oracle: the stream " & Item.Name.all & " has another digest");
            Failures := Failures + 1;
         end if;
         return;
      end if;
      Audiolib_Tool_Support.Write_Bytes (File, Data);
      Add ("-hide_banner");
      Add ("-loglevel");
      Add ("error");
      Add ("-cpuflags");
      Add ("0");
      Add ("-y");
      Add ("-f");
      Add (Kind);
      Add ("-i");
      Add (File);
      Add ("-f");
      Add ("s32le");
      Add ("-c:a");
      Add ("pcm_s32le");
      Add (PCM);
      if Processes.Run_Status ("decode " & Item.Name.all, Scratch, Processes.Locate_Command ("ffmpeg"), Args) /= 0 then
         Ada.Text_IO.Put_Line ("make_mlp_oracle: FFmpeg could not decode " & Item.Name.all);
         Failures := Failures + 1;
         return;
      end if;
      declare
         Sound : Byte_Array := Audiolib_Tool_Support.Read_Bytes (PCM);
         Want  : constant Natural := 4 * Item.Item.Channels * Coded.Frames (Item.Item, Item.Units);
      begin
         if Coded.Bits (Item.Item) = 20 then
            --  FFmpeg gives 24 bits. The lowest four of 20-bit sound are zero, but not in random streams.
            for K in Sound'Range loop
               if (K - Sound'First) mod 4 = 1 then
                  Sound (K) := Sound (K) / 16 * 16;
               end if;
            end loop;
         end if;
         Ada.Text_IO.Put_Line (Item.Name.all & " " & GNAT.SHA256.Digest (Data) & " " & GNAT.SHA256.Digest (Sound));
         if Sound'Length /= Want then
            Ada.Text_IO.Put_Line ("make_mlp_oracle: FFmpeg gives" & Sound'Length'Image & " bytes, not" & Want'Image);
            Failures := Failures + 1;
         end if;
      end;
   end Compare;
begin
   for Item of Coded.Cases loop
      Compare (Item);
   end loop;
   if Failures > 0 then
      Ada.Text_IO.Put_Line ("make_mlp_oracle:" & Failures'Image & " failures");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Make_MLP_Oracle;
