with Ada.Containers.Indefinite_Vectors;
with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Streams.Stream_IO;
with GNAT.SHA256;
with Interfaces;
with Audiolib.Buffers;
with Audiolib.Capabilities;
with Audiolib.Decoders;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Formats;
with Audiolib.Limits;
with Audiolib.Readers;
with Audiolib.Testing.Support;
with Audiolib_Fixtures.AMR_Oracle;

package body Audiolib.Testing.Test_AMR is

   use Audiolib.Testing.Support;
   use Interfaces;
   use type Audiolib.Capabilities.Support_Level;
   use type Audiolib.Descriptions.Speaker_Position;
   use type Audiolib.Descriptions.Sample_Kind;
   use type Byte;
   use type Byte_Array;
   use type Byte_Offset;

   package DG renames Audiolib.Diagnostics;
   package Oracle renames Audiolib_Fixtures.AMR_Oracle;
   package Sample_Vectors is new Ada.Containers.Vectors (Natural, Integer_32);
   package Frame_Vectors is new Ada.Containers.Indefinite_Vectors (Positive, Byte_Array);
   type Channel_Samples is array (1 .. 6) of Sample_Vectors.Vector;

   use type Sample_Vectors.Vector;

   No_Bytes : constant Byte_Array := [1 .. 0 => 0];

   --  How far a sample may be off after a seek, of 32768: the lowest bit of narrowband samples is 8. Comfort noise is
   --  random, and the speech behind it starts from it.
   Seek_Tolerance  : constant := 8;
   Noise_Tolerance : constant := 1_000;

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M18 AMR"));

   function Count (Item : Sample_Vectors.Vector) return Natural is (Natural (Item.Length));

   function Load (File_Name : String) return Byte_Array is
      use Ada.Streams.Stream_IO;
      Path : constant String := Oracle.Directory & "/" & File_Name;
      File : File_Type;
   begin
      Open (File, In_File, (if Ada.Directories.Exists (Path) then Path else Path (Path'First + 6 .. Path'Last)));
      declare
         Result : Byte_Array (1 .. Byte_Offset (Size (File)));
         Last   : Byte_Offset;
      begin
         Read (File, Result, Last);
         Close (File);
         return Result (1 .. Last);
      end;
   end Load;

   function Text (Value : String) return Byte_Array is
      Result : Byte_Array (1 .. Value'Length);
   begin
      for K in Value'Range loop
         Result (Byte_Offset (K - Value'First + 1)) := Character'Pos (Value (K));
      end loop;
      return Result;
   end Text;

   function N4 (Value : Natural) return Byte_Array is
     ([Byte (Value / 2 ** 24), Byte (Value / 2 ** 16 mod 256), Byte (Value / 256 mod 256), Byte (Value mod 256)]);

   --  Sample Index of 16-bit little-endian samples.
   function S16 (Data : Byte_Array; Index : Natural) return Integer_32 is
     (declare
        P : constant Byte_Offset := Data'First + 2 * Byte_Offset (Index);
        V : constant Integer_32 := Integer_32 (Data (P)) + 256 * Integer_32 (Data (P + 1));
      begin
        (if V >= 32_768 then V - 65_536 else V));

   function Mark (Wide : Boolean) return Byte_Array is
     (Text ((if Wide then "#!AMR-WB" else "#!AMR") & Character'Val (10)));

   --  The start of a file of several channels.
   function Channel_Mark (Wide : Boolean; Channels : Natural) return Byte_Array is
     (Text ((if Wide then "#!AMR-WB_MC1.0" else "#!AMR_MC1.0") & Character'Val (10)) & N4 (Channels));

   --  The bytes of a frame of each kind with its header byte (3GPP TS 26.101 and TS 26.201).
   function Stored (Wide : Boolean; Kind : Natural) return Byte_Offset is
     (if Wide then
        (case Kind is when 0 => 18, when 1 => 24, when 2 => 33, when 3 => 37, when 4 => 41, when 5 => 47,
                      when 6 => 51, when 7 => 59, when 8 => 61, when 9 => 6, when others => 1)
      else
        (case Kind is when 0 => 13, when 1 => 14, when 2 => 16, when 3 => 18, when 4 => 20, when 5 => 21,
                      when 6 => 27, when 7 => 32, when 8 => 6, when others => 1));

   --  The frames of a file of one channel.
   function Frames_Of (Data : Byte_Array; Wide : Boolean) return Frame_Vectors.Vector is
      Place : Byte_Offset := Data'First + Mark (Wide)'Length;
      Size  : Byte_Offset;
   begin
      return Result : Frame_Vectors.Vector do
         while Place <= Data'Last loop
            Size := Stored (Wide, Natural (Data (Place) / 8 mod 16));
            Result.Append (Data (Place .. Place + Size - 1));
            Place := Place + Size;
         end loop;
      end return;
   end Frames_Of;

   function Join (Items : Frame_Vectors.Vector) return Byte_Array is
      Size  : Byte_Offset := 0;
      Place : Byte_Offset := 1;
   begin
      for Item of Items loop
         Size := Size + Item'Length;
      end loop;
      return Result : Byte_Array (1 .. Size) do
         for Item of Items loop
            Result (Place .. Place + Item'Length - 1) := Item;
            Place := Place + Item'Length;
         end loop;
      end return;
   end Join;

   procedure Append (B : Audiolib.Buffers.Buffer; To : in out Channel_Samples) is
   begin
      for C in 1 .. B.Channels loop
         for N in 0 .. B.Frames - 1 loop
            To (C).Append (B.Integer_Sample (C, N));
         end loop;
      end loop;
   end Append;

   --  Whether reading goes on after a status: damage is passed over.
   function Goes_On (Status : Status_Code) return Boolean is (Status in Ok | Damage_Status);

   --  Read Data to its end.
   procedure Decode (Data : Byte_Array; Samples : out Channel_Samples; Status : out Status_Code;
                     Diags : out DG.Diagnostic_List) is
      R : Audiolib.Readers.Reader;
      B : Audiolib.Buffers.Buffer;
   begin
      Samples := [others => Sample_Vectors.Empty_Vector];
      R.Open_Memory (Data, Status);
      Diags := R.Diagnostics;
      if Status /= Ok then
         return;
      end if;
      while Goes_On (Status) loop
         R.Read (B, 1_000, Status);
         for K in 1 .. R.Diagnostics.Count loop
            DG.Add (Diags, R.Diagnostics.Items (K).Code, R.Diagnostics.Items (K).Severity,
                    DG.Detail_Text (R.Diagnostics.Items (K)));
         end loop;
         if Goes_On (Status) then
            Append (B, Samples);
         end if;
      end loop;
   end Decode;

   --  The oracle samples of a case.
   function Reference (Label : String) return Sample_Vectors.Vector is
      PCM : constant Byte_Array := Load (Label & ".s16");
   begin
      return Result : Sample_Vectors.Vector do
         for N in 0 .. PCM'Length / 2 - 1 loop
            Result.Append (S16 (PCM, N));
         end loop;
      end return;
   end Reference;

   --  The samples a file of a case gives.
   function From_File (Label : String; Wide : Boolean) return Sample_Vectors.Vector is
      Got   : Channel_Samples;
      S     : Status_Code;
      Diags : DG.Diagnostic_List;
   begin
      Decode (Load (Label & (if Wide then ".awb" else ".amr")), Got, S, Diags);
      return Got (1);
   end From_File;

   ---------------------------------------------------------------------------------------------------------------
   --  M18-01

   procedure Oracle_Cases (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for Item of Oracle.Cases when Patented or else not Item.Wide loop
         declare
            Label  : String renames Item.Name.all;
            Stream : constant Byte_Array := Load (Oracle.Stream_Name (Item));
            Want   : constant Sample_Vectors.Vector := Reference (Label);
            R      : Audiolib.Readers.Reader;
            Got    : Channel_Samples;
            S      : Status_Code;
            Diags  : DG.Diagnostic_List;
         begin
            Check (GNAT.SHA256.Digest (Stream) = Item.Stream_Digest.all, Label & " stream digest");
            Check (GNAT.SHA256.Digest (Load (Label & ".s16")) = Item.PCM_Digest.all, Label & " oracle digest");
            Check (Audiolib.Formats.Detect (Stream (1 .. 8)) = AMR_File, Label & " is detected");
            R.Open_Memory (Stream, S);
            Check_Status (S, Ok, Label & " opens");
            Check (R.Description.Container = AMR_File
                   and then R.Description.Codec = (if Item.Wide then AMR_WB else AMR_NB)
                   and then R.Description.Sample_Rate = Oracle.Rate (Item) and then R.Description.Channels = 1
                   and then R.Description.Kind = Audiolib.Descriptions.Integer_Samples
                   and then R.Description.Bits_Per_Sample = 16
                   and then R.Description.Seekable and then R.Description.Total_Known
                   and then R.Description.Total_Frames = Frame_Count (Count (Want)), Label & " description");
            Decode (Stream, Got, S, Diags);
            Check_Status (S, End_Of_Stream, Label & " decodes to its end");
            Check (Diags.Count = 0, Label & " has no diagnostics");
            Check (Count (Got (1)) = Count (Want), Label & " has its length");
            --  OpenCORE rounds narrowband comfort noise in another way than the 3GPP decoder, which this one follows.
            Check (Got (1) = Want
                   or else (Item.Silence and then not Item.Wide
                            and then (for all N in 0 .. Count (Want) - 1 => abs (Got (1) (N) - Want (N)) <= 8)),
                   Label & " equals OpenCORE to the last bit");
            Check ((for some V of Want => abs V > 5_000), Label & " is loud enough to tell");
            if Item.Silence then
               Check ((for some Frame of Frames_Of (Stream, Item.Wide) =>
                         Natural (Frame (Frame'First) / 8 mod 16) = (if Item.Wide then 9 else 8)),
                      Label & " holds comfort noise");
            end if;
         end;
      end loop;
      for Codec in AMR_NB .. AMR_WB loop
         for Kind in Container_Kind loop
            Check (Audiolib.Capabilities.Binding_Support (Kind, Codec) =
                     (if Kind in AMR_File | MP4_File | Unknown_Container and then (Patented or else Codec = AMR_NB) then
                        Audiolib.Capabilities.Verified
                      else Audiolib.Capabilities.Unsupported), "the capability table");
         end loop;
      end loop;
   end Oracle_Cases;

   ---------------------------------------------------------------------------------------------------------------
   --  M18-02

   --  A stream sixteen times as long, so that seeks start far from its beginning.
   function Long_Stream (Data : Byte_Array; Wide : Boolean) return Byte_Array is
     (declare
        Body_Bytes : constant Byte_Array := Data (Data'First + Mark (Wide)'Length .. Data'Last);
        Four       : constant Byte_Array := Body_Bytes & Body_Bytes & Body_Bytes & Body_Bytes;
      begin
        Mark (Wide) & Four & Four & Four & Four);

   procedure Seeks (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      B : Audiolib.Buffers.Buffer;
   begin
      for Item of Oracle.Cases when Patented or else not Item.Wide loop
         declare
            Stream : constant Byte_Array := Long_Stream (Load (Oracle.Stream_Name (Item)), Item.Wide);
            Full   : Channel_Samples;
            R      : Audiolib.Readers.Reader;
            S      : Status_Code;
            Diags  : DG.Diagnostic_List;
            Worst  : Integer_32 := 0;
         begin
            Decode (Stream, Full, S, Diags);
            R.Open_Memory (Stream, S);
            for K in reverse 0 .. 12 loop
               declare
                  Place : constant Natural := (Count (Full (1)) - 1) * K / 12;
                  Got   : Channel_Samples;
               begin
                  R.Seek (Frame_Count (Place), S);
                  Check_Status (S, Ok, Item.Name.all & " seeks");
                  while S = Ok and then Count (Got (1)) < 5_000 loop
                     R.Read (B, 777, S);
                     if S = Ok then
                        Append (B, Got);
                     end if;
                  end loop;
                  Check (Count (Got (1)) >= Natural'Min (5_000, Count (Full (1)) - Place),
                         Item.Name.all & " length after a seek");
                  for N in 0 .. Count (Got (1)) - 1 loop
                     Worst := Integer_32'Max (Worst, abs (Got (1) (N) - Full (1) (N + Place)));
                  end loop;
               end;
            end loop;
            Check (Worst <= (if Item.Silence then Noise_Tolerance else Seek_Tolerance),
                   Item.Name.all & " after a seek differs by" & Worst'Image);
            R.Seek (Frame_Count (Count (Full (1))) + 1, S);
            Check_Status (S, Invalid_Argument, "beyond the end");
         end;
      end loop;
   end Seeks;

   ---------------------------------------------------------------------------------------------------------------
   --  M18-03

   --  A WAVEFORMATEX of AMR.
   function Wave_Format (Wide : Boolean; Channels : Byte) return Byte_Array is
     ([(if Wide then 16#58# else 16#57#), 0, Channels, 0, 16#40#, 16#1F#, 0, 0, 0, 0, 0, 0, 1, 0, 16, 0, 0, 0]);

   --  All bytes but the first.
   function Tail_Of (Data : Byte_Array) return Byte_Array is (Data (Data'First + 1 .. Data'Last));

   procedure Packet_Decoding (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      Config : Audiolib.Decoders.Configuration;
      S      : Status_Code;
      Diags  : DG.Diagnostic_List;

      --  Packets of Per_Packet frames.
      procedure Compare (Label, Id : String; Wide : Boolean; Case_Name : String; Setup : Byte_Array;
                         Channels, Per_Packet : Positive) is
         Items : constant Frame_Vectors.Vector :=
           Frames_Of (Load (Case_Name & (if Wide then ".awb" else ".amr")), Wide);
         D     : Audiolib.Decoders.Decoder;
         B     : Audiolib.Buffers.Buffer;
         Got   : Channel_Samples;
         Group : Frame_Vectors.Vector;
      begin
         Audiolib.Decoders.From_Container (Id, Setup, 44_100, Channels, 16, Config, Diags, S);
         Check_Status (S, Ok, Label & " is configured");
         D.Configure (Config, S);
         Check_Status (S, Ok, Label & " starts");
         Check (D.Description.Codec = (if Wide then AMR_WB else AMR_NB) and then D.Description.Channels = 1
                and then D.Description.Sample_Rate = (if Wide then 16_000 else 8_000)
                and then Audiolib.Decoders.Latency (Config) = 0, Label & " description");
         for Item of Items loop
            Group.Append (Item);
            if Natural (Group.Length) = Per_Packet then
               D.Decode (Join (Group), B, S);
               Check_Status (S, Ok, Label & " packet");
               Append (B, Got);
               Group.Clear;
            end if;
         end loop;
         if not Group.Is_Empty then
            D.Decode (Join (Group), B, S);
            Check_Status (S, Ok, Label & " last packet");
            Append (B, Got);
         end if;
         Check (Got (1) = From_File (Case_Name, Wide), Label & " gives the samples of the file");
         --  From the start again.
         D.Reset;
         D.Decode (Items (1), B, S);
         Check ((for all N in 0 .. B.Frames - 1 => B.Integer_Sample (1, N) = Got (1) (N)), Label & " starts again");
      end Compare;
   begin
      --  A 3GP sample entry says two channels whatever the track holds.
      Compare ("samr", "samr", False, "amr_nb_7", No_Bytes, 2, 1);
      Compare ("samr with ten frames in a packet", "samr", False, "amr_nb_dtx", Byte_Array'[1, 2, 3], 2, 10);
      if Patented then
         Compare ("sawb", "sawb", True, "amr_wb_8", No_Bytes, 2, 1);
      end if;
      if Patented then
         Compare ("sawb with three frames in a packet", "sawb", True, "amr_wb_dtx", No_Bytes, 1, 3);
      end if;
      Compare ("a wave format of AMR", "A_MS/ACM", False, "amr_nb_4", Wave_Format (False, 1), 1, 1);
      Compare ("a wave format of AMR, FFmpeg's tag", "A_MS/ACM", False, "amr_nb_4",
               Byte_Array'[16#38#] & Tail_Of (Wave_Format (False, 1)), 1, 1);
      if Patented then
         Compare ("a wave format of AMR-WB", "WAVEFORMATEX", True, "amr_wb_2", Wave_Format (True, 1), 1, 2);
      end if;
      Audiolib.Decoders.From_Container ("A_MS/ACM", Wave_Format (False, 7), 0, 0, 0, Config, Diags, S);
      Check_Status (S, Malformed, "seven channels");
      Check_Diagnostic (Diags, DG.Amr_Bad_Header, "seven channels");
      Audiolib.Decoders.From_Container ("A_MS/ACM", Wave_Format (False, 0), 0, 0, 0, Config, Diags, S);
      Check_Status (S, Malformed, "no channels");
      --  Damaged packets give nothing.
      declare
         D : Audiolib.Decoders.Decoder;
         B : Audiolib.Buffers.Buffer;

         procedure Refuse (Data : Byte_Array; What : String) is
         begin
            D.Decode (Data, B, S);
            Check_Status (S, Malformed, What);
            Check (B.Frames = 0, What & " gives no samples");
            Check_Diagnostic (D.Diagnostics, DG.Amr_Bad_Packet, What);
         end Refuse;
      begin
         Audiolib.Decoders.From_Container ("samr", No_Bytes, 0, 0, 0, Config, Diags, S);
         D.Configure (Config, S);
         Refuse (No_Bytes, "an empty packet");
         Refuse (Byte_Array'[16#4C#, 0, 0, 0, 0, 0], "a frame of a reserved kind");
         Refuse (Byte_Array'[16#3C#, 0, 0, 0, 0, 0], "a frame that is cut");
         Refuse ([1 .. 257 => 16#7C#], "a packet of more than five seconds");
         D.Decode ([1 .. 256 => 16#7C#], B, S);
         Check (S = Ok and then B.Frames = 256 * 160, "a packet of five seconds");
      end;
   end Packet_Decoding;

   ---------------------------------------------------------------------------------------------------------------
   --  M18-04

   procedure Files (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Got   : Channel_Samples;
      S     : Status_Code;
      Diags : DG.Diagnostic_List;

      --  Several streams of one length as the channels of a file.
      procedure Channels_Together (Wide : Boolean; Channels : Positive) is
         function Case_Name (C : Positive) return String is
           ((if Wide then "amr_wb_" else "amr_nb_") & Character'Val (Character'Pos ('0') + C));
         type Lists is array (1 .. Channels) of Frame_Vectors.Vector;
         Parts : Lists;
         All_Frames : Frame_Vectors.Vector;
         R     : Audiolib.Readers.Reader;
         B     : Audiolib.Buffers.Buffer;
      begin
         for C in Parts'Range loop
            Parts (C) := Frames_Of (Load (Case_Name (C) & (if Wide then ".awb" else ".amr")), Wide);
         end loop;
         for K in 1 .. Parts (1).Last_Index loop
            for C in Parts'Range loop
               All_Frames.Append (Parts (C) (K));
            end loop;
         end loop;
         Decode (Channel_Mark (Wide, Channels) & Join (All_Frames), Got, S, Diags);
         Check (S = End_Of_Stream and then Diags.Count = 0, Channels'Image & " channels decode");
         for C in Parts'Range loop
            Check (Got (C) = Reference (Case_Name (C)), "channel" & C'Image & " of" & Channels'Image);
         end loop;
         R.Open_Memory (Channel_Mark (Wide, Channels) & Join (All_Frames), S);
         Check (R.Description.Channels = Channels and then R.Description.Container = AMR_File, "their number");
         Check (R.Description.Positions (1) =
                  (if Channels = 1 then Audiolib.Descriptions.Mono else Audiolib.Descriptions.Front_Left)
                and then (for all C in 1 .. Channels =>
                            R.Description.Positions (C) not in Audiolib.Descriptions.Unassigned),
                "their speakers");
         R.Seek (1_000, S);
         R.Read (B, 50, S);
         Check (S = Ok and then (for all C in Parts'Range => B.Integer_Sample (C, 0) = Got (C) (1_000)),
                "a seek in a file of" & Channels'Image & " channels");
      end Channels_Together;

      procedure Refuse (Data : Byte_Array; Result : Status_Code; Code : DG.Diagnostic_Code; What : String;
                        Bounds : Audiolib.Limits.Limits := Audiolib.Limits.Default) is
         R : Audiolib.Readers.Reader;
      begin
         R.Open_Memory (Data, S, Bounds);
         Check_Status (S, Result, What);
         Check_Diagnostic (R.Diagnostics, Code, What);
      end Refuse;

      Stream : constant Byte_Array := Load ("amr_nb_7.amr");
      Frames : constant Frame_Vectors.Vector := Frames_Of (Stream, False);
      Want   : constant Sample_Vectors.Vector := Reference ("amr_nb_7");
   begin
      for Channels in 1 .. 6 loop
         Channels_Together (False, Channels);
         if Patented then
            Channels_Together (True, Channels);
         end if;
      end loop;
      Refuse (Text ("#!AMR-XX" & Character'Val (10)) & Join (Frames), Malformed, DG.Amr_Bad_Header, "another mark");
      Refuse (Mark (False), Truncated, DG.Amr_Bad_Header, "no frames");
      Refuse (Text ("#!AMR"), Malformed, DG.Amr_Bad_Header, "a cut mark");
      Refuse (Channel_Mark (True, 2) (1 .. 17), Truncated, DG.Amr_Bad_Header, "no channel count");
      Refuse (Channel_Mark (False, 0) & Join (Frames), Malformed, DG.Amr_Bad_Header, "no channels");
      Refuse (Channel_Mark (False, 7) & Join (Frames), Malformed, DG.Amr_Bad_Header, "seven channels");
      Refuse (Channel_Mark (False, 2) & Join (Frames), Over_Limit, DG.Generic_Limit, "channels over the limit",
              (Audiolib.Limits.Default with delta Max_Channels => 1));
      Refuse (Load (if Patented then "amr_wb_0.awb" else "amr_nb_7.amr"), Over_Limit, DG.Generic_Limit,
              "a rate over the limit",
              (Audiolib.Limits.Default with delta Max_Sample_Rate => (if Patented then 8_000 else 7_999)));
      --  A last frame that is cut is left out.
      Decode (Stream (Stream'First .. Stream'Last - 3), Got, S, Diags);
      Check_Diagnostic (Diags, DG.Amr_Truncated_Frame, "a cut frame");
      Check (S = End_Of_Stream and then Count (Got (1)) = Count (Want) - 160
             and then (for all N in 0 .. Count (Got (1)) - 1 => Got (1) (N) = Want (N)), "the frames before it");
      --  Padding that is set everywhere means nothing.
      declare
         Padded : Frame_Vectors.Vector := Frames;
      begin
         for K in Padded.First_Index .. Padded.Last_Index loop
            declare
               Data : Byte_Array := Padded (K);
            begin
               Data (Data'First) := Data (Data'First) or 3;
               Padded.Replace_Element (K, Data);
            end;
         end loop;
         Decode (Mark (False) & Join (Padded), Got, S, Diags);
         Check (S = End_Of_Stream and then Diags.Count = 0 and then Got (1) = Want, "padding is passed over");
      end;
      --  Bytes between the frames are skipped; the samples before them are the same, and none is lost.
      declare
         Broken : Frame_Vectors.Vector := Frames;
      begin
         Broken.Insert (21, Byte_Array'[16#FF#, 16#4C#, 16#55#, 16#FF#, 16#CC#]);
         Decode (Mark (False) & Join (Broken), Got, S, Diags);
         Check_Diagnostic (Diags, DG.Amr_Lost_Sync, "bytes between frames");
         Check (S = End_Of_Stream and then Got (1) = Want, "bytes between frames cost nothing");
      end;
      --  A frame marked as damaged is concealed: sound goes on without a gap, and the end is as it was.
      declare
         Marked : Frame_Vectors.Vector := Frames;
         Whole  : constant Byte_Array := Frames (21);
         Data   : Byte_Array := Whole;
         Energy : Long_Float := 0.0;
      begin
         Data := [others => 0];
         Data (Data'First) := Whole (Whole'First) and 16#FB#;
         Marked.Replace_Element (21, Data);
         Decode (Mark (False) & Join (Marked), Got, S, Diags);
         Check (S = End_Of_Stream and then Diags.Count = 0 and then Count (Got (1)) = Count (Want),
                "a frame marked as damaged decodes");
         Check ((for all N in 0 .. 20 * 160 - 1 => Got (1) (N) = Want (N)), "the samples before are the same");
         for N in 20 * 160 .. 21 * 160 - 1 loop
            Energy := Energy + Long_Float (Integer_32'(Got (1) (N))) ** 2;
         end loop;
         Check (Energy / 160.0 > 10_000.0, "its sound is made from what came before");
      end;
   end Files;

   ---------------------------------------------------------------------------------------------------------------
   --  M18-05

   function Box (Kind : String; Data : Byte_Array) return Byte_Array is (N4 (Data'Length + 8) & Text (Kind) & Data);
   function Full (Kind : String; Data : Byte_Array) return Byte_Array is (Box (Kind, N4 (0) & Data));
   function Zeros (Count : Natural) return Byte_Array is [1 .. Byte_Offset (Count) => 0];

   --  A 3GP file of frames, Per_Packet in each packet, all packets in one chunk.
   function Movie_Of (Frames : Frame_Vectors.Vector; Wide : Boolean; Per_Packet : Positive) return Byte_Array is
      Rate    : constant Positive := (if Wide then 16_000 else 8_000);
      Packets : Frame_Vectors.Vector;
      Group   : Frame_Vectors.Vector;
      Sizes   : Frame_Vectors.Vector;
   begin
      for K in Frames.First_Index .. Frames.Last_Index loop
         Group.Append (Frames (K));
         if Natural (Group.Length) = Per_Packet or else K = Frames.Last_Index then
            Packets.Append (Join (Group));
            Sizes.Append (N4 (Packets.Last_Element'Length));
            Group.Clear;
         end if;
      end loop;
      declare
         Count : constant Positive := Positive (Packets.Length);
         --  Two channels and 16 bits, as TS 26.244 prescribes; the rate; the AMRSpecificBox.
         Sound : constant Byte_Array :=
           Box ((if Wide then "sawb" else "samr"),
                Zeros (6) & Byte_Array'[0, 1] & Zeros (8) & Byte_Array'[0, 2, 0, 16] & Zeros (4)
                & N4 (Rate * 65_536)
                & Box ("damr", Text ("test") & Byte_Array'[0, 16#81#, 16#FF#, 0, Byte (Per_Packet)]));

         function Movie (Base : Natural) return Byte_Array is
           (Box ("moov", Full ("mvhd", Zeros (8) & N4 (1_000) & N4 (0) & Zeros (80))
              & Box ("trak", Box ("mdia",
                Full ("mdhd", Zeros (8) & N4 (Rate) & N4 (0) & Zeros (4))
                & Full ("hdlr", Zeros (4) & Text ("soun") & Zeros (13))
                & Box ("minf", Box ("stbl",
                  Full ("stsd", N4 (1) & Sound)
                  & Full ("stts", N4 (2) & N4 (Count - 1) & N4 (Per_Packet * Rate / 50) & N4 (1)
                          & N4 (((Natural (Frames.Length) - 1) mod Per_Packet + 1) * Rate / 50))
                  & Full ("stsc", N4 (1) & N4 (1) & N4 (Count) & N4 (1))
                  & Full ("stsz", N4 (0) & N4 (Count) & Join (Sizes))
                  & Full ("stco", N4 (1) & N4 (Base))))))));
         Head : constant Byte_Array := Box ("ftyp", Text ("3gp4") & N4 (0) & Text ("3gp4"));
      begin
         return Head & Movie (Head'Length + Movie (0)'Length + 8) & Box ("mdat", Join (Packets));
      end;
   end Movie_Of;

   procedure Tracks (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure Compare (Case_Name : String; Wide : Boolean; Per_Packet : Positive) is
         Frames : constant Frame_Vectors.Vector :=
           Frames_Of (Load (Case_Name & (if Wide then ".awb" else ".amr")), Wide);
         Want   : constant Sample_Vectors.Vector := From_File (Case_Name, Wide);
         Label  : constant String := Case_Name & Per_Packet'Image;
         Data   : constant Byte_Array := Movie_Of (Frames, Wide, Per_Packet);
         R      : Audiolib.Readers.Reader;
         B      : Audiolib.Buffers.Buffer;
         Got    : Channel_Samples;
         S      : Status_Code;
         Diags  : DG.Diagnostic_List;
      begin
         R.Open_Memory (Data, S);
         Check_Status (S, Ok, Label & " opens");
         Check (R.Description.Container = MP4_File and then R.Description.Codec = (if Wide then AMR_WB else AMR_NB)
                and then R.Description.Channels = 1 and then R.Description.Bits_Per_Sample = 16
                and then R.Description.Sample_Rate = (if Wide then 16_000 else 8_000)
                and then R.Description.Total_Frames = Frame_Count (Count (Want)), Label & " description");
         Decode (Data, Got, S, Diags);
         Check (S = End_Of_Stream and then Diags.Count = 0 and then Got (1) = Want, Label & " gives the samples");
         for Place in 1 .. 5 loop
            R.Seek (Frame_Count (Place * 1_003), S);
            R.Read (B, 400, S);
            Check (S = Ok and then B.Frames > 0
                   and then (for all N in 0 .. B.Frames - 1 =>
                               B.Integer_Sample (1, N) = Want (Place * 1_003 + N)), Label & " after a seek");
         end loop;
      end Compare;

      S     : Status_Code;
      Diags : DG.Diagnostic_List;
      Got   : Channel_Samples;
   begin
      Compare ("amr_nb_7", False, 1);
      Compare ("amr_nb_5", False, 10);
      Compare ("amr_nb_dtx", False, 4);
      if Patented then
         Compare ("amr_wb_8", True, 1);
      end if;
      if Patented then
         Compare ("amr_wb_dtx", True, 7);
      end if;
      --  A damaged packet is silence; the time after it is kept.
      declare
         Frames : Frame_Vectors.Vector := Frames_Of (Load ("amr_nb_7.amr"), False);
         Want   : constant Sample_Vectors.Vector := Reference ("amr_nb_7");
      begin
         Frames.Replace_Element (11, Byte_Array'[1 .. 32 => 16#4C#]);
         Decode (Movie_Of (Frames, False, 1), Got, S, Diags);
         Check_Diagnostic (Diags, DG.Amr_Bad_Packet, "a damaged packet");
         Check (S = End_Of_Stream and then Count (Got (1)) = Count (Want)
                and then (for all N in 0 .. 1_599 => Got (1) (N) = Want (N))
                and then (for all N in 1_600 .. 1_759 => Got (1) (N) = 0), "a damaged packet is silent");
      end;
   end Tracks;

   ---------------------------------------------------------------------------------------------------------------
   --  M18-06

   procedure Mutations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Random : Unsigned_64 := 16#1F2E_3D4C_5B6A_7988#;

      function Next (Limit : Positive) return Natural is
      begin
         Random := Random xor Shift_Left (Random, 13);
         Random := Random xor Shift_Right (Random, 7);
         Random := Random xor Shift_Left (Random, 17);
         return Natural (Shift_Right (Random, 11) mod Unsigned_64 (Limit));
      end Next;

      procedure Run (Data : Byte_Array; Label : String) is
         R : Audiolib.Readers.Reader;
         B : Audiolib.Buffers.Buffer;
         S : Status_Code;
      begin
         R.Open_Memory (Data, S);
         if S = Ok then
            loop
               R.Read (B, 2_000, S);
               exit when S = End_Of_Stream;
               Check (Goes_On (S), Label & " mutated: " & S'Image);
               exit when not Goes_On (S);
            end loop;
            R.Seek (Frame_Count (Next (6_000)), S);
            R.Read (B, 100, S);
         end if;
      end Run;
   begin
      for Item of Oracle.Cases when Patented or else not Item.Wide loop
         declare
            Source : constant Byte_Array := Load (Oracle.Stream_Name (Item));
         begin
            for Round in 1 .. 12 loop
               declare
                  Data   : Byte_Array := Source;
                  Frames : Frame_Vectors.Vector := Frames_Of (Source, Item.Wide);
               begin
                  --  Anywhere in the file.
                  for Change in 0 .. Next (40) loop
                     Data (Data'First + Byte_Offset (Next (Data'Length))) := Byte (Next (256));
                  end loop;
                  Run (Data, Item.Name.all);
                  --  In the bits of the frames, whose kinds stay, or in the kinds.
                  for K in Frames.First_Index .. Frames.Last_Index loop
                     declare
                        One : Byte_Array := Frames (K);
                     begin
                        for B in One'First + 1 .. One'Last loop
                           if Next (4) = 0 then
                              One (B) := Byte (Next (256));
                           end if;
                        end loop;
                        if Next (5) = 0 then
                           One (One'First) := One (One'First) and 16#FB#;
                        end if;
                        Frames.Replace_Element (K, One);
                     end;
                  end loop;
                  Run (Mark (Item.Wide) & Join (Frames), Item.Name.all);
                  if Round <= 3 then
                     declare
                        Movie : Byte_Array := Movie_Of (Frames, Item.Wide, Round);
                     begin
                        for Change in 1 .. Round - 1 loop
                           Movie (Movie'First + Byte_Offset (Next (Movie'Length))) := Byte (Next (256));
                        end loop;
                        Run (Movie, Item.Name.all);
                     end;
                  end if;
               end;
            end loop;
         end;
      end loop;
   end Mutations;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Oracle_Cases'Access, "M18-01 AMR at every rate equals OpenCORE to the last bit");
      Register_Routine (T, Seeks'Access, "M18-02 AMR after a seek is as without one");
      Register_Routine (T, Packet_Decoding'Access, "M18-03 AMR packets of 3GP tracks and wave formats");
      Register_Routine (T, Files'Access, "M18-04 AMR files: channels, marks, damage and concealment");
      Register_Routine (T, Tracks'Access, "M18-05 AMR tracks of 3GP files");
      Register_Routine (T, Mutations'Access, "M18-06 mutated AMR streams never raise");
   end Register_Tests;

end Audiolib.Testing.Test_AMR;
