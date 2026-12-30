with Ada.Command_Line;
with Ada.Directories;
with Ada.Streams;
with Ada.Text_IO;
with Ada.Unchecked_Conversion;
with GNAT.SHA256;
with Interfaces;
with Project_Tools.Processes;
with Audiolib_Fixtures.WMA;
with Audiolib_Tool_Support;

--  The evidence from FFmpeg for Windows Media Audio (docs/TESTING.md). It has FFmpeg encode the project's signal as
--  WMA 1 and 2 into tests/fixtures/oracle/, has it decode those streams and the samples that fetch_vectors fetched, and
--  prints what differs from the table of Audiolib_Fixtures.WMA. With --check it only verifies the digests of the
--  encoded streams. It is run by hand when the cases change, never by the tests.
procedure Make_WMA_Oracle is
   package Processes renames Project_Tools.Processes;
   package WMA renames Audiolib_Fixtures.WMA;
   use type WMA.Case_Kind;
   use Interfaces;
   use type Ada.Streams.Stream_Element_Offset;

   Target   : constant String := Audiolib_Tool_Support.Root & "/" & WMA.Directory;
   Samples  : constant String := Audiolib_Tool_Support.Root & "/" & WMA.Sample_Directory;
   Scratch  : constant String := Audiolib_Tool_Support.Root & "/tests/fixtures/generated";
   Check    : constant Boolean :=
     Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--check";
   Failures : Natural := 0;

   function To_Float is new Ada.Unchecked_Conversion (Unsigned_32, IEEE_Float_32);

   procedure Fail (Text : String) is
   begin
      Ada.Text_IO.Put_Line ("make_wma_oracle: " & Text);
      Failures := Failures + 1;
   end Fail;

   procedure Run (Step : String; Items : Processes.Argument_Items) is
      Args : Processes.Argument_Vectors.Vector;
   begin
      for Value of Processes.Argument_Items'
        ([Processes.Argument ("-hide_banner"), Processes.Argument ("-loglevel"), Processes.Argument ("error"),
          Processes.Argument ("-nostdin"), Processes.Argument ("-y"), Processes.Argument ("-i")])
      loop
         Args.Append (Value);
      end loop;
      for Value of Items loop
         Args.Append (Value);
      end loop;
      if Processes.Run_Status (Step, Scratch, Processes.Locate_Command ("ffmpeg"), Args) /= 0 then
         Fail ("FFmpeg failed: " & Step);
      end if;
   end Run;

   function A (Value : String) return Processes.Argument_Items is [1 => Processes.Argument (Value)];

   --  Compare a digest with the table's, or print it.
   procedure Compare (Label, Got, Expected : String) is
   begin
      if Got /= Expected then
         if Check then
            Fail (Label & " differs from the case table");
         else
            Ada.Text_IO.Put_Line (Label & " " & Got);
         end if;
      end if;
   end Compare;

   --  Compare what FFmpeg decoded.
   procedure Handle_Samples (Item : WMA.Case_Info; Path : String) is
      Data   : constant Audiolib_Fixtures.Byte_Array := Audiolib_Tool_Support.Read_Bytes (Path);
      Total  : constant Natural := Data'Length / 4;
      Sum    : WMA.Adder (Total);
      Value  : Unsigned_32;
      Frames : constant String := Natural'Image (Total / Item.Channels);
   begin
      if WMA.Is_Lossless (Item) then
         Compare (Item.Name.all & " samples", Frames & " " & GNAT.SHA256.Digest (Data),
                  Item.Frames'Image & " " & Item.Digest.all);
         return;
      end if;
      for K in 0 .. Total - 1 loop
         Value := 0;
         for B in reverse 0 .. 3 loop
            Value := Shift_Left (Value, 8)
              or Unsigned_32 (Data (Data'First + Ada.Streams.Stream_Element_Offset (4 * K + B)));
         end loop;
         Sum.Add (Long_Float (To_Float (Value)));
      end loop;
      if Total / Item.Channels /= Item.Frames
        or else (for some Q in Sum.Sums'Range => abs (Sum.Sums (Q) - Item.Sums (Q)) > 1.0E-3)
      then
         Ada.Text_IO.Put (Item.Name.all & " sums" & Frames);
         for Quarter of Sum.Sums loop
            Ada.Text_IO.Put (Quarter'Image);
         end loop;
         Ada.Text_IO.New_Line;
      end if;
   end Handle_Samples;

   procedure Handle (Item : WMA.Case_Info) is
      Name   : String renames Item.Name.all;
      Stream : constant String :=
        (case Item.Kind is
            when WMA.Encoded    => Target & "/" & Name,
            when WMA.Sample     => Samples & "/" & Name,
            when WMA.Unfiltered => Scratch & "/voice.wma");
      PCM    : constant String := Scratch & "/wma.pcm";
      use type Processes.Argument_Items;
   begin
      if Item.Kind = WMA.Encoded and then not Check then
         Audiolib_Tool_Support.Write_Bytes (Scratch & "/wma.wav", WMA.Signal_WAV (Item));
         Run ("encode " & Name,
              A (Scratch & "/wma.wav") & A ("-map_metadata") & A ("-1") & A ("-fflags") & A ("+bitexact")
              & A ("-flags:a") & A ("+bitexact") & A ("-c:a")
              & A (if Name (Name'First .. Name'First + 3) = "wma1" then "wmav1" else "wmav2") & A ("-b:a")
              & A (Item.Bit_Rate'Image (2 .. Item.Bit_Rate'Image'Last)) & A ("-f") & A ("asf") & A (Stream));
      elsif Item.Kind /= WMA.Encoded and then Check then
         return;
      elsif Item.Kind = WMA.Unfiltered then
         Audiolib_Tool_Support.Write_Bytes
           (Stream, WMA.Without_Filter (Audiolib_Tool_Support.Read_Bytes (Samples & "/" & Name)));
      end if;
      if not Ada.Directories.Exists (Stream) then
         Fail ("missing " & Stream);
         return;
      end if;
      if Item.Kind = WMA.Encoded then
         Compare (Name, GNAT.SHA256.Digest (Audiolib_Tool_Support.Read_Bytes (Stream)), Item.Digest.all);
      end if;
      if not Check then
         Run ("decode " & Name,
              A (Stream) & A ("-map") & A ("0:a:0") & A ("-f")
              & A (if WMA.Is_Lossless (Item) then "s32le" else "f32le") & A (PCM));
         Handle_Samples (Item, PCM);
      end if;
   end Handle;
begin
   Ada.Directories.Create_Path (Target);
   Ada.Directories.Create_Path (Scratch);
   for Item of WMA.Cases loop
      Handle (Item);
   end loop;
   if Failures > 0 then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   else
      Ada.Text_IO.Put_Line ("make_wma_oracle:" & WMA.Cases'Length'Image & " cases");
   end if;
end Make_WMA_Oracle;
