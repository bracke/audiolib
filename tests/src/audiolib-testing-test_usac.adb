with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with Audiolib.Buffers;
with Audiolib.Decoders;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Limits;
with Audiolib.Readers;
with Audiolib.Testing.Support;
with Audiolib_Fixtures.AAC;
with Audiolib_Fixtures.External;

package body Audiolib.Testing.Test_USAC is

   use Audiolib.Testing.Support;
   use type Byte;
   use type Byte_Offset;

   package DG renames Audiolib.Diagnostics;
   package Desc renames Audiolib.Descriptions;
   package F renames Audiolib_Fixtures.AAC;
   package X renames Audiolib_Fixtures.External;

   overriding function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M21 xHE-AAC"));

   --  The references are rounded to their word length and made in single precision.
   Tolerance        : constant Long_Float := 2.0E-5;

   --  Where the speech filters matter, those of ISO's decoder lose precision when they are converted, which is heard in
   --  short stretches. Fraunhofer's decoder differs more from ISO's than this one.
   Speech_Tolerance : constant Long_Float := 2.5E-2;
   Speech_Mean      : constant Long_Float := 3.0E-4;

   package Float_Vectors is new Ada.Containers.Vectors (Natural, Long_Float);
   type Channel_Floats is array (1 .. 2) of Float_Vectors.Vector;

   function Count (Item : Float_Vectors.Vector) return Natural is (Natural (Float_Vectors.Length (Item)));

   function Image (V : Long_Float) return String is (Long_Float'Image (V));

   function Directory return String is
      Path : constant String := "tests/fixtures/external/" & X.USAC_Directory;
   begin
      return (if Ada.Directories.Exists (Path) then Path else Path (Path'First + 6 .. Path'Last));
   end Directory;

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

   --  Whether the conformance streams are there; a failed check otherwise.
   function Present return Boolean is
      Bad : constant String := X.Mismatches (Directory, X.USAC_Files);
   begin
      Check (Bad = "", "the xHE-AAC conformance streams are present (run fetch_vectors): " & Bad);
      return Bad = "";
   end Present;

   --  The streams: each has its reference after it.
   function Streams return Natural is (X.USAC_Files'Length / 2);

   function Stream (K : Positive) return String is
      Full : String renames X.USAC_Files (2 * K - 1).Name.all;
   begin
      return Full (Full'First .. Full'Last - 4);
   end Stream;

   procedure Append (B : Audiolib.Buffers.Buffer; To : in out Channel_Floats) is
   begin
      for C in 1 .. B.Channels loop
         for N in 0 .. B.Frames - 1 loop
            To (C).Append (B.Normalised_Sample (C, N));
         end loop;
      end loop;
   end Append;

   --  Read a whole file. Noted is the number of diagnostics on the way.
   procedure Read_File
     (Path : String; Samples : out Channel_Floats; Info : out Desc.Description; Noted : out Natural)
   is
      R : Audiolib.Readers.Reader;
      B : Audiolib.Buffers.Buffer;
      S : Status_Code;
   begin
      R.Open_File (Path, S);
      Check_Status (S, Ok, Path & " opens");
      Info := R.Description;
      Noted := R.Diagnostics.Count;
      while S = Ok loop
         R.Read (B, 3_000, S);
         Noted := Noted + R.Diagnostics.Count;
         exit when S /= Ok;
         Append (B, Samples);
      end loop;
      Check_Status (S, End_Of_Stream, Path & " decodes to its end");
   end Read_File;

   --  Configure Dec for packets; Status is that of the failing step.
   procedure Setup (Dec : in out Audiolib.Decoders.Decoder; Config_Data : Byte_Array; Status : out Status_Code;
                    Diags : out DG.Diagnostic_List; Bounds : Audiolib.Limits.Limits := Audiolib.Limits.Default)
   is
      Config : Audiolib.Decoders.Configuration;
   begin
      Audiolib.Decoders.From_Container ("mp4a", Config_Data, 0, 0, 16, Config, Diags, Status);
      if Status = Ok then
         Dec.Configure (Config, Status, Bounds);
         Diags := Dec.Diagnostics;
      end if;
   end Setup;

   function Packets (Name : String) return F.Packet_Vectors.Vector is
     (F.Packets_Of_MP4 (Load (Directory & "/" & Name & ".mp4")));

   ---------------------------------------------------------------------------------------------------------------
   --  M21-01

   --  A configuration at 48 kHz with one element: a channel without band replication when Kind is 0.
   function Made (Rate : Natural := 3; Length_Code : Natural := 1; Layout : Natural := 1; Elements : Natural := 1;
                  Kind : Natural := 0; Tail : String := "00") return Byte_Array is
     (F.From_Bits
        ("11111" & F.Bits (42 - 32, 6) & "0011" & F.Bits (Layout, 4)
         & F.Bits (Rate, 5) & F.Bits (Length_Code, 3) & F.Bits (Layout, 5)
         & F.Bits (Elements - 1, 4) & F.Bits (Kind, 2) & Tail & "0" & "0000000"));

   procedure Configurations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      S     : Status_Code;
      Diags : DG.Diagnostic_List;

      procedure Refuse (Data : Byte_Array; Want : Status_Code; Code : DG.Diagnostic_Code; What : String;
                        Bounds : Audiolib.Limits.Limits := Audiolib.Limits.Default) is
         Dec : Audiolib.Decoders.Decoder;
      begin
         Setup (Dec, Data, S, Diags, Bounds);
         Check_Status (S, Want, What);
         Check_Diagnostic (Diags, Code, What);
      end Refuse;
   begin
      declare
         Dec : Audiolib.Decoders.Decoder;
      begin
         Setup (Dec, Made, S, Diags);
         Check_Status (S, Ok, "one channel");
         Check (S = Ok and then Dec.Description.Sample_Rate = 48_000 and then Dec.Description.Channels = 1
                and then Diags.Count = 0, "one channel at 48 kHz");
      end;
      Refuse (Made (Rate => 29), Malformed, DG.Aac_Bad_Configuration, "a reserved rate");
      Refuse (Made (Length_Code => 6), Malformed, DG.Aac_Bad_Configuration, "a reserved frame length");
      Refuse (Made (Tail => "10"), Unsupported_Feature, DG.Aac_Unsupported, "time warping");
      Refuse (Made (Kind => 1), Malformed, DG.Aac_Bad_Configuration, "a pair for one channel");
      declare
         Whole : constant Byte_Array := Made;
      begin
         for Last in Whole'First .. Whole'First + 3 loop
            Refuse (Whole (Whole'First .. Last), Malformed, DG.Aac_Bad_Configuration, "a cut configuration");
         end loop;
      end;
      declare
         Low : Audiolib.Limits.Limits := Audiolib.Limits.Default;
      begin
         Low.Max_Sample_Rate := 44_100;
         Refuse (Made, Over_Limit, DG.Generic_Limit, "the rate counts", Low);
         Low := Audiolib.Limits.Default;
         Low.Max_Block_Frames := 512;
         Refuse (Made, Over_Limit, DG.Generic_Limit, "the block counts", Low);
      end;
      if not Present then
         return;
      end if;
      for K in 1 .. Streams loop
         declare
            Dec : Audiolib.Decoders.Decoder;
            R   : Audiolib.Readers.Reader;
         begin
            R.Open_File (Directory & "/" & Stream (K) & ".wav", S);
            Check_Status (S, Ok, Stream (K) & " reference");
            Setup (Dec, Packets (Stream (K)) (0), S, Diags);
            Check_Status (S, Ok, Stream (K) & " is configured");
            Check (S = Ok and then Dec.Description.Sample_Rate = R.Description.Sample_Rate
                   and then Dec.Description.Channels = R.Description.Channels and then Diags.Count = 0,
                   Stream (K) & " has the rate and channels of its reference");
         end;
      end loop;
   end Configurations;

   ---------------------------------------------------------------------------------------------------------------
   --  M21-02

   procedure Conformance (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      if not Present then
         return;
      end if;
      for K in 1 .. Streams loop
         declare
            Name   : constant String := Stream (K);
            Speech : constant Boolean := Name (Name'First .. Name'First + 2) in "Lpd" | "Cct";
            Got    : Channel_Floats;
            Want   : Channel_Floats;
            Info   : Desc.Description;
            Other  : Desc.Description;
            Noted  : Natural;
            Worst  : Long_Float := 0.0;
            Total  : Long_Float := 0.0;
         begin
            Read_File (Directory & "/" & Name & ".mp4", Got, Info, Noted);
            Check (Info.Codec = AAC and then Info.Container = MP4_File and then Noted = 0, Name & " is clean");
            Read_File (Directory & "/" & Name & ".wav", Want, Other, Noted);
            Check (Info.Channels = Other.Channels and then Count (Got (1)) = Count (Want (1)),
                   Name & " has" & Count (Got (1))'Image & " frames, its reference" & Count (Want (1))'Image);
            for C in 1 .. Info.Channels loop
               for N in 0 .. Natural'Min (Count (Got (C)), Count (Want (C))) - 1 loop
                  Worst := Long_Float'Max (Worst, abs (Got (C) (N) - Want (C) (N)));
                  Total := Total + (Got (C) (N) - Want (C) (N)) ** 2;
               end loop;
            end loop;
            Check (Worst <= (if Speech then Speech_Tolerance else Tolerance),
                   Name & " differs from its reference by" & Image (Worst));
            Check (Total <= Speech_Mean ** 2 * Long_Float (Info.Channels * Count (Got (1))),
                   Name & " differs from its reference in the mean");
         end;
      end loop;
   end Conformance;

   ---------------------------------------------------------------------------------------------------------------
   --  M21-03

   --  A stream to seek in, and whether added noise makes a difference: its place in the random numbers is not that of
   --  the linear decode.
   type Seek_Case is record
      Name  : X.Name_Access;
      Noise : Boolean;
   end record;

   Seek_List : constant array (Positive range <>) of Seek_Case :=
     [(new String'("Fd_2_c1_TnsSfbCp_0x0c"), False),
      (new String'("Lpd_2_c1_Ace_0x1a"), False),
      (new String'("eSbr_1_c2_Xp_0x03"), False),
      (new String'("eSbr_1_c3_Tes_0x15"), False),
      (new String'("Cct_2_c1_FltsCnf_0x1a"), True),
      (new String'("eSbr_1_c4_Htq_0x03"), True),
      (new String'("Mps_2_c3_fr1_Sc1_Pc_0x11"), True),
      (new String'("Mps_2_c4_fr1_Sc1_Tsd_0x11"), True)];

   procedure Seeks (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Seed : Natural := 91;
   begin
      if not Present then
         return;
      end if;
      for Item of Seek_List loop
         declare
            Name  : String renames Item.Name.all;
            Full  : Channel_Floats;
            Info  : Desc.Description;
            Noted : Natural;
            R     : Audiolib.Readers.Reader;
            B     : Audiolib.Buffers.Buffer;
            S     : Status_Code;
            Total : Natural;
            Worst : Long_Float := 0.0;
            Loud  : Long_Float := 0.0;
         begin
            Read_File (Directory & "/" & Name & ".mp4", Full, Info, Noted);
            Total := Count (Full (1));
            R.Open_File (Directory & "/" & Name & ".mp4", S);
            Check (Info.Total_Frames = Frame_Count (Total), Name & " has the length it states");
            for Trial in 1 .. 6 loop
               Seed := (Seed * 1_103 + 12_345) mod 1_000_003;
               declare
                  Target : constant Natural := (if Trial = 1 then Total - 1 else Seed mod Total);
               begin
                  R.Seek (Frame_Count (Target), S);
                  Check_Status (S, Ok, Name & " seek to" & Target'Image);
                  R.Read (B, 1_500, S);
                  Check (S = Ok and then B.Frames > 0 and then R.Diagnostics.Count = 0, Name & " reads there");
                  for C in 1 .. Info.Channels loop
                     for N in 0 .. B.Frames - 1 loop
                        Worst := Long_Float'Max (Worst, abs (B.Float_Sample (C, N) - Full (C) (Target + N)));
                        Loud := Long_Float'Max (Loud, abs Full (C) (Target + N));
                     end loop;
                  end loop;
               end;
            end loop;
            Check (Worst <= (if Item.Noise then 2.0 ** (-12) + 0.25 * Loud else 2.0 ** (-20)),
                   Name & " after seeks differs from the linear decode by" & Image (Worst) & " of" & Image (Loud));
         end;
      end loop;
   end Seeks;

   ---------------------------------------------------------------------------------------------------------------
   --  M21-04

   procedure Mutations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Seed : Natural := 7;

      function Next (Limit : Positive) return Natural is
      begin
         Seed := (Seed * 1_103 + 12_345) mod 1_000_003;
         return Seed mod Limit;
      end Next;

      function Changed (Data : Byte_Array) return Byte_Array is
      begin
         return Result : Byte_Array := Data do
            for Change in 1 .. 1 + Next (4) loop
               declare
                  Spot : constant Byte_Offset := Result'First + Byte_Offset (Next (Result'Length));
               begin
                  Result (Spot) := Result (Spot) xor Byte (1 + Next (255));
               end;
            end loop;
         end return;
      end Changed;

      Decoded, Refused, Configured : Natural := 0;
   begin
      if not Present then
         return;
      end if;
      for Item in 1 .. Streams loop
         declare
            Name  : constant String := Stream (Item);
            List  : constant F.Packet_Vectors.Vector := Packets (Name);
            Dec   : Audiolib.Decoders.Decoder;
            B     : Audiolib.Buffers.Buffer;
            S     : Status_Code;
            Diags : DG.Diagnostic_List;
            Loud  : Long_Float := 0.0;

            procedure Decode (Data : Byte_Array) is
            begin
               Dec.Decode (Data, B, S);
               if S = Ok then
                  Decoded := Decoded + 1;
                  for C in 1 .. B.Channels loop
                     for N in 0 .. B.Frames - 1 loop
                        Loud := Long_Float'Max (Loud, abs B.Float_Sample (C, N));
                     end loop;
                  end loop;
               else
                  Refused := Refused + 1;
                  Check (S in Malformed | Truncated | Unsupported_Feature, Name & " is refused with " & S'Image);
               end if;
            end Decode;
         begin
            Setup (Dec, List (0), S, Diags);
            Check_Status (S, Ok, Name & " is configured");
            --  Runs of whole packets with damaged ones between, so that damage meets a history.
            for K in 1 .. 60 loop
               declare
                  Data : constant Byte_Array := List (1 + (K - 1) mod List.Last_Index);
               begin
                  if K mod 3 = 0 and then Data'Length > 0 then
                     declare
                        Bad : constant Byte_Array := Changed (Data);
                     begin
                        Decode (if K mod 9 = 0 then Bad (Bad'First .. Bad'Last - Bad'Length / 3) else Bad);
                     end;
                  else
                     Decode (Data);
                  end if;
               end;
            end loop;
            --  Damaged configurations with sound packets.
            for K in 1 .. 12 loop
               Setup (Dec, Changed (List (0)), S, Diags);
               if S = Ok then
                  Configured := Configured + 1;
                  for P in 1 .. Natural'Min (4, List.Last_Index) loop
                     Decode (List (P));
                  end loop;
               end if;
            end loop;
            Check (Loud < 1.0E15, Name & " stays finite:" & Image (Loud));
         end;
      end loop;
      Check (Decoded > 300 and then Refused > 50 and then Configured > 20,
             "every outcome occurs:" & Decoded'Image & Refused'Image & Configured'Image);
   end Mutations;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Configurations'Access, "M21-01 xHE-AAC configurations give their rate and channels");
      Register_Routine (T, Conformance'Access, "M21-02 ISO/IEC 23003-3 streams equal their references");
      Register_Routine (T, Seeks'Access, "M21-03 xHE-AAC seeks give the samples of the linear decode");
      Register_Routine (T, Mutations'Access, "M21-04 mutated xHE-AAC packets and configurations never raise");
   end Register_Tests;

end Audiolib.Testing.Test_USAC;
