with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with GNAT.SHA256;
with Interfaces;
with Audiolib.Buffers;
with Audiolib.Decoders;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Internal.MDCT;
with Audiolib.Limits;
with Audiolib.Readers;
with Audiolib.Testing.Support;
with Audiolib_Fixtures.Ogg;
with Audiolib_Fixtures.Oracle;
with Audiolib_Fixtures.Vorbis;

package body Audiolib.Testing.Test_Vorbis is

   use Audiolib.Testing.Support;
   use Interfaces;
   use type Byte;
   use type Byte_Offset;
   use type Byte_Array;
   use type Audiolib.Diagnostics.Diagnostic_Code;
   use type Audiolib_Fixtures.Oracle.Source_Kind;

   package V renames Audiolib_Fixtures.Vorbis;
   package O renames Audiolib_Fixtures.Oracle;
   package OF_Pages renames Audiolib_Fixtures.Ogg;
   package DG renames Audiolib.Diagnostics;

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M3 Vorbis"));

   --  The tolerance against the oracle: libvorbis' output v is stored as trunc (v * 32767), so a correct
   --  decoder is within one step of it, 1/32767, plus the rounding of single-precision libvorbis.
   Tolerance : constant Long_Float := 2.0 ** (-14);

   package Float_Vectors is new Ada.Containers.Vectors (Natural, Long_Float);
   type Channel_Floats is array (1 .. 8) of Float_Vectors.Vector;

   type Bytes_Access is access constant Byte_Array;

   function Count (Item : Float_Vectors.Vector) return Natural is (Natural (Float_Vectors.Length (Item)));

   --  The oracle directory, from the crate root or from tests/.
   function Oracle_Directory return String is
     (if Ada.Directories.Exists (O.Directory) then O.Directory else "fixtures/oracle");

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

   --  Read R to its end in blocks of Block frames.
   procedure Drain
     (R       : in out Audiolib.Readers.Reader;
      Block   : Positive;
      Samples : out Channel_Floats;
      Status  : out Status_Code;
      Limit   : Natural := Natural'Last)
   is
      B : Audiolib.Buffers.Buffer;
   begin
      loop
         R.Read (B, Block, Status);
         exit when Status /= Ok;
         for C in 1 .. B.Channels loop
            for N in 0 .. B.Frames - 1 loop
               Samples (C).Append (B.Float_Sample (C, N));
            end loop;
         end loop;
         exit when Count (Samples (1)) >= Limit;
      end loop;
   end Drain;

   --  The decode of Data, from memory.
   procedure Decode
     (Data     : Byte_Array;
      Samples  : out Channel_Floats;
      Channels : out Natural;
      Status   : out Status_Code;
      Block    : Positive := 4_096)
   is
      R : Audiolib.Readers.Reader;
   begin
      R.Open_Memory (Data, Status);
      Channels := 0;
      if Status = Ok then
         Channels := R.Description.Channels;
         Drain (R, Block, Samples, Status);
      end if;
   end Decode;

   --  The largest difference of Samples from the 16-bit oracle; Natural'Last frames when the counts differ.
   function Oracle_Error (Samples : Channel_Floats; Channels : Positive; PCM : Byte_Array; Frames : out Natural)
     return Long_Float
   is
      Worst : Long_Float := 0.0;
   begin
      Frames := PCM'Length / (2 * Channels);
      if Count (Samples (1)) /= Frames then
         return Long_Float'Last;
      end if;
      for N in 0 .. Frames - 1 loop
         for C in 1 .. Channels loop
            declare
               At_Byte : constant Byte_Offset := PCM'First + Byte_Offset (2 * ((N * Channels) + C - 1));
               Raw     : constant Unsigned_16 :=
                 Unsigned_16 (PCM (At_Byte)) or Shift_Left (Unsigned_16 (PCM (At_Byte + 1)), 8);
               Value   : constant Long_Float :=
                 Long_Float (if Raw >= 16#8000# then Integer (Raw) - 65_536 else Integer (Raw)) / 32_767.0;
            begin
               Worst := Long_Float'Max (Worst, abs (Samples (C).Element (N) - Value));
            end;
         end loop;
      end loop;
      return Worst;
   end Oracle_Error;

   function Image (X : Long_Float) return String is (Long_Float'Image (X));

   --  Compare every oracle case of Kind.
   procedure Against_Oracle (Kind : O.Source_Kind) is
      Directory : constant String := Oracle_Directory;
   begin
      for Item of O.Cases loop
         if Item.Kind = Kind then
            declare
               Base : constant String := Directory & "/" & Item.Name.all;
               Ogg  : constant Byte_Array :=
                 (if Kind = O.Encoded then Load (Base & ".ogg") else O.Generated_Ogg (Item));
               PCM  : constant Byte_Array := Load (Base & ".s16");
               Got      : Channel_Floats;
               Channels : Natural;
               St       : Status_Code;
               Frames   : Natural;
            begin
               Check (GNAT.SHA256.Digest (Ogg) = Item.Ogg_Digest.all, Item.Name.all & " Ogg digest");
               Check (GNAT.SHA256.Digest (PCM) = Item.PCM_Digest.all, Item.Name.all & " oracle digest");
               Decode (Ogg, Got, Channels, St);
               Check_Status (St, End_Of_Stream, Item.Name.all & " decodes to its end");
               Check (Channels = Item.Channels, Item.Name.all & " channels");
               if St = End_Of_Stream and then Channels = Item.Channels then
                  declare
                     Error : constant Long_Float := Oracle_Error (Got, Channels, PCM, Frames);
                  begin
                     Check (Count (Got (1)) = Frames, Item.Name.all & " frames" & Count (Got (1))'Image & " of"
                            & Frames'Image);
                     Check (Kind = O.Generated or else Frames = Item.Frames, Item.Name.all & " is the signal length");
                     Check (Error <= Tolerance, Item.Name.all & " within 2**-14 of libvorbis:" & Image (Error));
                  end;
               end if;
            end;
         end if;
      end loop;
   end Against_Oracle;

   ---------------------------------------------------------------------------------------------------------------
   --  M3-02

   procedure Encoded_Oracle (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      Against_Oracle (O.Encoded);
   end Encoded_Oracle;

   --  The description of a libvorbis stream, its comments and its positions.
   procedure Descriptions_Of_Streams (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use type Audiolib.Descriptions.Speaker_Position;
      use type Audiolib.Descriptions.Sample_Kind;
      R  : Audiolib.Readers.Reader;
      St : Status_Code;
   begin
      R.Open_File (Oracle_Directory & "/vorbis_q6_51_48000.ogg", St);
      Check_Status (St, Ok, "5.1 opens");
      if St = Ok then
         declare
            D : constant Audiolib.Descriptions.Description := R.Description;
         begin
            Check (D.Container = Ogg and then D.Codec = Vorbis, "container and codec");
            Check (D.Channels = 6 and then D.Sample_Rate = 48_000, "channels and rate");
            Check (D.Total_Known and then D.Total_Frames = 14_400, "length from the last granule");
            Check (D.Kind = Audiolib.Descriptions.Float_Samples, "float samples");
            Check (D.Positions (1) = Audiolib.Descriptions.Front_Left
                   and then D.Positions (2) = Audiolib.Descriptions.Front_Center
                   and then D.Positions (3) = Audiolib.Descriptions.Front_Right
                   and then D.Positions (6) = Audiolib.Descriptions.Low_Frequency, "the Vorbis 5.1 order");
         end;
      end if;
   end Descriptions_Of_Streams;

   ---------------------------------------------------------------------------------------------------------------
   --  M3-03

   procedure Generated_Oracle (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      Against_Oracle (O.Generated);
   end Generated_Oracle;

   --  The trimming of the first and last granules: equal to the untrimmed decode with the samples cut.
   procedure Trimming (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Base : constant V.Stream_Spec :=
        (Channels => 2, Floor => V.Floor_One, Residue => 2, Level => 62, Packets => 30, Seed => 21,
         Max_Body => 600, others => <>);
      type Trim is record
         Start, Finish : Natural;
      end record;
      Trims : constant array (1 .. 4) of Trim := [(100, 0), (0, 77), (300, 500), (1, 1)];
      Full     : Channel_Floats;
      Channels : Natural;
      St       : Status_Code;
   begin
      Decode (V.Ogg_File (Base), Full, Channels, St);
      Check_Status (St, End_Of_Stream, "the untrimmed stream");
      Check (Count (Full (1)) = V.Total_Frames (Base), "the untrimmed length");
      for X of Trims loop
         declare
            Spec : constant V.Stream_Spec := (Base with delta Start_Discard => X.Start, End_Trim => X.Finish);
            Got  : Channel_Floats;
            Same : Boolean := True;
            What : constant String := "trim" & X.Start'Image & X.Finish'Image;
         begin
            Decode (V.Ogg_File (Spec), Got, Channels, St);
            Check_Status (St, End_Of_Stream, What & " decodes");
            Check (Count (Got (1)) = Count (Full (1)) - X.Start - X.Finish, What & " length");
            if Count (Got (1)) = Count (Full (1)) - X.Start - X.Finish then
               for C in 1 .. 2 loop
                  for N in 0 .. Count (Got (1)) - 1 loop
                     Same := Same and then Got (C).Element (N) = Full (C).Element (N + X.Start);
                  end loop;
               end loop;
               Check (Same, What & " equals the cut untrimmed decode");
            end if;
         end;
      end loop;
   end Trimming;

   --  The inverse MDCT against its direct definition.
   procedure Transform (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Audiolib.Internal.MDCT;
   begin
      --  The powers of two of Vorbis, then the two sizes of AAC with 960-sample frames.
      for Case_Number in 6 .. 15 loop
         declare
            N    : constant Positive :=
              (case Case_Number is when 14 => 240, when 15 => 1_920, when others => 2 ** Case_Number);
            P    : Plan;
            S    : Real_Array (0 .. N / 2 - 1);
            Fast : Real_Array (0 .. N - 1);
            Slow : Real_Array (0 .. N - 1);
            Worst : Long_Float := 0.0;
            Seed  : Unsigned_32 := 12_345;
         begin
            for K in S'Range loop
               Seed := Seed * 1_664_525 + 1_013_904_223;
               S (K) := Long_Float (Shift_Right (Seed, 8)) / 16_777_216.0 - 0.5;
            end loop;
            P.Prepare (N);
            P.Inverse (S, Fast);
            if N <= 2_048 then
               Direct (S, Slow);
               for K in Fast'Range loop
                  Worst := Long_Float'Max (Worst, abs (Fast (K) - Slow (K)));
               end loop;
               Check (Worst <= 1.0E-9, "inverse MDCT" & N'Image & " equals its definition:" & Image (Worst));
            end if;
         end;
      end loop;
   end Transform;

   ---------------------------------------------------------------------------------------------------------------
   --  M3-04

   procedure Seeks (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure One (Data : Byte_Array; What : String) is
         Full     : Channel_Floats;
         Channels : Natural;
         St       : Status_Code;
      begin
         Decode (Data, Full, Channels, St);
         Check_Status (St, End_Of_Stream, What & " linear decode");
         declare
            Total   : constant Natural := Count (Full (1));
            Targets : constant array (1 .. 12) of Natural :=
              [0, 1, 127, 128, 1_000, Total / 3, Total / 2 + 17, (2 * Total) / 3, Total - 2_000, Total - 300,
               Total - 1, Total];
            R       : Audiolib.Readers.Reader;
         begin
            R.Open_Memory (Data, St);
            Check_Status (St, Ok, What & " opens");
            for Target of Targets loop
               if Target <= Total then
                  declare
                     Got  : Channel_Floats;
                     Same : Boolean := True;
                  begin
                     R.Seek (Frame_Count (Target), St);
                     Check_Status (St, Ok, What & " seek to" & Target'Image);
                     Check (R.Position = Frame_Count (Target), What & " position after the seek");
                     Drain (R, 700, Got, St, Limit => 2_500);
                     for C in 1 .. Channels loop
                        for N in 0 .. Count (Got (C)) - 1 loop
                           Same := Same and then Target + N < Total
                             and then abs (Got (C).Element (N) - Full (C).Element (Target + N)) <= 1.0E-12;
                        end loop;
                     end loop;
                     Check (Same and then Count (Got (1)) = Natural'Min (Total - Target, 2_500)
                            + (if Count (Got (1)) > 2_500 then Count (Got (1)) - 2_500 else 0)
                            and then (Count (Got (1)) >= Natural'Min (Total - Target, 2_500)),
                            What & " seek to" & Target'Image & " equals the linear decode");
                  end;
               end if;
            end loop;
            R.Seek (Frame_Count (Total + 1), St);
            Check_Status (St, Invalid_Argument, What & " seek beyond the end");
         end;
      end One;
   begin
      One (Load (Oracle_Directory & "/vorbis_q5_stereo_44100.ogg"), "q5 stereo");
      One (Load (Oracle_Directory & "/vorbis_q6_51_48000.ogg"), "q6 5.1");
      One (Load (Oracle_Directory & "/vorbis_qm1_mono_8000.ogg"), "q-1 mono");
      One (V.Ogg_File ((Channels => 2, Floor => V.Floor_Zero, Floor_Order => 13, Residue => 2,
                        Short_Exponent => 6, Long_Exponent => 9, Level => 9, Packets => 60, Seed => 13,
                        Start_Discard => 40, End_Trim => 90, Max_Body => 300, others => <>)), "trimmed floor 0");
      One (V.Ogg_File ((Channels => 1, Floor => V.Floor_One, Residue => 1, Level => 62, Packets => 50,
                        Seed => 22, Max_Body => 20_000, others => <>)), "one audio page");
   end Seeks;

   --  A stream whose size is unknown: no total, the same decode, no seeking.
   procedure Unknown_Size (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Data     : constant Byte_Array := Load (Oracle_Directory & "/vorbis_q2_stereo_22050.ogg");
      Full     : Channel_Floats;
      Channels : Natural;
      St       : Status_Code;
      Source   : aliased Scripted_Source (Data'Length);
      R        : Audiolib.Readers.Reader;
      Got      : Channel_Floats;
      Same     : Boolean := True;
   begin
      Decode (Data, Full, Channels, St);
      Source.Data := Data;
      Source.Hide_Size := True;
      R.Open (Source'Unchecked_Access, St);
      Check_Status (St, Ok, "opens with an unknown size");
      Check (not R.Description.Total_Known, "no total without a size");
      Drain (R, 1_000, Got, St);
      Check_Status (St, End_Of_Stream, "decodes to its end");
      Check (Count (Got (1)) = Count (Full (1)), "the same length");
      for N in 0 .. Natural'Min (Count (Got (1)), Count (Full (1))) - 1 loop
         Same := Same and then Got (1).Element (N) = Full (1).Element (N)
           and then Got (2).Element (N) = Full (2).Element (N);
      end loop;
      Check (Same, "the same samples");
   end Unknown_Size;

   ---------------------------------------------------------------------------------------------------------------
   --  M3-05

   --  Xiph lacing of three header packets, the Matroska CodecPrivate.
   function Laced (A, B, C : Byte_Array) return Byte_Array is
      function Size_Of (N : Natural) return Byte_Array is
        (if N < 255 then [Byte (N)] else Byte_Array'(1 => 255) & Size_Of (N - 255));
   begin
      return Byte_Array'([2]) & Size_Of (A'Length) & Size_Of (B'Length) & A & B & C;
   end Laced;

   procedure Packets (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      --  Decode the audio packets with a packet decoder of Codec_Private; compare with Expected from its
      --  first frame. Exact when Whole (the stream has no trimming).
      procedure One
        (Codec_Private : Byte_Array;
         Audio         : OF_Pages.Page_Vectors.Vector;
         First_Audio   : Natural;
         Expected      : Channel_Floats;
         Rate          : Natural;
         Channels      : Natural;
         Whole         : Boolean;
         What          : String)
      is
         Config : Audiolib.Decoders.Configuration;
         Diags  : DG.Diagnostic_List;
         Dec    : Audiolib.Decoders.Decoder;
         B      : Audiolib.Buffers.Buffer;
         St     : Status_Code;
         Pos    : Natural := 0;
         Same   : Boolean := True;
         Total  : constant Natural := Count (Expected (1));
      begin
         Audiolib.Decoders.From_Container ("A_VORBIS", Codec_Private, Rate, Channels, 0, Config, Diags, St);
         Check_Status (St, Ok, What & " configuration");
         Check (Config.Codec = Vorbis and then Config.Channels = Channels and then Config.Sample_Rate = Rate,
                What & " configuration fields");
         Dec.Configure (Config, St);
         Check_Status (St, Ok, What & " configures");
         Check (Dec.Description.Channels = Channels and then Dec.Description.Sample_Rate = Rate,
                What & " description");
         for K in First_Audio .. Natural (Audio.Length) - 1 loop
            Dec.Decode (Audio.Element (K), B, St);
            Same := Same and then St = Ok and then (K > First_Audio or else B.Frames = 0)
              and then (K = First_Audio
                        or else B.Frames = (Dec.Packet_Frames (Audio.Element (K - 1))
                                            + Dec.Packet_Frames (Audio.Element (K))) / 2);
            for C in 1 .. Channels loop
               for N in 0 .. B.Frames - 1 loop
                  if Pos + N < Total then
                     Same := Same and then Expected (C).Element (Pos + N) = B.Float_Sample (C, N);
                  end if;
               end loop;
            end loop;
            Pos := Pos + B.Frames;
         end loop;
         Check (Same, What & " packets decode as the Ogg stream");
         Check ((if Whole then Pos = Total else Pos >= Total), What & " packet frames" & Pos'Image & Total'Image);
         --  A header given as audio is refused, and decoding goes on.
         Check (Dec.Packet_Frames (Audio.Element (0)) = 0, What & " a header packet has no length");
         Dec.Decode (Audio.Element (0), B, St);
         Check_Status (St, Malformed, What & " a header packet as audio");
         Check (B.Frames = 0, What & " no frames from a refused packet");
         Dec.Reset;
         Dec.Decode (Audio.Element (First_Audio), B, St);
         Check (St = Ok and then B.Frames = 0, What & " the first packet after Reset primes the overlap");
      end One;

      Spec     : constant V.Stream_Spec :=
        (Channels => 3, Floor => V.Floor_One, Residue => 1, Coupling => True, Level => 62, Packets => 30,
         Cut_Every => 7, Seed => 23, Max_Body => 600, others => <>);
      Expected : Channel_Floats;
      Channels : Natural;
      St       : Status_Code;
      Audio    : OF_Pages.Page_Vectors.Vector;
   begin
      Decode (V.Ogg_File (Spec), Expected, Channels, St);
      Audio.Append (V.Identification (Spec));
      for K in 1 .. Spec.Packets loop
         Audio.Append (V.Audio_Packet (Spec, K));
      end loop;
      One (V.Codec_Private (Spec), Audio, 1, Expected, Spec.Rate, 3, True, "generated");
      for Name of String_Array'[new String'("vorbis_q5_stereo_44100"), new String'("vorbis_q4_71_48000")] loop
         declare
            Data    : constant Byte_Array := Load (Oracle_Directory & "/" & Name.all & ".ogg");
            Packets : constant OF_Pages.Page_Vectors.Vector :=
              OF_Pages.Packets_Of (Data, OF_Pages.First_Serial (Data));
            Rate    : Natural;
            R       : Audiolib.Readers.Reader;
         begin
            R.Open_Memory (Data, St);
            Rate := R.Description.Sample_Rate;
            Channels := R.Description.Channels;
            Expected := [others => <>];
            Drain (R, 4_096, Expected, St);
            One (Laced (Packets.Element (0), Packets.Element (1), Packets.Element (2)), Packets, 3, Expected, Rate,
                 Channels, False, Name.all);
         end;
      end loop;
      --  A configuration that contradicts the container is reported.
      declare
         Config : Audiolib.Decoders.Configuration;
         Diags  : DG.Diagnostic_List;
      begin
         Audiolib.Decoders.From_Container ("A_VORBIS", V.Codec_Private (Spec), 48_000, 3, 0, Config, Diags, St);
         Check_Status (St, Ok, "a rate mismatch configures");
         Check_Diagnostic (Diags, DG.Config_Mismatch, "a rate mismatch is reported");
         Check (Config.Sample_Rate = Spec.Rate, "the stream's own rate is used");
         Audiolib.Decoders.From_Container
           ("A_VORBIS", V.Codec_Private (Spec) (1 .. 20), 0, 0, 0, Config, Diags, St);
         Check_Status (St, Malformed, "cut lacing");
         Audiolib.Decoders.From_Container
           ("A_VORBIS", Byte_Array'([1, 5]) & V.Identification (Spec), 0, 0, 0, Config, Diags, St);
         Check_Status (St, Malformed, "two packets laced");
      end;
   end Packets;

   ---------------------------------------------------------------------------------------------------------------
   --  M3-06

   procedure Malformed_Setups (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      type Expectation is record
         Fault  : V.Setup_Fault;
         Status : Status_Code;
         Code   : DG.Diagnostic_Code;
         Floor  : V.Floor_Choice := V.Floor_One;
         Maps   : Positive := 1;
      end record;
      Table : constant array (Positive range <>) of Expectation :=
        [(V.Bad_Version, Unsupported_Feature, DG.Vorbis_Bad_Identification, others => <>),
         (V.Zero_Channels, Malformed, DG.Vorbis_Bad_Identification, others => <>),
         (V.Swapped_Blocks, Malformed, DG.Vorbis_Bad_Identification, others => <>),
         (V.No_Identification_Framing, Malformed, DG.Vorbis_Bad_Identification, others => <>),
         (V.Bad_Sync, Malformed, DG.Vorbis_Bad_Codebook, others => <>),
         (V.Over_Specified, Malformed, DG.Vorbis_Bad_Codebook, others => <>),
         (V.Under_Specified, Malformed, DG.Vorbis_Bad_Codebook, others => <>),
         (V.Reserved_Lookup, Malformed, DG.Vorbis_Bad_Codebook, others => <>),
         (V.Nonzero_Time, Malformed, DG.Vorbis_Bad_Header, others => <>),
         (V.Reserved_Floor, Malformed, DG.Vorbis_Bad_Floor, others => <>),
         (V.Repeated_X, Malformed, DG.Vorbis_Bad_Floor, others => <>),
         (V.Absent_Floor_Book, Malformed, DG.Vorbis_Bad_Floor, V.Floor_Zero, 1),
         (V.Reserved_Residue, Malformed, DG.Vorbis_Bad_Residue, others => <>),
         (V.Wide_Classbook, Malformed, DG.Vorbis_Bad_Residue, others => <>),
         (V.Valueless_Residue_Book, Malformed, DG.Vorbis_Bad_Residue, others => <>),
         (V.Same_Coupling, Malformed, DG.Vorbis_Bad_Mapping, others => <>),
         (V.Reserved_Mapping, Malformed, DG.Vorbis_Bad_Mapping, others => <>),
         (V.Absent_Submap, Malformed, DG.Vorbis_Bad_Mapping, V.Floor_One, 2),
         (V.Mapping_Reserved_Bits, Malformed, DG.Vorbis_Bad_Mapping, others => <>),
         (V.Absent_Mapping, Malformed, DG.Vorbis_Bad_Mode, others => <>),
         (V.Nonzero_Window, Malformed, DG.Vorbis_Bad_Mode, others => <>),
         (V.No_Setup_Framing, Malformed, DG.Vorbis_Bad_Header, others => <>)];
   begin
      for E of Table loop
         declare
            Spec   : constant V.Stream_Spec :=
              (Channels => 2, Floor => E.Floor, Coupling => True, Submaps => E.Maps, Packets => 6, Fault => E.Fault,
               others => <>);
            What   : constant String := V.Setup_Fault'Image (E.Fault);
            R      : Audiolib.Readers.Reader;
            St     : Status_Code;
            Config : Audiolib.Decoders.Configuration;
            Diags  : DG.Diagnostic_List;
            Dec    : Audiolib.Decoders.Decoder;
         begin
            R.Open_Memory (V.Ogg_File (Spec), St);
            Check_Status (St, E.Status, What & " in Ogg");
            Check_Diagnostic (R.Diagnostics, E.Code, What & " in Ogg is reported");
            Audiolib.Decoders.From_Container ("A_VORBIS", V.Codec_Private (Spec), 0, 0, 0, Config, Diags, St);
            if St = Ok then
               Dec.Configure (Config, St);
               Diags := Dec.Diagnostics;
            end if;
            Check_Status (St, E.Status, What & " as packets");
            Check_Diagnostic (Diags, E.Code, What & " as packets is reported");
         end;
      end loop;
      --  A residue that ends before it begins is no fault: it holds nothing, so the stream is silent.
      declare
         Samples  : Channel_Floats;
         Channels : Natural;
         St       : Status_Code;
      begin
         Decode (V.Ogg_File ((Channels => 2, Packets => 6, Fault => V.Reversed_Residue, others => <>)),
                 Samples, Channels, St);
         Check_Status (St, End_Of_Stream, "a residue that ends before it begins");
         Support.Check (Channels = 2 and then Count (Samples (1)) > 0, "a stream with an empty residue has frames");
         Support.Check ((for all C in 1 .. 2 => (for all X of Samples (C) => X = 0.0)), "an empty residue is silence");
      end;
      --  Nor is a codebook without a used entry that nothing uses.
      declare
         Plain, Samples : Channel_Floats;
         Channels       : Natural;
         St             : Status_Code;
      begin
         Decode (V.Ogg_File ((Channels => 2, Packets => 6, others => <>)), Plain, Channels, St);
         Check_Status (St, End_Of_Stream, "the stream without the empty codebook");
         Decode (V.Ogg_File ((Channels => 2, Packets => 6, Fault => V.Empty_Book, others => <>)),
                 Samples, Channels, St);
         Check_Status (St, End_Of_Stream, "a codebook without a used entry");
         Support.Check (Count (Plain (1)) > 0
                          and then (for all C in 1 .. 2 => Float_Vectors."=" (Samples (C), Plain (C))),
                        "an empty codebook that is not used changes nothing");
      end;
      --  Limits on the setup.
      declare
         Spec   : constant V.Stream_Spec := (Channels => 6, Packets => 4, others => <>);
         Bounds : Audiolib.Limits.Limits := Audiolib.Limits.Default;
         R      : Audiolib.Readers.Reader;
         St     : Status_Code;
      begin
         Bounds.Max_Channels := 4;
         R.Open_Memory (V.Ogg_File (Spec), St, Bounds);
         Check_Status (St, Over_Limit, "more channels than Max_Channels");
         Bounds := Audiolib.Limits.Default;
         Bounds.Max_Block_Frames := 1_024;
         R.Open_Memory (V.Ogg_File (Spec), St, Bounds);
         Check_Status (St, Over_Limit, "a larger block than Max_Block_Frames");
         Bounds := Audiolib.Limits.Default;
         Bounds.Max_Decoder_Memory := 10_000;
         R.Open_Memory (V.Ogg_File (Spec), St, Bounds);
         Check_Status (St, Over_Limit, "a setup above Max_Decoder_Memory");
      end;
   end Malformed_Setups;

   --  Hostile values decode within bounds; damaged packets are reported and skipped.
   procedure Hostile_Packets (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Loud     : constant V.Stream_Spec :=
        (Channels => 1, Floor => V.Floor_Zero, Floor_Order => 12, Level => 63, Packets => 10, others => <>);
      Got      : Channel_Floats;
      Channels : Natural;
      St       : Status_Code;
      Finite   : Boolean := True;
   begin
      Decode (V.Ogg_File (Loud), Got, Channels, St);
      Check_Status (St, End_Of_Stream, "an overflowing floor 0 curve decodes");
      for X of Got (1) loop
         Finite := Finite and then X'Valid and then abs X <= 1.0E31;
      end loop;
      Check (Finite, "its samples are finite and bounded");
      --  Packets among the audio of an Ogg stream: a valid packet whose floors are all unused (silence), an
      --  empty packet and a header packet; the last two are reported and skipped, the stream goes on.
      declare
         Spec  : constant V.Stream_Spec := (Channels => 2, Packets => 12, Max_Body => 600, others => <>);
         W     : OF_Pages.Writer;
         Dec   : Audiolib.Decoders.Decoder;
         B     : Audiolib.Buffers.Buffer;
         Config : Audiolib.Decoders.Configuration;
         Diags  : DG.Diagnostic_List;
         R      : Audiolib.Readers.Reader;
         Granule : Integer_64 := 0;
      begin
         W.Start (16#BAD#, 600);
         W.Packet (V.Identification (Spec), 0, Flush => True);
         W.Packet (V.Comment (Spec), 0);
         W.Packet (V.Setup (Spec), 0, Flush => True);
         for K in 1 .. Spec.Packets loop
            Granule := Integer_64 (V.Decoded_Frames (Spec, K));
            W.Packet (V.Audio_Packet (Spec, K), Granule);
            if K = 6 then
               W.Packet (Byte_Array'([16#7E#, 16#FF#]), Granule);   --  audio, mode 1, floors unused
               W.Packet (Byte_Array'(1 .. 0 => 0), Granule);
               W.Packet (V.Comment (Spec), Granule);
            end if;
         end loop;
         W.Finish;
         R.Open_Memory (OF_Pages.Join (W.Pages), St);
         Check_Status (St, Ok, "a stream with damaged packets opens");
         Got := [others => <>];
         Drain (R, 4_096, Got, St);
         --  The empty packet and the header among the audio are reported.
         declare
            Reports : Natural := 0;
         begin
            while St = Malformed and then Reports < 3 loop
               Reports := Reports + 1;
               Check_Diagnostic
                 (R.Diagnostics, DG.Vorbis_Bad_Packet, "damaged packet" & Reports'Image & " is described");
               Drain (R, 4_096, Got, St);
            end loop;
            Check (Reports = 2, "the damaged packets are reported:" & Reports'Image);
         end;
         Check (Count (Got (1)) = V.Total_Frames (Spec), "the damaged packets yield no samples, the others all");
         Check (St = End_Of_Stream, "decoding goes on to the end: " & St'Image & Count (Got (1))'Image
                & " " & DG.Code_Image (R.Diagnostics.Items (1).Code));
         --  The packet decoder refuses the same packets without changing its state.
         Audiolib.Decoders.From_Container ("A_VORBIS", V.Codec_Private (Spec), 0, 0, 0, Config, Diags, St);
         Dec.Configure (Config, St);
         Dec.Decode (V.Audio_Packet (Spec, 1), B, St);
         Dec.Decode (Byte_Array'([16#7E#, 16#FF#]), B, St);
         Check (St = Ok and then B.Frames > 0 and then (for all K in 0 .. B.Frames - 1 => B.Float_Sample (2, K)'Valid),
                "a packet with unused floors decodes");
         Dec.Decode (V.Comment (Spec), B, St);
         Check_Status (St, Malformed, "a header among the audio");
         Check_Diagnostic (Dec.Diagnostics, DG.Vorbis_Bad_Packet, "a header among the audio is reported");
         Dec.Decode (Byte_Array'(1 .. 0 => 0), B, St);
         Check (St = Malformed and then B.Frames = 0, "an empty packet");
      end;
   end Hostile_Packets;

   procedure Mutations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Seed : Unsigned_64 := 16#0BB5#;

      function Next return Natural is
      begin
         Seed := Seed * 6_364_136_223_846_793_005 + 1_442_695_040_888_963_407;
         return Natural (Shift_Right (Seed, 33));
      end Next;

      Originals : constant array (1 .. 3) of Bytes_Access :=
        [new Byte_Array'(Load (Oracle_Directory & "/vorbis_q2_stereo_22050.ogg")),
         new Byte_Array'(V.Ogg_File ((Channels => 2, Floor => V.Floor_Zero, Residue => 0, Lookup => 1,
                                      Level => 10, Packets => 12, Max_Body => 500, others => <>))),
         new Byte_Array'(V.Codec_Private ((Channels => 3, Residue => 2, Coupling => True, Submaps => 2,
                                            others => <>)))];
      Runs : Natural := 0;
   begin
      for Index in Originals'Range loop
         for Iteration in 1 .. 120 loop
            declare
               Data : Byte_Array := Originals (Index).all;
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
               if Index < 3 then
                  declare
                     Got      : Channel_Floats;
                     Channels : Natural;
                  begin
                     Decode (Data (Data'First .. Cut), Got, Channels, St);
                  end;
               else
                  declare
                     Config : Audiolib.Decoders.Configuration;
                     Diags  : DG.Diagnostic_List;
                     Dec    : Audiolib.Decoders.Decoder;
                     B      : Audiolib.Buffers.Buffer;
                     Spec   : constant V.Stream_Spec :=
                       (Channels => 3, Residue => 2, Coupling => True, Submaps => 2, others => <>);
                  begin
                     Audiolib.Decoders.From_Container ("A_VORBIS", Data (Data'First .. Cut), 0, 0, 0, Config, Diags,
                                                       St);
                     if St = Ok then
                        Dec.Configure (Config, St);
                        if St = Ok then
                           for K in 1 .. 8 loop
                              Dec.Decode (V.Audio_Packet (Spec, K), B, St);
                           end loop;
                        end if;
                     end if;
                  end;
               end if;
            end;
         end loop;
      end loop;
      Check (Runs = 360, "every mutation ran without an exception");
   end Mutations;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Encoded_Oracle'Access, "M3-02 libvorbis streams equal the offline oracle");
      Register_Routine (T, Descriptions_Of_Streams'Access, "M3-02 Vorbis descriptions, length and positions");
      Register_Routine (T, Generated_Oracle'Access,
                        "M3-03 floor 0, residues 0 to 2 and lookup 1 streams equal the offline oracle");
      Register_Routine (T, Trimming'Access, "M3-03 first and last granules trim exactly");
      Register_Routine (T, Transform'Access, "M3-03 the inverse MDCT equals its definition");
      Register_Routine (T, Seeks'Access, "M3-04 Vorbis seeks equal a linear decode");
      Register_Routine (T, Unknown_Size'Access, "M3-04 Vorbis of unknown size decodes without a total");
      Register_Routine (T, Packets'Access, "M3-05 A_VORBIS packets decode as the Ogg stream");
      Register_Routine (T, Malformed_Setups'Access, "M3-06 malformed Vorbis headers and limits");
      Register_Routine (T, Hostile_Packets'Access, "M3-06 hostile and damaged Vorbis packets");
      Register_Routine (T, Mutations'Access, "M3-06 mutated Vorbis streams never raise");
   end Register_Tests;

end Audiolib.Testing.Test_Vorbis;
