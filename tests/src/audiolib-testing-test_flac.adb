with Ada.Strings.Unbounded;
with Audiolib.Flac_Tags;
with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Environment_Variables;
with Ada.Exceptions;
with Ada.Streams.Stream_IO;
with Interfaces;
with Audiolib.Buffers;
with Audiolib.Decoders;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Limits;
with Audiolib.Pictures;
with Audiolib.Readers;
with Audiolib.Sources;
with Audiolib.Testing.Support;
with Audiolib_Fixtures.External;
with Audiolib_Fixtures.FLAC;

package body Audiolib.Testing.Test_FLAC is

   use Audiolib.Testing.Support;
   use Interfaces;
   use type Byte;
   use type Byte_Offset;
   use type Byte_Array;
   use type Audiolib.Diagnostics.Diagnostic_Code;
   use type Audiolib.Descriptions.Speaker_Position;
   use type Audiolib_Fixtures.External.Group_Kind;

   package FF renames Audiolib_Fixtures.FLAC;
   package X renames Audiolib_Fixtures.External;
   package DG renames Audiolib.Diagnostics;

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M2 FLAC"));

   --  The decoded samples of a stream: one vector per channel.
   package Sample_Vectors is new Ada.Containers.Vectors (Natural, Integer_32);
   type Channel_Samples is array (1 .. 8) of Sample_Vectors.Vector;

   function Count (V : Sample_Vectors.Vector) return Natural is (Natural (Sample_Vectors.Length (V)));
   function Count (V : FF.Offset_Vectors.Vector) return Natural is (Natural (FF.Offset_Vectors.Length (V)));

   --  The testbench directory: AUDIOLIB_FLAC_VECTORS, or the directory fetch_vectors fills (from the crate
   --  root or from tests/).
   function Corpus return String is
      Candidates : constant array (1 .. 2) of String_Access :=
        [new String'("tests/fixtures/external/" & X.FLAC_Directory),
         new String'("fixtures/external/" & X.FLAC_Directory)];
   begin
      if Ada.Environment_Variables.Exists ("AUDIOLIB_FLAC_VECTORS") then
         return Ada.Environment_Variables.Value ("AUDIOLIB_FLAC_VECTORS");
      end if;
      for C of Candidates loop
         if Ada.Directories.Exists (C.all) then
            return C.all;
         end if;
      end loop;
      return Candidates (1).all;
   end Corpus;

   function Load (Path : String) return Byte_Array is
      use Ada.Streams.Stream_IO;
      File : File_Type;
   begin
      Open (File, In_File, Path);
      declare
         Result : Byte_Array (1 .. Byte_Offset (Size (File)));
         Last   : Byte_Offset;
      begin
         Read (File, Result, Last);
         Close (File);
         return Result (1 .. Last);
      end;
   end Load;

   --  Read R to its end in blocks of Block frames. Status is the first status other than Ok; Diags the
   --  diagnostics of that last call.
   procedure Drain
     (R       : in out Audiolib.Readers.Reader;
      Block   : Positive;
      Samples : out Channel_Samples;
      Status  : out Status_Code;
      Diags   : out DG.Diagnostic_List)
   is
      B : Audiolib.Buffers.Buffer;
   begin
      loop
         R.Read (B, Block, Status);
         exit when Status /= Ok;
         for C in 1 .. B.Channels loop
            for N in 0 .. B.Frames - 1 loop
               Samples (C).Append (B.Integer_Sample (C, N));
            end loop;
         end loop;
      end loop;
      Diags := R.Diagnostics;
   end Drain;

   --  Whether the decoded samples equal those of Spec.
   function Equal_To_Spec (Samples : Channel_Samples; Spec : FF.Stream_Spec) return Boolean is
   begin
      for C in 1 .. Spec.Channels loop
         if Count (Samples (C)) /= Spec.Frames then
            return False;
         end if;
         for N in 0 .. Spec.Frames - 1 loop
            if Integer_64 (Samples (C).Element (N)) /= FF.Sample (Spec, C, N) then
               return False;
            end if;
         end loop;
      end loop;
      return True;
   end Equal_To_Spec;

   ---------------------------------------------------------------------------------------------------------------
   --  M2-01

   procedure Testbench (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Directory : constant String := Corpus;
   begin
      Check (Ada.Directories.Exists (Directory), "FLAC testbench missing at " & Directory & " (run fetch_vectors)");
      if not Ada.Directories.Exists (Directory) then
         return;
      end if;
      Check (X.Mismatches (Directory, X.FLAC_Files) = "", "the testbench matches its pinned digests");
      for Item of X.FLAC_Files loop
         if Item.Group in X.Subset | X.Uncommon then
            declare
               R       : Audiolib.Readers.Reader;
               Samples : Channel_Samples;
               S       : Status_Code;
               Diags   : DG.Diagnostic_List;
            begin
               R.Open_File (Directory & "/" & Item.Name.all, S);
               if S = Ok then
                  declare
                     Info : constant Audiolib.Descriptions.Description := R.Description;
                  begin
                     Drain (R, 8_192, Samples, S, Diags);
                     if S = End_Of_Stream then
                        Check (not Info.Total_Known or else Count (Samples (1)) = Natural (Info.Total_Frames),
                               Item.Name.all & ": the STREAMINFO total");
                        Check (not Info.Signature_Known or else not DG.Contains (Diags, DG.Flac_Md5_Unchecked),
                               Item.Name.all & ": the MD5 was verified");
                     end if;
                  end;
               end if;
               if Item.Group = X.Subset then
                  Check_Status (S, End_Of_Stream, Item.Name.all & " decodes with its MD5");
               else
                  Check (S in End_Of_Stream | Unsupported_Feature | Over_Limit,
                         Item.Name.all & " decodes or is rejected as unsupported: " & Status_Image (S));
               end if;
            end;
         end if;
      end loop;
   end Testbench;

   ---------------------------------------------------------------------------------------------------------------
   --  M2-02

   procedure Faulty (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Directory : constant String := Corpus;
      type Expectation is record
         Status : Status_Code;
         Code   : DG.Diagnostic_Code;
      end record;
      Expected : constant array (1 .. 11) of Expectation :=
        [(Malformed, DG.Flac_Block_Size), (Malformed, DG.Flac_Frame_Size),
         (Unsupported_Feature, DG.Flac_Property_Change), (Unsupported_Feature, DG.Flac_Property_Change),
         (Malformed, DG.Flac_Total_Mismatch), (Malformed, DG.Flac_Missing_Streaminfo),
         (Malformed, DG.Flac_Missing_Streaminfo), (Malformed, DG.Flac_Bad_Streaminfo),
         (Malformed, DG.Flac_Bad_Streaminfo), (Malformed, DG.Comment_Malformed), (Malformed, DG.Flac_Bad_Metadata)];
      Index : Natural := 0;
   begin
      if not Ada.Directories.Exists (Directory) then
         Check (False, "FLAC testbench missing at " & Directory & " (run fetch_vectors)");
         return;
      end if;
      for Item of X.FLAC_Files loop
         if Item.Group = X.Faulty then
            Index := Index + 1;
            declare
               R       : Audiolib.Readers.Reader;
               Samples : Channel_Samples;
               S       : Status_Code;
               Diags   : DG.Diagnostic_List;
            begin
               R.Open_File (Directory & "/" & Item.Name.all, S);
               Diags := R.Diagnostics;
               if S = Ok then
                  Drain (R, 4_096, Samples, S, Diags);
               end if;
               Check (S in Damage_Status | Unsupported_Status | Over_Limit,
                      Item.Name.all & " is rejected or reported damaged: " & Status_Image (S));
               Check_Status (S, Expected (Index).Status, Item.Name.all);
               Check_Diagnostic (Diags, Expected (Index).Code, Item.Name.all);
            exception
               when E : others =>
                  Check (False, Item.Name.all & " raised " & Ada.Exceptions.Exception_Information (E));
            end;
         end if;
      end loop;
      Check (Index = 11, "eleven faulty files");
   end Faulty;

   ---------------------------------------------------------------------------------------------------------------
   --  M2-03

   type Spec_Access is access constant FF.Stream_Spec;
   type Bytes_Access is access constant Byte_Array;
   type Spec_List is array (Positive range <>) of Spec_Access;

   function S (Item : FF.Stream_Spec) return Spec_Access is (new FF.Stream_Spec'(Item));

   use type FF.Subframe_Kind;

   Coverage : constant Spec_List :=
     [S ((Kind => FF.Constant_Subframe, Channels => 1, Frames => 9_000, others => <>)),
      S ((Kind => FF.Verbatim_Subframe, Bits => 24, Frames => 9_000, others => <>)),
      S ((Kind => FF.Fixed_Subframe, Order => 0, others => <>)),
      S ((Kind => FF.Fixed_Subframe, Order => 1, others => <>)),
      S ((Kind => FF.Fixed_Subframe, Order => 2, others => <>)),
      S ((Kind => FF.Fixed_Subframe, Order => 3, others => <>)),
      S ((Kind => FF.Fixed_Subframe, Order => 4, others => <>)),
      S ((Kind => FF.LPC_Subframe, Order => 1, Precision => 1, Shift => 0, others => <>)),
      S ((Kind => FF.LPC_Subframe, Order => 2, Precision => 2, Shift => 1, others => <>)),
      S ((Kind => FF.LPC_Subframe, Order => 8, Precision => 12, Shift => 10, others => <>)),
      S ((Kind => FF.LPC_Subframe, Order => 12, Precision => 15, Shift => 14, Bits => 24, others => <>)),
      S ((Kind => FF.LPC_Subframe, Order => 31, Precision => 9, Shift => 8, others => <>)),
      S ((Kind => FF.LPC_Subframe, Order => 32, Precision => 13, Shift => 15, Bits => 24, others => <>)),
      S ((Partition_Order => 0, others => <>)),
      S ((Partition_Order => 4, others => <>)),
      S ((Partition_Order => 8, Kind => FF.LPC_Subframe, Order => 16, others => <>)),
      S ((Partition_Order => 15, Block => 32_768, Frames => 65_536, Order => 1, Channels => 1, others => <>)),
      S ((Rice_Five => True, Bits => 24, Order => 0, others => <>)),
      S ((Rice_Five => True, Bits => 16, Order => 3, Partition_Order => 6, others => <>)),
      S ((Escape => True, Order => 2, Partition_Order => 3, others => <>)),
      S ((Escape => True, Silent_Blocks => True, Order => 1, Rice_Five => True, others => <>)),
      S ((Wasted => 3, others => <>)),
      S ((Wasted => 8, Bits => 24, Kind => FF.LPC_Subframe, Order => 6, others => <>)),
      S ((Wasted => 2, Assignment => FF.Mid_Side, others => <>)),
      S ((Assignment => FF.Left_Side, others => <>)),
      S ((Assignment => FF.Side_Right, Kind => FF.LPC_Subframe, Order => 4, others => <>)),
      S ((Assignment => FF.Mid_Side, Bits => 24, Kind => FF.LPC_Subframe, Order => 10, others => <>)),
      S ((Assignment => FF.Left_Side, Bits => 32, Kind => FF.Verbatim_Subframe, Frames => 5_000, others => <>)),
      S ((Assignment => FF.Mid_Side, Bits => 32, Kind => FF.Verbatim_Subframe, Frames => 5_000, others => <>)),
      S ((Bits => 32, Signal_Bits => 26, Order => 4, Channels => 1, others => <>)),
      S ((Bits => 32, Kind => FF.Constant_Subframe, Channels => 1, Frames => 9_000, others => <>)),
      S ((Bits => 4, Channels => 1, Bits_Code => False, others => <>)),
      S ((Bits => 8, others => <>)),
      S ((Bits => 12, others => <>)),
      S ((Bits => 20, others => <>)),
      S ((Bits => 15, Bits_Code => False, others => <>)),
      S ((Bits => 7, Channels => 1, others => <>)),
      S ((Channels => 3, Frames => 10_000, others => <>)),
      S ((Channels => 4, Frames => 10_000, others => <>)),
      S ((Channels => 5, Frames => 10_000, others => <>)),
      S ((Channels => 6, Frames => 10_000, Mask => 16#60F#, others => <>)),
      S ((Channels => 7, Frames => 10_000, others => <>)),
      S ((Channels => 8, Frames => 10_000, Comments => True, others => <>)),
      S ((Variable => True, Block => 4_608, Seek_Table => True, others => <>)),
      S ((Variable => True, Block => 300, Frames => 80_000, Channels => 1, others => <>)),
      S ((Block => 192, Frames => 5_000, Rate => 8_000, others => <>)),
      S ((Block => 576, Rate => 16_000, others => <>)),
      S ((Block => 1_152, Rate => 22_050, others => <>)),
      S ((Block => 2_304, Rate => 24_000, others => <>)),
      S ((Block => 4_608, Rate => 32_000, others => <>)),
      S ((Block => 256, Frames => 5_000, Rate => 48_000, others => <>)),
      S ((Block => 512, Rate => 88_200, others => <>)),
      S ((Block => 1_024, Rate => 96_000, others => <>)),
      S ((Block => 2_048, Rate => 176_400, others => <>)),
      S ((Block => 8_192, Rate => 192_000, Frames => 40_000, others => <>)),
      S ((Block => 16_384, Rate => 11_000, Frames => 40_000, Channels => 1, others => <>)),
      S ((Block => 32_768, Rate => 35_467, Frames => 70_000, Channels => 1, others => <>)),
      S ((Block => 1_000, Rate => 123_450, others => <>)),
      S ((Block => 100, Frames => 5_000, Rate => 44_100, Rate_Code => False, others => <>)),
      S ((Block => 4_096, Uncommon_Block => True, others => <>)),
      S ((Block => 4_096, Frames => 20_007, Padding => 100, others => <>)),
      S ((MD5 => False, others => <>))];

   procedure Generated (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for K in Coverage'Range loop
         declare
            Spec    : FF.Stream_Spec renames Coverage (K).all;
            Data    : constant Byte_Array := FF.File_Of (Spec);
            R       : Audiolib.Readers.Reader;
            Samples : Channel_Samples;
            St      : Status_Code;
            Diags   : DG.Diagnostic_List;
            What    : constant String := "generated stream" & K'Image;
         begin
            R.Open_Memory (Data, St);
            Check_Status (St, Ok, What & " opens");
            if St = Ok then
               declare
                  Info : constant Audiolib.Descriptions.Description := R.Description;
               begin
                  Check (Info.Codec = Audiolib.FLAC and then Info.Container = FLAC_Stream
                         and then Info.Channels = Spec.Channels and then Info.Sample_Rate = Spec.Rate
                         and then Info.Bits_Per_Sample = Spec.Bits
                         and then Info.Total_Frames = Frame_Count (Spec.Frames)
                         and then Info.Signature_Known = Spec.MD5, What & " description");
                  if Spec.Mask /= 0 then
                     Check (Info.Channel_Mask_Known and then Info.Channel_Mask = Spec.Mask
                            and then Info.Positions (6) = Audiolib.Descriptions.Side_Right,
                            What & " channel mask");
                  elsif Spec.Channels = 6 or else Spec.Channels = 7 then
                     Check (Info.Positions (4) = Audiolib.Descriptions.Low_Frequency, What & " default positions");
                  end if;
                  if Spec.Comments then
                     Check (Natural (Info.Tags.Length) = 2
                            and then Audiolib.Descriptions.Value (Info.Tags (1)) = "Generated", What & " tags");
                  end if;
               end;
               Drain (R, 1_000, Samples, St, Diags);
               Check_Status (St, End_Of_Stream, What & " decodes to the end");
               Check (Equal_To_Spec (Samples, Spec), What & " decodes to the generated samples");
               Check (DG.Contains (Diags, DG.Flac_Md5_Unchecked) /= Spec.MD5, What & " MD5 verified when present");
            end if;
         end;
      end loop;
   end Generated;

   ---------------------------------------------------------------------------------------------------------------
   --  M2-04

   --  Seek R to each target and compare up to 64 frames with the linear decode.
   procedure Check_Seeks
     (R       : in out Audiolib.Readers.Reader;
      Linear  : Channel_Samples;
      Targets : Positive_Array;
      What    : String)
   is
      Total : constant Natural := Count (Linear (1));
      B     : Audiolib.Buffers.Buffer;
      St    : Status_Code;
   begin
      for Raw_Target of Targets loop
         declare
            Target : constant Natural := Natural'Min (Raw_Target - 1, Total);
            Got    : Natural := 0;
            Same   : Boolean := True;
         begin
            R.Seek (Frame_Count (Target), St);
            Check_Status (St, Ok, What & ": seek to" & Target'Image);
            Check (R.Position = Frame_Count (Target), What & ": position after the seek to" & Target'Image);
            while Got < 64 and then Target + Got < Total loop
               R.Read (B, 64 - Got, St);
               exit when St /= Ok;
               for C in 1 .. B.Channels loop
                  for N in 0 .. B.Frames - 1 loop
                     Same := Same and then B.Integer_Sample (C, N) = Linear (C) (Target + Got + N);
                  end loop;
               end loop;
               Got := Got + B.Frames;
            end loop;
            Check (Same and then Got = Natural'Min (64, Total - Target),
                   What & ": the samples after the seek to" & Target'Image);
         end;
      end loop;
   end Check_Seeks;

   procedure Seeks (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Directory : constant String := Corpus;

      procedure One (Data : Byte_Array; What : String; Extra : Positive_Array := [1 .. 0 => 1]) is
         R      : Audiolib.Readers.Reader;
         Linear : Channel_Samples;
         St     : Status_Code;
         Diags  : DG.Diagnostic_List;
      begin
         R.Open_Memory (Data, St);
         Check_Status (St, Ok, What & " opens");
         if St /= Ok then
            return;
         end if;
         Drain (R, 4_096, Linear, St, Diags);
         Check_Status (St, End_Of_Stream, What & " decodes");
         declare
            Total : constant Positive := Count (Linear (1)) + 1;
         begin
            --  Targets are one-based here: 1 is the first frame, Total the end.
            Check_Seeks (R, Linear, [1, 2, 4_096, 4_097, 4_098, Total / 3, Total / 2 + 17, Total - 1, Total, 1, 17,
                                     Total / 5] & Extra, What);
         end;
         R.Seek (Frame_Count (Count (Linear (1))) + 1, St);
         Check_Status (St, Invalid_Argument, What & ": a seek beyond the end");
         --  A linear decode after a seek back to the start verifies the MD5 again.
         R.Seek (0, St);
         declare
            Again : Channel_Samples;
         begin
            Drain (R, 3_000, Again, St, Diags);
            Check (St = End_Of_Stream and then Sample_Vectors."=" (Again (1), Linear (1)),
                   What & ": decoding again from the start");
         end;
      end One;

      procedure From_File (Name : String) is
      begin
         if Ada.Directories.Exists (Directory & "/" & Name) then
            One (Load (Directory & "/" & Name), Name);
         else
            Check (False, Name & " missing (run fetch_vectors)");
         end if;
      end From_File;
   begin
      One (FF.File_Of ((Frames => 50_000, others => <>)), "fixed blocks without a seek table");
      One (FF.File_Of ((Frames => 50_000, Seek_Table => True, others => <>)), "fixed blocks with a seek table");
      One (FF.File_Of ((Frames => 60_000, Variable => True, Block => 2_000, others => <>)),
           "variable blocks without a seek table", [1_001, 1_017, 2_011]);
      One (FF.File_Of ((Frames => 60_000, Variable => True, Block => 2_000, Seek_Table => True, Seek_Every => 2,
                        others => <>)), "variable blocks with a seek table", [1_001, 1_017, 2_011]);
      One (FF.File_Of ((Frames => 20_000, Block => 100, Channels => 1, others => <>)), "small blocks",
           [101, 100, 99, 19_901]);
      From_File ("subset/01 - blocksize 4096.flac");
      From_File ("subset/24 - variable blocksize file created with flake revision 264.flac");
      From_File ("subset/27 - old format variable blocksize file created with Flake 0.11.flac");
      From_File ("subset/48 - Extremely large SEEKTABLE.flac");
      From_File ("uncommon/10 - file starting at frame header.flac");
   end Seeks;

   ---------------------------------------------------------------------------------------------------------------
   --  M2-05

   procedure Packets (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure One (Spec : FF.Stream_Spec; What : String) is
         File   : Audiolib_Fixtures.Builder;
         Start  : Natural;
         Starts : FF.Offset_Vectors.Vector;
      begin
         FF.Encode (Spec, File, Start, Starts);
         declare
            Data     : constant Byte_Array := File.To_Array;
            Metadata : constant Byte_Array := FF.Metadata_Of (Spec);
            Privates : constant array (1 .. 2) of Bytes_Access :=
              [new Byte_Array'(Byte_Array'([16#66#, 16#4C#, 16#61#, 16#43#]) & Metadata),
               new Byte_Array'(Byte_Array'([0, 0, 0, 0]) & Metadata)];
            Ids      : constant array (1 .. 2) of String_Access := [new String'("A_FLAC"), new String'("fLaC")];
         begin
            for K in Privates'Range loop
               declare
                  Config : Audiolib.Decoders.Configuration;
                  Diags  : DG.Diagnostic_List;
                  Dec    : Audiolib.Decoders.Decoder;
                  B      : Audiolib.Buffers.Buffer;
                  St     : Status_Code;
                  Pos    : Natural := 0;
                  Same   : Boolean := True;
               begin
                  Audiolib.Decoders.From_Container
                    (Ids (K).all, Privates (K).all, Spec.Rate, Spec.Channels, Spec.Bits, Config, Diags, St);
                  Check_Status (St, Ok, What & " " & Ids (K).all & " configuration");
                  Dec.Configure (Config, St);
                  Check_Status (St, Ok, What & " " & Ids (K).all & " configures");
                  Check (Dec.Description.Channels = Spec.Channels and then Dec.Description.Sample_Rate = Spec.Rate,
                         What & " " & Ids (K).all & " description");
                  for F in 1 .. Count (Starts) loop
                     declare
                        First : constant Byte_Offset := Data'First + Byte_Offset (Starts.Element (F));
                        Last  : constant Byte_Offset :=
                          (if F = Count (Starts) then Data'Last
                           else Data'First + Byte_Offset (Starts.Element (F + 1)) - 1);
                     begin
                        Dec.Decode (Data (First .. Last), B, St);
                        Same := Same and then St = Ok and then Dec.Packet_Frames (Data (First .. Last)) = B.Frames;
                        exit when St /= Ok;
                        for C in 1 .. Spec.Channels loop
                           for N in 0 .. B.Frames - 1 loop
                              Same := Same and then Integer_64 (B.Integer_Sample (C, N)) = FF.Sample (Spec, C, Pos + N);
                           end loop;
                        end loop;
                        Pos := Pos + B.Frames;
                     end;
                  end loop;
                  Check (Same and then Pos = Spec.Frames, What & " " & Ids (K).all & " packets decode identically");
                  --  A damaged packet: a flipped bit in the middle of the second frame.
                  declare
                     First  : constant Byte_Offset := Data'First + Byte_Offset (Starts.Element (2));
                     Last   : constant Byte_Offset := Data'First + Byte_Offset (Starts.Element (3)) - 1;
                     Packet : Byte_Array := Data (First .. Last);
                  begin
                     Packet (Packet'First + Packet'Length / 2) := Packet (Packet'First + Packet'Length / 2) xor 16#10#;
                     Dec.Decode (Packet, B, St);
                     Check (St in Integrity_Error | Malformed, What & " a damaged packet is reported");
                     Dec.Decode (Packet (Packet'First .. Packet'First + 7), B, St);
                     Check_Status (St, Malformed, What & " a truncated packet");
                     Dec.Reset;
                  end;
               end;
            end loop;
         end;
      end One;

      procedure Bad (Id : String; Private_Data : Byte_Array; Want : Status_Code; Code : DG.Diagnostic_Code;
                     What : String) is
         Config : Audiolib.Decoders.Configuration;
         Diags  : DG.Diagnostic_List;
         St     : Status_Code;
      begin
         Audiolib.Decoders.From_Container (Id, Private_Data, 0, 0, 0, Config, Diags, St);
         Check_Status (St, Want, What);
         Check_Diagnostic (Diags, Code, What);
      end Bad;

      Meta : constant Byte_Array := FF.Metadata_Of ((others => <>));
      Magic : constant Byte_Array := [16#66#, 16#4C#, 16#61#, 16#43#];
   begin
      One ((Frames => 20_000, others => <>), "fixed stereo");
      One ((Frames => 30_000, Variable => True, Block => 3_000, Assignment => FF.Mid_Side, others => <>),
           "variable mid-side");
      One ((Frames => 12_000, Bits => 24, Channels => 6, Kind => FF.LPC_Subframe, Order => 12, Comments => True,
            Mask => 16#3F#, others => <>), "24-bit 5.1 with comments");
      Bad ("A_FLAC", Meta, Malformed, DG.Config_Bad_Private, "A_FLAC without fLaC");
      Bad ("fLaC", Byte_Array'([1, 0, 0, 0]) & Meta, Malformed, DG.Config_Bad_Private, "dfLa version 1");
      Bad ("A_FLAC", Magic & Meta (Meta'First .. Meta'First + 20), Malformed, DG.Flac_Bad_Metadata,
           "a cut STREAMINFO");
      Bad ("A_FLAC", Magic & Byte_Array'([16#81#, 0, 0, 0]), Malformed, DG.Flac_Missing_Streaminfo,
           "no STREAMINFO");
      Bad ("A_FLAC", Magic, Malformed, DG.Flac_Missing_Streaminfo, "no metadata at all");
      --  The container's numbers disagree with STREAMINFO: STREAMINFO wins with a warning.
      declare
         Config : Audiolib.Decoders.Configuration;
         Diags  : DG.Diagnostic_List;
         St     : Status_Code;
      begin
         Audiolib.Decoders.From_Container ("A_FLAC", Magic & Meta, 48_000, 2, 16, Config, Diags, St);
         Check (St = Ok and then Config.Sample_Rate = 44_100, "STREAMINFO wins over the container");
         Check_Diagnostic (Diags, DG.Config_Mismatch, "STREAMINFO wins over the container");
      end;
      --  A frame whose channel count differs from STREAMINFO.
      declare
         Config : Audiolib.Decoders.Configuration;
         Diags  : DG.Diagnostic_List;
         Dec    : Audiolib.Decoders.Decoder;
         B      : Audiolib.Buffers.Buffer;
         St     : Status_Code;
         Mono   : constant FF.Stream_Spec := (Channels => 1, Frames => 4_096, others => <>);
         File   : Audiolib_Fixtures.Builder;
         Start  : Natural;
         Starts : FF.Offset_Vectors.Vector;
      begin
         FF.Encode (Mono, File, Start, Starts);
         Audiolib.Decoders.From_Container ("A_FLAC", Magic & Meta, 0, 0, 0, Config, Diags, St);
         Dec.Configure (Config, St);
         declare
            Data : constant Byte_Array := File.To_Array;
         begin
            Dec.Decode (Data (Data'First + Byte_Offset (Start) .. Data'Last), B, St);
            Check_Status (St, Unsupported_Feature, "a frame with other channels than STREAMINFO");
            Check_Diagnostic (Dec.Diagnostics, DG.Flac_Property_Change, "a frame with other channels");
         end;
      end;
   end Packets;

   ---------------------------------------------------------------------------------------------------------------
   --  M2-02 (generated damage)

   procedure Damage (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Spec   : constant FF.Stream_Spec := (Frames => 30_000, others => <>);
      File   : Audiolib_Fixtures.Builder;
      Start  : Natural;
      Starts : FF.Offset_Vectors.Vector;

      procedure Expect_Stream
        (Data : Byte_Array; First, Final : Status_Code; Code : DG.Diagnostic_Code; What : String;
         Bounds : Audiolib.Limits.Limits := Audiolib.Limits.Default)
      is
         R       : Audiolib.Readers.Reader;
         B       : Audiolib.Buffers.Buffer;
         St      : Status_Code;
         Seen    : Status_Code := Ok;
         Found   : Boolean := False;
         Calls   : Natural := 0;
      begin
         R.Open_Memory (Data, St, Bounds);
         if St /= Ok then
            Check_Status (St, First, What & " at open");
            Check_Diagnostic (R.Diagnostics, Code, What & " at open");
            return;
         end if;
         loop
            R.Read (B, 4_096, St);
            Calls := Calls + 1;
            if St not in Ok | End_Of_Stream then
               if Seen = Ok then
                  Seen := St;
               end if;
               Found := Found or else DG.Contains (R.Diagnostics, Code);
            end if;
            exit when St = End_Of_Stream or else Calls > 10_000 or else (St = Final and then Final /= First);
         end loop;
         Check_Status (Seen, First, What);
         Check (Found, What & ": diagnostic " & DG.Code_Image (Code));
         Check (Calls <= 10_000, What & ": reading ends");
      end Expect_Stream;
   begin
      FF.Encode (Spec, File, Start, Starts);
      declare
         Data   : constant Byte_Array := File.To_Array;
         Middle : constant Byte_Offset := Data'First + Byte_Offset (Starts.Element (3));
         Frame_Body : constant Byte_Offset := Data'First + Byte_Offset (Starts (3) + 40);
      begin
         --  A flipped bit inside a verbatim frame cannot break the subframe coding: the CRC-16 catches it,
         --  decoding continues at the next frame, and the end reports the missing samples.
         declare
            V_Spec   : constant FF.Stream_Spec := (Frames => 30_000, Kind => FF.Verbatim_Subframe, others => <>);
            V_File   : Audiolib_Fixtures.Builder;
            V_Start  : Natural;
            V_Starts : FF.Offset_Vectors.Vector;
         begin
            FF.Encode (V_Spec, V_File, V_Start, V_Starts);
            declare
               D2  : Byte_Array := V_File.To_Array;
               Bit : constant Byte_Offset := D2'First + Byte_Offset (V_Starts.Element (3) + 500);
            begin
               D2 (Bit) := D2 (Bit) xor 16#04#;
               Expect_Stream (D2, Integrity_Error, Truncated, DG.Flac_Frame_Crc, "a flipped bit in a verbatim frame");
            end;
         end;
         --  In a Rice-coded frame the flipped bit may break the residual coding first: either way damage.
         declare
            D2 : Byte_Array := Data;
            R  : Audiolib.Readers.Reader;
            B  : Audiolib.Buffers.Buffer;
            St : Status_Code;
            Damage_Seen : Boolean := False;
         begin
            D2 (Frame_Body) := D2 (Frame_Body) xor 16#04#;
            R.Open_Memory (D2, St);
            for K in 1 .. 100 loop
               exit when St not in Ok | Malformed | Integrity_Error;
               R.Read (B, 4_096, St);
               Damage_Seen := Damage_Seen or else St in Damage_Status;
            end loop;
            Check (Damage_Seen, "a flipped bit in a Rice-coded frame is reported as damage");
            Check_Status (St, Truncated, "a flipped bit in a Rice-coded frame: the missing samples");
         end;
         --  A damaged frame header: the CRC-8.
         declare
            D2 : Byte_Array := Data;
         begin
            D2 (Middle + 2) := D2 (Middle + 2) xor 16#01#;
            Expect_Stream (D2, Integrity_Error, Truncated, DG.Flac_Header_Crc, "a damaged frame header");
         end;
         --  A wrong STREAMINFO MD5.
         declare
            D2 : Byte_Array := Data;
         begin
            D2 (Data'First + 8 + 18) := D2 (Data'First + 8 + 18) xor 16#FF#;
            Expect_Stream (D2, Integrity_Error, Integrity_Error, DG.Flac_Md5_Mismatch, "a wrong MD5");
         end;
         --  A file cut inside a frame.
         Expect_Stream (Data (Data'First .. Middle + 100), Truncated, Truncated, DG.Generic_Truncated,
                        "a file cut inside a frame");
         --  Garbage between frames.
         Expect_Stream (Data (Data'First .. Middle - 1) & Byte_Array'(1 .. 300 => 16#5A#) & Data (Middle .. Data'Last),
                        Malformed, Truncated, DG.Flac_Lost_Sync, "garbage between frames");
         --  Limits.
         Expect_Stream (Data, Over_Limit, Over_Limit, DG.Generic_Limit, "Max_Channels",
                        (Audiolib.Limits.Default with delta Max_Channels => 1));
         Expect_Stream (Data, Over_Limit, Over_Limit, DG.Generic_Limit, "Max_Block_Frames",
                        (Audiolib.Limits.Default with delta Max_Block_Frames => 1_000));
         Expect_Stream (Data, Over_Limit, Over_Limit, DG.Generic_Limit, "Max_Decoder_Memory",
                        (Audiolib.Limits.Default with delta Max_Decoder_Memory => 4_096));
         --  The stream without metadata, after junk: detected by its frame headers.
         declare
            Raw : constant Byte_Array := Byte_Array'(1 .. 777 => 16#21#) & Data (Data'First + Byte_Offset (Start)
                                                                                 .. Data'Last);
            R       : Audiolib.Readers.Reader;
            Samples : Channel_Samples;
            St      : Status_Code;
            Diags   : DG.Diagnostic_List;
         begin
            R.Open_Memory (Raw, St);
            Check_Status (St, Ok, "a stream without metadata after junk opens");
            Check_Diagnostic (R.Diagnostics, DG.Flac_Missing_Streaminfo, "a stream without metadata");
            Check_Diagnostic (R.Diagnostics, DG.Flac_Lost_Sync, "junk before the first frame");
            Drain (R, 4_096, Samples, St, Diags);
            Check (St = End_Of_Stream and then Equal_To_Spec (Samples, Spec), "a stream without metadata decodes");
         end;
         --  A source of unknown size: decodes, not seekable.
         declare
            Source  : aliased Scripted_Source (Data'Length);
            R       : Audiolib.Readers.Reader;
            Samples : Channel_Samples;
            St      : Status_Code;
            Diags   : DG.Diagnostic_List;
         begin
            Source.Data := Data;
            Source.Hide_Size := True;
            R.Open (Source'Unchecked_Access, St);
            Check (St = Ok and then not R.Description.Seekable, "a source of unknown size opens, not seekable");
            Drain (R, 4_096, Samples, St, Diags);
            Check (St = End_Of_Stream and then Equal_To_Spec (Samples, Spec), "a source of unknown size decodes");
            R.Seek (0, St);
            Check_Status (St, Not_Seekable, "a source of unknown size does not seek");
         end;
         --  A source failing at its first read after opening (the stream is larger than the read cache).
         declare
            Big    : constant Byte_Array :=
              FF.File_Of ((Frames => 300_000, Kind => FF.Verbatim_Subframe, others => <>));
            Source : aliased Scripted_Source (Big'Length);
            R      : Audiolib.Readers.Reader;
            B      : Audiolib.Buffers.Buffer;
            St     : Status_Code;
         begin
            Source.Data := Big;
            R.Open (Source'Unchecked_Access, St);
            Check_Status (St, Ok, "a large stream opens");
            Source.Fail_At_Call := Source.Calls + 1;
            for K in 1 .. 20 loop
               exit when St /= Ok;
               R.Read (B, 4_096, St);
            end loop;
            Check_Status (St, Io_Error, "a source failure is reported");
         end;
      end;
   end Damage;

   ---------------------------------------------------------------------------------------------------------------
   --  M2-06

   procedure Mutations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Seed : Unsigned_64 := 16#F1AC#;

      function Next return Natural is
      begin
         Seed := Seed * 6_364_136_223_846_793_005 + 1_442_695_040_888_963_407;
         return Natural (Shift_Right (Seed, 33));
      end Next;

      Seeds : constant Spec_List :=
        [S ((Frames => 6_000, Block => 1_024, Seek_Table => True, Comments => True, others => <>)),
         S ((Frames => 6_000, Variable => True, Block => 900, Kind => FF.LPC_Subframe, Order => 8,
             Assignment => FF.Mid_Side, Escape => True, Rice_Five => True, others => <>)),
         S ((Frames => 4_000, Bits => 24, Channels => 3, Wasted => 4, others => <>))];
      Runs : Natural := 0;
   begin
      for Item of Seeds loop
         declare
            Original : constant Byte_Array := FF.File_Of (Item.all);
         begin
            for Iteration in 1 .. 150 loop
               declare
                  Data : Byte_Array := Original;
                  R    : Audiolib.Readers.Reader;
                  B    : Audiolib.Buffers.Buffer;
                  St   : Status_Code;
                  Cut  : Byte_Offset := Data'Last;
               begin
                  for K in 1 .. 1 + Next mod 6 loop
                     declare
                        At_Byte : constant Byte_Offset := Data'First + Byte_Offset (Next mod Data'Length);
                     begin
                        Data (At_Byte) := (if Next mod 3 = 0 then Byte (Next mod 256)
                                           else Data (At_Byte) xor Byte (2 ** (Next mod 8)));
                     end;
                  end loop;
                  if Next mod 4 = 0 then
                     Cut := Data'First + Byte_Offset (Next mod Data'Length);
                  end if;
                  Runs := Runs + 1;
                  R.Open_Memory (Data (Data'First .. Cut), St);
                  for K in 1 .. 200 loop
                     exit when St /= Ok;
                     R.Read (B, 2_048, St);
                     if K = 3 then
                        R.Seek (Frame_Count (Next mod 7_000), St);
                        St := Ok;
                     end if;
                  end loop;
               exception
                  when E : others =>
                     Check (False, "a mutated FLAC stream raised " & Ada.Exceptions.Exception_Information (E));
               end;
            end loop;
         end;
      end loop;
      Check (Runs = 450, "450 mutated FLAC streams");
   end Mutations;

   procedure Rewrite (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Ada.Strings.Unbounded;
      use Audiolib.Flac_Tags;
      Stream : constant String (9 .. 50) := "fLaC" & Character'Val (128) & ASCII.NUL & ASCII.NUL &
        Character'Val (34) & String'(1 .. 34 => ASCII.NUL);
      A, B : Unbounded_String;
      N : Natural;
      St : Status_Code;
      D : DG.Diagnostic_List;
   begin
      Audiolib.Flac_Tags.Rewrite (Stream, Title, "old", A, N, St, D);
      Check (St = Ok and N = 42 and Index (A, "TITLE=old") > 0, "insert");
      Audiolib.Flac_Tags.Rewrite (To_String (A) & "frames", Artist, "keep", B, N, St, D);
      Check (St = Ok and N = Length (A), "frame offset");
      Audiolib.Flac_Tags.Rewrite (To_String (B), Title, "new", A, N, St, D);
      Check (St = Ok and Index (A, "TITLE=new") > 0 and Index (A, "ARTIST=keep") > 0
             and Index (A, "old") = 0, "replace only requested field");
      Audiolib.Flac_Tags.Rewrite (To_String (A), Title, "", B, N, St, D);
      Check (St = Ok and Index (B, "TITLE=") = 0, "clear");
      declare
         PNG : constant String := Character'Val (137) & "PNG" & ASCII.CR & ASCII.LF & ASCII.SUB & ASCII.LF &
           String'(1 .. 4 => ASCII.NUL) & "IHDR" & String'(1 .. 3 => ASCII.NUL) & ASCII.SOH &
           String'(1 .. 3 => ASCII.NUL) & ASCII.SOH & ASCII.BS & ASCII.ACK & String'(1 .. 7 => ASCII.NUL);
         C : Unbounded_String;
      begin
         Audiolib.Flac_Tags.Rewrite (To_String (A), Front_Cover, PNG, B, N, St, D);
         Check (St = Ok and Index (B, PNG) > 0, "front cover");
         Audiolib.Flac_Tags.Rewrite (To_String (B), Front_Cover, "", C, N, St, D);
         Check (St = Ok and C = A, "cover round trip");
         --  Programs show the first picture, so a new front cover goes before the pictures of other kinds. The kind of
         --  a picture is in the four bytes before the length of its media type.
         declare
            Kind   : constant Positive := Index (B, "image/png") - 5;
            Second : Natural;
         begin
            Replace_Element (B, Kind, Character'Val (4));
            Audiolib.Flac_Tags.Rewrite (To_String (B), Front_Cover, PNG, C, N, St, D);
            Second := (if St = Ok then Index (C, "image/png", Index (C, "image/png") + 1) else 0);
            Check (Second > 0, "a front cover beside a back cover");
            Check (Element (C, Index (C, "image/png") - 5) = Character'Val (3)
                   and then Element (C, Second - 5) = Character'Val (4), "the front cover comes first");
            --  Who refuses a picture gets the next one.
            declare
               Stream : constant String := To_String (C);
               Octets : Byte_Array (1 .. Stream'Length) with Import, Address => Stream'Address;
               File   : Audiolib.Sources.Memory_Source;
               Calls  : Natural := 0;

               procedure Receive (Image : Byte_Array; Accepted : out Boolean) is
               begin
                  Check (Image'Length = PNG'Length, "a whole picture");
                  Calls := Calls + 1;
                  Accepted := Calls = 2;
               end Receive;
            begin
               File.Set (Octets);
               Audiolib.Pictures.Embedded (File, Receive'Access);
               Check (Calls = 2, "the search goes on until a picture is accepted:" & Calls'Image);
            end;
            Audiolib.Flac_Tags.Rewrite (To_String (C), Front_Cover, "", A, N, St, D);
            Check (St = Ok and then A = B, "the back cover stays when the front cover goes");
         end;
         Audiolib.Flac_Tags.Rewrite (To_String (A), Front_Cover, "bad", B, N, St, D);
         Check (St = Invalid_Argument, "reject unsupported image");
      end;
      for I in 1 .. Length (A) - 1 loop
         Audiolib.Flac_Tags.Rewrite (Slice (A, 1, I), Title, "new", B, N, St, D);
         Check (St /= Ok and N = 0 and Length (B) = 0, "truncated metadata");
      end loop;
   end Rewrite;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Rewrite'Access, "native FLAC metadata edits");
      Register_Routine (T, Testbench'Access, "M2-01 the testbench groups subset and uncommon");
      Register_Routine (T, Faulty'Access, "M2-02 the testbench group faulty is rejected or reported");
      Register_Routine (T, Damage'Access, "M2-02 generated damage, limits, unknown sizes and raw streams");
      Register_Routine (T, Generated'Access, "M2-03 generated streams of every coding tool decode exactly");
      Register_Routine (T, Seeks'Access, "M2-04 exact seeks with and without a seek table equal a linear decode");
      Register_Routine (T, Packets'Access, "M2-05 packet-level FLAC from Matroska and ISO BMFF configuration");
      Register_Routine (T, Mutations'Access, "M2-06 mutated FLAC streams never raise");
   end Register_Tests;

end Audiolib.Testing.Test_FLAC;
