with Audiolib.Diagnostics;
with Audiolib.Formats;
with Audiolib.Limits;
with Audiolib.Readers;
with Audiolib.Pictures;
with Audiolib.Sources;
with Audiolib.Testing.Support;
with Audiolib_Fixtures;

package body Audiolib.Testing.Test_Foundation is

   use Audiolib.Testing.Support;
   use type Byte_Offset;
   use type Byte_Array;
   use type Audiolib.Diagnostics.Diagnostic_Code;

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M0 foundation"));

   procedure Pictures (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      M : Audiolib.Sources.Memory_Source;
      Tag : constant Byte_Array (1 .. 26) :=
        [73, 68, 51, 3, 0, 0, 0, 0, 0, 16, 65, 80, 73, 67, 0, 0, 0, 6, 0, 0, 0, 0, 3, 0, 42, 43];
      Calls : Natural := 0;
      procedure Read (Data : Byte_Array; Accepted : out Boolean) is
      begin
         Calls := Calls + 1;
         Check (Data = [42, 43], "only encoded image bytes");
         Accepted := True;
      end Read;
   begin
      for I in 0 .. Tag'Last loop
         M.Set (Tag (1 .. I));
         Audiolib.Pictures.Embedded (M, Read'Access);
         Check (Calls = (if I = Tag'Last then 1 else 0), "reject every truncated APIC");
      end loop;
   end Pictures;

   procedure Memory_Sources (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      M    : Audiolib.Sources.Memory_Source;
      Into : Byte_Array (1 .. 4);
      Last : Byte_Offset;
      S    : Status_Code;
   begin
      M.Set ([10, 20, 30, 40, 50, 60]);
      Check (M.Size_Known and then M.Size = 6, "memory size");
      M.Read_At (0, Into, Last, S);
      Check_Status (S, Ok, "full read");
      Check (Last = 4 and then Into = [10, 20, 30, 40], "full read bytes");
      M.Read_At (4, Into, Last, S);
      Check (S = Ok and then Last = 2 and then Into (1 .. 2) = [50, 60], "short read at the end");
      M.Read_At (6, Into, Last, S);
      Check (S = Ok and then Last = 0, "read at the end returns nothing");
      M.Read_At (1_000_000, Into, Last, S);
      Check (S = Ok and then Last = 0, "read past the end returns nothing");
      M.Set ([1 .. 0 => 0]);
      Check (M.Size = 0, "an empty memory source");
   end Memory_Sources;

   procedure File_Sources (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      F    : Audiolib.Sources.File_Source;
      Path : constant String := Scratch_Path ("source.bin");
      Into : Byte_Array (1 .. 3);
      Last : Byte_Offset;
      S    : Status_Code;
   begin
      Write_File (Path, [1, 2, 3, 4, 5]);
      F.Open (Path, S);
      Check_Status (S, Ok, "open a file");
      Check (F.Is_Open and then F.Size_Known and then F.Size = 5, "file size");
      F.Read_At (3, Into, Last, S);
      Check (S = Ok and then Last = 2 and then Into (1 .. 2) = [4, 5], "short file read at the end");
      F.Read_At (9, Into, Last, S);
      Check (S = Ok and then Last = 0, "file read past the end");
      F.Close;
      Check (not F.Is_Open, "closed");
      F.Read_At (0, Into, Last, S);
      Check_Status (S, Io_Error, "a closed file");
      F.Open (Scratch_Path ("missing/none.bin"), S);
      Check_Status (S, Io_Error, "a missing file");
   end File_Sources;

   procedure Failing_Sources (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Wav : constant Byte_Array :=
        Audiolib_Fixtures.WAV_File (2, 8_000, 100, (others => <>));
      Src : aliased Scripted_Source (Wav'Length);
      R   : Audiolib.Readers.Reader;
      S   : Status_Code;
   begin
      Src.Data := Wav;
      Src.Fail_At_Call := 1;
      R.Open (Src'Unchecked_Access, S);
      Check_Status (S, Io_Error, "a source failing at once");
      Check (not R.Is_Open, "a failed open leaves the reader closed");
      Src.Calls := 0;
      Src.Fail_At_Call := 0;
      Src.Hide_Size := True;
      R.Open (Src'Unchecked_Access, S);
      Check_Status (S, Ok, "a source of unknown size");
      Check_Equal (Long_Long_Integer (R.Description.Total_Frames), 100, "frames from the data chunk");
   end Failing_Sources;

   procedure Limit_Validation (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Audiolib.Limits;
      R : Audiolib.Readers.Reader;
      S : Status_Code;
      Wav : constant Byte_Array := Audiolib_Fixtures.WAV_File (1, 8_000, 10, (others => <>));
   begin
      Check (Valid (Default), "the default limits are valid");
      Check (not Valid ((Default with delta Max_Channels => 0)), "zero channels");
      Check (not Valid ((Default with delta Max_Block_Frames => Hard_Max_Block_Frames + 1)), "too large a block");
      Check (not Valid ((Default with delta Max_Input_Bytes => 0)), "zero input bytes");
      R.Open_Memory (Wav, S, (Default with delta Max_Packet_Bytes => 0));
      Check_Status (S, Invalid_Argument, "an invalid limit set");
      R.Open_Memory (Wav, S, (Default with delta Max_Input_Bytes => 16));
      Check_Status (S, Over_Limit, "an input larger than Max_Input_Bytes");
      Check_Diagnostic (R.Diagnostics, Audiolib.Diagnostics.Source_Too_Large, "too large");
   end Limit_Validation;

   procedure Bounded_Diagnostics (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Audiolib.Diagnostics;
      L    : Diagnostic_List;
      Long : constant String (1 .. 400) := [others => 'x'];
      --  "é" is two bytes: a cut after 159 bytes must not split it.
      Accent : constant String := [1 .. 159 => 'a'] & Character'Val (16#C3#) & Character'Val (16#A9#);
   begin
      for I in 1 .. 100 loop
         Add (L, Generic_Malformed, Detail => Long);
      end loop;
      Check_Equal (Long_Long_Integer (L.Count), Long_Long_Integer (Max_Diagnostics), "kept diagnostics");
      Check_Equal (Long_Long_Integer (L.Dropped), 100 - Long_Long_Integer (Max_Diagnostics), "dropped");
      Check_Equal (Long_Long_Integer (L.Items (1).Length), Long_Long_Integer (Max_Detail), "detail length");
      Check_Equal (Long_Long_Integer (Make (Generic_Limit, Detail => Accent).Length), 159, "cut at a boundary");
      Check (Code_Image (Wav_Bad_Chunk) = "wav_bad_chunk" and then Status_Image (Over_Limit) = "over_limit",
             "stable code names");
      Check (Make (Generic_Limit, Offset => 7, Frame => 9).Offset = 7
             and then Make (Generic_Limit, Offset => 7, Frame => 9).Frame = 9, "offset and frame");
   end Bounded_Diagnostics;

   procedure Detection (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Audiolib.Formats;
      function Bytes (Text : String) return Byte_Array is
         Result : Byte_Array (1 .. Text'Length);
      begin
         for I in Text'Range loop
            Result (Byte_Offset (I - Text'First + 1)) := Character'Pos (Text (I));
         end loop;
         return Result;
      end Bytes;
      Seed : Long_Long_Integer := 12345;
   begin
      Check (Detect (Bytes ("RIFF0000WAVEfmt ")) = WAV, "WAV");
      Check (Detect (Bytes ("RF64....WAVEds64")) = RF64, "RF64");
      Check (Detect (Bytes ("BW64....WAVEds64")) = RF64, "BW64");
      Check (Detect (Bytes ("fLaC" & ASCII.NUL)) = FLAC_Stream, "FLAC");
      Check (Detect (Bytes ("OggS" & ASCII.NUL)) = Ogg, "Ogg");
      Check (Detect (Bytes ("FORM....AIFF")) = AIFF, "AIFF");
      Check (Detect (Bytes ("....ftypM4A ")) = MP4_File, "MP4");
      Check (Detect (Bytes ("....ftyp")) = MP4_File, "MP4 at its shortest");
      Check (Detect (Bytes ("....fty")) /= MP4_File, "not MP4 when cut");
      Check (Detect (Bytes ("ID3" & ASCII.EOT & ASCII.NUL)) = MP3_Stream, "ID3");
      Check (Detect ([16#FF#, 16#FB#, 16#90#, 16#64#]) = MP3_Stream, "an MPEG audio header");
      Check (Detect ([16#FF#, 16#FB#, 16#F0#, 16#64#]) = Unknown_Container, "bit rate index 15");
      Check (Detect (Bytes ("RIFF0000AVI LIST")) = Unknown_Container, "RIFF but not WAVE");
      Check (Detect (Bytes ("fLa")) = Unknown_Container, "too short");
      --  An ID3v2 tag in front of a FLAC stream.
      declare
         M      : Audiolib.Sources.Memory_Source;
         Kind   : Container_Kind;
         Start  : Byte_Count;
         S      : Status_Code;
      begin
         M.Set (Bytes ("ID3") & [4, 0, 0, 0, 0, 0, 2] & [0, 0] & Bytes ("fLaC"));
         Detect_Source (M, Kind, Start, S);
         Check (S = Ok and then Kind = FLAC_Stream and then Start = 12, "ID3v2 then FLAC");
      end;
      for Round in 1 .. 2_000 loop
         declare
            Data : Byte_Array (1 .. Byte_Offset (Round mod 40));
         begin
            for B of Data loop
               Seed := (Seed * 1_103_515_245 + 12_345) mod 2 ** 31;
               B := Byte (Seed / 65_536 mod 256);
            end loop;
            if Round mod 3 = 0 and then Data'Length >= 4 then
               Data (1 .. 4) := Bytes ((case Round mod 4 is when 0 => "RIFF", when 1 => "OggS",
                                        when 2 => "fLaC", when others => "ID3 "));
            end if;
            declare
               Ignored : constant Container_Kind := Detect (Data);
               R       : Audiolib.Readers.Reader;
               S       : Status_Code;
            begin
               pragma Unreferenced (Ignored);
               R.Open_Memory (Data, S);
               Check (S /= Ok or else R.Is_Open, "random bytes give a status");
            end;
         end;
      end loop;
   end Detection;

   procedure Images (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for C in Container_Kind loop
         Check (Container_Image (C)'Length > 0, "container image");
      end loop;
      for C in Codec_Id loop
         Check (Codec_Image (C)'Length > 0, "codec image");
      end loop;
      Check (Codec_Image (FLAC) = "flac" and then Container_Image (WAV) = "wav", "image text");
   end Images;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Pictures'Access, "Embedded image bytes and truncated ID3 frames");
      Register_Routine (T, Memory_Sources'Access, "M0-05 memory sources: whole, short and out-of-range reads");
      Register_Routine (T, File_Sources'Access, "M0-05 file sources: open, read, close, missing file");
      Register_Routine (T, Failing_Sources'Access, "M0-05 failing sources and sources of unknown size");
      Register_Routine (T, Limit_Validation'Access, "M0-05 limit validation");
      Register_Routine (T, Bounded_Diagnostics'Access, "M0-05 diagnostics stay bounded");
      Register_Routine (T, Detection'Access, "M0-05 container detection; random bytes never raise");
      Register_Routine (T, Images'Access, "M0-05 stable status, container and codec names");
   end Register_Tests;

end Audiolib.Testing.Test_Foundation;
