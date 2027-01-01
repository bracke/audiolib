with Ada.Directories;
with Ada.Unchecked_Conversion;
with Ada.Streams.Stream_IO;
with GNAT.SHA256;
with Interfaces;
with Audiolib.Buffers;
with Audiolib.Decoders;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Limits;
with Audiolib.Readers;
with Audiolib.Testing.Support;
with Audiolib_Fixtures.ADPCM;
with Audiolib_Fixtures.External;
with Audiolib_Fixtures.Lossless;

package body Audiolib.Testing.Test_Lossless is

   use Audiolib.Testing.Support;
   use Interfaces;
   use type Audiolib.Descriptions.Sample_Kind;
   use type Audiolib_Fixtures.ADPCM.Variant;
   use type Byte;
   use type Byte_Array;
   use type Byte_Offset;

   package Coded renames Audiolib_Fixtures.Lossless;
   package DG renames Audiolib.Diagnostics;
   package X renames Audiolib_Fixtures.External;

   Default : Audiolib.Limits.Limits renames Audiolib.Limits.Default;

   function Name (T : Test) return AUnit.Message_String is
     (AUnit.Format ("M16 TTA, WavPack, AIFF, AU, RF64 and Wave64"));

   function In_Tests (Path : String) return String is
     (if Ada.Directories.Exists (Path) then Path else Path (Path'First + 6 .. Path'Last));

   function Directory return String is (In_Tests ("tests/fixtures/external/" & X.Lossless_Directory));

   function Load (Path : String) return Byte_Array is
      use Ada.Streams.Stream_IO;
      File : File_Type;
   begin
      Open (File, In_File, Path, Form => "shared=no");
      declare
         Result : Byte_Array (1 .. Byte_Offset (Size (File)));
         Last   : Byte_Offset;
      begin
         Read (File, Result, Last);
         Close (File);
         return Result (1 .. Last);
      end;
   end Load;

   --  The value of a tag, or nothing.
   function Tag_Value (Info : Audiolib.Descriptions.Description; Name : String) return String is
   begin
      for Item of Info.Tags loop
         if Audiolib.Descriptions.Name (Item) = Name then
            return Audiolib.Descriptions.Value (Item);
         end if;
      end loop;
      return "";
   end Tag_Value;

   --  Whether the frames of B are those of the TTA stream from First on.
   function Same (B : Audiolib.Buffers.Buffer; Item : Coded.TTA_Shape; First : Natural) return Boolean is
     (B.Channels = Item.Channels and then First + B.Frames <= Item.Frames
      and then (for all C in 1 .. B.Channels =>
                  (for all N in 0 .. B.Frames - 1 =>
                     Integer_64 (B.Integer_Sample (C, N)) = Coded.TTA_Sample (Item, C, First + N))));

   --  Whether two files give the same sound.
   procedure Check_Same_Sound (Got, Want : Byte_Array; Kind : Container_Kind; Message : String) is
      A, B   : Audiolib.Readers.Reader;
      BA, BB : Audiolib.Buffers.Buffer;
      SA, SB : Status_Code;
   begin
      A.Open_Memory (Got, SA);
      B.Open_Memory (Want, SB);
      Check (SA = Ok and then SB = Ok, Message & ": opens: " & SA'Image & " " & SB'Image);
      Check (A.Description.Container = Kind and then A.Description.Codec = B.Description.Codec
             and then A.Description.Sample_Rate = B.Description.Sample_Rate
             and then A.Description.Channels = B.Description.Channels
             and then A.Description.Kind = B.Description.Kind
             and then A.Description.Bits_Per_Sample = B.Description.Bits_Per_Sample
             and then A.Description.Total_Frames = B.Description.Total_Frames, Message & ": the description");
      for Round in 1 .. 2 loop
         loop
            A.Read (BA, 700, SA);
            B.Read (BB, 700, SB);
            Check (SA = SB and then BA.Frames = BB.Frames, Message & ": the lengths");
            exit when SA /= Ok;
            for C in 1 .. BA.Channels loop
               for N in 0 .. BA.Frames - 1 loop
                  Check ((if BA.Kind = Audiolib.Descriptions.Integer_Samples
                          then BA.Integer_Sample (C, N) = BB.Integer_Sample (C, N)
                          else BA.Float_Sample (C, N) = BB.Float_Sample (C, N)), Message & ": the samples");
               end loop;
            end loop;
         end loop;
         A.Seek (A.Description.Total_Frames / 3, SA);
         B.Seek (B.Description.Total_Frames / 3, SB);
      end loop;
   end Check_Same_Sound;

   ------------------------------------------------------------------------------------------------------------
   --  M16-01

   procedure TTA_Streams (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S      : Status_Code;
      B      : Audiolib.Buffers.Buffer;
      R      : Audiolib.Readers.Reader;
      D      : Audiolib.Decoders.Decoder;
      Config : Audiolib.Decoders.Configuration;
      Diags  : DG.Diagnostic_List;
   begin
      for Item of Coded.Cases loop
         declare
            Shape : Coded.TTA_Shape renames Item.Shape;
            File  : constant Byte_Array := Coded.TTA_File (Shape);
            First : Natural := 0;
            Step  : Positive := 1;
         begin
            Check (GNAT.SHA256.Digest (File) = Item.Digest.all, Item.Name.all & ": the file FFmpeg confirmed, not "
                   & GNAT.SHA256.Digest (File));
            R.Open_Memory (File, S);
            Check_Status (S, Ok, Item.Name.all);
            Check (R.Description.Container = TTA_File and then R.Description.Codec = TTA
                   and then R.Description.Total_Known and then R.Description.Seekable
                   and then R.Description.Total_Frames = Frame_Count (Shape.Frames)
                   and then R.Description.Sample_Rate = Shape.Rate and then R.Description.Channels = Shape.Channels
                   and then R.Description.Bits_Per_Sample = Shape.Bits, Item.Name.all & ": the description");
            loop
               R.Read (B, Step, S);
               exit when S = End_Of_Stream;
               Check (S = Ok and then B.Frames in 1 .. Step and then Same (B, Shape, First),
                      Item.Name.all & ": from" & First'Image);
               First := First + B.Frames;
               Step := Step mod 1_700 + 13;
            end loop;
            Check_Equal (Long_Long_Integer (First), Long_Long_Integer (Shape.Frames), Item.Name.all & ": the length");
            for K in 0 .. 12 loop
               First := (K * 7_919) mod Shape.Frames;
               R.Seek (Frame_Count (First), S);
               R.Read (B, 90, S);
               Check (S = Ok and then Same (B, Shape, First), Item.Name.all & ": after a seek to" & First'Image);
            end loop;
            R.Seek (Frame_Count (Shape.Frames), S);
            R.Read (B, 1, S);
            Check_Status (S, End_Of_Stream, Item.Name.all & ": the end");
            R.Seek (Frame_Count (Shape.Frames) + 1, S);
            Check_Status (S, Invalid_Argument, Item.Name.all & ": behind the end");
            --  The packets as Matroska has them, last to first. The length of the last is not known: the bits that
            --  fill up its last byte may give up to seven more samples, of silence before the predictors.
            Audiolib.Decoders.From_Container
              ("A_TTA1", [1 .. 0 => 0], Shape.Rate, Shape.Channels, Shape.Bits, Config, Diags, S);
            Check (S = Ok and then Config.Codec = TTA, Item.Name.all & ": the identifier");
            D.Configure (Config, S);
            Check (S = Ok and then D.Description.Bits_Per_Sample = Shape.Bits, Item.Name.all & ": the packets");
            for K in reverse 0 .. (Shape.Frames - 1) / Coded.TTA_Block (Shape) loop
               D.Decode (Coded.TTA_Packet (Shape, K), B, S);
               declare
                  First : constant Natural := K * Coded.TTA_Block (Shape);
                  Count : constant Positive := Positive'Min (Shape.Frames - First, Coded.TTA_Block (Shape));
               begin
                  Check (S = Ok and then B.Channels = Shape.Channels
                         and then B.Frames in Count .. Positive'Min (Count + 7, Coded.TTA_Block (Shape)),
                         Item.Name.all & ": the length of packet" & K'Image & " " & S'Image);
                  B.Set_Frames (Count);
                  Check (Same (B, Shape, First), Item.Name.all & ": packet" & K'Image);
               end;
            end loop;
         end;
      end loop;
   end TTA_Streams;

   ------------------------------------------------------------------------------------------------------------
   --  M16-02

   procedure Uncompressed (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S : Status_Code;
      B : Audiolib.Buffers.Buffer;
      R : Audiolib.Readers.Reader;

      --  Check that a file holds the fixture signal.
      procedure Check_Signal
        (File : Byte_Array; Kind : Container_Kind; Channels : Positive; Frames, Bits : Positive; Is_Float : Boolean;
         Message : String)
      is
         First : Natural := 0;
      begin
         R.Open_Memory (File, S);
         Check_Status (S, Ok, Message);
         Check (R.Description.Container = Kind and then R.Description.Codec = PCM
                and then R.Description.Channels = Channels
                and then R.Description.Total_Frames = Frame_Count (Frames)
                and then R.Description.Bits_Per_Sample = Bits
                and then (R.Description.Kind = Audiolib.Descriptions.Float_Samples) = Is_Float,
                Message & ": the description");
         loop
            R.Read (B, 333, S);
            exit when S = End_Of_Stream;
            Check_Status (S, Ok, Message);
            for C in 1 .. Channels loop
               for N in 0 .. B.Frames - 1 loop
                  Check ((if Is_Float
                          then B.Float_Sample (C, N)
                               = Audiolib_Fixtures.Float_Signal (C, First + N, Bits = 32)
                          else Integer_64 (B.Integer_Sample (C, N))
                               = Audiolib_Fixtures.Integer_Signal (C, First + N, Bits)),
                         Message & ": sample" & Natural'Image (First + N));
               end loop;
            end loop;
            First := First + B.Frames;
         end loop;
         Check (First = Frames, Message & ": the length");
         R.Seek (500, S);
         R.Read (B, 1, S);
         Check (S = Ok and then (if Is_Float
                                 then B.Float_Sample (Channels, 0)
                                      = Audiolib_Fixtures.Float_Signal (Channels, 500, Bits = 32)
                                 else Integer_64 (B.Integer_Sample (Channels, 0))
                                      = Audiolib_Fixtures.Integer_Signal (Channels, 500, Bits)),
                Message & ": a seek");
      end Check_Signal;

      type Kind_Info is record
         Kind       : Coded.Text;
         Bits       : Positive;
         Is_Float   : Boolean := False;
         No_Sign    : Boolean := False;
         Big        : Boolean := True;
         Encoding   : Natural := 0;   --  in AU files
      end record;

      Kinds : constant array (Positive range <>) of Kind_Info :=
        [(new String'(""), 8, Encoding => 2, others => <>),
         (new String'(""), 12, others => <>),
         (new String'("NONE"), 16, Encoding => 3, others => <>),
         (new String'("twos"), 16, others => <>),
         (new String'("sowt"), 16, Big => False, others => <>),
         (new String'("sowt"), 24, Big => False, others => <>),
         (new String'("in24"), 24, Encoding => 4, others => <>),
         (new String'("in32"), 32, Encoding => 5, others => <>),
         (new String'(""), 32, others => <>),
         (new String'("raw "), 8, No_Sign => True, others => <>),
         (new String'("fl32"), 32, Is_Float => True, Encoding => 6, others => <>),
         (new String'("FL64"), 64, Is_Float => True, Encoding => 7, others => <>)];

      Laws : constant Byte_Array := [for K in Byte_Offset range 0 .. 255 => Byte (K)];

      --  A WAVE file of one of the two laws.
      function Law_Wave (Tag : Natural) return Byte_Array is
         W : Audiolib_Fixtures.Builder;
      begin
         W.Text ("RIFF");
         W.U32_LE (4 + 24 + 8 + 256);
         W.Text ("WAVEfmt ");
         W.U32_LE (16);
         W.U16_LE (Tag);
         W.U16_LE (1);
         W.U32_LE (22_050);
         W.U32_LE (22_050);
         W.U16_LE (1);
         W.U16_LE (8);
         W.Text ("data");
         W.U32_LE (256);
         W.Bytes (Laws);
         return W.To_Array;
      end Law_Wave;

      type Stream_Info is record
         Name     : Coded.Text;
         Tag      : Positive;
         Channels : Positive;
         Rate     : Positive;
      end record;

      Coded_Streams : constant array (Positive range <>) of Stream_Info :=
        [(new String'("mp3_stereo_44100.mp3"), 16#55#, 2, 44_100),
         (new String'("mp2_stereo_48000.mp2"), 16#50#, 2, 48_000),
         (new String'("ac3_51_48000.ac3"), 16#2000#, 6, 48_000),
         (new String'("dts_22_32000.dts"), 16#2001#, 4, 32_000),
         (new String'("aac_stereo_44100.aac"), 16#FF#, 2, 44_100)];

      --  A stream of the oracle in a WAVE file.
      function Stream_Wave (Item : Stream_Info) return Byte_Array is
         Data : constant Byte_Array := Load (In_Tests ("tests/fixtures/oracle/" & Item.Name.all));
         W    : Audiolib_Fixtures.Builder;
      begin
         W.Text ("RIFF");
         W.U32_LE (4 + 26 + 8 + Data'Length + Data'Length mod 2);
         W.Text ("WAVEfmt ");
         W.U32_LE (18);
         W.U16_LE (Item.Tag);
         W.U16_LE (Item.Channels);
         W.U32_LE (Unsigned_32 (Item.Rate));
         W.U32_LE (16_000);
         W.U16_LE (1);
         W.U16_LE (0);
         W.U16_LE (0);
         W.Text ("data");
         W.U32_LE (Data'Length);
         W.Bytes (Data);
         if Data'Length mod 2 = 1 then
            W.U8 (0);
         end if;
         return W.To_Array;
      end Stream_Wave;

      Rate_44100 : constant Byte_Array := [16#40#, 16#0E#, 16#AC#, 16#44#, 0, 0, 0, 0, 0, 0];
      Rate_22050 : constant Byte_Array := [16#40#, 16#0D#, 16#AC#, 16#44#, 0, 0, 0, 0, 0, 0];
   begin
      for Item of Kinds loop
         for Channels in 1 .. 3 loop
            declare
               Data    : constant Byte_Array := Audiolib_Fixtures.PCM_Packet
                 (Channels, 1_001, (Float_Samples => Item.Is_Float, Unsigned_Samples => Item.No_Sign,
                                    Container => (Item.Bits + 7) / 8 * 8, Valid => Item.Bits, Big_Endian => Item.Big));
               Message : constant String := """" & Item.Kind.all & """" & Item.Bits'Image & Channels'Image;
            begin
               Check_Signal (Coded.AIFF_File (Item.Kind.all, Channels, Item.Bits, 1_001, Data), AIFF, Channels, 1_001,
                             Item.Bits, Item.Is_Float, "AIFF " & Message);
               Check (R.Description.Sample_Rate = 44_100 and then Natural (R.Description.Tags.Length) = 1
                      and then Tag_Value (R.Description, "TITLE") = "A name",
                      "AIFF: the rate and the name");
               if Item.Encoding > 0 then
                  Check_Signal (Coded.AU_File (Item.Encoding, Channels, Data, Channels /= 2, "A note"), AU, Channels,
                                1_001, Item.Bits, Item.Is_Float, "AU " & Message);
                  Check (Tag_Value (R.Description, "COMMENT") = "A note", "AU: the note");
               end if;
            end;
         end loop;
      end loop;
      --  The laws and ima4 as WAVE and Core Audio files have them.
      Check_Same_Sound (Coded.AU_File (27, 1, Laws), Law_Wave (6), AU, "AU A-law");
      Check_Same_Sound (Coded.AU_File (1, 1, Laws), Law_Wave (7), AU, "AU mu-law");
      Check_Same_Sound (Coded.AIFF_File ("alaw", 1, 16, 256, Laws, Rate_22050), Law_Wave (6), AIFF, "AIFF A-law");
      Check_Same_Sound (Coded.AIFF_File ("ulaw", 1, 16, 256, Laws, Rate_22050), Law_Wave (7), AIFF, "AIFF mu-law");
      for Item of Audiolib_Fixtures.ADPCM.Cases loop
         if Item.Shape.Kind = Audiolib_Fixtures.ADPCM.QuickTime then
            Check_Same_Sound
              (Coded.AIFF_File ("ima4", Item.Shape.Channels, 16, Item.Shape.Blocks,
                                Audiolib_Fixtures.ADPCM.Blocks (Item.Shape),
                                (if Item.Shape.Rate = 22_050 then Rate_22050 else Rate_44100)),
               Audiolib_Fixtures.ADPCM.File (Item.Shape), AIFF, "AIFF ima4");
         else
            Check_Same_Sound (Coded.To_RF64 (Audiolib_Fixtures.ADPCM.File (Item.Shape, 1_000)),
                              Audiolib_Fixtures.ADPCM.File (Item.Shape, 1_000), RF64, "RF64 ADPCM");
            Check_Same_Sound (Coded.To_Wave64 (Audiolib_Fixtures.ADPCM.File (Item.Shape, 1_000)),
                              Audiolib_Fixtures.ADPCM.File (Item.Shape, 1_000), Wave64, "Wave64 ADPCM");
         end if;
      end loop;
      --  Coded sound in the data chunk.
      for Item of Coded_Streams when Patented or else Item.Tag /= 16#FF# loop
         declare
            Wave : constant Byte_Array := Stream_Wave (Item);
         begin
            Check_Same_Sound (Coded.To_RF64 (Wave), Wave, RF64, "RF64 with " & Item.Name.all);
            Check_Same_Sound (Coded.To_Wave64 (Wave), Wave, Wave64, "Wave64 with " & Item.Name.all);
         end;
      end loop;
      --  WAVE files with 64-bit sizes.
      for Bits in 1 .. 6 loop
         declare
            Wave : constant Byte_Array := Audiolib_Fixtures.WAV_File
              (Channels => 1 + Bits mod 3, Rate => 48_000, Frames => 1_501,
               Shape    => (case Bits is
                               when 1 .. 4 => (Container => 8 * Bits, Valid => 8 * Bits, others => <>),
                               when others => (Float_Samples => True, Container => 32 * (Bits - 4),
                                               Valid => 32 * (Bits - 4), others => <>)),
               Tags     => True, Odd_Chunk => Bits mod 2 = 0);
         begin
            Check_Same_Sound (Coded.To_RF64 (Wave), Wave, RF64, "RF64" & Bits'Image);
            Check_Same_Sound (Coded.To_RF64 (Wave, "BW64"), Wave, RF64, "BW64" & Bits'Image);
            Check_Same_Sound (Coded.To_Wave64 (Wave), Wave, Wave64, "Wave64" & Bits'Image);
            R.Open_Memory (Coded.To_RF64 (Wave), S);
            Check (S = Ok and then not R.Description.Tags.Is_Empty, "the tags of RF64");
         end;
      end loop;
   end Uncompressed;

   ------------------------------------------------------------------------------------------------------------
   --  M16-03

   --  Add the samples of a buffer as 32-bit little-endian words.
   procedure Add (Context : in out GNAT.SHA256.Context; B : Audiolib.Buffers.Buffer) is
      function To_Bits is new Ada.Unchecked_Conversion (Float, Unsigned_32);
      Data  : Byte_Array (1 .. Byte_Offset (4 * B.Frames * B.Channels));
      Place : Byte_Offset := 1;
      Word  : Unsigned_32;
   begin
      for N in 0 .. B.Frames - 1 loop
         for C in 1 .. B.Channels loop
            Word := (if B.Kind = Audiolib.Descriptions.Float_Samples then To_Bits (Float (B.Float_Sample (C, N)))
                     else Unsigned_32'Mod (Integer_64 (B.Integer_Sample (C, N)) * 2 ** (32 - B.Bits)));
            for K in 0 .. 3 loop
               Data (Place) := Byte (Shift_Right (Word, 8 * K) and 255);
               Place := Place + 1;
            end loop;
         end loop;
      end loop;
      GNAT.SHA256.Update (Context, Data);
   end Add;

   procedure Public_Samples (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S     : Status_Code;
      B, B2 : Audiolib.Buffers.Buffer;
      R     : Audiolib.Readers.Reader;
      Bad   : constant String := X.Mismatches (Directory, X.Lossless_Files);
   begin
      Check (Bad = "", "the samples, fetched by fetch_vectors, are missing or differ: " & Bad);
      for Item of Coded.Samples loop
         declare
            Path    : constant String := Directory & "/" & Item.Name.all;
            Context : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
            Total   : Natural := 0;
         begin
            R.Open_File (Path, S);
            if Item.Digest.all = "" then
               Check_Status (S, Unsupported_Feature, Item.Name.all);
               Check (R.Diagnostics.Count > 0, Item.Name.all & ": says why");
            else
               Check_Status (S, Ok, Item.Name.all);
               Check (R.Description.Channels = Item.Channels and then R.Description.Bits_Per_Sample = Item.Bits
                      and then (R.Description.Kind = Audiolib.Descriptions.Float_Samples) = Item.Is_Float
                      and then R.Description.Total_Frames = Frame_Count (Item.Frames),
                      Item.Name.all & ": the description");
               loop
                  R.Read (B, 65_536, S);
                  exit when S /= Ok;
                  Add (Context, B);
                  Total := Total + B.Frames;
               end loop;
               Check (S = End_Of_Stream and then Total = Item.Frames, Item.Name.all & ": the length");
               Check (GNAT.SHA256.Digest (Context) = Item.Digest.all, Item.Name.all & ": the samples of FFmpeg");
               if Item.Frames < 500_000 and then R.Description.Codec = WavPack then
                  --  The same through Matroska's packets.
                  declare
                     File   : constant Byte_Array := Load (Path);
                     Again  : GNAT.SHA256.Context := GNAT.SHA256.Initial_Context;
                     D      : Audiolib.Decoders.Decoder;
                     Config : Audiolib.Decoders.Configuration;
                     Diags  : DG.Diagnostic_List;
                     Index  : Natural := 0;
                     Done   : Natural := 0;
                  begin
                     Audiolib.Decoders.From_Container
                       ("A_WAVPACK4", [16#10#, 4], R.Description.Sample_Rate, Item.Channels, 0, Config, Diags, S);
                     Check (S = Ok and then Config.Codec = WavPack, "the identifier of WavPack");
                     Audiolib.Decoders.Examine (Config, Coded.Matroska_WavPack (File, 0));
                     D.Configure (Config, S);
                     Check (S = Ok and then D.Description.Bits_Per_Sample = Item.Bits
                            and then D.Description.Kind = R.Description.Kind, Item.Name.all & ": what a packet tells");
                     loop
                        declare
                           Packet : constant Byte_Array := Coded.Matroska_WavPack (File, Index);
                        begin
                           --  Many files are cut within their last frame.
                           exit when Packet'Length = 0 or else Done = Item.Frames;
                           D.Decode (Packet, B, S);
                           Check_Status (S, Ok, Item.Name.all & ": packet" & Index'Image);
                           Add (Again, B);
                           Done := Done + B.Frames;
                           Index := Index + 1;
                        end;
                     end loop;
                     Check (GNAT.SHA256.Digest (Again) = Item.Digest.all, Item.Name.all & ": as packets");
                  end;
               end if;
               --  A seek gives what reading gives.
               declare
                  Other : Audiolib.Readers.Reader;
               begin
                  Other.Open_File (Path, S);
                  Check_Status (S, Ok, Item.Name.all & ": two readers of one file");
                  Other.Seek (Frame_Count (Item.Frames / 2 - 50), S);
                  Other.Read (B, 100, S);
                  R.Seek (Frame_Count (Item.Frames / 2 - 700), S);
                  while R.Position < Frame_Count (Item.Frames / 2 - 50) loop
                     R.Read (B2, 650 - Natural (R.Position - Frame_Count (Item.Frames / 2 - 700)), S);
                     Check_Status (S, Ok, Item.Name.all);
                  end loop;
                  R.Read (B2, 100, S);
                  Check (S = Ok and then B.Frames = B2.Frames
                         and then (for all C in 1 .. B.Channels =>
                                     (for all N in 0 .. B.Frames - 1 =>
                                        (if Item.Is_Float then B.Float_Sample (C, N) = B2.Float_Sample (C, N)
                                         else B.Integer_Sample (C, N) = B2.Integer_Sample (C, N)))),
                         Item.Name.all & ": a seek");
               end;
            end if;
         end;
      end loop;
   end Public_Samples;

   ------------------------------------------------------------------------------------------------------------
   --  M16-04

   function Changed (Data : Byte_Array; Offset : Byte_Offset; Value : Byte) return Byte_Array is
      Result : Byte_Array := Data;
   begin
      Result (Result'First + Offset) := Value;
      return Result;
   end Changed;

   --  M16-03

   --  Two samples of 32 bits whose upper 24 bits are coded as zeros: the extra bits give the rest. The newer kind says
   --  how wide the widest number is and leaves out the bits that all have empty.
   procedure Extra_Bits (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure Expect (Extra : Byte_Array; Message : String) is
         File : constant Byte_Array :=
           --  The header: version 4.10, 2 samples, one channel of 32 bits at 44100 Hz in one block, its checksum.
           Byte_Array'[16#77#, 16#76#, 16#70#, 16#6B#, 52, 0, 0, 0, 16#10#, 4, 0, 0, 2, 0, 0, 0,
                       0, 0, 0, 0, 2, 0, 0, 0, 16#07#, 16#19#, 16#80#, 4, 16#F7#, 16#FF#, 16#FF#, 16#FF#]
           --  No passes, empty medians, 8 bits below the coded ones, and two zeros.
           & Byte_Array'[2, 0, 5, 3, 0, 0, 0, 0, 0, 0, 9, 2, 8, 0, 0, 0, 16#0A#, 1, 3, 0]
           & Extra;
         R : Audiolib.Readers.Reader;
         B : Audiolib.Buffers.Buffer;
         S : Status_Code;
      begin
         R.Open_Memory (File, S);
         Check_Status (S, Ok, Message & ": the file");
         R.Read (B, 10, S);
         Check_Status (S, Ok, Message & ": the block");
         Check (B.Frames = 2 and then B.Integer_Sample (1, 0) = 80 and then B.Integer_Sample (1, 1) = 160,
                Message & " gives" & B.Integer_Sample (1, 0)'Image & B.Integer_Sample (1, 1)'Image);
      end Expect;
   begin
      Expect ([16#0C#, 3, 16#FF#, 9, 0, 0, 80, 160], "extra bits");
      --  Five bits say that 4 is the width; then 5 and 10 in four bits each.
      Expect ([16#2C#, 3, 16#FF#, 9, 0, 0, 16#A4#, 16#14#], "extra bits of limited width");
   end Extra_Bits;

   procedure Damage (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S : Status_Code;
      B : Audiolib.Buffers.Buffer;
      R : Audiolib.Readers.Reader;
      Shape : constant Coded.TTA_Shape := Coded.Cases (1).Shape;
      Block : constant Positive := Coded.TTA_Block (Shape);
      File  : constant Byte_Array := Coded.TTA_File (Shape);

      procedure Refused (Data : Byte_Array; Want : Status_Code; Code : DG.Diagnostic_Code; Message : String) is
      begin
         R.Open_Memory (Data, S);
         Check_Status (S, Want, Message);
         Check_Diagnostic (R.Diagnostics, Code, Message);
      end Refused;

      Silence : constant Byte_Array := [1 .. 400 => 0];
      Sound   : constant Byte_Array := Coded.AIFF_File ("NONE", 2, 16, 100, Silence);
      Wave    : constant Byte_Array := Audiolib_Fixtures.WAV_File (2, 48_000, 100, (others => <>));
      APE     : Audiolib_Fixtures.Builder;
      Old     : Audiolib_Fixtures.Builder;

      --  An APE item.
      procedure Item (Into : in out Audiolib_Fixtures.Builder; Name, Value : String; Flags : Unsigned_32 := 0) is
      begin
         Into.U32_LE (Unsigned_32 (Value'Length));
         Into.U32_LE (Flags);
         Into.Text (Name);
         Into.U8 (0);
         Into.Text (Value);
      end Item;
   begin
      --  A damaged TTA packet costs its own frames.
      R.Open_Memory (Changed (File, 3_000, File (File'First + 3_000) xor 1), S);
      Check_Status (S, Ok, "a TTA file with a damaged packet");
      R.Read (B, 100, S);
      Check_Status (S, Integrity_Error, "the damaged packet");
      Check_Diagnostic (R.Diagnostics, DG.Tta_Bad_Frame, "the damaged packet");
      Check (R.Position = Frame_Count (Block), "the time goes on");
      R.Read (B, 100, S);
      Check (S = Ok and then Same (B, Shape, Block), "the packet after it");
      Refused (Changed (File, 9, 1), Integrity_Error, DG.Tta_Bad_Header, "a damaged header");
      Refused (Changed (File, 23, 1), Integrity_Error, DG.Tta_Bad_Header, "damaged sizes");
      Refused (File (File'First .. File'First + 15), Truncated, DG.Source_Short_Read, "a cut header");
      R.Open_Memory (File (File'First .. File'Last - 10), S);
      Check (S = Ok and then R.Description.Total_Frames = Frame_Count ((Shape.Frames - 1) / Block * Block),
             "a cut file ends before its last packet");
      Check_Diagnostic (R.Diagnostics, DG.Tta_Bad_Header, "a cut file");
      R.Open_Memory (File, S, (Default with delta Max_Channels => 1));
      Check_Status (S, Over_Limit, "TTA: Max_Channels");
      R.Open_Memory (File, S, (Default with delta Max_Block_Frames => 1_000));
      Check_Status (S, Over_Limit, "TTA: Max_Block_Frames");
      R.Open_Memory (File, S, (Default with delta Max_Sample_Rate => 7_999));
      Check_Status (S, Over_Limit, "TTA: Max_Sample_Rate");
      declare
         D      : Audiolib.Decoders.Decoder;
         Config : Audiolib.Decoders.Configuration;
         Diags  : DG.Diagnostic_List;
      begin
         for Id in 1 .. 2 loop
            Audiolib.Decoders.From_Container
              ((if Id = 1 then "A_TTA1" else "A_WAVPACK4"), [1 .. 0 => 0], 0, 2, 16, Config, Diags, S);
            Check_Status (S, Invalid_Argument, "no rate");
         end loop;
         Audiolib.Decoders.From_Container ("A_TTA1", [1 .. 0 => 0], 8_000, 2, 0, Config, Diags, S);
         Check_Status (S, Invalid_Argument, "TTA without a bit depth");
         Audiolib.Decoders.From_Container ("A_WAVPACK4", [1 .. 0 => 0], 8_000, 2, 16, Config, Diags, S);
         D.Configure (Config, S);
         Check_Status (S, Ok, "WavPack");
         for Length in Byte_Offset range 1 .. 40 loop
            D.Decode ([1 .. Length => 1], B, S);
            Check (S in Malformed | Integrity_Error and then B.Frames = 0, "no WavPack packet: " & S'Image);
         end loop;
      end;

      --  AIFF: the form type is at 8, COMM's fields from 20 on, SSND's from its own place.
      Refused (Sound (Sound'First .. Sound'First + 30), Malformed, DG.Aiff_Bad_Chunk, "AIFF without a whole COMM");
      Refused (Changed (Changed (Sound, 20, 0), 21, 0), Malformed, DG.Aiff_Bad_Format, "AIFF without channels");
      Refused (Changed (Sound, 27, 33), Malformed, DG.Aiff_Bad_Format, "AIFF of 33 bits");
      Refused (Changed (Sound, 28, 16#7F#), Malformed, DG.Aiff_Bad_Format, "AIFF of an infinite rate");
      Refused (Changed (Sound, 38, Character'Pos ('Q')), Unsupported_Codec, DG.Aiff_Unsupported_Format,
               "an unknown compression");
      R.Open_Memory (Sound (Sound'First .. Sound'Last - 200), S);
      Check (S = Ok and then R.Description.Total_Frames = 50, "a cut AIFF file");
      Check_Diagnostic (R.Diagnostics, DG.Aiff_Chunk_Overflow, "a cut AIFF file");
      R.Open_Memory (Coded.AIFF_File ("NONE", 1, 8, 400, Silence,
                                      [16#40#, 16#0D#, 16#AD#, 16#DD#, 16#17#, 16#45#, 16#D1#, 16#74#, 16#5D#, 16#17#]),
                     S);
      Check (S = Ok and then R.Description.Sample_Rate = 22_255, "the rate of early Macintoshes is rounded");
      Check_Diagnostic (R.Diagnostics, DG.Aiff_Rate_Rounded, "the rate of early Macintoshes");

      --  AU.
      Refused (Changed (Coded.AU_File (3, 2, Silence), 7, 8), Malformed, DG.Au_Bad_Header, "an AU header of 8 bytes");
      Refused (Coded.AU_File (23, 1, Silence), Unsupported_Codec, DG.Au_Unsupported_Format, "AU with G.721");
      declare
         Whole : constant Byte_Array := Coded.AU_File (3, 1, Silence);
      begin
         R.Open_Memory (Whole (Whole'First .. Whole'First + 223), S);
      end;
      Check (S = Ok and then R.Description.Total_Frames = 100, "a cut AU file");
      Check_Diagnostic (R.Diagnostics, DG.Au_Truncated, "a cut AU file");

      --  RF64 and Wave64.
      Refused (Changed (Coded.To_RF64 (Wave), 12, Character'Pos ('x')), Malformed, DG.Wav_Bad_Chunk,
               "RF64 without ds64");
      Refused (Changed (Coded.To_Wave64 (Wave), 30, 1), Malformed, DG.Wav_Bad_Chunk, "Wave64 of another kind");
      Refused (Changed (Coded.To_Wave64 (Wave), 56, 5), Malformed, DG.Wav_Bad_Chunk, "a Wave64 chunk of 5 bytes");

      --  Tags at the end of a file: APE before ID3 version 1.
      Item (APE, "Title", "An APE title");
      Item (APE, "Cover", "binary", 2);
      Item (APE, "Year", "2026");
      declare
         Items : constant Byte_Array := APE.To_Array;
         Foot  : Audiolib_Fixtures.Builder;
      begin
         Foot.Text ("APETAGEX");
         Foot.U32_LE (2_000);
         Foot.U32_LE (Items'Length + 32);
         Foot.U32_LE (3);
         Foot.U32_LE (0);
         Foot.U32_LE (0);
         Foot.U32_LE (0);
         Old.Text ("TAGAn old title");
         while Old.Length < 125 loop
            Old.U8 (0);
         end loop;
         Old.U8 (0);
         Old.U8 (7);
         Old.U8 (1);
         R.Open_Memory (File & Items & Foot.To_Array, S);
         Check (S = Ok and then Natural (R.Description.Tags.Length) = 2
                and then Tag_Value (R.Description, "TITLE") = "An APE title"
                and then Tag_Value (R.Description, "DATE") = "2026", "an APE tag");
         R.Open_Memory (File & Items & Foot.To_Array & Old.To_Array, S);
         Check (S = Ok and then Tag_Value (R.Description, "TITLE") = "An APE title",
                "an APE tag goes before");
         R.Open_Memory (File & Old.To_Array, S);
         Check (S = Ok and then Tag_Value (R.Description, "TITLE") = "An old title"
                and then Tag_Value (R.Description, "TRACKNUMBER") = "7", "an ID3 version 1 tag");
         R.Open_Memory (File & Changed (Items, 0, 255) & Foot.To_Array, S);
         Check (S = Ok and then R.Description.Tags.Is_Empty, "a damaged APE tag is left out");
      end;
   end Damage;

   ------------------------------------------------------------------------------------------------------------
   --  M16-05

   procedure Mutations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Random : Unsigned_64 := 16#1234_5678_9ABC_DEF1#;

      function Next (Limit : Positive) return Natural is
      begin
         Random := Random xor Shift_Left (Random, 13);
         Random := Random xor Shift_Right (Random, 7);
         Random := Random xor Shift_Left (Random, 17);
         return Natural (Shift_Right (Random, 11) mod Unsigned_64 (Limit));
      end Next;

      procedure Exercise (Original : Byte_Array; Rounds : Positive) is
         R : Audiolib.Readers.Reader;
         B : Audiolib.Buffers.Buffer;
         S : Status_Code;
      begin
         for Round in 1 .. Rounds loop
            declare
               Data : Byte_Array := Original;
               Last : constant Byte_Offset :=
                 (if Round mod 5 = 0 then Data'First + Byte_Offset (Next (Data'Length)) else Data'Last);
            begin
               for K in 0 .. Next (5) loop
                  Data (Data'First + Byte_Offset (Next (if Round mod 3 = 0 then Data'Length else 150))) :=
                    Byte (Next (256));
               end loop;
               R.Open_Memory (Data (Data'First .. Last), S);
               if S = Ok then
                  for K in 1 .. 8 loop
                     R.Read (B, 1 + Next (3_000), S);
                     exit when S = End_Of_Stream;
                     if K mod 3 = 0 then
                        R.Seek (Frame_Count (Next (3_000)), S);
                     end if;
                  end loop;
               end if;
            end;
         end loop;
      end Exercise;

      --  Damage inside the blocks of WavPack: their checksums are of the samples, so that all of it is decoded.
      procedure Exercise_Blocks (Name : String) is
         File   : constant Byte_Array := Load (Directory & "/" & Name);
         Packet : constant Byte_Array := Coded.Matroska_WavPack (File, 1);
         D      : Audiolib.Decoders.Decoder;
         Config : Audiolib.Decoders.Configuration;
         Diags  : DG.Diagnostic_List;
         B      : Audiolib.Buffers.Buffer;
         S      : Status_Code;
      begin
         Audiolib.Decoders.From_Container ("A_WAVPACK4", [1 .. 0 => 0], 44_100, 2, 16, Config, Diags, S);
         for Round in 1 .. 60 loop
            declare
               Data : Byte_Array := Packet;
            begin
               for K in 0 .. Next (4) loop
                  Data (Data'First + Byte_Offset (Next (if Round mod 3 = 0 then Data'Length else 120))) :=
                    Byte (Next (256));
               end loop;
               --  Few samples, so that the rounds are quick; at times as many as there are.
               if Round mod 4 /= 0 then
                  Data (Data'First + 1) := Byte (Next (8));
                  Data (Data'First + 2) := 0;
               end if;
               Audiolib.Decoders.Examine (Config, Data);
               D.Configure (Config, S);
               D.Decode (Data, B, S);
               D.Decode (Data (Data'First .. Data'First + Byte_Offset (Next (Data'Length))), B, S);
            end;
         end loop;
      end Exercise_Blocks;
   begin
      Exercise (Coded.TTA_File ((Frames => 9_000, others => <>)), 60);
      Exercise (Coded.TTA_File ((Channels => 1, Bits => 24, Rate => 8_000, Frames => 9_000)), 60);
      Exercise (Coded.AIFF_File ("sowt", 2, 16, 500, [1 .. 2_000 => 9]), 300);
      Exercise (Coded.AIFF_File ("ima4", 1, 16, 20, [1 .. 680 => 9]), 300);
      Exercise (Coded.AU_File (6, 2, [1 .. 2_000 => 9], Note => "note"), 300);
      Exercise (Coded.To_RF64 (Audiolib_Fixtures.WAV_File (2, 48_000, 500, (others => <>), Tags => True)), 300);
      Exercise (Coded.To_Wave64 (Audiolib_Fixtures.WAV_File (2, 48_000, 500, (others => <>), Tags => True)), 300);
      Exercise_Blocks ("wavpack/lossless/16bit-partial.wv");
      Exercise_Blocks ("wavpack/lossless/32bit_int-partial.wv");
      Exercise_Blocks ("wavpack/lossless/32bit_float-partial.wv");
      Exercise_Blocks ("wavpack/lossy/4.0_24-bit.wv");
      Exercise_Blocks ("wavpack/num_channels/panslab_sample_5.1_16bit-partial.wv");
   end Mutations;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, TTA_Streams'Access, "M16-01 TTA files and packets give the samples, with every seek");
      Register_Routine (T, Uncompressed'Access, "M16-02 AIFF, AU, RF64, BW64 and Wave64 files give the samples");
      Register_Routine (T, Public_Samples'Access, "M16-03 the public WavPack and TTA samples equal FFmpeg's");
      Register_Routine (T, Extra_Bits'Access, "M16-03 both kinds of extra bits of WavPack");
      Register_Routine (T, Damage'Access, "M16-04 damage, limits and tags at the end of a file");
      Register_Routine (T, Mutations'Access, "M16-05 mutated files and blocks never raise");
   end Register_Tests;

end Audiolib.Testing.Test_Lossless;
