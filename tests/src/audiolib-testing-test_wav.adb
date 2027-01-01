with Ada.Strings.Unbounded;
with Audiolib.Wav_Tags;
with Audiolib.Flac_Tags;
with Interfaces;
with Audiolib.Buffers;
with Audiolib.Decoders;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Limits;
with Audiolib.Readers;
with Audiolib.Testing.Support;
with Audiolib_Fixtures;

package body Audiolib.Testing.Test_WAV is

   use Audiolib.Testing.Support;
   use Interfaces;
   use type Byte_Offset;
   use type Byte_Array;
   use type Audiolib.Descriptions.Sample_Kind;
   use type Audiolib.Descriptions.Speaker_Position;
   use type Byte;
   use type Audiolib.Diagnostics.Diagnostic_Code;

   package F renames Audiolib_Fixtures;
   package DG renames Audiolib.Diagnostics;

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M1 PCM and WAV"));

   --  Whether every sample of Buffer equals the fixture signal (integers with Bits, or floats), from frame
   --  First of the signal.
   function Matches_Signal
     (Buffer : Audiolib.Buffers.Buffer;
      Float_Samples : Boolean;
      Single : Boolean;
      Bits   : Positive;
      First  : Natural := 0) return Boolean is
   begin
      for C in 1 .. Buffer.Channels loop
         for Frame in 0 .. Buffer.Frames - 1 loop
            if Float_Samples then
               if Buffer.Float_Sample (C, Frame) /= F.Float_Signal (C, First + Frame, Single) then
                  return False;
               end if;
            elsif Integer_64 (Buffer.Integer_Sample (C, Frame)) /= F.Integer_Signal (C, First + Frame, Bits) then
               return False;
            end if;
         end loop;
      end loop;
      return True;
   end Matches_Signal;

   type Layout_Case is record
      Shape    : F.WAV_Shape;
      Channels : Positive;
   end record;

   Cases : constant array (Positive range <>) of Layout_Case :=
     [((Container => 8, Valid => 8, others => <>), 1),
      ((Container => 16, Valid => 16, others => <>), 2),
      ((Container => 24, Valid => 24, others => <>), 2),
      ((Container => 32, Valid => 32, others => <>), 1),
      ((Float_Samples => True, Container => 32, Valid => 32, others => <>), 2),
      ((Float_Samples => True, Container => 64, Valid => 64, others => <>), 1),
      ((Container => 16, Valid => 12, Extensible => True, Mask => 16#4#, others => <>), 1),
      ((Container => 24, Valid => 20, Extensible => True, Mask => 16#3#, others => <>), 2),
      ((Container => 32, Valid => 24, Extensible => True, Mask => 16#3F#, others => <>), 6),
      ((Container => 16, Valid => 16, Extensible => True, Mask => 16#63F#, others => <>), 8),
      ((Container => 8, Valid => 8, Extensible => True, Mask => 16#7#, others => <>), 3),
      ((Float_Samples => True, Container => 32, Valid => 32, Extensible => True, Mask => 16#33#), 4),
      ((Container => 16, Valid => 16, others => <>), 5),
      ((Container => 24, Valid => 24, others => <>), 7)];

   procedure Every_Layout (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Frames : constant := 1_000;
   begin
      for K in Cases'Range loop
         declare
            Item : constant Layout_Case := Cases (K);
            Data : constant Byte_Array :=
              F.WAV_File (Item.Channels, 44_100, Frames, Item.Shape, Tags => K mod 2 = 0, Odd_Chunk => K mod 3 = 0);
            R    : Audiolib.Readers.Reader;
            B    : Audiolib.Buffers.Buffer;
            S    : Status_Code;
            Tag  : constant String := "case" & K'Image;
         begin
            R.Open_Memory (Data, S);
            Check_Status (S, Ok, Tag & " open");
            declare
               Info : constant Audiolib.Descriptions.Description := R.Description;
            begin
               Check (Info.Container = WAV and then Info.Codec = PCM, Tag & " container and codec");
               Check (Info.Sample_Rate = 44_100 and then Info.Channels = Item.Channels, Tag & " rate and channels");
               Check (Info.Total_Known and then Info.Total_Frames = Frames and then Info.Seekable, Tag & " length");
               Check (Info.Bits_Per_Sample = Item.Shape.Valid, Tag & " bits");
               Check ((Info.Kind = Audiolib.Descriptions.Float_Samples) = Item.Shape.Float_Samples, Tag & " kind");
               if Item.Shape.Extensible then
                  Check (Info.Channel_Mask_Known and then Info.Channel_Mask = Item.Shape.Mask, Tag & " mask");
                  Check (Info.Positions (1) = Audiolib.Descriptions.Speaker_Position'Val
                           (if Item.Shape.Mask = 16#4# then 2 else 0), Tag & " first position");
               elsif Item.Channels = 2 then
                  Check (Info.Positions (1) = Audiolib.Descriptions.Front_Left
                         and then Info.Positions (2) = Audiolib.Descriptions.Front_Right, Tag & " stereo");
               elsif Item.Channels = 1 then
                  Check (Info.Positions (1) = Audiolib.Descriptions.Mono, Tag & " mono");
               end if;
               if K mod 2 = 0 then
                  Check (Natural (Info.Tags.Length) = 2, Tag & " two tags");
                  Check (Audiolib.Descriptions.Name (Info.Tags (1)) = "TITLE"
                         and then Audiolib.Descriptions.Value (Info.Tags (1)) = "Test tone", Tag & " title");
                  Check (Audiolib.Descriptions.Value (Info.Tags (2)) = "Ada" & Character'Val (16#C3#)
                         & Character'Val (16#A6#), Tag & " UTF-8 artist");
               end if;
            end;
            R.Read (B, Frames, S);
            Check_Status (S, Ok, Tag & " read");
            Check_Equal (Long_Long_Integer (B.Frames), Frames, Tag & " frames");
            Check (Matches_Signal (B, Item.Shape.Float_Samples, Item.Shape.Container = 32, Item.Shape.Valid),
                   Tag & " samples equal the signal");
            R.Read (B, Frames, S);
            Check_Status (S, End_Of_Stream, Tag & " end");
            Check_Equal (Long_Long_Integer (B.Frames), 0, Tag & " no frames at the end");
         end;
      end loop;
   end Every_Layout;

   procedure Blocks_And_Seeks (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Frames : constant := 3_001;
      Shape  : constant F.WAV_Shape := (Container => 24, Valid => 24, others => <>);
      Data   : constant Byte_Array := F.WAV_File (3, 48_000, Frames, Shape);
      Whole  : Audiolib.Buffers.Buffer;
      S      : Status_Code;
   begin
      Read_All (Data, Frames + 10, Whole, S);
      Check_Status (S, Ok, "one read");
      Check (Whole.Frames = Frames and then Matches_Signal (Whole, False, False, 24), "one read equals the signal");
      for Block of Positive_Array'[1, 2, 7, 64, 1_000, 4_096] loop
         declare
            Parts : Audiolib.Buffers.Buffer;
         begin
            Read_All (Data, Block, Parts, S);
            Check (S = Ok and then Parts.Frames = Frames and then Matches_Signal (Parts, False, False, 24),
                   "blocks of" & Block'Image);
         end;
      end loop;
      declare
         R : Audiolib.Readers.Reader;
         B : Audiolib.Buffers.Buffer;
      begin
         R.Open_Memory (Data, S);
         for Target of Positive_Array'[1, 2, 1_500, Frames - 1, Frames, 17] loop
            R.Seek (Frame_Count (Target), S);
            Check_Status (S, Ok, "seek to" & Target'Image);
            Check (R.Position = Frame_Count (Target), "position after seek");
            R.Read (B, 5, S);
            if Target = Frames then
               Check_Status (S, End_Of_Stream, "read at the end");
            else
               Check (S = Ok and then B.Frames = Natural'Min (5, Frames - Target)
                      and then Matches_Signal (B, False, False, 24, Target), "frames after seek to" & Target'Image);
            end if;
         end loop;
         R.Seek (0, S);
         R.Read (B, 3, S);
         Check (S = Ok and then Matches_Signal (B, False, False, 24, 0), "seek to the start");
         R.Seek (Frames + 1, S);
         Check_Status (S, Invalid_Argument, "seek beyond the end");
         Check_Diagnostic (R.Diagnostics, DG.Seek_Out_Of_Range, "seek beyond the end");
         R.Close;
         R.Read (B, 3, S);
         Check_Status (S, Invalid_State, "read after close");
         R.Seek (0, S);
         Check_Status (S, Invalid_State, "seek after close");
      end;
   end Blocks_And_Seeks;

   --  A WAV file built from parts: the "fmt " body, and whether to write the data chunk.
   function Custom_WAV
     (Format_Body : Byte_Array;
      Data_Bytes  : Natural := 16;
      With_Format : Boolean := True;
      With_Data   : Boolean := True;
      Data_Size   : Integer := -1) return Byte_Array
   is
      B : F.Builder;
   begin
      B.Text ("RIFF");
      B.U32_LE (0);
      B.Text ("WAVE");
      if With_Format then
         B.Text ("fmt ");
         B.U32_LE (Unsigned_32 (Format_Body'Length));
         B.Bytes (Format_Body);
         if Format_Body'Length mod 2 = 1 then
            B.U8 (0);
         end if;
      end if;
      if With_Data then
         B.Text ("data");
         B.U32_LE (Unsigned_32 (if Data_Size < 0 then Data_Bytes else Data_Size));
         for I in 1 .. Data_Bytes loop
            B.U8 (I);
         end loop;
      end if;
      B.Patch_U32_LE (4, Unsigned_32 (B.Length - 8));
      return B.To_Array;
   end Custom_WAV;

   function Format_Chunk
     (Tag : Natural; Channels : Natural; Rate : Natural; Bits : Natural; Align : Integer := -1;
      Byte_Rate : Integer := -1) return Byte_Array
   is
      B : F.Builder;
      A : constant Natural := (if Align < 0 then Channels * ((Bits + 7) / 8) else Align);
   begin
      B.U16_LE (Tag);
      B.U16_LE (Channels);
      B.U32_LE (Unsigned_32 (Rate));
      B.U32_LE (Unsigned_32 (if Byte_Rate < 0 then Rate * A else Byte_Rate));
      B.U16_LE (A);
      B.U16_LE (Bits);
      return B.To_Array;
   end Format_Chunk;

   function Extensible_Chunk (Bits, Valid : Natural; GUID_First : Unsigned_32; Tail_Byte : Natural := 16#71#)
      return Byte_Array
   is
      B : F.Builder;
   begin
      B.Bytes (Format_Chunk (16#FFFE#, 2, 48_000, Bits));
      B.U16_LE (22);
      B.U16_LE (Valid);
      B.U32_LE (3);
      B.U32_LE (GUID_First);
      B.Bytes ([16#00#, 16#00#, 16#10#, 16#00#, 16#80#, 16#00#, 16#00#, 16#AA#, 16#00#, 16#38#, 16#9B#,
                Byte (Tail_Byte)]);
      return B.To_Array;
   end Extensible_Chunk;

   procedure Expect
     (Data : Byte_Array; Want : Status_Code; Code : DG.Diagnostic_Code; Message : String;
      Bounds : Audiolib.Limits.Limits := Audiolib.Limits.Default)
   is
      R : Audiolib.Readers.Reader;
      S : Status_Code;
   begin
      R.Open_Memory (Data, S, Bounds);
      Check_Status (S, Want, Message);
      if Code /= DG.No_Diagnostic then
         Check_Diagnostic (R.Diagnostics, Code, Message);
      end if;
   end Expect;

   procedure Damaged_Inputs (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Good : constant Byte_Array := Format_Chunk (1, 2, 8_000, 16);
      R    : Audiolib.Readers.Reader;
      B    : Audiolib.Buffers.Buffer;
      S    : Status_Code;
   begin
      Expect (Good (1 .. 12), Unknown_Format, DG.Detect_Need_More, "no signature");
      declare
         RF : Byte_Array := Custom_WAV (Good);
      begin
         RF (RF'First .. RF'First + 3) := [Character'Pos ('R'), Character'Pos ('F'), Character'Pos ('6'),
                                           Character'Pos ('4')];
         Expect (RF, Malformed, DG.Wav_Bad_Chunk, "RF64 without its sizes");
      end;
      Expect (Custom_WAV (Good, With_Format => False), Malformed, DG.Wav_Missing_Format, "no fmt chunk");
      Expect (Custom_WAV (Good, With_Data => False), Malformed, DG.Wav_Missing_Data, "no data chunk");
      Expect (Custom_WAV (Good (Good'First .. Good'First + 11)), Malformed, DG.Wav_Bad_Format, "a short fmt");
      Expect (Custom_WAV (Format_Chunk (1, 2, 8_000, 16, Align => 3)), Malformed, DG.Wav_Bad_Format,
              "a wrong block align");
      Expect (Custom_WAV (Format_Chunk (1, 0, 8_000, 16, Align => 0)), Malformed, DG.Wav_Bad_Format,
              "zero channels");
      Expect (Custom_WAV (Format_Chunk (1, 2, 0, 16)), Malformed, DG.Wav_Bad_Format, "a rate of zero");
      Expect (Custom_WAV (Format_Chunk (1, 2, 8_000, 0, Align => 0)), Malformed, DG.Wav_Bad_Format, "zero bits");
      Expect (Custom_WAV (Format_Chunk (1, 9, 8_000, 16)), Over_Limit, DG.Generic_Limit, "nine channels");
      Expect (Custom_WAV (Format_Chunk (1, 2, 8_000, 16)), Over_Limit, DG.Generic_Limit, "a rate above the limit",
              (Audiolib.Limits.Default with delta Max_Sample_Rate => 4_000));
      Expect (Custom_WAV (Format_Chunk (1, 1, 8_000, 64)), Unsupported_Feature, DG.Wav_Unsupported_Format,
              "64-bit integers");
      Expect (Custom_WAV (Format_Chunk (3, 1, 8_000, 16)), Unsupported_Feature, DG.Wav_Unsupported_Format,
              "16-bit floats");
      Expect (Custom_WAV (Extensible_Chunk (32, 24, 3)), Malformed, DG.Wav_Bad_Format,
              "extensible floats with fewer valid bits");
      Expect (Custom_WAV (Extensible_Chunk (16, 20, 1)), Malformed, DG.Wav_Bad_Format,
              "more valid than stored bits");
      Expect (Custom_WAV (Extensible_Chunk (16, 16, 1, Tail_Byte => 16#72#)), Unsupported_Codec,
              DG.Wav_Unsupported_Format, "an unknown subformat GUID");
      Expect (Custom_WAV (Format_Chunk (16#FFFE#, 2, 8_000, 16) & [22, 0]), Malformed, DG.Wav_Bad_Format,
              "an extensible tag without its extension");
      for Tag of Positive_Array'[16#22#, 16#31#, 16#F1AC#] loop
         R.Open_Memory (Custom_WAV (Format_Chunk (Tag, 2, 8_000, 16)), S);
         Check_Status (S, Unsupported_Codec, "format tag" & Tag'Image);
         Check_Diagnostic (R.Diagnostics, DG.Wav_Unsupported_Format, "format tag" & Tag'Image);
         Check (R.Description.Codec = (if Tag = 16#F1AC# then FLAC else Other_Codec),
                "the codec of tag" & Tag'Image);
      end loop;
      --  A data chunk longer than the file: opened, cut, with a warning.
      R.Open_Memory (Custom_WAV (Good, Data_Bytes => 18, Data_Size => 1_000), S);
      Check_Status (S, Ok, "a cut data chunk opens");
      Check_Diagnostic (R.Diagnostics, DG.Wav_Chunk_Overflow, "a cut data chunk");
      Check_Diagnostic (R.Diagnostics, DG.Wav_Partial_Frame, "a partial last frame");
      Check_Equal (Long_Long_Integer (R.Description.Total_Frames), 4, "the whole frames of a cut chunk");
      R.Read (B, 100, S);
      Check (S = Ok and then B.Frames = 4, "the frames of a cut chunk");
      --  A chunk overflowing before the format: damage.
      declare
         X : F.Builder;
      begin
         X.Text ("RIFF");
         X.U32_LE (20);
         X.Text ("WAVE");
         X.Text ("junk");
         X.U32_LE (1_000);
         X.Text ("abcd");
         Expect (X.To_Array, Malformed, DG.Wav_Chunk_Overflow, "a chunk beyond the file before the format");
      end;
      declare
         X : F.Builder;
      begin
         X.Text ("RIFF");
         X.U32_LE (20);
         X.Text ("WAVE");
         X.U8 (1);
         X.Text ("bad");
         X.U32_LE (0);
         Expect (X.To_Array, Malformed, DG.Wav_Bad_Chunk, "an unprintable chunk identifier");
      end;
      --  A RIFF size larger than the file is a warning.
      declare
         W : Byte_Array := F.WAV_File (1, 8_000, 10, (others => <>));
      begin
         W (W'First + 4 .. W'First + 7) := [16#FF#, 16#FF#, 16#FF#, 16#7F#];
         R.Open_Memory (W, S);
         Check_Status (S, Ok, "a RIFF size beyond the file");
         Check_Diagnostic (R.Diagnostics, DG.Wav_Size_Mismatch, "a RIFF size beyond the file");
      end;
      --  A byte rate that disagrees is a warning.
      R.Open_Memory (Custom_WAV (Format_Chunk (1, 2, 8_000, 16, Byte_Rate => 5)), S);
      Check_Status (S, Ok, "a wrong byte rate is tolerated");
      Check_Diagnostic (R.Diagnostics, DG.Wav_Bad_Format, "a wrong byte rate");
      --  Truncated headers.
      declare
         W : constant Byte_Array := F.WAV_File (1, 8_000, 10, (others => <>));
      begin
         for Cut in 1 .. 43 loop
            R.Open_Memory (W (W'First .. W'First + Byte_Offset (Cut) - 1), S);
            Check (S /= Ok, "a file cut at" & Cut'Image & " is refused");
         end loop;
      end;
      --  Tag limits and invalid UTF-8.
      declare
         X : F.Builder;
         Info : Audiolib.Descriptions.Description;
      begin
         X.Text ("RIFF");
         X.U32_LE (0);
         X.Text ("WAVE");
         X.Text ("fmt ");
         X.U32_LE (16);
         X.Bytes (Good);
         X.Text ("LIST");
         X.U32_LE (4 + 3 * 12);
         X.Text ("INFO");
         for K in 1 .. 3 loop
            X.Text ("ICMT");
            X.U32_LE (4);
            X.U8 (16#41#);
            X.U8 (16#FF#);
            X.U8 (16#42#);
            X.U8 (0);
         end loop;
         X.Text ("data");
         X.U32_LE (4);
         X.U32_LE (0);
         X.Patch_U32_LE (4, Unsigned_32 (X.Length - 8));
         R.Open_Memory (X.To_Array, S, (Audiolib.Limits.Default with delta Max_Tags => 2));
         Check_Status (S, Ok, "tags beyond the limit");
         Info := R.Description;
         Check (Natural (Info.Tags.Length) = 2, "Max_Tags tags kept");
         Check (Audiolib.Descriptions.Value (Info.Tags (1)) = "A" & Character'Val (16#EF#) & Character'Val (16#BF#)
                & Character'Val (16#BD#) & "B", "an invalid byte became U+FFFD");
         Check_Diagnostic (R.Diagnostics, DG.Invalid_Utf8_Replaced, "invalid UTF-8");
         Check_Diagnostic (R.Diagnostics, DG.Tag_Limit, "the tag limit");
         R.Open_Memory (X.To_Array, S, (Audiolib.Limits.Default with delta Max_Tag_Bytes => 1));
         Info := R.Description;
         Check (S = Ok and then Audiolib.Descriptions.Value (Info.Tags (1)) = "A", "a cut tag");
         Check_Diagnostic (R.Diagnostics, DG.Field_Truncated, "a cut tag");
      end;
      --  Non-zero padding bits and non-finite floats are warnings.
      declare
         X : F.Builder;
      begin
         X.Text ("RIFF");
         X.U32_LE (0);
         X.Text ("WAVE");
         X.Text ("fmt ");
         X.U32_LE (40);
         X.Bytes (Extensible_Chunk (16, 12, 1));
         X.Text ("data");
         X.U32_LE (8);
         X.U16_LE (16#0010#);
         X.U16_LE (16#0013#);
         X.U16_LE (16#FFF0#);
         X.U16_LE (16#8000#);
         X.Patch_U32_LE (4, Unsigned_32 (X.Length - 8));
         R.Open_Memory (X.To_Array, S);
         R.Read (B, 10, S);
         Check (S = Ok and then B.Integer_Sample (1, 0) = 1 and then B.Integer_Sample (2, 0) = 1
                and then B.Integer_Sample (1, 1) = -1 and then B.Integer_Sample (2, 1) = -2048,
                "12 valid bits of 16");
         Check_Diagnostic (R.Diagnostics, DG.Pcm_Padding_Not_Zero, "padding bits");
      end;
      declare
         X : F.Builder;
      begin
         X.Text ("RIFF");
         X.U32_LE (0);
         X.Text ("WAVE");
         X.Text ("fmt ");
         X.U32_LE (16);
         X.Bytes (Format_Chunk (3, 1, 8_000, 32));
         X.Text ("data");
         X.U32_LE (12);
         X.U32_LE (16#7FC0_0000#);
         X.U32_LE (16#7F80_0000#);
         X.U32_LE (16#3F00_0000#);
         X.Patch_U32_LE (4, Unsigned_32 (X.Length - 8));
         R.Open_Memory (X.To_Array, S);
         R.Read (B, 10, S);
         Check (S = Ok and then B.Float_Sample (1, 0) = 0.0 and then B.Float_Sample (1, 1) = 0.0
                and then B.Float_Sample (1, 2) = 0.5, "NaN and infinity become 0.0");
         Check_Diagnostic (R.Diagnostics, DG.Pcm_Non_Finite, "non-finite floats");
      end;
   end Damaged_Inputs;

   type Packet_Case is record
      Identifier : String (1 .. 16);
      Length     : Positive;
      Bits       : Natural;
      Private_Kind : Natural;
      Shape      : F.Packet_Shape;
   end record;

   function P (Id : String; Bits : Natural; Shape : F.Packet_Shape; Private_Kind : Natural := 0)
      return Packet_Case
   is
      Result : Packet_Case := (Identifier => [others => ' '], Length => Id'Length, Bits => Bits,
                               Private_Kind => Private_Kind, Shape => Shape);
   begin
      Result.Identifier (1 .. Id'Length) := Id;
      return Result;
   end P;

   --  The decoder output values of ITU-T G.711, tables 1a and 2a (column 7): the first of every segment and the last of
   --  all, with the character signals of column 6. The others stand at equal steps between them.
   type Table_Row is record
      Signal : Natural;
      Value  : Positive;
      Step   : Positive;
   end record;

   type Table_Rows is array (Positive range <>) of Table_Row;

   --  Before the inversion of the even bits; the character signal grows with the value.
   A_Rows : constant Table_Rows :=
     [(2#1000_0000#, 1, 2), (2#1010_0000#, 66, 4), (2#1011_0000#, 132, 8), (2#1100_0000#, 264, 16),
      (2#1101_0000#, 528, 32), (2#1110_0000#, 1_056, 64), (2#1111_0000#, 2_112, 128)];

   --  The character signal falls as the value grows.
   Mu_Rows : constant Table_Rows :=
     [(2#1111_1110#, 2, 2), (2#1110_1111#, 33, 4), (2#1101_1111#, 99, 8), (2#1100_1111#, 231, 16),
      (2#1011_1111#, 495, 32), (2#1010_1111#, 1_023, 64), (2#1001_1111#, 2_079, 128), (2#1000_1111#, 4_191, 256)];

   --  What a byte of the law decodes to, in 16 bits.
   function Expected_Law (A_Law : Boolean; Code : Natural) return Integer is
      Magnitude : Integer := 0;
      Signal    : constant Natural := (if A_Law then Natural (Unsigned_8 (Code) xor 2#0101_0101#) else Code);
      Positive_Signal : constant Natural := Signal mod 128 + 128;
   begin
      if A_Law then
         for Row of A_Rows loop
            if Positive_Signal >= Row.Signal then
               Magnitude := 8 * (Row.Value + (Positive_Signal - Row.Signal) * Row.Step);
            end if;
         end loop;
      else
         for Row of Mu_Rows loop
            if Positive_Signal <= Row.Signal then
               Magnitude := 4 * (Row.Value + (Row.Signal - Positive_Signal) * Row.Step);
            end if;
         end loop;
      end if;
      return (if Signal >= 128 then Magnitude else -Magnitude);
   end Expected_Law;

   --  A WAVE file of 8-bit samples of a format tag.
   function Law_WAV (Tag, Channels : Positive; Data : Byte_Array) return Byte_Array is
      Result : Byte_Array :=
        Custom_WAV (Format_Chunk (Tag, Channels, 8_000, 8), Data_Bytes => 0, Data_Size => Data'Length) & Data;
      Size   : constant Natural := Result'Length - 8;
   begin
      Result (Result'First + 4) := Byte (Size mod 256);
      Result (Result'First + 5) := Byte (Size / 256);
      return Result;
   end Law_WAV;

   procedure Companded (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Codes  : constant Byte_Array := [for K in Byte_Offset range 0 .. 511 => Byte (K mod 256)];
      Config : Audiolib.Decoders.Configuration;
      Diags  : DG.Diagnostic_List;
      Dec    : Audiolib.Decoders.Decoder;
      R      : Audiolib.Readers.Reader;
      B      : Audiolib.Buffers.Buffer;
      S      : Status_Code;

      procedure Compare (A_Law : Boolean; Channels : Positive; What : String; First : Natural := 0) is
      begin
         Check_Status (S, Ok, What);
         Check (B.Channels = Channels and then B.Bits = 16
                and then (for all C in 1 .. Channels =>
                            (for all N in 0 .. B.Frames - 1 =>
                               Integer (B.Integer_Sample (C, N))
                                 = Expected_Law (A_Law, ((First + N) * Channels + C - 1) mod 256))),
                What & ": the values of the tables");
      end Compare;
   begin
      Check (Expected_Law (True, 2#1010_1010#) = 8 * 4_032 and then Expected_Law (True, 2#0010_1010#) = -(8 * 4_032)
             and then Expected_Law (False, 2#1000_0000#) = 4 * 8_031 and then Expected_Law (False, 0) = -(4 * 8_031)
             and then Expected_Law (False, 1) = -(4 * 7_775) and then Expected_Law (False, 255) = 0,
             "the largest values and the zero of the tables");
      for A_Law in Boolean loop
         declare
            Law  : constant String := (if A_Law then "alaw" else "ulaw");
            Tag  : constant Positive := (if A_Law then 6 else 7);
         begin
            for Channels in 1 .. 2 loop
               for Form in 1 .. 2 loop
                  Audiolib.Decoders.From_Container
                    ((if Form = 1 then Law else "A_MS/ACM"),
                     (if Form = 1 then [1 .. 0 => 0] else Format_Chunk (Tag, Channels, 8_000, 8)),
                     8_000, Channels, (if Form = 1 then 16 else 8), Config, Diags, S);
                  Check_Status (S, Ok, Law & " configuration");
                  Dec.Configure (Config, S);
                  Check (S = Ok and then Dec.Description.Codec = PCM and then Dec.Description.Bits_Per_Sample = 16,
                         Law & " description");
                  Dec.Decode (Codes, B, S);
                  Compare (A_Law, Channels, Law & " packets");
                  Check_Equal (Long_Long_Integer (B.Frames), Long_Long_Integer (512 / Channels), Law & " frames");
               end loop;
               R.Open_Memory (Law_WAV (Tag, Channels, Codes), S);
               Check (S = Ok and then R.Description.Container = WAV and then R.Description.Codec = PCM
                      and then R.Description.Bits_Per_Sample = 16
                      and then R.Description.Total_Frames = Frame_Count (512 / Channels),
                      Law & " in WAVE");
            end loop;
            R.Open_Memory (Law_WAV (Tag, 2, Codes), S);
            R.Read (B, 1_000, S);
            Compare (A_Law, 2, Law & " samples in WAVE");
            R.Seek (77, S);
            R.Read (B, 20, S);
            Compare (A_Law, 2, Law & " after a seek", 77);
            R.Open_Memory (Custom_WAV (Format_Chunk (Tag, 2, 8_000, 16)), S);
            Check_Status (S, Malformed, Law & " of 16 bits");
            Check_Diagnostic (R.Diagnostics, DG.Wav_Bad_Format, Law & " of 16 bits");
         end;
      end loop;
   end Companded;

   procedure Packet_PCM (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Packets : constant array (Positive range <>) of Packet_Case :=
        [P ("A_PCM/INT/LIT", 8, (Unsigned_Samples => True, Container => 8, Valid => 8, others => <>)),
         P ("A_PCM/INT/LIT", 16, (others => <>)),
         P ("A_PCM/INT/LIT", 20, (Container => 24, Valid => 20, others => <>)),
         P ("A_PCM/INT/LIT", 24, (Container => 24, Valid => 24, others => <>)),
         P ("A_PCM/INT/LIT", 32, (Container => 32, Valid => 32, others => <>)),
         P ("A_PCM/INT/BIG", 8, (Unsigned_Samples => True, Container => 8, Valid => 8, Big_Endian => True,
                                 others => <>)),
         P ("A_PCM/INT/BIG", 16, (Big_Endian => True, others => <>)),
         P ("A_PCM/INT/BIG", 24, (Container => 24, Valid => 24, Big_Endian => True, others => <>)),
         P ("A_PCM/FLOAT/IEEE", 32, (Float_Samples => True, Container => 32, Valid => 32, others => <>)),
         P ("A_PCM/FLOAT/IEEE", 64, (Float_Samples => True, Container => 64, Valid => 64, others => <>)),
         P ("sowt", 16, (others => <>)),
         P ("sowt", 24, (Container => 24, Valid => 24, others => <>)),
         P ("twos", 16, (Big_Endian => True, others => <>)),
         P ("twos", 8, (Container => 8, Valid => 8, Big_Endian => True, others => <>)),
         P ("raw ", 8, (Unsigned_Samples => True, Container => 8, Valid => 8, others => <>)),
         P ("in24", 24, (Container => 24, Valid => 24, Big_Endian => True, others => <>)),
         P ("in24", 24, (Container => 24, Valid => 24, others => <>), Private_Kind => 1),
         P ("in32", 32, (Container => 32, Valid => 32, Big_Endian => True, others => <>)),
         P ("fl32", 32, (Float_Samples => True, Container => 32, Valid => 32, Big_Endian => True, others => <>)),
         P ("fl64", 64, (Float_Samples => True, Container => 64, Valid => 64, Big_Endian => True, others => <>)),
         P ("fl32", 32, (Float_Samples => True, Container => 32, Valid => 32, others => <>), Private_Kind => 1),
         P ("lpcm", 24, (Container => 24, Valid => 24, Big_Endian => True, others => <>), Private_Kind => 2),
         P ("lpcm", 32, (Float_Samples => True, Container => 32, Valid => 32, others => <>), Private_Kind => 3),
         P ("lpcm", 16, (Unsigned_Samples => True, Container => 16, Valid => 16, others => <>),
            Private_Kind => 4),
         P ("ipcm", 24, (Container => 24, Valid => 24, others => <>), Private_Kind => 5),
         P ("ipcm", 16, (Big_Endian => True, others => <>), Private_Kind => 6),
         P ("fpcm", 64, (Float_Samples => True, Container => 64, Valid => 64, others => <>), Private_Kind => 7),
         P ("A_MS/ACM", 16, (others => <>), Private_Kind => 8),
         P ("WAVEFORMATEX", 24, (Container => 24, Valid => 20, others => <>), Private_Kind => 9)];
      Channels : constant := 2;
      Frames   : constant := 300;
   begin
      for K in Packets'Range loop
         declare
            Item : constant Packet_Case := Packets (K);
            Id   : constant String := Item.Identifier (1 .. Item.Length);
            Wave : constant Byte_Array :=
              (if Item.Private_Kind = 9
               then Extensible_Chunk (24, 20, 1)
               else Format_Chunk (1, Channels, 48_000, Item.Bits));
            Priv : constant Byte_Array :=
              (case Item.Private_Kind is
                  when 1 => [0, 1],
                  when 2 => [0, 0, 0, 16#0E#],
                  when 3 => [0, 0, 0, 16#09#],
                  when 4 => [0, 0, 0, 16#08#],
                  when 5 => [0, 0, 0, 0, 1, 24],
                  when 6 => [0, 0, 0, 0, 0, 16],
                  when 7 => [0, 0, 0, 0, 1, 64],
                  when 8 | 9 => Wave,
                  when others => [1 .. 0 => 0]);
            Config : Audiolib.Decoders.Configuration;
            Diags  : DG.Diagnostic_List;
            Dec    : Audiolib.Decoders.Decoder;
            B      : Audiolib.Buffers.Buffer;
            S      : Status_Code;
            Tag    : constant String := Id & Item.Bits'Image & " case" & K'Image;
         begin
            Audiolib.Decoders.From_Container (Id, Priv, 48_000, Channels, Item.Bits, Config, Diags, S);
            Check_Status (S, Ok, Tag & " configuration");
            Check (Config.Codec = PCM and then Config.Channels = Channels and then Config.Sample_Rate = 48_000,
                   Tag & " codec, channels and rate");
            Dec.Configure (Config, S);
            Check_Status (S, Ok, Tag & " configure");
            for Part in 0 .. 2 loop
               Dec.Decode (F.PCM_Packet (Channels, Frames / 3, Item.Shape, First => Part * (Frames / 3)), B, S);
               Check_Status (S, Ok, Tag & " decode");
               Check (B.Frames = Frames / 3 and then Matches_Signal (B, Item.Shape.Float_Samples,
                                                                     Item.Shape.Container = 32, Item.Shape.Valid,
                                                                     Part * (Frames / 3)),
                      Tag & " samples equal the signal");
            end loop;
            Dec.Decode (F.PCM_Packet (Channels, 2, Item.Shape) (1 .. 3), B, S);
            Check_Status (S, Malformed, Tag & " a partial frame");
            Check_Diagnostic (Dec.Diagnostics, DG.Pcm_Partial_Frame, Tag & " a partial frame");
            Dec.Reset;
            Check (Dec.Is_Configured and then Dec.Description.Codec = PCM, Tag & " reset keeps the configuration");
         end;
      end loop;
      declare
         Config : Audiolib.Decoders.Configuration;
         Diags  : DG.Diagnostic_List;
         Dec    : Audiolib.Decoders.Decoder;
         B      : Audiolib.Buffers.Buffer;
         S      : Status_Code;
      begin
         Audiolib.Decoders.From_Container ("A_XYZ", [1 .. 0 => 0], 48_000, 2, 16, Config, Diags, S);
         Check (S = Unsupported_Codec and then DG.Contains (Diags, DG.Config_Unknown_Identifier),
                "an unknown identifier");
         Audiolib.Decoders.From_Container ("A_VORBIS", [1 .. 0 => 0], 48_000, 2, 16, Config, Diags, S);
         Check (S = Malformed and then Config.Codec = Vorbis, "A_VORBIS without its headers (supported from M3)");
         Audiolib.Decoders.From_Container ("A_OPUS", [1 .. 0 => 0], 48_000, 2, 16, Config, Diags, S);
         Check (S = (if Patented then Malformed else Unsupported_Codec) and then Config.Codec = Opus,
                "A_OPUS without its OpusHead");
         Audiolib.Decoders.From_Container ("Opus", [1 .. 0 => 0], 48_000, 2, 16, Config, Diags, S);
         Check (S = (if Patented then Malformed else Unsupported_Codec) and then Config.Codec = Opus,
                "Opus without its dOps");
         Audiolib.Decoders.From_Container ("ac-3", [1 .. 0 => 0], 0, 0, 0, Config, Diags, S);
         Check (S = Invalid_Argument and then Config.Codec = AC3, "ac-3 without any description (supported from M7)");
         Audiolib.Decoders.From_Container ("alac", [1 .. 0 => 0], 48_000, 2, 16, Config, Diags, S);
         Check (S = Malformed and then Config.Codec = ALAC, "alac without its cookie (supported from M9)");
         Audiolib.Decoders.From_Container ("mp4a", [1 .. 0 => 0], 48_000, 2, 16, Config, Diags, S);
         Check (S = (if Patented then Malformed else Unsupported_Codec) and then Config.Codec = AAC,
                "mp4a without its configuration");
         for Id of String_Array'[new String'("A_MPC"), new String'("A_REAL/COOK")]
         loop
            Audiolib.Decoders.From_Container (Id.all, [1 .. 0 => 0], 48_000, 2, 16, Config, Diags, S);
            Check (S = Unsupported_Codec and then Config.Codec /= Unknown_Codec and then Config.Codec /= PCM,
                   Id.all & " is recognised and not supported");
         end loop;
         Audiolib.Decoders.From_Container ("A_PCM/INT/LIT", [1 .. 0 => 0], 48_000, 2, 0, Config, Diags, S);
         Check_Status (S, Invalid_Argument, "integer PCM without a bit depth");
         Audiolib.Decoders.From_Container ("A_PCM/FLOAT/IEEE", [1 .. 0 => 0], 48_000, 2, 16, Config, Diags, S);
         Check_Status (S, Unsupported_Feature, "16-bit float PCM");
         Audiolib.Decoders.From_Container ("A_PCM/INT/LIT", [1 .. 0 => 0], 0, 2, 16, Config, Diags, S);
         Check_Status (S, Invalid_Argument, "PCM without a rate");
         Audiolib.Decoders.From_Container ("lpcm", [0, 0], 48_000, 2, 16, Config, Diags, S);
         Check_Status (S, Malformed, "lpcm without its flags");
         Audiolib.Decoders.From_Container ("lpcm", [0, 0, 0, 16#2C#], 48_000, 2, 16, Config, Diags, S);
         Check_Status (S, Unsupported_Feature, "non-interleaved lpcm");
         Audiolib.Decoders.From_Container ("ipcm", [0, 0, 0], 48_000, 2, 16, Config, Diags, S);
         Check_Status (S, Malformed, "a short pcmC");
         Audiolib.Decoders.From_Container ("A_MS/ACM", Format_Chunk (1, 2, 44_100, 16), 48_000, 2, 16, Config,
                                           Diags, S);
         Check (S = Ok and then Config.Sample_Rate = 44_100 and then DG.Contains (Diags, DG.Config_Mismatch),
                "a WAVEFORMATEX that disagrees with the container wins with a warning");
         Audiolib.Decoders.From_Container ("A_MS/ACM", Format_Chunk (16#55#, 2, 44_100, 0, Align => 1), 0, 0, 0,
                                           Config, Diags, S);
         Check (S = Ok and then Config.Codec = MPEG_Audio and then Config.Byte_Stream, "an MP3 WAVEFORMATEX");
         Audiolib.Decoders.From_Container ("A_PCM/INT/LIT", [1 .. 0 => 0], 48_000, 2, 16, Config, Diags, S);
         Dec.Configure (Config, S, (Audiolib.Limits.Default with delta Max_Packet_Bytes => 8));
         Dec.Decode (F.PCM_Packet (2, 3, (others => <>)), B, S);
         Check_Status (S, Over_Limit, "a packet above Max_Packet_Bytes");
         Dec.Configure (Config, S, (Audiolib.Limits.Default with delta Max_Block_Frames => 2));
         Dec.Decode (F.PCM_Packet (2, 3, (others => <>)), B, S);
         Check_Status (S, Over_Limit, "a packet above Max_Block_Frames");
         Dec.Configure ((Config with delta Channels => 9), S);
         Check_Status (S, Over_Limit, "nine channels");
         Dec.Configure ((Config with delta Layout => (Container_Bits => 12, Valid_Bits => 12, others => <>)), S);
         Check_Status (S, Unsupported_Feature, "a 12-bit container");
         Check (not Dec.Is_Configured, "a failed configure leaves the decoder unconfigured");
         Dec.Decode (F.PCM_Packet (2, 3, (others => <>)), B, S);
         Check_Status (S, Invalid_State, "decode without configuration");
      end;
      --  The channel mask of an extensible wave format names the loudspeakers.
      declare
         Config : Audiolib.Decoders.Configuration;
         Dec    : Audiolib.Decoders.Decoder;
         Diags  : DG.Diagnostic_List;
         S      : Status_Code;
         Format : Byte_Array := Extensible_Chunk (16, 16, 1);
         Info   : Audiolib.Descriptions.Description;
      begin
         Format (Format'First + 20) := 16#30#;
         Audiolib.Decoders.From_Container ("A_MS/ACM", Format, 0, 0, 0, Config, Diags, S);
         Check_Status (S, Ok, "an extensible format");
         Dec.Configure (Config, S);
         Check_Status (S, Ok, "a decoder for an extensible format");
         Info := Dec.Description;
         Check (Info.Channel_Mask_Known and then Natural (Info.Channel_Mask) = 16#30#
                and then Info.Positions (1) = Audiolib.Descriptions.Back_Left
                and then Info.Positions (2) = Audiolib.Descriptions.Back_Right,
                "the loudspeakers of the channel mask");
      end;
   end Packet_PCM;

   procedure Conversions (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Audiolib.Buffers;
      B : Buffer;
      S : Status_Code;
      Values : constant Integer_Samples :=
        [16#7F_FFFF#, -16#80_0000#, 16#80#, -16#81#, -16#80#, 16#7F#, 0, 16#12_3456#];
      Floats : constant Float_Samples :=
        [1.0, -1.0, 0.5, 1.0 / 65_536.0, -0.5 / 32_768.0, 2.0, -3.0, 0.25];
      Out16 : Byte_Array (1 .. 16);
      Out24 : Byte_Array (1 .. 24);
      Out32 : Byte_Array (1 .. 32);
      function S16 (Data : Byte_Array; K : Natural) return Integer is
        (Integer (Data (Data'First + Byte_Offset (2 * K))) + 256 * Integer (Data (Data'First + Byte_Offset (2 * K + 1)))
         - (if Data (Data'First + Byte_Offset (2 * K + 1)) >= 128 then 65_536 else 0));
   begin
      B.Prepare (1, 8, Audiolib.Descriptions.Integer_Samples, 24, S);
      B.Put (1, 0, Values);
      B.Set_Frames (8);
      Check (B.Interleaved_Bytes (Signed_16) = 16, "interleaved size");
      B.Interleave (Signed_16, Out16);
      Check (S16 (Out16, 0) = 32_767 and then S16 (Out16, 1) = -32_768 and then S16 (Out16, 2) = 1
             and then S16 (Out16, 3) = -1 and then S16 (Out16, 4) = 0 and then S16 (Out16, 5) = 0
             and then S16 (Out16, 6) = 0 and then S16 (Out16, 7) = 16#1234#,
             "24 to 16 bits: rounded to nearest, ties up, clamped");
      B.Interleave (Signed_24, Out24);
      Check (Out24 (1 .. 3) = [16#FF#, 16#FF#, 16#7F#] and then Out24 (22 .. 24) = [16#56#, 16#34#, 16#12#],
             "24 bits unchanged");
      B.Interleave (Signed_32, Out32);
      Check (Out32 (1 .. 4) = [16#00#, 16#FF#, 16#FF#, 16#7F#] and then Out32 (5 .. 8) = [0, 0, 0, 16#80#],
             "24 to 32 bits: left-justified");
      B.Interleave (Float_32, Out32);
      Check (Out32 (5 .. 8) = [0, 0, 16#80#, 16#BF#], "-2 ** 23 is exactly -1.0");
      Check (B.Normalised_Sample (1, 2) = 128.0 / 2.0 ** 23, "normalised integers");
      Check (B.Converted_Sample (1, 7, 8) = 16#12#, "24 to 8 bits");
      B.Prepare (1, 8, Audiolib.Descriptions.Float_Samples, 0, S);
      B.Put (1, 0, Floats);
      B.Set_Frames (8);
      B.Interleave (Signed_16, Out16);
      Check (S16 (Out16, 0) = 32_767 and then S16 (Out16, 1) = -32_768 and then S16 (Out16, 2) = 16_384
             and then S16 (Out16, 3) = 1 and then S16 (Out16, 4) = 0 and then S16 (Out16, 5) = 32_767
             and then S16 (Out16, 6) = -32_768 and then S16 (Out16, 7) = 8_192,
             "floats to 16 bits: scaled, rounded and clamped");
      B.Interleave (Float_32, Out32);
      Check (Out32 (1 .. 4) = [0, 0, 16#80#, 16#3F#] and then Out32 (21 .. 24) = [0, 0, 0, 16#40#]
             and then Out32 (25 .. 28) = [0, 0, 16#40#, 16#C0#],
             "floats kept as floats, unclamped");
      B.Prepare (2, 2, Audiolib.Descriptions.Integer_Samples, 16, S);
      B.Put (1, 0, Integer_Samples'[1, 3]);
      B.Put (2, 0, Integer_Samples'[2, 4]);
      B.Set_Frames (2);
      declare
         Out4 : Byte_Array (1 .. 8);
      begin
         B.Interleave (Signed_16, Out4);
         Check (Out4 = [1, 0, 2, 0, 3, 0, 4, 0], "frames interleave channels in order");
      end;
      B.Prepare (0, 2, Audiolib.Descriptions.Integer_Samples, 16, S);
      Check_Status (S, Invalid_Argument, "zero channels");
      B.Prepare (1, 2, Audiolib.Descriptions.Integer_Samples, 33, S);
      Check_Status (S, Invalid_Argument, "33 bits");
   end Conversions;

   procedure Mutations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Seed : Unsigned_32 := 7;
      function Next return Unsigned_32 is
      begin
         Seed := Seed xor Shift_Left (Seed, 13);
         Seed := Seed xor Shift_Right (Seed, 17);
         Seed := Seed xor Shift_Left (Seed, 5);
         return Seed;
      end Next;
   begin
      for K in Cases'Range loop
         declare
            Original : constant Byte_Array := F.WAV_File (Cases (K).Channels, 8_000, 40, Cases (K).Shape, True);
         begin
            for Round in 1 .. 60 loop
               declare
                  Data : Byte_Array := Original;
                  R    : Audiolib.Readers.Reader;
                  B    : Audiolib.Buffers.Buffer;
                  S    : Status_Code;
               begin
                  for Flip in 1 .. 1 + Natural (Next mod 4) loop
                     declare
                        At_Byte : constant Byte_Offset :=
                          Data'First + Byte_Offset (Next mod Unsigned_32 (Natural'Min (Data'Length, 120)));
                     begin
                        Data (At_Byte) := Byte (Next mod 256);
                     end;
                  end loop;
                  R.Open_Memory (Data, S);
                  if S = Ok then
                     loop
                        R.Read (B, 17, S);
                        exit when S /= Ok;
                     end loop;
                     R.Seek (R.Description.Total_Frames / 2, S);
                  end if;
               end;
            end loop;
         end;
      end loop;
      Check (True, "no mutated WAV file raised");
   end Mutations;

   procedure Edit_Info (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Ada.Strings.Unbounded;
      use Audiolib.Flac_Tags;
      function LE (N : Natural) return String is
        (Character'Val (N) & String'(1 .. 3 => ASCII.NUL));
      function Chunk (Id, Data : String) return String is
        (Id & LE (Data'Length) & Data & (if Data'Length mod 2 = 0 then "" else "!"));
      function Wave (Data : String) return String is ("RIFF" & LE (4 + Data'Length) & "WAVE" & Data);
      Fmt : constant String := Chunk ("fmt ", String'(1 .. 16 => ASCII.NUL));
      Sound : constant String := Chunk ("data", "abc");
      Artist_Tag : constant String := Chunk ("IART", "test" & ASCII.NUL);
      Old : constant String := Chunk ("INAM", "old" & ASCII.NUL);
      Extra : constant String := Chunk ("JUNK", "123");
      Bytes : constant String := Wave
        (Fmt & Chunk ("LIST", "INFO" & Old) & Sound & Chunk ("LIST", "INFO" & Artist_Tag & Old) & Extra);
      H, R : Unbounded_String;
      Pos, N : Natural;
      St : Status_Code;
      D : DG.Diagnostic_List;
      procedure Change (S : String; Value : String; Key : Field := Title) is
      begin
         Wav_Tags.Rewrite (S, Key, Value, H, R, Pos, N, St, D);
      end Change;
   begin
      Change (Bytes, "Hi");
      Check (St = Ok and then N = 3 and then Bytes (Pos + 1 .. Pos + N) = "abc", "data span");
      Check (Index (H, "Hi" & ASCII.NUL & ASCII.NUL) > 0 and Index (H, Old) = 0 and Index (R, Old) = 0,
             "replace all repeated fields and pad");
      Check (To_String (R) = "!" & Chunk ("LIST", "INFO" & Artist_Tag) & Extra, "preserve trailing chunks");
      declare
         New_File : constant String := To_String (H) & "abc" & To_String (R);
      begin
         Change (New_File, "");
         Check (St = Ok and then To_String (H) & "abc" & To_String (R) =
                  Wave (Fmt & Sound & Chunk ("LIST", "INFO" & Artist_Tag) & Extra), "remove");
      end;
      Change (Bytes, "image", Front_Cover);
      Check (St = Unsupported_Feature, "no cover in INFO");
      Change (Bytes, "a" & ASCII.NUL);
      Check (St = Invalid_Argument, "reject embedded NUL");
      Change (Wave (Fmt & Sound & Sound), "x");
      Check (St = Malformed, "ambiguous data");
      Change (Wave (Fmt & Sound & Chunk ("LIST", "INFOINAM" & LE (5) & "xx")), "x");
      Check (St = Malformed, "truncated INFO subchunk");
      for I in 1 .. Bytes'Last - 1 loop
         Change (Bytes (1 .. I), "x");
         Check (St /= Ok and Pos = 0 and N = 0 and Length (H) = 0 and Length (R) = 0, "truncated RIFF");
      end loop;
   end Edit_Info;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Edit_Info'Access, "WAVE INFO text edits");
      Register_Routine (T, Every_Layout'Access, "M1-01 every WAV layout decodes to the generated samples");
      Register_Routine (T, Blocks_And_Seeks'Access, "M1-02 block reads and exact seeks equal one read");
      Register_Routine (T, Damaged_Inputs'Access, "M1-03 malformed, truncated, unsupported and over-limit WAV");
      Register_Routine (T, Packet_PCM'Access, "M1-04 packet-level PCM of every container identifier");
      Register_Routine (T, Companded'Access, "M1-04 A-law and mu-law give the values of ITU-T G.711");
      Register_Routine (T, Conversions'Access, "M1-05 interleaving and sample conversions");
      Register_Routine (T, Mutations'Access, "M1-06 mutated WAV fixtures never raise");
   end Register_Tests;

end Audiolib.Testing.Test_WAV;
