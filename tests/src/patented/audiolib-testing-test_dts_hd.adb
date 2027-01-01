with Ada.Unchecked_Conversion;
with GNAT.SHA256;
with Interfaces;
with Audiolib.Buffers;
with Audiolib.Decoders;
with Audiolib.Descriptions;
with Audiolib.Fixture_Express_Codes;
with Audiolib.Internal.DTS;
with Audiolib.Internal.DTS_Frames;
with Audiolib.Limits;
with Audiolib.Readers;
with Audiolib.Testing.DTS_Support;
with Audiolib.Testing.Support;
with Audiolib_Fixtures.DTS;
with Audiolib_Fixtures.DTS_Express;
with Audiolib_Fixtures.DTS_Express_Oracle;
with Audiolib_Fixtures.External;

package body Audiolib.Testing.Test_DTS_HD is

   use Audiolib.Testing.DTS_Support;
   use Audiolib.Testing.Support;
   use Interfaces;
   use type Byte;
   use type Byte_Offset;
   use type Byte_Array;
   use type Audiolib.Descriptions.Speaker_Position;
   use type Audiolib.Descriptions.Sample_Kind;

   package E renames Audiolib_Fixtures.DTS_Express;
   package F renames Audiolib_Fixtures.DTS;
   package Frames_Of_DTS renames Audiolib.Internal.DTS_Frames;
   package Oracle renames Audiolib_Fixtures.DTS_Express_Oracle;
   package X renames Audiolib_Fixtures.External;

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M19 DTS-HD"));

   type Text is access constant String;

   --  A published file and what it decodes to.
   --  @field Bits The resolution, or 0 for float samples.
   --  @field Reference The SHA-256 of the samples as FFmpeg decodes them, for lossless sound: signed 32-bit
   --  little-endian, left-justified, in channel mask order. Otherwise the published samples are the file with
   --  the extension f32, which has Skip frames more in front.
   type Published is record
      Name      : Text;
      Channels  : Positive;
      Rate      : Positive;
      Bits      : Natural;
      Frames    : Positive;
      Skip      : Natural;
      Reference : Text;
   end record;

   function Exact (Name : String; Channels, Rate, Bits, Frames : Positive; Reference : String) return Published is
     (new String'(Name), Channels, Rate, Bits, Frames, 0, new String'(Reference));

   function Near (Name : String; Channels, Rate : Positive) return Published is
     (new String'(Name), Channels, Rate, 0, 2_048 * (Rate / 48_000), 1_024 * (Rate / 48_000), new String'(""));

   type Published_List is array (Positive range <>) of Published;
   Files : constant Published_List :=
     [Near ("dcadec-suite/core_51_24_48_768_0", 6, 48_000),
      Near ("dcadec-suite/core_51_24_48_768_1", 6, 48_000),
      Near ("dcadec-suite/x96_51_24_96_1509", 6, 96_000),
      Near ("dcadec-suite/x96_xch_61_24_96_3840", 7, 96_000),
      Near ("dcadec-suite/x96_xxch_71_24_96_3840", 8, 96_000),
      Near ("dcadec-suite/xbr_51_24_48_3840", 6, 48_000),
      Near ("dcadec-suite/xbr_xch_61_24_48_3840", 7, 48_000),
      Near ("dcadec-suite/xbr_xxch_71_24_48_3840", 8, 48_000),
      Near ("dcadec-suite/xch_61_24_48_768", 7, 48_000),
      Near ("dcadec-suite/xxch_71_24_48_2046", 8, 48_000),
      Exact ("dcadec-suite/xll_51_16_192_768_0", 6, 192_000, 16, 8_192,
             "3e699687e6a114eb7d44b1b54eed26de3a805c4331db085629dc2ab3e8464b5d"),
      Exact ("dcadec-suite/xll_51_16_192_768_1", 6, 192_000, 16, 8_192,
             "3e699687e6a114eb7d44b1b54eed26de3a805c4331db085629dc2ab3e8464b5d"),
      Exact ("dcadec-suite/xll_51_24_48_768", 6, 48_000, 24, 2_048,
             "d3dd782ceef13d6b118562ac5207407ba6b155a928b965c767a2e25931c86932"),
      Exact ("dcadec-suite/xll_51_24_48_none", 6, 48_000, 24, 2_048,
             "57fee2f3d3f793b0c8e6bf68be8f26ef02627ed0b3e9f868b116cce7f3622715"),
      Exact ("dcadec-suite/xll_71_24_48_768_0", 8, 48_000, 24, 2_048,
             "5ceb710019a1c021c7e232d18f064b4eea973f2f5707f4b67cfea5bc74c7168a"),
      Exact ("dcadec-suite/xll_71_24_48_768_1", 8, 48_000, 24, 2_048,
             "5ceb710019a1c021c7e232d18f064b4eea973f2f5707f4b67cfea5bc74c7168a"),
      Exact ("dcadec-suite/xll_71_24_96_768", 8, 96_000, 24, 4_096,
             "ac7a58570f4de573e49056d2c51e816f4c1df603bd5473c32679edf7121388e2"),
      Exact ("dcadec-suite/xll_x96_51_24_96_1509", 6, 96_000, 24, 4_096,
             "54d58be671a91be8a43e4f0301803093779439e52dfa5261ae1a5427460dfa0e"),
      Exact ("dcadec-suite/xll_xch_61_24_48_768", 7, 48_000, 24, 2_048,
             "0c58d67b0577a3723fa94f01ed75c3d78181f24ece64089033edad2054cb222b"),
      Exact ("master_audio_7.1_24bit", 8, 48_000, 24, 600_064,
             "1089fc5247da4e151de844cbac3432b13b46f2d17996735b4ea5e5c3e2a93d96"),
      Exact ("dtsx_7.1.4_24bit", 12, 48_000, 24, 1_024,
             "2329559c9204661b193ecfbcca731b9bce4447838de7821c9bc0ae18b419d13e")];

   function Directory return String is (In_Tests ("tests/fixtures/external/" & X.DTS_Directory) & "/");

   --  Whether the published files are there; a failed check tells which are not.
   function Present return Boolean is
      Bad : constant String := X.Mismatches (Directory, X.DTS_Files);
   begin
      Check (Bad = "", "the DTS samples are present (run fetch_vectors): " & Bad);
      return Bad = "";
   end Present;

   function File_Of (Name : String) return String is
     (Directory & Name & (if Name (Name'First) = 'd' and then Name (Name'First + 1) = 'c' then ".dtshd" else ".dts"));

   Wide_Open : constant Audiolib.Limits.Limits := (Audiolib.Limits.Default with delta Max_Channels => 12);

   --  Low bytes first.
   function To_Word is new Ada.Unchecked_Conversion (Integer_32, Unsigned_32);

   --  The frames in the stream chunk of a DTS-HD file, from index 1 on.
   function Frames_In (File : Byte_Array) return Byte_Array is
      Tag : constant Byte_Array :=
        [Character'Pos ('S'), Character'Pos ('T'), Character'Pos ('R'), Character'Pos ('M'), Character'Pos ('D'),
         Character'Pos ('A'), Character'Pos ('T'), Character'Pos ('A')];
      Size : Byte_Offset;
   begin
      for P in File'First .. File'Last - 16 loop
         if File (P .. P + 7) = Tag then
            Size := Byte_Offset (File (P + 13)) * 65_536 + Byte_Offset (File (P + 14)) * 256
              + Byte_Offset (File (P + 15));
            return Result : Byte_Array (1 .. Size) do
               Result := File (P + 16 .. P + 15 + Size);
            end return;
         end if;
      end loop;
      return No_Bytes;
   end Frames_In;

   --  The end of the frame that starts at From.
   function Last_Of (Data : Byte_Array; From : Byte_Offset) return Byte_Offset is
      use type Audiolib.Internal.DTS.Problem;
      Item    : Frames_Of_DTS.Unit;
      Problem : Audiolib.Internal.DTS.Problem;
   begin
      Frames_Of_DTS.Measure (Data, From, Item, Problem);
      Check (Problem = Audiolib.Internal.DTS.No_Problem, "a frame at" & From'Image);
      return Item.Behind - 1;
   end Last_Of;

   --  The offset of frame Number, from 1 on.
   function Start_Of (Data : Byte_Array; Number : Positive) return Byte_Offset is
      Result : Byte_Offset := Data'First;
   begin
      for K in 2 .. Number loop
         Result := Last_Of (Data, Result) + 1;
      end loop;
      return Result;
   end Start_Of;

   function Express_Stream (Item : E.Shape; Seed, Count : Positive) return Byte_Array is
      Data : constant Byte_Array := E.Random_Stream (Item, Seed, Count,
                                                       Audiolib.Fixture_Express_Codes.Express_Code'Access);
   begin
      return Result : constant Byte_Array (1 .. Data'Length) := Data;
   end Express_Stream;

   Surround : constant E.Shape :=
     (Centre => True, Surround => True, Low => True, Bit_Rate => 200_000, Own_Rate => 200_000, others => <>);

   ---------------------------------------------------------------------------------------------------------------
   --  M19-01

   procedure Published_Files (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure Compare_Exactly (R : in out Audiolib.Readers.Reader; Item : Published) is
         B     : Audiolib.Buffers.Buffer;
         S     : Status_Code;
         Sum   : GNAT.SHA256.Context;
         Total : Natural := 0;
         Order : array (1 .. Item.Channels) of Positive;
      begin
         for K in Order'Range loop
            Order (K) := Mask_Order (R.Description, K);
         end loop;
         loop
            R.Read (B, 4_096, S);
            exit when S /= Ok;
            Check (R.Diagnostics.Count = 0, Item.Name.all & " has no diagnostics");
            declare
               Data  : Byte_Array (1 .. Byte_Offset (4 * B.Frames * Item.Channels));
               Place : Byte_Offset := 1;
               Value : Unsigned_32;
            begin
               for N in 0 .. B.Frames - 1 loop
                  for C of Order loop
                     Value := Shift_Left
                       (To_Word (Integer_32 (B.Integer_Sample (C, N))), 32 - Item.Bits);
                     for J in 0 .. 3 loop
                        Data (Place) := Byte (Shift_Right (Value, 8 * J) and 255);
                        Place := Place + 1;
                     end loop;
                  end loop;
               end loop;
               GNAT.SHA256.Update (Sum, Data);
            end;
            Total := Total + B.Frames;
         end loop;
         Check_Status (S, End_Of_Stream, Item.Name.all & " decodes to its end");
         Check (Total = Item.Frames, Item.Name.all & " length" & Total'Image);
         Check (GNAT.SHA256.Digest (Sum) = Item.Reference.all, Item.Name.all & " is bit-exact");
      end Compare_Exactly;

      procedure Compare_Nearly (R : in out Audiolib.Readers.Reader; Item : Published) is
         PCM   : constant Byte_Array := Load (Directory & Item.Name.all & ".f32");
         Got   : Channel_Floats;
         S     : Status_Code;
         Diags : DG.Diagnostic_List;
         Worst : Long_Float := 0.0;
      begin
         Drain (R, Got, S, Diags);
         Check (S = End_Of_Stream and then Diags.Count = 0, Item.Name.all & " decodes: " & S'Image);
         Check (Count (Got (1)) = Item.Frames and then PCM'Length = 4 * Item.Channels * (Item.Frames + Item.Skip),
                Item.Name.all & " length" & Count (Got (1))'Image);
         if Count (Got (1)) = Item.Frames then
            for K in 1 .. Item.Channels loop
               for N in 0 .. Item.Frames - 1 loop
                  Worst := Long_Float'Max
                    (Worst, abs (Got (Mask_Order (R.Description, K)) (N)
                                 - F32 (PCM, (N + Item.Skip) * Item.Channels + K - 1)));
               end loop;
            end loop;
            Check (Worst <= 2.0 ** (-20), Item.Name.all & " differs from its reference by" & Image (Worst));
         end if;
      end Compare_Nearly;
   begin
      if not Present then
         return;
      end if;
      for Item of Files loop
         declare
            R : Audiolib.Readers.Reader;
            S : Status_Code;
         begin
            R.Open_File (File_Of (Item.Name.all), S, Wide_Open);
            Check_Status (S, Ok, Item.Name.all & " opens");
            Check (R.Diagnostics.Count = 0 and then R.Description.Codec = DTS
                   and then R.Description.Channels = Item.Channels and then R.Description.Sample_Rate = Item.Rate
                   and then R.Description.Kind = (if Item.Bits = 0 then Desc.Float_Samples else Desc.Integer_Samples)
                   and then (Item.Bits = 0 or else R.Description.Bits_Per_Sample = Item.Bits)
                   and then R.Description.Total_Frames = Frame_Count (Item.Frames), Item.Name.all & " description");
            if Item.Bits = 0 then
               Compare_Nearly (R, Item);
            else
               Compare_Exactly (R, Item);
            end if;
         end;
      end loop;
   end Published_Files;

   ---------------------------------------------------------------------------------------------------------------
   --  M19-02

   procedure Express_Oracle (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for Item of Oracle.Cases loop
         declare
            Base   : constant String := In_Tests (Oracle.Directory) & "/";
            Stream : constant Byte_Array := Load (Base & Oracle.Stream_Name (Item));
            PCM    : constant Byte_Array := Load (Base & Item.Name.all & ".f32");
            Frames : constant Natural := PCM'Length / 4 / Item.Channels;
            R      : Audiolib.Readers.Reader;
            Got    : Channel_Floats;
            S      : Status_Code;
            Diags  : DG.Diagnostic_List;
            Peak   : Long_Float := 0.0;
         begin
            Check (GNAT.SHA256.Digest (Stream) = Item.Stream_Digest.all, Item.Name.all & " stream digest");
            Check (GNAT.SHA256.Digest (PCM) = Item.PCM_Digest.all, Item.Name.all & " oracle digest");
            Check (Stream = Oracle.Stream (Item, Audiolib.Fixture_Express_Codes.Express_Code'Access),
                   Item.Name.all & " is what the generator writes");
            R.Open_File (Base & Oracle.Stream_Name (Item), S);
            Check_Status (S, Ok, Item.Name.all & " opens");
            Check (R.Description.Codec = DTS and then R.Description.Sample_Rate = Item.Rate
                   and then R.Description.Channels = Item.Channels and then R.Description.Kind = Desc.Float_Samples
                   and then R.Description.Total_Frames = Frame_Count (Frames), Item.Name.all & " description");
            Drain (R, Got, S, Diags, Step => 1_000);
            Check (S = End_Of_Stream and then Diags.Count = 0 and then Count (Got (1)) = Frames,
                   Item.Name.all & " decodes: " & S'Image & Count (Got (1))'Image);
            if Count (Got (1)) = Frames then
               for N in 0 .. Frames * Item.Channels - 1 loop
                  Peak := Long_Float'Max (Peak, abs F32 (PCM, N));
               end loop;
               for K in 1 .. Item.Channels loop
                  declare
                     C     : constant Positive := Mask_Order (R.Description, K);
                     --  FFmpeg has the coefficients of the low frequency filter, whose poles are close to the unit
                     --  circle, in single precision.
                     Limit : constant Long_Float :=
                       (if R.Description.Positions (C) = Desc.Low_Frequency then 2.0E-3 else 1.0E-6) * Peak;
                     Worst : Long_Float := 0.0;
                  begin
                     for N in 0 .. Frames - 1 loop
                        Worst := Long_Float'Max
                          (Worst, abs (Got (C) (N) - F32 (PCM, N * Item.Channels + K - 1)));
                     end loop;
                     Check (Worst <= Limit and then Peak > 0.1,
                            Item.Name.all & " channel" & K'Image & " differs by" & Image (Worst) & " of"
                            & Image (Peak));
                  end;
               end loop;
            end if;
         end;
      end loop;
   end Express_Oracle;

   ---------------------------------------------------------------------------------------------------------------
   --  M19-03

   procedure Seeks (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      --  Tolerance is negative where only places and lengths are compared.
      procedure One (Data : Byte_Array; What : String; Tolerance : Long_Float := 0.0; Trials : Positive := 25) is
         Want  : Channel_Floats;
         R     : Audiolib.Readers.Reader;
         B     : Audiolib.Buffers.Buffer;
         S     : Status_Code;
         Diags : DG.Diagnostic_List;
         Total : Natural;
         Seed  : Natural := 29;
      begin
         Decode (Data, Want, S, Diags);
         Total := Count (Want (1));
         Check (S = End_Of_Stream and then Total > 0, What & " decodes");
         R.Open_Memory (Data, S);
         Check_Status (S, Ok, What & " opens");
         for Trial in 1 .. Trials loop
            Seed := (Seed * 1_103 + 12_345) mod 1_000_003;
            declare
               Target : constant Natural :=
                 (case Trial is when 1 | 4 => 0, when 2 => Total - 1, when 3 => Total, when others => Seed mod Total);
               Worst  : Long_Float := 0.0;
            begin
               R.Seek (Frame_Count (Target), S);
               Check_Status (S, Ok, What & " seek to" & Target'Image);
               R.Read (B, 1_700, S);
               if Target = Total then
                  Check_Status (S, End_Of_Stream, What & " at the end");
               else
                  Check (S = Ok and then B.Frames in 1 .. Total - Target
                         and then R.Position = Frame_Count (Target + B.Frames), What & " reads at" & Target'Image);
                  for C in 1 .. B.Channels loop
                     for N in 0 .. B.Frames - 1 loop
                        Worst := Long_Float'Max (Worst, abs (B.Normalised_Sample (C, N) - Want (C) (Target + N)));
                     end loop;
                  end loop;
                  Check ((Tolerance < 0.0 and then Target > 0) or else Worst <= Long_Float'Max (0.0, Tolerance),
                         What & " at" & Target'Image & " differs from the linear decode by" & Image (Worst));
               end if;
            end;
         end loop;
      end One;
   begin
      if Present then
         for Item of Files loop
            if Item.Name (1 .. 2) = "dc" then
               --  The core keeps some history of its filters in rounded form.
               One (Load (File_Of (Item.Name.all)), Item.Name.all, (if Item.Bits = 0 then 2.0 ** (-20) else 0.0));
            end if;
         end loop;
         declare
            Whole : constant Byte_Array := Load (File_Of ("master_audio_7.1_24bit"));
         begin
            One (Whole (1 .. 900_000), "master_audio_7.1_24bit", 0.0);
         end;
      end if;
      --  The noise of DTS Express depends on all frames before.
      One (Express_Stream (Surround, 5, 6), "DTS Express", -1.0);
      One (Express_Stream ((Rate_Code => 0, others => <>), 6, 9), "DTS Express of 8 kHz", -1.0);
   end Seeks;

   ---------------------------------------------------------------------------------------------------------------
   --  M19-04

   procedure Packets (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      --  All frames of Data as packets, against the linear decode.
      procedure One (Data : Byte_Array; Id : String; With_Setup : Boolean; Rate, Channels : Natural; What : String) is
         Want, Got : Channel_Floats;
         Dec       : Audiolib.Decoders.Decoder;
         B         : Audiolib.Buffers.Buffer;
         S         : Status_Code;
         Diags     : DG.Diagnostic_List;
         From      : Byte_Offset := Data'First;
         Last      : Byte_Offset;
      begin
         Decode (Data, Want, S, Diags);
         Setup (Dec, (if With_Setup then Data (Data'First .. Last_Of (Data, Data'First)) else No_Bytes), S, Diags, Id,
                Rate, Channels);
         Check (S = Ok and then Diags.Count = 0, What & " is configured: " & S'Image);
         while From <= Data'Last loop
            Last := Last_Of (Data, From);
            Dec.Decode (Data (From .. Last), B, S);
            Check (S = Ok and then Dec.Diagnostics.Count = 0, What & " packet: " & S'Image);
            exit when S /= Ok;
            Append (B, Got);
            From := Last + 1;
         end loop;
         Check (Count (Got (1)) = Count (Want (1)), What & " length" & Count (Got (1))'Image);
         if With_Setup then
            Check (Same (Got, Want, Dec.Description.Channels), What & " packets decode as the stream");
         else
            Check (Dec.Description.Kind = Desc.Float_Samples
                   and then (for all C in 1 .. Dec.Description.Channels =>
                               (for all N in 0 .. Natural'Min (Count (Got (1)), Count (Want (1))) - 1 =>
                                    abs (Got (C) (N) - Want (C) (N)) <= 2.0 ** (-23))),
                   What & " packets decode as the stream");
         end if;
      end One;

      --  Data as an AVI file holds it, in pieces of Step bytes with the first frame whole when it is Known.
      procedure Pieces
        (Data : Byte_Array; Step : Positive; Known : Boolean; Rate, Channels : Positive; What : String)
      is
         function LE (Value, Bytes : Natural) return Byte_Array is
           ([for K in 1 .. Byte_Offset (Bytes) => Byte (Value / 256 ** Natural (K - 1) mod 256)]);
         Want, Got : Channel_Floats;
         Config    : Audiolib.Decoders.Configuration;
         Dec       : Audiolib.Decoders.Decoder;
         B         : Audiolib.Buffers.Buffer;
         S         : Status_Code;
         Diags     : DG.Diagnostic_List;
         From      : Byte_Offset := Data'First;
         Last      : Byte_Offset;
      begin
         Decode (Data, Want, S, Diags);
         Audiolib.Decoders.From_Container
           ("A_MS/ACM", LE (16#2001#, 2) & LE (Channels, 2) & LE (Rate, 4) & LE (96_000, 4) & LE (1, 2) & LE (0, 4),
            0, 0, 0, Config, Diags, S);
         Check_Status (S, Ok, What & " in a byte stream");
         if Known then
            Audiolib.Decoders.Examine (Config, Data (Data'First .. Last_Of (Data, Data'First) + 5));
            Audiolib.Decoders.Examine (Config, Data (Data'First + 1 .. Data'First + 100));
         end if;
         Check (Config.Byte_Stream, What & " stays a byte stream");
         Dec.Configure (Config, S);
         Check_Status (S, Ok, What & " is configured");
         Check (not Known or else (Dec.Description.Sample_Rate = Rate and then Dec.Description.Channels = Channels),
                What & " is described by its first frame");
         while From <= Data'Last loop
            Last := Byte_Offset'Min (From + Byte_Offset (Step) - 1, Data'Last);
            Dec.Decode (Data (From .. Last), B, S);
            Check (S = Ok and then Dec.Diagnostics.Count = 0, What & " piece: " & S'Image);
            Append (B, Got);
            From := Last + 1;
         end loop;
         Check (Count (Got (1)) = Count (Want (1))
                and then (for all C in 1 .. Channels =>
                            (for all N in 0 .. Count (Want (1)) - 1 =>
                                 abs (Got (C) (N) - Want (C) (N)) <= (if Known then 0.0 else 2.0 ** (-23)))),
                What & " in pieces of" & Step'Image & " decodes as the stream, frames" & Count (Got (1))'Image);
      end Pieces;

      --  Damage in the description of the first frame of a byte stream that only its container describes: the frame has
      --  no length then. It gives no samples, and the frames behind it play.
      procedure Without_Length (Data : Byte_Array) is
         Config : Audiolib.Decoders.Configuration;
         Dec    : Audiolib.Decoders.Decoder;
         B      : Audiolib.Buffers.Buffer;
         S      : Status_Code;
         Diags  : DG.Diagnostic_List;
         Second : constant Byte_Offset := Last_Of (Data, Data'First) + 1;
         Third  : constant Byte_Offset := Last_Of (Data, Second) + 1;
         Silent : Natural := 0;
      begin
         for P in Data'First + 10 .. Data'First + 60 loop
            declare
               Bad : Byte_Array := Data;
            begin
               Bad (P) := Bad (P) xor 16#FF#;
               Audiolib.Decoders.From_Container
                 ("A_MS/ACM", [1, 16#20#, 6, 0, 16#80#, 16#BB#, 0, 0, 0, 16#77#, 1, 0, 1, 0, 0, 0, 0, 0], 0, 0, 0,
                  Config, Diags, S);
               Dec.Configure (Config, S);
               Check_Status (S, Ok, "described by the container");
               Dec.Decode (Bad (Bad'First .. Second + 20), B, S);
               if B.Frames = 0 then
                  Silent := Silent + 1;
               end if;
               Dec.Decode (Bad (Second + 21 .. Third + 20), B, S);
               Dec.Decode (Bad (Third + 21 .. Bad'Last), B, S);
               Check (S = Ok and then B.Frames > 0, "a frame behind the damage, at" & P'Image & ": " & S'Image);
            end;
         end loop;
         Check (Silent > 0, "some frames have no length");
      end Without_Length;

      Low : constant Byte_Array := Express_Stream (Surround, 7, 3);
   begin
      Without_Length (Express_Stream (Surround, 7, 6));
      for Step in 1 .. 4 loop
         for Known in Boolean loop
            Pieces (Low, 97 * 7 ** Step, Known, 48_000, 6, "DTS Express");
         end loop;
      end loop;
      if Present then
         for Item of Files loop
            if Item.Name (1 .. 2) = "dc" then
               for Step in 1 .. 3 loop
                  Pieces (Frames_In (Load (File_Of (Item.Name.all))), 1_009 * 5 ** Step, True, Item.Rate, Item.Channels,
                          Item.Name.all);
               end loop;
               declare
                  Data : constant Byte_Array := Frames_In (Load (File_Of (Item.Name.all)));
               begin
                  One (Data, "A_DTS", True, Item.Rate, Item.Channels, Item.Name.all & " with a setup");
                  One (Data, "dtsl", False, Item.Rate, Item.Channels, Item.Name.all & " without a setup");
               end;
            end if;
         end loop;
      end if;
      One (Low, "A_DTS/EXPRESS", True, 48_000, 6, "DTS Express with a setup");
      One (Low, "dtse", False, 48_000, 6, "DTS Express without a setup");
   end Packets;

   ---------------------------------------------------------------------------------------------------------------
   --  M19-05

   procedure Losses (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      procedure Damaged (File : String; Has_Core : Boolean; Channels, Number, Unit : Positive) is
         Data      : Byte_Array := Frames_In (Load (File_Of (File)));
         Want, Got : Channel_Floats;
         S         : Status_Code;
         Diags     : DG.Diagnostic_List;
         From      : constant Byte_Offset := Start_Of (Data, Number);
         Last      : constant Byte_Offset := Last_Of (Data, From);
         Total     : Natural;
         Loud      : Boolean;
      begin
         Decode (Data, Want, S, Diags);
         Total := Count (Want (1));
         --  In a frame that is not silent: within the lossless sound, whose damage shows only where it leads astray, or
         --  in the header of a substream without a core.
         for P in (if Has_Core then Last - (Last - From) / 3 else From + 8)
           .. (if Has_Core then Last else From + 20)
         loop
            Data (P) := Data (P) xor 16#5A#;
         end loop;
         Decode (Data, Got, S, Diags);
         Check (S = End_Of_Stream and then Count (Got (1)) = Total, File & " damaged keeps its length: " & S'Image);
         Check_Diagnostic (Diags, DG.Dts_Bad_Frame, File & " damaged");
         Check ((for all C in 1 .. Channels =>
                   (for all N in 0 .. (Number - 1) * Unit - 1 => Got (C) (N) = Want (C) (N))),
                File & ": the frames before the damage");
         Loud := (for some N in (Number - 1) * Unit .. Number * Unit - 1 => Got (3) (N) /= 0.0);
         Check (Loud = Has_Core, File & ": the core stands in: " & Loud'Image);
      end Damaged;

      procedure Bounded (File : String; Bounds : Audiolib.Limits.Limits; Channels, Rate : Positive; Bits : Natural) is
         R     : Audiolib.Readers.Reader;
         Got   : Channel_Floats;
         S     : Status_Code;
         Diags : DG.Diagnostic_List;
      begin
         R.Open_File (File_Of (File), S, Bounds);
         Check_Status (S, Ok, File & " within limits");
         Check (R.Description.Channels = Channels and then R.Description.Sample_Rate = Rate
                and then (R.Description.Kind = Desc.Integer_Samples) = (Bits > 0),
                File & " within limits gives" & R.Description.Channels'Image & R.Description.Sample_Rate'Image);
         Drain (R, Got, S, Diags);
         Check (S = End_Of_Stream and then (for some V of Got (1) => V /= 0.0), File & " within limits decodes");
      end Bounded;

      Default : Audiolib.Limits.Limits renames Audiolib.Limits.Default;
      Express : Byte_Array := Express_Stream (Surround, 8, 4);
      Got     : Channel_Floats;
      S       : Status_Code;
      Diags   : DG.Diagnostic_List;
   begin
      if Present then
         Damaged ("dcadec-suite/xll_51_24_48_768", True, 6, 4, 512);
         Damaged ("dcadec-suite/xll_71_24_96_768", True, 8, 4, 1_024);
         Damaged ("dcadec-suite/xll_51_24_48_none", False, 6, 2, 1_024);
         Bounded ("dtsx_7.1.4_24bit", Default, 8, 48_000, 24);
         Bounded ("dtsx_7.1.4_24bit", (Default with delta Max_Channels => 6), 6, 48_000, 0);
         Bounded ("dcadec-suite/xll_71_24_48_768_0", (Default with delta Max_Channels => 6), 6, 48_000, 0);
         Bounded ("dcadec-suite/xll_51_16_192_768_0", (Default with delta Max_Sample_Rate => 48_000), 6, 48_000, 0);
         Bounded ("dcadec-suite/x96_51_24_96_1509", (Default with delta Max_Sample_Rate => 48_000), 6, 48_000, 0);
      end if;
      --  A changed byte does not match the checksum of a DTS Express frame.
      Express (3 * 2_048 - 500) := Express (3 * 2_048 - 500) xor 1;
      Decode (Express, Got, S, Diags);
      Check (S = End_Of_Stream and then Count (Got (1)) = 4 * 4_096, "damaged DTS Express keeps its length");
      Check_Diagnostic (Diags, DG.Dts_Bad_Frame, "damaged DTS Express");
      Check ((for all N in 2 * 4_096 .. 3 * 4_096 - 1 => Got (1) (N) = 0.0)
             and then (for some N in 3 * 4_096 .. 4 * 4_096 - 1 => Got (1) (N) /= 0.0), "silence for the frame");
      --  Nothing that can be decoded.
      Decode (F.Extension (500), Got, S, Diags);
      Check_Status (S, Unsupported_Feature, "a substream of unknown sound");
   end Losses;

   procedure Mutations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Seed    : Unsigned_64 := 16#D75D#;
      Decoded : Natural := 0;
      Refused : Natural := 0;

      function Next (Limit : Positive) return Natural is
      begin
         Seed := Seed xor Shift_Left (Seed, 13);
         Seed := Seed xor Shift_Right (Seed, 7);
         Seed := Seed xor Shift_Left (Seed, 17);
         return Natural (Shift_Right (Seed, 11) mod Unsigned_64 (Limit));
      end Next;

      procedure One (Original : Byte_Array; Runs : Positive) is
         First : constant Byte_Array := Original (Original'First .. Last_Of (Original, Original'First));
         Dec   : Audiolib.Decoders.Decoder;
         B     : Audiolib.Buffers.Buffer;
         S     : Status_Code;
         Diags : DG.Diagnostic_List;
      begin
         Setup (Dec, First, S, Diags);
         Check_Status (S, Ok, "configured for mutations");
         for Run in 1 .. Runs loop
            declare
               Data : Byte_Array := (if Run mod 4 = 0 then Original else First);
               Got  : Channel_Floats;
            begin
               for K in 0 .. Next (6) loop
                  declare
                     P : constant Byte_Offset :=
                       Data'First + Byte_Offset (Next (if Next (2) = 0 then 100 else Data'Length));
                  begin
                     Data (P) := Data (P) xor Byte (2 ** Next (8));
                  end;
               end loop;
               if Run mod 4 = 0 then
                  Decode (Data, Got, S, Diags);
                  Check (S not in Ok | Invalid_State | Invalid_Argument, "a mutated stream: " & S'Image);
               else
                  Dec.Decode (Data, B, S);
                  Check (S in Ok | Malformed | Truncated | Unsupported_Feature | Over_Limit,
                         "a mutated packet: " & S'Image);
                  if S = Ok then
                     Decoded := Decoded + 1;
                  else
                     Refused := Refused + 1;
                  end if;
               end if;
            end;
         end loop;
      end One;
      --  The same, damaged, in the pieces of a byte stream.
      procedure In_Pieces (Original : Byte_Array; Runs : Positive) is
         Config : Audiolib.Decoders.Configuration;
         Dec    : Audiolib.Decoders.Decoder;
         B      : Audiolib.Buffers.Buffer;
         S      : Status_Code;
         Diags  : DG.Diagnostic_List;
      begin
         Audiolib.Decoders.From_Container ("A_DTS", Original, 0, 0, 0, Config, Diags, S);
         Config.Byte_Stream := True;
         Dec.Configure (Config, S);
         Check_Status (S, Ok, "a byte stream configured for mutations");
         for Run in 1 .. Runs loop
            declare
               Data : Byte_Array := Original;
               From : Byte_Offset := Data'First;
               Last : Byte_Offset;
            begin
               for K in 0 .. Next (6) loop
                  declare
                     P : constant Byte_Offset := Data'First + Byte_Offset (Next (Data'Length));
                  begin
                     Data (P) := Data (P) xor Byte (2 ** Next (8));
                  end;
               end loop;
               while From <= Data'Last loop
                  Last := Byte_Offset'Min (From + Byte_Offset (Next (4_000)), Data'Last);
                  Dec.Decode (Data (From .. Last), B, S);
                  Check (S in Ok | Malformed | Truncated | Unsupported_Feature | Over_Limit,
                         "a mutated piece: " & S'Image);
                  From := Last + 1;
               end loop;
               Dec.Reset;
            end;
         end loop;
      end In_Pieces;
   begin
      if Present then
         for Item of Files loop
            if Item.Name (1 .. 2) = "dc" then
               One (Frames_In (Load (File_Of (Item.Name.all))), 60);
               In_Pieces (Frames_In (Load (File_Of (Item.Name.all))), 10);
            end if;
         end loop;
      end if;
      for Item of Oracle.Cases loop
         One (Express_Stream (Item.Shape, Item.Seed, 2), 20);
         In_Pieces (Express_Stream (Item.Shape, Item.Seed, 4), 20);
         One (Express_Stream ((Item.Shape with delta Checked => False), Item.Seed, 2), 40);
      end loop;
      Check (Decoded > 100 and then Refused > 100, "both outcomes occur:" & Decoded'Image & Refused'Image);
   end Mutations;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Published_Files'Access, "M19-01 DTS-HD files decode as their references, lossless exactly");
      Register_Routine (T, Express_Oracle'Access, "M19-02 random DTS Express frames equal the oracle");
      Register_Routine (T, Seeks'Access, "M19-03 DTS-HD seeks give the samples of the linear decode");
      Register_Routine (T, Packets'Access, "M19-04 DTS-HD packets and byte streams decode as the stream");
      Register_Routine (T, Losses'Access, "M19-05 damaged and limited DTS-HD falls back to its core");
      Register_Routine (T, Mutations'Access, "M19-05 mutated DTS-HD streams and packets never raise");
   end Register_Tests;

end Audiolib.Testing.Test_DTS_HD;
