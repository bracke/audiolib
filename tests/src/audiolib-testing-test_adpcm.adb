with GNAT.SHA256;
with Interfaces;
with Audiolib.Buffers;
with Audiolib.Decoders;
with Audiolib.Diagnostics;
with Audiolib.Limits;
with Audiolib.Readers;
with Audiolib.Testing.Support;
with Audiolib_Fixtures.ADPCM;

package body Audiolib.Testing.Test_ADPCM is

   use Audiolib.Testing.Support;
   use Interfaces;
   use type Byte_Offset;
   use type Audiolib_Fixtures.ADPCM.Variant;

   package Coded renames Audiolib_Fixtures.ADPCM;
   package DG renames Audiolib.Diagnostics;

   Default : Audiolib.Limits.Limits renames Audiolib.Limits.Default;

   No_Bytes : constant Byte_Array := [1 .. 0 => 0];

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M12 ADPCM"));

   function Total (Item : Coded.Shape) return Positive is (Item.Blocks * Coded.Block_Frames (Item));

   --  The WAVEFORMATEX as Matroska stores it, or the identifier of QuickTime.
   function Identifier (Item : Coded.Shape) return String is
     (if Item.Kind = Coded.QuickTime then "ima4" else "A_MS/ACM");

   procedure Set_Up (D : in out Audiolib.Decoders.Decoder; Item : Coded.Shape; S : out Status_Code) is
      Config : Audiolib.Decoders.Configuration;
      Diags  : DG.Diagnostic_List;
   begin
      Audiolib.Decoders.From_Container
        (Identifier (Item), Coded.Format (Item), Item.Rate, Item.Channels, 0, Config, Diags, S);
      Check (S = Ok and then Config.Codec = ADPCM, "the identifier is ADPCM: " & S'Image);
      D.Configure (Config, S);
   end Set_Up;

   --  Whether the frames of B are those of Samples from First on, each within Slack.
   function Same
     (B : Audiolib.Buffers.Buffer; Samples : Coded.Sample_Array; First : Natural; Slack : Natural := 0)
      return Boolean is
     (B.Channels = Samples'Length (1) and then First + B.Frames <= Samples'Length (2)
      and then (for all C in 1 .. B.Channels =>
                  (for all N in 0 .. B.Frames - 1 =>
                     abs (B.Integer_Sample (C, N) - Samples (C, First + N)) <= Integer_32 (Slack))));

   ------------------------------------------------------------------------------------------------------------
   --  M12-01

   procedure Packets (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S : Status_Code;
      B : Audiolib.Buffers.Buffer;
   begin
      for Item of Coded.Cases loop
         declare
            D       : Audiolib.Decoders.Decoder;
            Shape   : Coded.Shape renames Item.Shape;
            Frames  : constant Positive := Coded.Block_Frames (Shape);
            Size    : constant Byte_Offset := Byte_Offset (Shape.Block_Bytes);
            Data    : Audiolib_Fixtures.Builder;
            Samples : Coded.Sample_Array (1 .. Shape.Channels, 0 .. Total (Shape) - 1);
         begin
            Coded.Write (Shape, Data, Samples);
            declare
               Blocks : constant Byte_Array := Data.To_Array;
               Place  : Byte_Offset := Blocks'First;
               First  : Natural := 0;
               Many   : Positive := 1;
            begin
               Check (GNAT.SHA256.Digest (Blocks) = Item.Digest.all, Item.Name.all & ": the blocks FFmpeg confirmed");
               Set_Up (D, Shape, S);
               Check_Status (S, Ok, Item.Name.all);
               Check (D.Description.Codec = ADPCM and then D.Description.Channels = Shape.Channels
                      and then D.Description.Sample_Rate = Shape.Rate and then D.Description.Bits_Per_Sample = 16,
                      Item.Name.all & ": the description");
               --  Packets of one, two and three blocks in turn.
               while Place <= Blocks'Last loop
                  declare
                     Last : constant Byte_Offset :=
                       Byte_Offset'Min (Blocks'Last, Place + Byte_Offset (Many) * Size - 1);
                  begin
                     D.Decode (Blocks (Place .. Last), B, S);
                     Check_Status (S, Ok, Item.Name.all & " at" & First'Image);
                     Check (B.Frames = Natural ((Last - Place + 1) / Size) * Frames and then Same (B, Samples, First),
                            Item.Name.all & ": the samples from" & First'Image);
                     First := First + B.Frames;
                     Place := Last + 1;
                     Many := Many mod 3 + 1;
                  end;
               end loop;
               Check_Equal (Long_Long_Integer (First), Long_Long_Integer (Total (Shape)),
                            Item.Name.all & ": the length");
               --  After a reset a block stands alone; that of QuickTime leaves out the last 7 bits of its start.
               D.Reset;
               D.Decode (Blocks (Blocks'First + Size .. Blocks'First + 2 * Size - 1), B, S);
               Check (S = Ok and then Same (B, Samples, Frames, (if Shape.Kind = Coded.QuickTime then 127 else 0)),
                      Item.Name.all & ": after a reset");
            end;
         end;
      end loop;
   end Packets;

   ------------------------------------------------------------------------------------------------------------
   --  M12-02

   procedure Files (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S : Status_Code;
      B : Audiolib.Buffers.Buffer;
      R : Audiolib.Readers.Reader;
   begin
      for Item of Coded.Cases loop
         declare
            Shape   : Coded.Shape renames Item.Shape;
            Slack   : constant Natural := (if Shape.Kind = Coded.QuickTime then 127 else 0);
            Data    : Audiolib_Fixtures.Builder;
            Samples : Coded.Sample_Array (1 .. Shape.Channels, 0 .. Total (Shape) - 1);
            Short   : constant Positive := Total (Shape) - 21;
            Length  : constant Positive := (if Shape.Kind = Coded.QuickTime then Total (Shape) else Short);
            First   : Natural := 0;
            Step    : Positive := 1;
         begin
            Coded.Write (Shape, Data, Samples);
            R.Open_Memory (Coded.File (Shape, Frames => Short), S);
            Check_Status (S, Ok, Item.Name.all & " as a file");
            Check (R.Description.Codec = ADPCM and then R.Description.Total_Known and then R.Description.Seekable
                   and then R.Description.Total_Frames = Frame_Count (Length)
                   and then R.Description.Sample_Rate = Shape.Rate, Item.Name.all & ": the description of the file");
            loop
               R.Read (B, Step, S);
               exit when S = End_Of_Stream;
               Check (S = Ok and then B.Frames in 1 .. Step and then Same (B, Samples, First),
                      Item.Name.all & ": the file from" & First'Image);
               First := First + B.Frames;
               Step := Step mod 700 + 13;
            end loop;
            Check_Equal (Long_Long_Integer (First), Long_Long_Integer (Length), Item.Name.all & ": the file's length");
            for K in 0 .. 60 loop
               First := (K * 7_919) mod Length;
               R.Seek (Frame_Count (First), S);
               Check_Status (S, Ok, Item.Name.all & ": seek");
               R.Read (B, 90, S);
               Check (S = Ok and then R.Position = Frame_Count (First + B.Frames)
                      and then Same (B, Samples, First, Slack),
                      Item.Name.all & ": after a seek to" & First'Image);
            end loop;
            R.Seek (Frame_Count (Length), S);
            R.Read (B, 1, S);
            Check_Status (S, End_Of_Stream, Item.Name.all & ": the end");
         end;
      end loop;
      --  Without a fact chunk, or with an impossible one, the blocks tell the length; a cut block counts as far as it
      --  goes: whole codes (Microsoft), whole groups of eight (IMA).
      declare
         Shape : constant Coded.Shape := Coded.Cases (1).Shape;
         Whole : constant Byte_Array := Coded.File (Shape);
         Other : constant Coded.Shape := Coded.Cases (3).Shape;
         IMA   : constant Byte_Array := Coded.File (Other);
      begin
         R.Open_Memory (Whole, S);
         Check (S = Ok and then R.Description.Total_Frames = Frame_Count (Total (Shape)), "no fact chunk");
         R.Open_Memory (Coded.File (Shape, Total (Shape) + 1), S);
         Check (S = Ok and then R.Description.Total_Frames = Frame_Count (Total (Shape)), "too long a fact chunk");
         R.Open_Memory (Whole (Whole'First .. Whole'Last - 10), S);
         Check (S = Ok and then R.Description.Total_Frames = Frame_Count (Total (Shape) - 20), "a cut Microsoft block");
         R.Open_Memory (IMA (IMA'First .. IMA'Last - 10), S);
         Check (S = Ok and then R.Description.Total_Frames = Frame_Count (Total (Other) - 24), "a cut IMA block");
         loop
            R.Read (B, 5_000, S);
            exit when S /= Ok;
         end loop;
         Check_Status (S, End_Of_Stream, "a cut IMA block is read");
      end;
   end Files;

   ------------------------------------------------------------------------------------------------------------
   --  M12-03

   procedure Damage (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S : Status_Code;
      B : Audiolib.Buffers.Buffer;
      MS     : constant Coded.Shape := Coded.Cases (1).Shape;
      DVI    : constant Coded.Shape := Coded.Cases (3).Shape;
      Apple  : constant Coded.Shape := Coded.Cases (5).Shape;

      --  A WAVEFORMATEX whose 16-bit field at Offset is Value.
      function Changed (Item : Coded.Shape; Offset : Byte_Offset; Value : Natural) return Byte_Array is
         Result : Byte_Array := Coded.Format (Item);
      begin
         Result (Result'First + Offset) := Byte (Value mod 256);
         Result (Result'First + Offset + 1) := Byte (Value / 256);
         return Result;
      end Changed;

      procedure Refuse
        (Format : Byte_Array; Want : Status_Code; Code : DG.Diagnostic_Code; What : String;
         Bounds : Audiolib.Limits.Limits := Default)
      is
         D      : Audiolib.Decoders.Decoder;
         Config : Audiolib.Decoders.Configuration;
         Diags  : DG.Diagnostic_List;
      begin
         Audiolib.Decoders.From_Container ("A_MS/ACM", Format, 0, 0, 0, Config, Diags, S);
         if S = Ok then
            D.Configure (Config, S, Bounds);
            Diags := D.Diagnostics;
         end if;
         Check_Status (S, Want, What);
         Check_Diagnostic (Diags, Code, What);
      end Refuse;

      Config : Audiolib.Decoders.Configuration;
      Diags  : DG.Diagnostic_List;
   begin
      Refuse (Changed (MS, 14, 3), Unsupported_Feature, DG.Adpcm_Unsupported, "codes of 3 bits");
      Refuse (Changed (MS, 2, 3), Malformed, DG.Adpcm_Bad_Configuration, "Microsoft ADPCM of three channels");
      Refuse (Changed (MS, 12, 7), Malformed, DG.Adpcm_Bad_Configuration, "a block of a header alone");
      Refuse (Changed (MS, 20, 8), Malformed, DG.Adpcm_Bad_Configuration, "fewer coefficients than stated");
      Refuse (Changed (MS, 20, 300), Malformed, DG.Adpcm_Bad_Configuration, "more than 256 coefficient pairs");
      Refuse (Coded.Format (DVI), Over_Limit, DG.Generic_Limit, "Max_Block_Frames",
              (Default with delta Max_Block_Frames => 504));
      Refuse (Coded.Format (DVI), Over_Limit, DG.Generic_Limit, "Max_Packet_Bytes",
              (Default with delta Max_Packet_Bytes => 255));
      Refuse (Coded.Format (Coded.Cases (4).Shape), Over_Limit, DG.Generic_Limit, "Max_Channels",
              (Default with delta Max_Channels => 1));
      Audiolib.Decoders.From_Container ("ima4", No_Bytes, 0, 1, 0, Config, Diags, S);
      Check_Status (S, Invalid_Argument, "ima4 without a rate");
      Check_Diagnostic (Diags, DG.Adpcm_Bad_Configuration, "ima4 without a rate");

      --  A stated number of frames that the block cannot hold is not believed, a smaller one is.
      for Stated in 504 .. 506 loop
         declare
            D : Audiolib.Decoders.Decoder;
         begin
            Audiolib.Decoders.From_Container ("A_MS/ACM", Changed (DVI, 18, Stated), 0, 0, 0, Config, Diags, S);
            D.Configure (Config, S);
            D.Decode (Coded.Blocks (DVI) (1 .. 256), B, S);
            Check (S = Ok and then B.Frames = Natural'Min (Stated, 505), "stated frames" & Stated'Image);
         end;
      end loop;

      --  Blocks with an impossible header are silent, and the next one is not affected.
      for Item of Coded.Case_Array'[Coded.Cases (1), Coded.Cases (3), Coded.Cases (5)] loop
         declare
            D       : Audiolib.Decoders.Decoder;
            Shape   : Coded.Shape renames Item.Shape;
            Frames  : constant Positive := Coded.Block_Frames (Shape);
            Size    : constant Byte_Offset := Byte_Offset (Shape.Block_Bytes);
            Samples : Coded.Sample_Array (1 .. 1, 0 .. Total (Shape) - 1);
            Builder : Audiolib_Fixtures.Builder;
         begin
            Coded.Write (Shape, Builder, Samples);
            declare
               Data : Byte_Array := Builder.To_Array;
            begin
               case Shape.Kind is
                  when Coded.Microsoft => Data (Data'First) := 7;
                  when Coded.DVI       => Data (Data'First + 2) := 89;
                  when Coded.QuickTime => Data (Data'First + 1) := 89;
               end case;
               Set_Up (D, Shape, S);
               D.Decode (Data (Data'First .. Data'First + Size - 1), B, S);
               Check (S = Ok and then B.Frames = Frames
                      and then (for all N in 0 .. Frames - 1 => B.Integer_Sample (1, N) = 0),
                      Item.Name.all & ": a damaged header is silent");
               Check_Diagnostic (D.Diagnostics, DG.Adpcm_Bad_Block, Item.Name.all);
               D.Decode (Data (Data'First + Size .. Data'First + 2 * Size - 1), B, S);
               Check (S = Ok and then Same (B, Samples, Frames, (if Shape.Kind = Coded.QuickTime then 127 else 0)),
                      Item.Name.all & ": the block behind it");
               D.Decode (Data (Data'First .. Data'First), B, S);
               Check_Status (S, Malformed, Item.Name.all & ": a packet of one byte");
               Check_Diagnostic (D.Diagnostics, DG.Adpcm_Partial_Block, Item.Name.all);
               D.Decode (No_Bytes, B, S);
               Check_Status (S, Malformed, Item.Name.all & ": an empty packet");
            end;
         end;
      end loop;

      --  Core Audio files.
      declare
         R    : Audiolib.Readers.Reader;
         File : constant Byte_Array := Coded.File (Apple);

         --  The file with another number of four bytes at Offset in the desc chunk's body.
         function With_Field (Offset : Byte_Offset; Value : Byte) return Byte_Array is
            Result : Byte_Array := File;
         begin
            Result (Result'First + 20 + Offset + 3) := Value;
            return Result;
         end With_Field;
      begin
         R.Open_Memory (With_Field (20, 63), S);
         Check_Status (S, Malformed, "ima4 packets of 63 frames");
         Check_Diagnostic (R.Diagnostics, DG.Caf_Bad_Format, "ima4 packets of 63 frames");
         R.Open_Memory (With_Field (16, 0), S);
         Check_Status (S, Ok, "ima4 packets without a size");
         Check_Diagnostic (R.Diagnostics, DG.Caf_Bad_Format, "ima4 packets without a size");
         Check (R.Description.Total_Frames = Frame_Count (Total (Apple)), "their length");
         R.Open_Memory (File (File'First .. File'Last - 5), S);
         Check (S = Ok and then R.Description.Total_Frames = Frame_Count (Total (Apple) - 64), "a cut packet");
         Check_Diagnostic (R.Diagnostics, DG.Caf_Partial_Frame, "a cut packet");
      end;
   end Damage;

   ------------------------------------------------------------------------------------------------------------
   --  M12-04

   procedure Mutations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      R     : Audiolib.Readers.Reader;
      B     : Audiolib.Buffers.Buffer;
      S     : Status_Code;
      State : Unsigned_64 := 12;

      function Next (Bound : Positive) return Natural is
      begin
         State := State xor Shift_Left (State, 13);
         State := State xor Shift_Right (State, 7);
         State := State xor Shift_Left (State, 17);
         return Natural (State mod Unsigned_64 (Bound));
      end Next;
   begin
      for Item of Coded.Cases loop
         declare
            Good : constant Byte_Array := Coded.File (Item.Shape, 700);
         begin
            for Round in 1 .. 1_500 loop
               declare
                  Data : Byte_Array := Good;
                  Last : constant Byte_Offset :=
                    (if Round mod 5 = 0 then Data'First + Byte_Offset (Next (Data'Length)) else Data'Last);
               begin
                  for K in 0 .. Next (4) loop
                     Data (Data'First + Byte_Offset (Next (if Round mod 3 = 0 then Data'Length else 110))) :=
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
         end;
      end loop;
   end Mutations;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Packets'Access, "M12-01 Microsoft, IMA and QuickTime ADPCM packets give the samples");
      Register_Routine (T, Files'Access, "M12-02 ADPCM in WAVE and Core Audio files, their length and every seek");
      Register_Routine (T, Damage'Access, "M12-03 damaged and unsupported ADPCM gives its status");
      Register_Routine (T, Mutations'Access, "M12-04 mutated ADPCM files never raise");
   end Register_Tests;

end Audiolib.Testing.Test_ADPCM;
