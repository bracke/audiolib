with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Unchecked_Conversion;
with GNAT.SHA256;
with Interfaces;
with Audiolib.Buffers;
with Audiolib.Decoders;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Internal.AAC_Band_Layouts;
with Audiolib.Limits;
with Audiolib.Readers;
with Audiolib.Testing.Support;
with Audiolib_Fixtures.AAC;
with Audiolib_Fixtures.AAC_Oracle;
with Audiolib_Fixtures.External;

package body Audiolib.Testing.Test_HE_AAC is

   use Audiolib.Testing.Support;
   use Interfaces;
   use type Byte;
   use type Byte_Offset;
   use type Byte_Array;
   use type Audiolib.Descriptions.Speaker_Position;

   package DG renames Audiolib.Diagnostics;
   package Desc renames Audiolib.Descriptions;
   package F renames Audiolib_Fixtures.AAC;
   package AO renames Audiolib_Fixtures.AAC_Oracle;
   package X renames Audiolib_Fixtures.External;

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M15 HE-AAC"));

   --  Decoders compute in single precision, and band replication divides by the energies it measures.
   Oracle_Tolerance : constant Long_Float := 2.0 ** (-18);

   --  What is left of an earlier start in the smoothing and the all-pass filters of parametric stereo.
   Seek_Tolerance : constant Long_Float := 2.0 ** (-15);

   type Text is access constant String;
   type Name_List is array (Positive range <>) of Text;

   package Float_Vectors is new Ada.Containers.Vectors (Natural, Long_Float);
   type Channel_Floats is array (1 .. 8) of Float_Vectors.Vector;

   function Count (Item : Float_Vectors.Vector) return Natural is (Natural (Float_Vectors.Length (Item)));

   function Image (V : Long_Float) return String is (Long_Float'Image (V));

   function In_Tests (Path : String) return String is
     (if Ada.Directories.Exists (Path) then Path else Path (Path'First + 6 .. Path'Last));

   function Oracle_Directory return String is (In_Tests (AO.Directory));

   function Conformance_Directory return String is (In_Tests ("tests/fixtures/external/" & X.AAC_Directory));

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

   function To_Float is new Ada.Unchecked_Conversion (Unsigned_32, IEEE_Float_32);

   --  Little-endian 32-bit float number Index of Data.
   function F32 (Data : Byte_Array; Index : Natural) return Long_Float is
     (declare
        P : constant Byte_Offset := Data'First + Byte_Offset (4 * Index);
      begin
        Long_Float (To_Float (Unsigned_32 (Data (P)) or Shift_Left (Unsigned_32 (Data (P + 1)), 8)
                              or Shift_Left (Unsigned_32 (Data (P + 2)), 16)
                              or Shift_Left (Unsigned_32 (Data (P + 3)), 24))));

   procedure Append (B : Audiolib.Buffers.Buffer; To : in out Channel_Floats) is
   begin
      for C in 1 .. B.Channels loop
         for N in 0 .. B.Frames - 1 loop
            To (C).Append (B.Float_Sample (C, N));
         end loop;
      end loop;
   end Append;

   --  Add the diagnostics of the last operation to To.
   procedure Collect (List : DG.Diagnostic_List; To : in out DG.Diagnostic_List) is
   begin
      for K in 1 .. List.Count loop
         DG.Add (To, List.Items (K).Code, List.Items (K).Severity, DG.Detail_Text (List.Items (K)));
      end loop;
   end Collect;

   --  Read R to its end; Diags gets the diagnostics of every read.
   procedure Drain (R : in out Audiolib.Readers.Reader; Samples : in out Channel_Floats; Status : out Status_Code;
                    Diags : in out DG.Diagnostic_List; Step : Positive := 4_096) is
      B : Audiolib.Buffers.Buffer;
   begin
      loop
         R.Read (B, Step, Status);
         Collect (R.Diagnostics, Diags);
         exit when Status /= Ok;
         Append (B, Samples);
      end loop;
   end Drain;

   function Same (A, B : Channel_Floats; Channels : Positive; Skip : Natural := 0) return Boolean is
     (Count (A (1)) + Skip = Count (B (1))
      and then (for all C in 1 .. Channels =>
                  (for all N in 0 .. Count (A (C)) - 1 => A (C) (N) = B (C) (N + Skip))));

   --  Configure Dec for packets; Status is that of the failing step.
   procedure Setup (Dec : in out Audiolib.Decoders.Decoder; Config_Data : Byte_Array; Status : out Status_Code;
                    Diags : out DG.Diagnostic_List; Id : String := "mp4a"; Rate, Channels : Natural := 0;
                    Bounds : Audiolib.Limits.Limits := Audiolib.Limits.Default)
   is
      Config : Audiolib.Decoders.Configuration;
   begin
      Audiolib.Decoders.From_Container (Id, Config_Data, Rate, Channels, 16, Config, Diags, Status);
      if Status = Ok then
         Dec.Configure (Config, Status, Bounds);
         Diags := Dec.Diagnostics;
      end if;
   end Setup;

   --  The channel of the description written K-th in channel mask order (FFmpeg's order), or K.
   function Mask_Order (Info : Desc.Description; K : Positive) return Positive is
      Seen : Natural := 0;
   begin
      for Position in Desc.Speaker_Position range Desc.Front_Left .. Desc.Top_Back_Right loop
         for C in 1 .. Info.Channels loop
            if Info.Positions (C) = Position then
               Seen := Seen + 1;
               if Seen = K then
                  return C;
               end if;
            end if;
         end loop;
      end loop;
      return K;
   end Mask_Order;

   --  The packets of a conformance stream, its configuration first.
   function Packets (Name : String) return F.Packet_Vectors.Vector is
     (F.Packets_Of_MP4 (Load (Conformance_Directory & "/" & Name & ".mp4")));

   --  The conformance streams, or a failed check.
   function Present return Boolean is
      Bad : constant String := X.Mismatches (Conformance_Directory, X.HE_AAC_Files);
   begin
      Check (Bad = "", "the HE-AAC conformance streams are present (run fetch_vectors): " & Bad);
      return Bad = "";
   end Present;

   --  Decode the packets of List from element 1 with the configuration in element 0, Examine first if wanted.
   procedure Decode_Packets
     (List : F.Packet_Vectors.Vector; Samples : out Channel_Floats; Info : out Desc.Description;
      Status : out Status_Code; Diags : out DG.Diagnostic_List; Look : Boolean := True; Id : String := "mp4a")
   is
      Config : Audiolib.Decoders.Configuration;
      Dec    : Audiolib.Decoders.Decoder;
      B      : Audiolib.Buffers.Buffer;
   begin
      Audiolib.Decoders.From_Container (Id, List (0), 0, 0, 16, Config, Diags, Status);
      if Status /= Ok then
         return;
      end if;
      if Look then
         Audiolib.Decoders.Examine (Config, List (1));
      end if;
      Dec.Configure (Config, Status);
      Diags := Dec.Diagnostics;
      if Status /= Ok then
         return;
      end if;
      Info := Dec.Description;
      Check (Info.Sample_Rate = Config.Sample_Rate and then Info.Channels = Config.Channels,
             "the configuration states" & Config.Sample_Rate'Image & Config.Channels'Image & ", the decoder gives"
             & Info.Sample_Rate'Image & Info.Channels'Image);
      for K in 1 .. List.Last_Index loop
         Dec.Decode (List (K), B, Status);
         Collect (Dec.Diagnostics, Diags);
         exit when Status /= Ok;
         Append (B, Samples);
      end loop;
   end Decode_Packets;

   ---------------------------------------------------------------------------------------------------------------
   --  M15-01

   --  A configuration of object type 5 (band replication) or 29 (parametric stereo too) around AAC-LC.
   function Explicit (Object_Type, Core, Channels, Output : Natural; Compact : Boolean := False) return Byte_Array is
     (F.From_Bits (F.Bits (Object_Type, 5) & F.Bits (Core, 4) & F.Bits (Channels, 4) & F.Bits (Output, 4) & "00010"
                   & (if Compact then "100" else "000")));

   --  A plain AAC-LC configuration with Tail appended.
   function Plain (Core, Channels : Natural; Tail : String := "") return Byte_Array is
     (F.From_Bits ("00010" & F.Bits (Core, 4) & F.Bits (Channels, 4) & "000" & Tail));

   Sync   : constant String := F.Bits (16#2B7#, 11) & "00101";
   Stereo : constant String := F.Bits (16#548#, 11);

   procedure Configurations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Diags : DG.Diagnostic_List;
      S     : Status_Code;

      procedure Expect
        (Data : Byte_Array; Rate, Channels : Positive; What : String; Id : String := "mp4a";
         Stated_Rate, Stated_Channels : Natural := 0)
      is
         Dec : Audiolib.Decoders.Decoder;
      begin
         Setup (Dec, Data, S, Diags, Id, Stated_Rate, Stated_Channels);
         Check_Status (S, Ok, What);
         if S = Ok then
            Check (Dec.Description.Sample_Rate = Rate, What & " has the rate" & Dec.Description.Sample_Rate'Image);
            Check (Dec.Description.Channels = Channels, What & " has" & Dec.Description.Channels'Image & " channels");
            Check (Channels /= 2 or else (Dec.Description.Positions (1) = Desc.Front_Left
                                          and then Dec.Description.Positions (2) = Desc.Front_Right),
                   What & " is left and right");
            Check (Diags.Count = 0, What & " has no diagnostics");
         end if;
      end Expect;

      procedure Refuse (Data : Byte_Array; Want : Status_Code; Code : DG.Diagnostic_Code; What : String;
                        Bounds : Audiolib.Limits.Limits := Audiolib.Limits.Default) is
         Dec : Audiolib.Decoders.Decoder;
      begin
         Setup (Dec, Data, S, Diags, Bounds => Bounds);
         Check_Status (S, Want, What);
         Check_Diagnostic (Diags, Code, What);
      end Refuse;
   begin
      --  Rate indexes: 3 is 48000, 6 is 24000, 7 is 22050, 4 is 44100 Hz.
      Expect (Explicit (5, 6, 2, 3), 48_000, 2, "object type 5");
      Expect (Explicit (5, 6, 6, 3), 48_000, 6, "object type 5 with 5.1 channels");
      Expect (Explicit (5, 6, 2, 3, Compact => True), 48_000, 2, "object type 5 with 960-sample frames");
      Expect (Explicit (5, 6, 1, 3), 48_000, 2, "one channel, which may get parametric stereo");
      Expect (Explicit (29, 7, 1, 4), 44_100, 2, "object type 29");
      Expect (Explicit (5, 6, 2, 6), 24_000, 2, "output at the coded rate");
      Expect (Plain (6, 2, Sync & "1" & "0011"), 48_000, 2, "band replication announced compatibly");
      Expect (Plain (6, 2, Sync & "0"), 24_000, 2, "band replication denied compatibly");
      Expect (Plain (6, 1, Sync & "1" & "0011" & Stereo & "1"), 48_000, 2, "parametric stereo announced compatibly");
      Expect (Plain (6, 1, Sync & "1" & "0011" & Stereo & "0"), 48_000, 1, "parametric stereo denied compatibly");
      Expect (Plain (6, 2, Sync & "1" & "1111" & F.Bits (48_000, 24)), 48_000, 2, "an explicit output rate");
      Expect (Plain (6, 2), 24_000, 2, "nothing announced");
      Expect (Plain (6, 2), 48_000, 2, "a container's doubled rate", Stated_Rate => 48_000, Stated_Channels => 2);
      Expect (Plain (6, 2), 24_000, 2, "a container's coded rate", Stated_Rate => 24_000, Stated_Channels => 2);
      Expect (Plain (6, 2, Sync & "0"), 48_000 / 2, 2, "a container's coded rate, denied", Stated_Rate => 24_000);
      Expect (Plain (6, 2), 48_000, 2, "A_AAC/MPEG4/LC/SBR", "A_AAC/MPEG4/LC/SBR");
      Expect (Plain (6, 2), 48_000, 2, "A_AAC/MPEG2/LC/SBR", "A_AAC/MPEG2/LC/SBR");
      Refuse (Explicit (5, 6, 2, 13), Malformed, DG.Aac_Bad_Configuration, "a reserved output rate");
      Refuse (F.From_Bits ("00101" & "0110" & "0010" & "0011" & "00101" & "000"), Unsupported_Feature,
              DG.Aac_Unsupported, "band replication of band replication");
      Refuse (F.From_Bits ("00101" & "0110" & "0010"), Malformed, DG.Aac_Bad_Configuration, "a cut configuration");
      declare
         Low : Audiolib.Limits.Limits := Audiolib.Limits.Default;
      begin
         Low.Max_Sample_Rate := 44_100;
         Refuse (Explicit (5, 6, 2, 3), Over_Limit, DG.Generic_Limit, "the rate counts doubled", Low);
         Low := Audiolib.Limits.Default;
         Low.Max_Channels := 1;
         Refuse (Explicit (29, 7, 1, 4), Over_Limit, DG.Generic_Limit, "both channels count", Low);
         Low := Audiolib.Limits.Default;
         Low.Max_Block_Frames := 1_024;
         Refuse (Explicit (5, 6, 2, 3), Over_Limit, DG.Generic_Limit, "the block counts doubled", Low);
      end;
      if not Present then
         return;
      end if;
      --  Examine learns it from a packet, and only from a sound one.
      declare
         List   : constant F.Packet_Vectors.Vector := Packets ("al_sbr_sig_48_2_sig0");
         Config : Audiolib.Decoders.Configuration;
         Dec    : Audiolib.Decoders.Decoder;
         B      : Audiolib.Buffers.Buffer;
      begin
         Audiolib.Decoders.From_Container ("mp4a", List (0), 0, 0, 16, Config, Diags, S);
         Check (S = Ok and then Config.Sample_Rate = 24_000, "a stream that announces nothing");
         Audiolib.Decoders.Examine (Config, [16#FF#, 16#FF#]);
         Audiolib.Decoders.Examine (Config, [1 .. 0 => 0]);
         Check (Config.Sample_Rate = 24_000, "a damaged packet teaches nothing");
         Dec.Configure (Config, S);
         Dec.Decode (List (1), B, S);
         Check (S = Ok and then B.Frames = 1_024 and then DG.Contains (Dec.Diagnostics, DG.Aac_Band_Replication),
                "without Examine the coded half plays, with a warning");
         Audiolib.Decoders.Examine (Config, List (1));
         Check (Config.Sample_Rate = 48_000 and then Config.Channels = 2, "Examine finds band replication");
         Dec.Configure (Config, S);
         Dec.Decode (List (1), B, S);
         Check (S = Ok and then B.Frames = 2_048 and then Dec.Diagnostics.Count = 0, "both halves play");
      end;
   end Configurations;

   ---------------------------------------------------------------------------------------------------------------
   --  M15-02

   procedure Conformance (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      if not Present then
         return;
      end if;
      for Item of AO.Extended_Cases loop
         declare
            Base   : String renames Item.Name.all;
            PCM    : constant Byte_Array := Load (Oracle_Directory & "/" & Base & ".he.f32");
            List   : constant F.Packet_Vectors.Vector := Packets (Base);
            Got    : Channel_Floats;
            Info   : Desc.Description;
            Status : Status_Code;
            Diags  : DG.Diagnostic_List;
            Worst  : Long_Float := 0.0;
         begin
            Check (GNAT.SHA256.Digest (PCM) = Item.PCM_Digest.all, Base & " oracle digest");
            Decode_Packets (List, Got, Info, Status, Diags);
            Check_Status (Status, Ok, Base & " decodes");
            Check (Diags.Count = 0, Base & " has no diagnostics");
            Check (Info.Channels = Item.Channels and then Count (Got (1)) = Item.Length * List.Last_Index,
                   Base & " has" & Count (Got (1))'Image & " frames of" & Info.Channels'Image & " channels");
            if Info.Channels = Item.Channels and then Count (Got (1)) = Item.Length * List.Last_Index then
               for N in 0 .. Item.Length * Item.Blocks - 1 loop
                  for K in 1 .. Item.Channels loop
                     Worst := Long_Float'Max
                       (Worst, abs (Got (Mask_Order (Info, K)) (Item.Length * Item.First + N)
                                    - F32 (PCM, N * Item.Channels + K - 1)));
                  end loop;
               end loop;
               Check (Worst <= Oracle_Tolerance, Base & " differs from the oracle by" & Image (Worst));
            end if;
         end;
      end loop;
   end Conformance;

   ---------------------------------------------------------------------------------------------------------------
   --  M15-03

   --  The packets of a stream as ADTS frames, which cannot announce band replication.
   function ADTS (List : F.Packet_Vectors.Vector; Rate, Channels : Natural) return Byte_Array is
     (F.ADTS_Stream (List, 1, Rate, Channels));

   procedure Files (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure One (Name : String; Rate_Index, Coded, Channels : Positive; Rate : Positive; In_ADTS : Boolean;
                     Exact : Boolean := True; Delay_Frames : Integer := 962) is
         List  : constant F.Packet_Vectors.Vector := Packets (Name);
         File  : constant Byte_Array :=
           (if In_ADTS then ADTS (List, Rate_Index, Coded) else Load (Conformance_Directory & "/" & Name & ".mp4"));
         What  : constant String := Name & (if In_ADTS then " in ADTS" else " in MP4");
         Want  : Channel_Floats;
         Got   : Channel_Floats;
         Info  : Desc.Description;
         R     : Audiolib.Readers.Reader;
         B     : Audiolib.Buffers.Buffer;
         S     : Status_Code;
         Diags : DG.Diagnostic_List;
         Total : Natural;
         Seed  : Natural := 91;
      begin
         Decode_Packets (List, Want, Info, S, Diags);
         R.Open_Memory (File, S);
         Check_Status (S, Ok, What & " opens");
         Check (R.Description.Sample_Rate = Rate and then R.Description.Channels = Channels
                and then R.Description.Total_Known, What & " description");
         Diags := R.Diagnostics;
         Drain (R, Got, S, Diags, Step => 1_000);
         Check_Status (S, End_Of_Stream, What & " decodes to its end");
         Total := Count (Got (1));
         Check (R.Description.Total_Frames = Frame_Count (Total) and then Diags.Count = 0,
                What & " has the length it states");
         if not In_ADTS and then Delay_Frames >= 0 then
            --  The first frames belong before the first block.
            Check (Total = Count (Want (1)) - Delay_Frames
                   and then (for all C in 1 .. Channels =>
                               (for all N in 0 .. Total - 1 =>
                                  Got (C) (N) = Want (C) (N + Delay_Frames))),
                   What & " starts" & Delay_Frames'Image & " frames into what its packets give");
         end if;
         --  Edit lists take the encoder's delay away.
         Check (Total <= Count (Want (1)) and then (not In_ADTS or else Total = Count (Want (1))),
                What & " has" & Total'Image & " frames");
         if In_ADTS then
            Check (Same (Got, Want, Channels), What & " decodes as its packets");
         end if;
         for Trial in 1 .. 12 loop
            Seed := (Seed * 1_103 + 12_345) mod 1_000_003;
            declare
               Target : constant Natural := (if Trial = 1 then Total - 1 else Seed mod Total);
               Off    : Long_Float := 0.0;
               Loud   : Long_Float := 0.0;
            begin
               R.Seek (Frame_Count (Target), S);
               Check_Status (S, Ok, What & " seek to" & Target'Image);
               R.Read (B, 1_500, S);
               Check (S = Ok and then B.Frames > 0, What & " reads at" & Target'Image);
               for C in 1 .. Channels loop
                  for N in 0 .. B.Frames - 1 loop
                     Off := Long_Float'Max (Off, abs (B.Float_Sample (C, N) - Got (C) (Target + N)));
                     Loud := Long_Float'Max (Loud, abs Got (C) (Target + N));
                  end loop;
               end loop;
               --  Only the noise differs where its place cannot be kept.
               Check (Off <= (if Exact then Seek_Tolerance else 2.0 ** (-12) + 0.25 * Loud),
                      What & " samples at" & Target'Image & " differ from the linear decode by" & Image (Off)
                      & " of" & Image (Loud));
            end;
         end loop;
      end One;
   begin
      if not Present then
         return;
      end if;
      for In_ADTS in Boolean loop
         --  The bands of this one and the last change on the way, and the place in the noise with them.
         One ("al_sbr_sig_48_2_sig0", 6, 2, 2, 48_000, In_ADTS, Exact => False);
         One ("al_sbr_ps_03_new", 8, 1, 2, 32_000, In_ADTS);
         One ("al_sbr_s_44_1", 7, 1, 2, 44_100, In_ADTS, Exact => False);
      end loop;
      One ("al_sbr_cm_48_5.1", 6, 6, 6, 48_000, True, Exact => False);
      One ("al_sbr_twi_22_1_fsaac22", 7, 1, 1, 22_050, False, Delay_Frames => 481);
      One ("al960_sbr_ps_03", 8, 1, 2, 32_000, False, Exact => False);
      One ("al_sbr_gh_48_1", 6, 1, 2, 48_000, False);
   end Files;

   procedure Resets (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      if not Present then
         return;
      end if;
      declare
         List  : constant F.Packet_Vectors.Vector := Packets ("al_sbr_ps_06");
         Want  : Channel_Floats;
         Info  : Desc.Description;
         S     : Status_Code;
         Diags : DG.Diagnostic_List;
         Dec   : Audiolib.Decoders.Decoder;
         B     : Audiolib.Buffers.Buffer;
         Good  : Boolean := True;
         Start : constant := 97;
         Lead  : constant := 32;
      begin
         Decode_Packets (List, Want, Info, S, Diags);
         Setup (Dec, List (0), S, Diags, Rate => 32_000, Channels => 2);
         Dec.Decode (List (5), B, S);
         Dec.Reset;
         for K in Start - Lead .. Start loop
            Dec.Decode (List (K), B, S);
            Check_Status (S, Ok, "packet" & K'Image);
         end loop;
         for C in 1 .. 2 loop
            for N in 0 .. B.Frames - 1 loop
               Good := Good and then abs (B.Float_Sample (C, N) - Want (C) ((Start - 1) * 2_048 + N)) <= Seek_Tolerance;
            end loop;
         end loop;
         Check (B.Frames = 2_048 and then Good, "packets after a reset settle on the samples of the linear decode");
      end;
   end Resets;

   ---------------------------------------------------------------------------------------------------------------
   --  M15-04

   procedure Mutations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Seed : Natural := 7;

      function Next (Limit : Positive) return Natural is
      begin
         Seed := (Seed * 1_103 + 12_345) mod 1_000_003;
         return Seed mod Limit;
      end Next;

      Decoded, Refused : Natural := 0;
   begin
      if not Present then
         return;
      end if;
      for Name of Name_List'
        [new String'("al_sbr_ps_03_new"), new String'("al_sbr_gh_48_1"), new String'("al_sbr_sr_24_2_fsaac24"),
         new String'("al_sbr_cm_48_5.1"), new String'("al960_sbr_ps_03"), new String'("al_sbr_s_44_1")]
      loop
         declare
            List : constant F.Packet_Vectors.Vector := Packets (Name.all);
            Dec  : Audiolib.Decoders.Decoder;
            B    : Audiolib.Buffers.Buffer;
            S    : Status_Code;
            Diags : DG.Diagnostic_List;
            Loud : Long_Float := 0.0;
         begin
            Setup (Dec, List (0), S, Diags, Rate => 48_000);
            Check_Status (S, Ok, Name.all & " is configured");
            for K in 1 .. 200 loop
               declare
                  Data : Byte_Array := List (1 + Next (Natural'Min (List.Last_Index, 80)));
               begin
                  for Change in 1 .. 1 + Next (4) loop
                     declare
                        Spot : constant Byte_Offset := Data'First + Byte_Offset (Next (Data'Length));
                     begin
                        Data (Spot) := Data (Spot) xor Byte (1 + Next (255));
                     end;
                  end loop;
                  Dec.Decode ((if K mod 9 = 0 then Data (Data'First .. Data'Last - Data'Length / 3) else Data), B, S);
                  if S = Ok then
                     Decoded := Decoded + 1;
                     for C in 1 .. B.Channels loop
                        for N in 0 .. B.Frames - 1 loop
                           Loud := Long_Float'Max (Loud, abs B.Float_Sample (C, N));
                        end loop;
                     end loop;
                  else
                     Refused := Refused + 1;
                     Check (S in Malformed | Truncated | Unsupported_Feature, Name.all & " is refused with " & S'Image);
                  end if;
               end;
            end loop;
            Check (Loud < 1.0E9, Name.all & " stays finite:" & Image (Loud));
         end;
      end loop;
      Check (Decoded > 100 and then Refused > 100, "both outcomes occur:" & Decoded'Image & Refused'Image);
   end Mutations;

   --  Every header at every kind of rate, also those that a file may state in 24 bits, is laid out or refused.
   procedure Band_Layouts (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      package Bands renames Audiolib.Internal.AAC_Band_Layouts;
      Item  : Bands.Layout;
      Valid : Boolean;
      type Natural_List is array (Positive range <>) of Positive;
      Laid_Out, Refused : Natural := 0;
   begin
      for Rules in Bands.Rule_Set loop
         for Rate of Natural_List'
           [1, 2, 7, 100, 1_000, 7_350, 8_000, 16_000, 22_050, 24_000, 32_000, 40_000, 44_100, 48_000, 64_000, 96_000,
            192_000, 500_000, 16#FF_FFFF#]
         loop
            for Start in 0 .. 15 loop
               for Stop in 0 .. 15 loop
                  Bands.Make_Layout ((Start_Code => Start, Stop_Code => Stop, others => <>), Rate, Rules, Item, Valid);
                  if Valid then
                     Laid_Out := Laid_Out + 1;
                     Check (Item.First + Item.Width <= 64 and then Item.Fine_Count > 0, "a layout within the bands");
                  else
                     Refused := Refused + 1;
                  end if;
               end loop;
            end loop;
         end loop;
      end loop;
      Check (Laid_Out > 1_000 and then Refused > 1_000, "both outcomes occur:" & Laid_Out'Image & Refused'Image);
   end Band_Layouts;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Band_Layouts'Access, "M15-04 every header of band replication at every rate");
      Register_Routine (T, Configurations'Access, "M15-01 HE-AAC configurations, announced or found in the packets");
      Register_Routine (T, Conformance'Access, "M15-02 ISO/IEC 14496-26 HE-AAC streams equal the oracle");
      Register_Routine (T, Files'Access, "M15-03 HE-AAC in ADTS and MP4: rates, lengths and seeks");
      Register_Routine (T, Resets'Access, "M15-03 HE-AAC packets settle after a reset");
      Register_Routine (T, Mutations'Access, "M15-04 mutated HE-AAC packets never raise");
   end Register_Tests;

end Audiolib.Testing.Test_HE_AAC;
