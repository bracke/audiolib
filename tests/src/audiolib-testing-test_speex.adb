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
with Audiolib.Limits;
with Audiolib.Readers;
with Audiolib.Testing.Support;
with Audiolib_Fixtures.Ogg;
with Audiolib_Fixtures.Speex_Oracle;

package body Audiolib.Testing.Test_Speex is

   use Audiolib.Testing.Support;
   use Interfaces;
   use type Audiolib.Capabilities.Support_Level;
   use type Audiolib.Descriptions.Sample_Kind;
   use type Byte_Array;
   use type Byte_Offset;

   package DG renames Audiolib.Diagnostics;
   package OG renames Audiolib_Fixtures.Ogg;
   package Oracle renames Audiolib_Fixtures.Speex_Oracle;
   package Float_Vectors is new Ada.Containers.Vectors (Natural, Long_Float);
   type Channel_Floats is array (1 .. 2) of Float_Vectors.Vector;

   --  libspeex works in single precision and rounds its samples to 16 bits.
   Oracle_Tolerance : constant Long_Float := 4.0;

   No_Bytes : constant Byte_Array := [1 .. 0 => 0];

   --  A WAVEFORMATEX with the tag of Speex, and nothing behind it.
   Wave_Format : constant Byte_Array := [16#09#, 16#A1#, 1, 0, 16#80#, 16#3E#, 0, 0, 0, 0, 0, 0, 1, 0, 16, 0, 0, 0];

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M17 Speex"));

   function Count (Item : Float_Vectors.Vector) return Natural is (Natural (Float_Vectors.Length (Item)));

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

   --  Sample Index of 16-bit little-endian samples.
   function S16 (Data : Byte_Array; Index : Natural) return Long_Float is
     (declare
        P : constant Byte_Offset := Data'First + 2 * Byte_Offset (Index);
        V : constant Integer := Integer (Data (P)) + 256 * Integer (Data (P + 1));
      begin
        Long_Float (if V >= 32_768 then V - 65_536 else V));

   --  The samples that the filters of libspeex's decoder delay its signal by, which FFmpeg leaves in.
   function Delay_Of (Rate : Positive) return Positive is
     (case Rate is when 8_000 => 80, when 16_000 => 223, when others => 509);

   procedure Append (B : Audiolib.Buffers.Buffer; To : in out Channel_Floats) is
   begin
      for C in 1 .. B.Channels loop
         for N in 0 .. B.Frames - 1 loop
            To (C).Append (B.Float_Sample (C, N));
         end loop;
      end loop;
   end Append;

   --  Whether reading goes on after a status: damage is passed over.
   function Goes_On (Status : Status_Code) return Boolean is
     (Status in Ok | Malformed | Truncated | Integrity_Error);

   --  Read Data to its end.
   procedure Decode (Data : Byte_Array; Samples : out Channel_Floats; Status : out Status_Code;
                     Diags : out DG.Diagnostic_List) is
      R : Audiolib.Readers.Reader;
      B : Audiolib.Buffers.Buffer;
   begin
      Samples := [others => Float_Vectors.Empty_Vector];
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

   function Packets (Data : Byte_Array) return OG.Page_Vectors.Vector is
     (OG.Packets_Of (Data, OG.First_Serial (Data)));

   --  An Ogg file of packets whose frames have Size samples; the headers come first.
   function File_Of (Items : OG.Page_Vectors.Vector; Size : Positive; Headers : Positive := 2) return Byte_Array is
      W : OG.Writer;
   begin
      W.Start (16#5EE#);
      for K in Items.First_Index .. Items.Last_Index loop
         W.Packet (Items (K), (if K < Headers then 0 else Integer_64 ((K - Headers + 1) * Size)),
                   Flush => K < Headers or else K mod 10 = 0);
      end loop;
      W.Finish;
      return OG.Join (W.Pages);
   end File_Of;

   ---------------------------------------------------------------------------------------------------------------
   --  M17-01

   procedure Oracle_Cases (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for Item of Oracle.Cases loop
         declare
            Label  : String renames Item.Name.all;
            Stream : constant Byte_Array := Load (Oracle.Stream_Name (Item));
            PCM    : constant Byte_Array := Load (Label & ".s16");
            Frames : constant Natural := PCM'Length / 2 / Item.Channels;
            Skip   : constant Positive := Delay_Of (Item.Rate);
            R      : Audiolib.Readers.Reader;
            Got    : Channel_Floats;
            S      : Status_Code;
            Diags  : DG.Diagnostic_List;
            Worst  : Long_Float := 0.0;
            Peak   : Long_Float := 0.0;
         begin
            Check (GNAT.SHA256.Digest (Stream) = Item.Stream_Digest.all, Label & " stream digest");
            Check (GNAT.SHA256.Digest (PCM) = Item.PCM_Digest.all, Label & " oracle digest");
            R.Open_Memory (Stream, S);
            Check_Status (S, Ok, Label & " opens");
            Check (R.Description.Container = Ogg and then R.Description.Codec = Speex
                   and then R.Description.Sample_Rate = Item.Rate and then R.Description.Channels = Item.Channels
                   and then R.Description.Kind = Audiolib.Descriptions.Float_Samples
                   and then R.Description.Seekable and then R.Description.Total_Known
                   and then R.Description.Total_Frames in Frame_Count (Item.Frames) .. Frame_Count (Frames),
                   Label & " description");
            Decode (Stream, Got, S, Diags);
            Check_Status (S, End_Of_Stream, Label & " decodes to its end");
            Check (Diags.Count = 0, Label & " has no diagnostics");
            Check (Frame_Count (Count (Got (1))) = R.Description.Total_Frames, Label & " has its length");
            for N in 0 .. Natural'Min (Count (Got (1)), Frames - Skip) - 1 loop
               for C in 1 .. Item.Channels loop
                  Peak := Long_Float'Max (Peak, abs S16 (PCM, (N + Skip) * Item.Channels + C - 1));
                  Worst := Long_Float'Max
                    (Worst, abs (Got (C) (N) * 32_768.0 - S16 (PCM, (N + Skip) * Item.Channels + C - 1)));
               end loop;
            end loop;
            Check (Worst <= Oracle_Tolerance and then Peak > 10_000.0,
                   Label & " differs from libspeex by" & Long_Float'Image (Worst) & " of" & Long_Float'Image (Peak));
         end;
      end loop;
      Check (Audiolib.Capabilities.Binding_Support (Ogg, Speex) = Audiolib.Capabilities.Verified
             and then Audiolib.Capabilities.Binding_Support (Unknown_Container, Speex) = Audiolib.Capabilities.Verified
             and then Audiolib.Capabilities.Binding_Support (WAV, Speex) = Audiolib.Capabilities.Unsupported,
             "the capability table");
   end Oracle_Cases;

   ---------------------------------------------------------------------------------------------------------------
   --  M17-02

   --  From any place on, a stream gives what it gives there when it is read from the start. Comfort noise is random:
   --  streams with silence differ by a little.
   procedure Seeks (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      B : Audiolib.Buffers.Buffer;
   begin
      for Item of Oracle.Cases loop
         declare
            Stream : constant Byte_Array := Load (Oracle.Stream_Name (Item));
            Full   : Channel_Floats;
            R      : Audiolib.Readers.Reader;
            S      : Status_Code;
            Diags  : DG.Diagnostic_List;
            Most   : constant Long_Float := (if Item.Silence then 0.005 else 0.000_01);
         begin
            Decode (Stream, Full, S, Diags);
            R.Open_Memory (Stream, S);
            for K in reverse 0 .. 10 loop
               declare
                  Place : constant Natural := (Count (Full (1)) - 1) * K / 10;
                  Got   : Channel_Floats;
               begin
                  R.Seek (Frame_Count (Place), S);
                  Check_Status (S, Ok, Item.Name.all & " seeks");
                  loop
                     R.Read (B, 777, S);
                     exit when S /= Ok;
                     Append (B, Got);
                  end loop;
                  Check (Count (Got (1)) = Count (Full (1)) - Place, Item.Name.all & " length after a seek");
                  Check (Count (Got (1)) = Count (Full (1)) - Place
                         and then (for all C in 1 .. Item.Channels =>
                                     (for all N in 0 .. Count (Got (C)) - 1 =>
                                        abs (Got (C) (N) - Full (C) (N + Place)) <= Most)),
                         Item.Name.all & " samples after a seek to" & Place'Image);
               end;
            end loop;
         end;
      end loop;
   end Seeks;

   ---------------------------------------------------------------------------------------------------------------
   --  M17-03

   --  Packets give what the file gives, behind the delay of the decoder; with the header, with one inside of other
   --  private data, and with a rate alone.
   procedure Packet_Decoding (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure Compare (Label, Id : String; Data, Setup : Byte_Array; Rate, Channels : Natural) is
         Items  : constant OG.Page_Vectors.Vector := Packets (Data);
         D      : Audiolib.Decoders.Decoder;
         Config : Audiolib.Decoders.Configuration;
         B      : Audiolib.Buffers.Buffer;
         S      : Status_Code;
         Diags  : DG.Diagnostic_List;
         Want   : Channel_Floats;
         Got    : Channel_Floats;
      begin
         Decode (Data, Want, S, Diags);
         Audiolib.Decoders.From_Container (Id, Setup, Rate, Channels, 0, Config, Diags, S);
         Check_Status (S, Ok, Label & " is configured");
         D.Configure (Config, S);
         Check_Status (S, Ok, Label & " starts");
         Check (Audiolib.Decoders.Latency (Config) =
                  (case D.Description.Sample_Rate is when 8_000 => 40, when 16_000 => 80, when others => 160),
                Label & " tells the delay of its filters");
         Check (D.Description.Codec = Speex, Label & " is Speex");
         for K in Items.First_Index + 2 .. Items.Last_Index loop
            D.Decode (Items (K), B, S);
            Check_Status (S, Ok, Label & " packet" & K'Image);
            Check (D.Packet_Frames (Items (K)) in B.Frames | 0 or else K = Items.Last_Index,
                   Label & " tells the length of packet" & K'Image & " of" & Items.Last_Index'Image & ":"
                   & D.Packet_Frames (Items (K))'Image & " for" & B.Frames'Image);
            Append (B, Got);
         end loop;
         declare
            Skip : constant Natural := Delay_Of (D.Description.Sample_Rate);
            Last : constant Integer := Integer'Min (Count (Want (1)), Count (Got (1)) - Skip) - 1;
         begin
            Check (Last > 5_000
                   and then (for all C in 1 .. D.Description.Channels =>
                               (for all N in 0 .. Last => Got (C) (N + Skip) = Want (C) (N))),
                   Label & " gives the samples of the file");
         end;
      end Compare;

      Narrow : constant Byte_Array := Load ("speex_nb_6.spx");
      Wide   : constant Byte_Array := Load ("speex_wb_4.spx");
      Stereo : constant Byte_Array := Load ("speex_wb_7_stereo.spx");
      Ultra  : constant Byte_Array := Load ("speex_uwb_3.spx");
      Config : Audiolib.Decoders.Configuration;
      S      : Status_Code;
      Diags  : DG.Diagnostic_List;
   begin
      Compare ("a stream with its header", "speex", Narrow, Packets (Narrow).First_Element, 0, 0);
      Compare ("stereo with its header", "speex", Stereo, Packets (Stereo).First_Element, 0, 0);
      Compare ("stereo without a header", "speex", Stereo, No_Bytes, 16_000, 2);
      Compare ("narrow band without a header", "speex", Narrow, No_Bytes, 8_000, 1);
      Compare ("wide band without a header", "speex", Wide, No_Bytes, 16_000, 1);
      Compare ("ultra-wide band without a header", "speex", Ultra, No_Bytes, 32_000, 1);
      Compare ("a wave format", "A_MS/ACM", Wide, Wave_Format, 16_000, 1);
      Compare ("a wave format with a header", "A_MS/ACM", Wide, Wave_Format & Packets (Wide).First_Element, 0, 0);
      Audiolib.Decoders.From_Container ("speex", No_Bytes, 0, 1, 0, Config, Diags, S);
      Check_Status (S, Invalid_Argument, "neither a header nor a rate");
      Audiolib.Decoders.From_Container ("speex", No_Bytes, 8_000, 3, 0, Config, Diags, S);
      Check_Status (S, Invalid_Argument, "three channels");
      --  An empty packet before any other.
      declare
         D : Audiolib.Decoders.Decoder;
         B : Audiolib.Buffers.Buffer;
      begin
         Audiolib.Decoders.From_Container ("speex", No_Bytes, 8_000, 1, 0, Config, Diags, S);
         D.Configure (Config, S);
         Check_Status (S, Ok, "a decoder for an empty packet");
         D.Decode (No_Bytes, B, S);
         Check (S in Ok | Malformed | Truncated and then B.Frames = 0, "an empty packet gives nothing: " & S'Image);
         D.Decode (Packets (Narrow) (Packets (Narrow).First_Index + 2), B, S);
         Check (S = Ok and then B.Frames > 0, "the packet after an empty one is decoded");
      end;
   end Packet_Decoding;

   ---------------------------------------------------------------------------------------------------------------
   --  M17-04

   procedure Damage (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Source : constant OG.Page_Vectors.Vector := Packets (Load ("speex_nb_6.spx"));
      Want   : Channel_Floats;
      Got    : Channel_Floats;
      S      : Status_Code;
      Diags  : DG.Diagnostic_List;

      --  The header with one 32-bit field changed.
      procedure Header (Place : Byte_Offset; Value : Unsigned_32; Result : Status_Code; What : String;
                        Code : DG.Diagnostic_Code; Bounds : Audiolib.Limits.Limits := Audiolib.Limits.Default) is
         Items : OG.Page_Vectors.Vector := Source;
         Head  : Byte_Array := Source.First_Element;
         R     : Audiolib.Readers.Reader;
      begin
         for K in 0 .. 3 loop
            Head (Head'First + Place + Byte_Offset (K)) := Byte (Shift_Right (Value, 8 * K) and 16#FF#);
         end loop;
         Items.Replace_Element (Items.First_Index, Head);
         R.Open_Memory (File_Of (Items, 160), S, Bounds);
         Check_Status (S, Result, What);
         Check_Diagnostic (R.Diagnostics, Code, What);
      end Header;
   begin
      Decode (File_Of (Source, 160), Want, S, Diags);
      Check (S = End_Of_Stream and then Diags.Count = 0, "the stream in other pages decodes");
      Header (36, 0, Malformed, "no rate", DG.Speex_Bad_Header);
      Header (40, 3, Malformed, "a mode that is not defined", DG.Speex_Bad_Header);
      Header (44, 5, Unsupported_Feature, "another version", DG.Speex_Unsupported);
      Header (48, 0, Malformed, "no channels", DG.Speex_Bad_Header);
      Header (48, 3, Malformed, "three channels", DG.Speex_Bad_Header);
      Header (64, 257, Malformed, "packets of more than five seconds", DG.Speex_Bad_Header);
      Header (68, 256, Malformed, "too many headers", DG.Speex_Bad_Header);
      Header (36, 48_000, Over_Limit, "a rate over the limit", DG.Generic_Limit,
              (Audiolib.Limits.Default with delta Max_Sample_Rate => 44_100));
      --  A header that is cut.
      declare
         Items : OG.Page_Vectors.Vector := Source;
         Head  : constant Byte_Array := Source.First_Element;
         R     : Audiolib.Readers.Reader;
      begin
         Items.Replace_Element (Items.First_Index, Head (Head'First .. Head'First + 78));
         R.Open_Memory (File_Of (Items, 160), S);
         Check_Status (S, Malformed, "a cut header");
         Check_Diagnostic (R.Diagnostics, DG.Speex_Bad_Header, "a cut header");
      end;
      --  Header packets behind the comments are passed over.
      declare
         Items : OG.Page_Vectors.Vector := Source;
         Head  : Byte_Array := Source.First_Element;
      begin
         Head (Head'First + 68) := 2;
         Items.Replace_Element (Items.First_Index, Head);
         Items.Insert (Items.First_Index + 2, Byte_Array'[1, 2, 3]);
         Items.Insert (Items.First_Index + 2, Byte_Array'[4, 5]);
         Decode (File_Of (Items, 160, Headers => 4), Got, S, Diags);
         Check (S = End_Of_Stream and then Diags.Count = 0 and then Float_Vectors."=" (Got (1), Want (1)),
                "extra headers change nothing");
      end;
      --  A packet of a mode that does not exist is reported; its samples are left out, and those before are the same.
      declare
         Items : OG.Page_Vectors.Vector := Source;
         Lost  : constant := 12;
      begin
         Items.Replace_Element (Items.First_Index + 2 + Lost, Byte_Array'[16#48#, 1, 2, 3]);
         Decode (File_Of (Items, 160), Got, S, Diags);
         Check_Status (S, End_Of_Stream, "a damaged packet");
         Check_Diagnostic (Diags, DG.Speex_Bad_Packet, "a damaged packet");
         Check (Count (Got (1)) = Count (Want (1)) - 160, "a damaged packet costs its samples");
         Check ((for all N in 0 .. Lost * 160 - 81 => Got (1) (N) = Want (1) (N)), "the samples before are the same");
      end;
   end Damage;

   ---------------------------------------------------------------------------------------------------------------
   --  M17-05

   procedure Mutations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Random : Unsigned_64 := 16#0F1E_2D3C_4B5A_6978#;

      function Next (Limit : Positive) return Natural is
      begin
         Random := Random xor Shift_Left (Random, 13);
         Random := Random xor Shift_Right (Random, 7);
         Random := Random xor Shift_Left (Random, 17);
         return Natural (Shift_Right (Random, 11) mod Unsigned_64 (Limit));
      end Next;
   begin
      for Item of Oracle.Cases loop
         declare
            Source : constant OG.Page_Vectors.Vector := Packets (Load (Oracle.Stream_Name (Item)));
         begin
            for Round in 1 .. 12 loop
               declare
                  Items : OG.Page_Vectors.Vector := Source;
                  R     : Audiolib.Readers.Reader;
                  B     : Audiolib.Buffers.Buffer;
                  S     : Status_Code;
               begin
                  for K in Items.First_Index + (if Round mod 4 = 0 then 0 else 2) .. Items.Last_Index loop
                     declare
                        Data : Byte_Array := Items (K);
                     begin
                        if Next (3) = 0 and then Data'Length > 0 then
                           for Change in 0 .. Next (4) loop
                              Data (Data'First + Byte_Offset (Next (Data'Length))) := Byte (Next (256));
                           end loop;
                           Items.Replace_Element
                             (K, (if Next (6) = 0
                                  then Data (Data'First .. Data'First + Byte_Offset (Next (Data'Length)))
                                  else Data));
                        end if;
                     end;
                  end loop;
                  R.Open_Memory (File_Of (Items, Item.Packing * Item.Rate / 50), S);
                  if S = Ok then
                     loop
                        R.Read (B, 2_000, S);
                        exit when S = End_Of_Stream;
                        Check (Goes_On (S), Item.Name.all & " mutated: " & S'Image);
                        exit when not Goes_On (S);
                        Check ((for all C in 1 .. B.Channels =>
                                  (for all N in 0 .. B.Frames - 1 => abs B.Float_Sample (C, N) < 1.0E6)),
                               Item.Name.all & " mutated stays within bounds");
                     end loop;
                     R.Seek (Frame_Count (Next (6_000)), S);
                     R.Read (B, 100, S);
                  end if;
               end;
            end loop;
         end;
      end loop;
   end Mutations;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Oracle_Cases'Access, "M17-01 Speex of every mode matches libspeex");
      Register_Routine (T, Seeks'Access, "M17-02 Speex after a seek is as without one");
      Register_Routine (T, Packet_Decoding'Access, "M17-03 Speex packets with and without a header");
      Register_Routine (T, Damage'Access, "M17-04 Speex headers that are refused, and a damaged packet");
      Register_Routine (T, Mutations'Access, "M17-05 mutated Speex streams never raise");
   end Register_Tests;

end Audiolib.Testing.Test_Speex;
