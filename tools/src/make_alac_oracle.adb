with Ada.Command_Line;
with Ada.Directories;
with Ada.Streams;
with Ada.Strings.Unbounded;
with Ada.Text_IO;
with Interfaces;
with GNAT.SHA256;
with Project_Tools.Processes;
with Audiolib_Fixtures.ALAC;
with Audiolib_Tool_Support;

--  The ALAC evidence from FFmpeg (docs/TESTING.md). For each case of Audiolib_Fixtures.ALAC this writes its packets
--  into a Core Audio file, has FFmpeg's decoder read it and compares the samples with the signal, exactly; then it
--  prints the digest of the packets for the case table. For each file of the file table it has FFmpeg's encoder write
--  the signal, and prints size and digest. With --check it only verifies the committed files against the table. It
--  is run by hand when the cases change, never by the tests; FFmpeg is not needed otherwise.
procedure Make_ALAC_Oracle is
   use Ada.Strings.Unbounded;
   use Interfaces;
   use type Ada.Streams.Stream_Element_Array;
   package Processes renames Project_Tools.Processes;
   package ALAC renames Audiolib_Fixtures.ALAC;
   subtype Byte_Array is Audiolib_Fixtures.Byte_Array;
   function A (Value : String) return Unbounded_String renames Processes.Argument;

   Target   : constant String := Audiolib_Tool_Support.Root & "/" & ALAC.Directory;
   Scratch  : constant String := Audiolib_Tool_Support.Root & "/tests/fixtures/generated";
   Check    : constant Boolean :=
     Ada.Command_Line.Argument_Count = 1 and then Ada.Command_Line.Argument (1) = "--check";
   Failures : Natural := 0;

   function Image (N : Integer) return String is (Audiolib_Tool_Support.Image (Long_Long_Integer (N)));

   function FFmpeg (Step : String; Items : Processes.Argument_Vectors.Vector) return Boolean is
     (Processes.Run_Status (Step, Scratch, Processes.Locate_Command ("ffmpeg"), Items) = 0);

   procedure Fail (Message : String) is
   begin
      Ada.Text_IO.Put_Line ("make_alac_oracle: " & Message);
      Failures := Failures + 1;
   end Fail;

   --  The signal as FFmpeg stores it: 32-bit little-endian, left-justified, interleaved in channel mask order.
   function Interleaved (Channels, Bits, Frames : Positive) return Byte_Array is
      B : Audiolib_Fixtures.Builder;
   begin
      for N in 0 .. Frames - 1 loop
         for Rank in 1 .. Channels loop
            for C in 1 .. Channels loop
               if ALAC.Mask_Order (Channels, C) = Rank then
                  B.U32_LE (Unsigned_32'Mod (ALAC.Signal (C, N, Bits) * 2 ** (32 - Bits)));
               end if;
            end loop;
         end loop;
      end loop;
      return B.To_Array;
   end Interleaved;

   procedure Start (Args : in out Processes.Argument_Vectors.Vector) is
   begin
      Args.Append (A ("-hide_banner"));
      Args.Append (A ("-loglevel"));
      Args.Append (A ("error"));
      Args.Append (A ("-y"));
   end Start;

   procedure Confirm (Item : ALAC.Case_Info) is
      Stream  : constant String := Scratch & "/alac_case.caf";
      PCM     : constant String := Scratch & "/alac_case.s32";
      Args    : Processes.Argument_Vectors.Vector;
      Packets : Audiolib_Fixtures.Builder;
   begin
      Audiolib_Tool_Support.Write_Bytes (Stream, ALAC.Case_File (Item));
      Start (Args);
      Args.Append (A ("-i"));
      Args.Append (A (Stream));
      Args.Append (A ("-f"));
      Args.Append (A ("s32le"));
      Args.Append (A (PCM));
      if not FFmpeg ("decode " & Item.Name.all, Args) then
         Fail ("FFmpeg could not decode " & Item.Name.all);
         return;
      elsif Audiolib_Tool_Support.Read_Bytes (PCM)
        /= Interleaved (Item.Shape.Channels, Item.Shape.Bits, ALAC.Case_Frames (Item))
      then
         Fail ("FFmpeg decodes other samples of " & Item.Name.all);
         return;
      end if;
      for K in 1 .. ALAC.Case_Packets loop
         Packets.Bytes (ALAC.Case_Packet (Item, K));
      end loop;
      Ada.Text_IO.Put_Line
        (Item.Name.all & " " & GNAT.SHA256.Digest (Packets.To_Array)
         & (if GNAT.SHA256.Digest (Packets.To_Array) = Item.Digest.all then "" else "  (differs from the case table)"));
   end Confirm;

   procedure Encode (Item : ALAC.File_Info) is
      PCM  : constant String := Scratch & "/alac_signal.s32";
      Args : Processes.Argument_Vectors.Vector;

      procedure Add (Value : String) is
      begin
         Args.Append (A (Value));
      end Add;
   begin
      Audiolib_Tool_Support.Write_Bytes (PCM, Interleaved (Item.Channels, Item.Bits, Item.Frames));
      Start (Args);
      Add ("-f"); Add ("s32le"); Add ("-ar"); Add (Image (Item.Rate));
      Add ("-ch_layout"); Add (case Item.Channels is when 1 => "mono", when 2 => "stereo", when others => "5.1");
      Add ("-i"); Add (PCM); Add ("-c:a"); Add ("alac");
      Add ("-sample_fmt"); Add (if Item.Bits = 16 then "s16p" else "s32p");
      Add ("-fflags"); Add ("+bitexact"); Add ("-flags:a"); Add ("+bitexact");
      Add (Target & "/" & Item.Name.all);
      if not FFmpeg ("encode " & Item.Name.all, Args) then
         Fail ("FFmpeg could not write " & Item.Name.all);
      end if;
   end Encode;
begin
   if not Check then
      Ada.Directories.Create_Path (Target);
      Ada.Directories.Create_Path (Scratch);
      for Item of ALAC.Cases loop
         Confirm (Item);
      end loop;
   end if;
   for Item of ALAC.Files loop
      if not Check then
         Encode (Item);
      end if;
      if not Ada.Directories.Exists (Target & "/" & Item.Name.all) then
         Fail ("missing " & Item.Name.all);
      else
         declare
            Data : constant Byte_Array := Audiolib_Tool_Support.Read_Bytes (Target & "/" & Item.Name.all);
            Got  : constant String := GNAT.SHA256.Digest (Data);
            Same : constant Boolean := Got = Item.Digest.all and then Data'Length = Item.Size;
         begin
            Ada.Text_IO.Put_Line (Item.Name.all & " " & Image (Data'Length) & " " & Got
                                  & (if Same then "" else "  (differs from the file table)"));
            if Check and then not Same then
               Failures := Failures + 1;
            end if;
         end;
      end if;
   end loop;
   if Failures > 0 then
      Ada.Text_IO.Put_Line ("make_alac_oracle:" & Failures'Image & " failures");
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Make_ALAC_Oracle;
