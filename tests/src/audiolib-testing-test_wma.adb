with Ada.Directories;
with Ada.Streams.Stream_IO;
with GNAT.SHA256;
with Interfaces;
with AUnit.Assertions;
with Audiolib.Buffers;
with Audiolib.Capabilities;
with Audiolib.Decoders;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Limits;
with Audiolib.Testing.Support;
with Audiolib_Fixtures.External;
with Audiolib_Fixtures.WMA;

package body Audiolib.Testing.Test_WMA is

   Patented : Boolean renames Audiolib.Testing.Support.Patented;

   use AUnit.Assertions;
   use Interfaces;
   use type Audiolib.Capabilities.Support_Level;
   use type Audiolib.Descriptions.Sample_Kind;
   use type Audiolib_Fixtures.WMA.Case_Kind;
   use type Byte_Array;
   use type Byte_Offset;
   use type Byte;

   package DG renames Audiolib.Diagnostics;
   package WMA renames Audiolib_Fixtures.WMA;
   package External renames Audiolib_Fixtures.External;
   package Decoders renames Audiolib.Decoders;

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M24 Windows Media Audio"));

   --  The suite runs from the repository or from tests/.
   function Place (Path : String) return String is
     (if Ada.Directories.Exists (Path) then Path else Path (Path'First + 6 .. Path'Last));

   function Load (Path : String) return Byte_Array is
      use Ada.Streams.Stream_IO;
      File : File_Type;
   begin
      Open (File, In_File, Place (Path));
      declare
         Result : Byte_Array (1 .. Byte_Offset (Size (File)));
         Last   : Byte_Offset;
      begin
         Read (File, Result, Last);
         Close (File);
         return Result (1 .. Last);
      end;
   end Load;

   function File_Of (Item : WMA.Case_Info) return Byte_Array is
      Data : constant Byte_Array :=
        Load ((if Item.Kind = WMA.Encoded then WMA.Directory else WMA.Sample_Directory) & "/" & Item.Name.all);
   begin
      return (if Item.Kind = WMA.Unfiltered then WMA.Without_Filter (Data) else Data);
   end File_Of;

   procedure Have_Samples is
      Bad : constant String := External.Mismatches (Place (WMA.Sample_Directory), External.WMA_Files);
   begin
      Assert (Bad = "", "fetch_vectors fetches the samples; missing or different: " & Bad);
   end Have_Samples;

   function Case_Named (Name : String) return WMA.Case_Info is
   begin
      for Item of WMA.Cases loop
         if Item.Name.all = Name then
            return Item;
         end if;
      end loop;
      raise Program_Error with Name;
   end Case_Named;

   --  Whether this audiolib decodes a case: Windows Media Audio 1 and 2 have the format tags 16#160# and 16#161#.
   function Is_Included (Item : WMA.Case_Info) return Boolean is
     (Patented
      or else (declare
                 Format : constant Byte_Array := WMA.Format_Of (File_Of (Item));
               begin
                 Format (Format'First) in 16#60# | 16#61# and then Format (Format'First + 1) = 1));

   function Has (List : DG.Diagnostic_List; Code : DG.Diagnostic_Code) return Boolean is
     (for some K in 1 .. List.Count => DG."=" (List.Items (K).Code, Code));

   procedure Open (Format : Byte_Array; D : in out Decoders.Decoder; Label : String) is
      Config : Decoders.Configuration;
      Diags  : DG.Diagnostic_List;
      S      : Status_Code;
   begin
      Decoders.From_Container ("A_MS/ACM", Format, 0, 0, 0, Config, Diags, S);
      Assert (S = Ok, Label & " has a known format: " & S'Image);
      D.Configure (Config, S);
      Assert (S = Ok, Label & " is configured: " & S'Image);
   end Open;

   --  Decode a case and compare its samples with FFmpeg's.
   procedure Compare (Item : WMA.Case_Info; Codec : Codec_Id) is
      File   : constant Byte_Array := File_Of (Item);
      D      : Decoders.Decoder;
      B      : Audiolib.Buffers.Buffer;
      S      : Status_Code;
      Sum    : WMA.Adder (Item.Frames * Item.Channels);
      Hash   : GNAT.SHA256.Context;
      Frames : Natural := 0;

      procedure Take is
      begin
         Frames := Frames + B.Frames;
         for F in 0 .. B.Frames - 1 loop
            for C in 1 .. Item.Channels loop
               if WMA.Is_Lossless (Item) then
                  declare
                     Value : constant Unsigned_32 :=
                       Unsigned_32'Mod (Integer_64 (B.Integer_Sample (C, F)) * 2 ** (32 - B.Bits));
                  begin
                     GNAT.SHA256.Update
                       (Hash, Byte_Array'(Byte (Value and 255), Byte (Shift_Right (Value, 8) and 255),
                                          Byte (Shift_Right (Value, 16) and 255), Byte (Shift_Right (Value, 24))));
                  end;
               else
                  Sum.Add (B.Float_Sample (C, F));
               end if;
            end loop;
         end loop;
      end Take;
   begin
      Open (WMA.Format_Of (File), D, Item.Name.all);
      Assert (D.Description.Codec = Codec and then D.Description.Sample_Rate = Item.Rate
              and then D.Description.Channels = Item.Channels
              and then (D.Description.Kind = Audiolib.Descriptions.Integer_Samples) = WMA.Is_Lossless (Item),
              Item.Name.all & " is described");
      for Packet of WMA.Packets_In (File) loop
         D.Decode (Packet, B, S);
         --  Some samples end with a part of a packet.
         Assert (S in Ok | Truncated, Item.Name.all & ": " & S'Image);
         if S = Ok then
            Take;
         end if;
      end loop;
      D.Drain (B, S);
      Assert (S = Ok, Item.Name.all & " ends: " & S'Image);
      Take;
      Assert (Frames = Item.Frames, Item.Name.all & " has" & Item.Frames'Image & " frames, not" & Frames'Image);
      if WMA.Is_Lossless (Item) then
         Assert (GNAT.SHA256.Digest (Hash) = Item.Digest.all, Item.Name.all & " gives the samples of FFmpeg");
      else
         for Q in Sum.Sums'Range loop
            Assert (abs (Sum.Sums (Q) - Item.Sums (Q)) < 2.0E-3,
                    Item.Name.all & ", quarter" & Q'Image & " gives the samples of FFmpeg:" & Sum.Sums (Q)'Image);
         end loop;
      end if;
   end Compare;

   procedure Compare_All (Start : String; Codec : Codec_Id) is
      Count : Natural := 0;
   begin
      for Item of WMA.Cases loop
         if Item.Name'Length >= Start'Length
           and then Item.Name (Item.Name'First .. Item.Name'First + Start'Length - 1) = Start
         then
            Count := Count + 1;
            Compare (Item, Codec);
         end if;
      end loop;
      Assert (Count > 0, "there are cases of " & Start);
   end Compare_All;

   ---------------------------------------------------------------------------------------------------------------
   --  M24-01

   procedure Standard (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for Item of WMA.Cases loop
         if Item.Kind = WMA.Encoded then
            Assert (GNAT.SHA256.Digest (File_Of (Item)) = Item.Digest.all, Item.Name.all & " is the pinned one");
         end if;
      end loop;
      Compare_All ("wma1", Audiolib.WMA);
      Compare_All ("wma2", Audiolib.WMA);
      Have_Samples;
      Compare_All ("wmv8/", Audiolib.WMA);
   end Standard;

   ---------------------------------------------------------------------------------------------------------------
   --  M24-02 .. M24-04

   procedure Pro (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      Have_Samples;
      Compare_All ("wmapro/", WMA_Pro);
   end Pro;

   procedure Lossless (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      Have_Samples;
      Compare_All ("lossless-audio/", WMA_Lossless);
   end Lossless;

   procedure Voice (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      Have_Samples;
      Compare_All ("wmavoice/", WMA_Voice);
      --  With the filter the sound stays the same speech at the same place and loudness.
      for Item of WMA.Cases loop
         if Item.Kind = WMA.Unfiltered then
            declare
               File     : constant Byte_Array := Load (WMA.Sample_Directory & "/" & Item.Name.all);
               Bare     : constant Byte_Array := WMA.Without_Filter (File);
               With_It  : Decoders.Decoder;
               Without  : Decoders.Decoder;
               B1, B2   : Audiolib.Buffers.Buffer;
               S1, S2   : Status_Code;
               Both     : Long_Float := 0.0;
               First    : Long_Float := 0.0;
               Second   : Long_Float := 0.0;
            begin
               Open (WMA.Format_Of (File), With_It, Item.Name.all);
               Open (WMA.Format_Of (Bare), Without, Item.Name.all);
               for Packet of WMA.Packets_In (File) loop
                  With_It.Decode (Packet, B1, S1);
                  Without.Decode (Packet, B2, S2);
                  Assert (S1 = Ok and then S2 = Ok and then B1.Frames = B2.Frames, "the filter takes no samples");
                  for F in 0 .. B1.Frames - 1 loop
                     Both := Both + B1.Float_Sample (1, F) * B2.Float_Sample (1, F);
                     First := First + B1.Float_Sample (1, F) ** 2;
                     Second := Second + B2.Float_Sample (1, F) ** 2;
                  end loop;
               end loop;
               Assert (Both > 0.95 * Second and then Both > 0.95 * First and then First /= Second,
                       Item.Name.all & " is much alike with and without the filter");
            end;
         end if;
      end loop;
   end Voice;

   ---------------------------------------------------------------------------------------------------------------
   --  M24-05

   --  Decoding that starts at a later packet, or goes on after a missing one, gives the same samples soon.
   procedure Starts (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);

      --  Counted says that the packets of the stream have numbers, without which nothing tells that one is missing.
      --  Noise in place of quiet lines, which some streams have, is another after another start: Near allows for it.
      procedure Try
        (Name : String; First, Settled : Positive; Missing : Boolean; Counted : Boolean := True;
         Near : Long_Float := 1.0E-3)
      is
         Item  : constant WMA.Case_Info := Case_Named (Name);
         File  : constant Byte_Array := File_Of (Item);
         List  : constant WMA.Packet_Lists.Vector := WMA.Packets_In (File);
         Whole : Decoders.Decoder;
         Part  : Decoders.Decoder;
         B1    : Audiolib.Buffers.Buffer;
         B2    : Audiolib.Buffers.Buffer;
         S     : Status_Code;
      begin
         Open (WMA.Format_Of (File), Whole, Name);
         Open (WMA.Format_Of (File), Part, Name);
         for K in 1 .. List.Last_Index loop
            Whole.Decode (List (K), B1, S);
            Assert (S = Ok, Name & " packet" & K'Image & ": " & S'Image);
            if K >= First or else (Missing and then K < First - 1) then
               if K = First and then not Missing then
                  Part.Reset;
               end if;
               Part.Decode (List (K), B2, S);
               Assert (S = Ok, Name & " packet" & K'Image & " later: " & S'Image);
               Assert (Has (Part.Diagnostics, DG.Wma_Missing_Packet) = (Missing and then Counted and then K = First),
                       Name & " says that a packet is missing");
               if K >= Settled then
                  Assert (B1.Frames = B2.Frames, Name & " packet" & K'Image & " has as many samples");
                  for F in 0 .. B1.Frames - 1 loop
                     Assert (abs (B1.Normalised_Sample (1, F) - B2.Normalised_Sample (1, F)) < Near,
                             Name & " packet" & K'Image & " is the same:" & F'Image
                             & Long_Float'Image (B1.Normalised_Sample (1, F) - B2.Normalised_Sample (1, F)));
                  end loop;
               end if;
            end if;
         end loop;
      end Try;
   begin
      Have_Samples;
      for Missing in Boolean loop
         Try ("wma1_stereo_22050.wma", 6, 8, Missing, Counted => False);
         Try ("wma2_stereo_44100.wma", 6, 8, Missing, Counted => False);
         Try ("wmv8/wmv8_x8intra.wmv", 6, 8, Missing, Near => 0.06);
         if Patented then
            Try ("wmapro/8ch_nolfe.wma", 5, 7, Missing);
         end if;
      end loop;
      if Patented then
         Try ("lossless-audio/luckynight-partial.wma", 20, 26, Missing => False);
      end if;
   end Starts;

   ---------------------------------------------------------------------------------------------------------------
   --  M24-06

   procedure Damage (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Item    : constant WMA.Case_Info := Case_Named ("wma2_stereo_44100.wma");
      File    : constant Byte_Array := File_Of (Item);
      Format  : constant Byte_Array := WMA.Format_Of (File);
      List    : constant WMA.Packet_Lists.Vector := WMA.Packets_In (File);
      Config  : Decoders.Configuration;
      Diags   : DG.Diagnostic_List;
      D       : Decoders.Decoder;
      B       : Audiolib.Buffers.Buffer;
      S       : Status_Code;
      Bounds  : Audiolib.Limits.Limits := Audiolib.Limits.Default;

      --  Change a byte of the format and say what becomes of it.
      function Changed (Place : Byte_Offset; Value : Byte) return Status_Code is
         Bad : Byte_Array := Format;
      begin
         Bad (Bad'First + Place) := Value;
         Decoders.From_Container ("A_MS/ACM", Bad, 0, 0, 0, Config, Diags, S);
         if S = Ok then
            D.Configure (Config, S);
            Diags := D.Diagnostics;
         end if;
         return S;
      end Changed;

      Next : Natural := 1;

      function Dice (Sides : Positive) return Natural is
      begin
         Next := (Next * 16_807 + 11) mod 65_521;
         return Next mod Sides;
      end Dice;
   begin
      Have_Samples;
      for Codec in Audiolib.WMA .. WMA_Voice loop
         Assert ((Audiolib.Capabilities.Binding_Support (Unknown_Container, Codec) = Audiolib.Capabilities.Verified)
                 = (Patented or else Codec = Audiolib.WMA),
                 Codec'Image & " is advertised for packets");
      end loop;
      Assert (Changed (8, 0) = Ok, "a slightly different bit rate");
      Decoders.From_Container
        ("A_MS/ACM", Format (Format'First .. Format'First + 11) & Byte_Array'(0, 0)
         & Format (Format'First + 14 .. Format'Last), 0, 0, 0, Config, Diags, S);
      if S = Ok then
         D.Configure (Config, S);
         Diags := D.Diagnostics;
      end if;
      Assert (S = Malformed and then Has (Diags, DG.Wma_Bad_Configuration), "packets of no size");
      Assert (Changed (2, 9) /= Ok, "nine channels");
      Decoders.From_Container ("A_MS/ACM", Format, 0, 0, 0, Config, Diags, S);
      Assert (S = Ok, "the format itself");
      Bounds.Max_Sample_Rate := 11_025;
      D.Configure (Config, S, Bounds);
      Assert (S = Over_Limit, "the rate exceeds its limit");
      Bounds := Audiolib.Limits.Default;
      Bounds.Max_Block_Frames := 512;
      D.Configure (Config, S, Bounds);
      Assert (S = Ok, "configured");
      for Packet of List loop
         D.Decode (Packet, B, S);
         exit when S /= Ok;
      end loop;
      Assert (S = Over_Limit, "a frame exceeds Max_Block_Frames");
      D.Configure (Config, S);
      D.Decode (List (1) (1 .. 10), B, S);
      Assert (S = Truncated and then Has (D.Diagnostics, DG.Wma_Bad_Packet) and then B.Frames = 0, "a cut packet");
      D.Decode (List (2), B, S);
      Assert (S = Ok, "the next one is decoded: " & S'Image);
      if Patented then
         --  Packets of one byte, too small for their own header.
         declare
            Pro_Format : Byte_Array := WMA.Format_Of (File_Of (Case_Named ("wmapro/8ch_nolfe.wma")));
         begin
            Pro_Format (Pro_Format'First + 12 .. Pro_Format'First + 13) := [1, 0];
            Decoders.From_Container ("A_MS/ACM", Pro_Format, 0, 0, 0, Config, Diags, S);
         end;
         if S = Ok then
            D.Configure (Config, S);
            Diags := D.Diagnostics;
         end if;
         Assert (S = Malformed and then Has (Diags, DG.Wma_Bad_Configuration), "packets of one byte");
      end if;
      --  A packet in which no frame ends belongs to the frame that began before it.
      declare
         Numbered : constant Byte_Array := File_Of (Case_Named ("wmv8/wmv8_x8intra.wmv"));
         Parts    : constant WMA.Packet_Lists.Vector := WMA.Packets_In (Numbered);
         Middle   : Byte_Array := Parts (4);
      begin
         Open (WMA.Format_Of (Numbered), D, "a packet without the end of a frame");
         for K in 1 .. 3 loop
            D.Decode (Parts (K), B, S);
            Assert (S = Ok, "a packet before: " & S'Image);
         end loop;
         Assert (B.Frames > 0, "the packet before gives samples");
         Middle (Middle'First) := Middle (Middle'First) and 16#F0#;
         D.Decode (Middle, B, S);
         Assert (S = Ok and then B.Frames = 0, "it gives no samples yet: " & S'Image & B.Frames'Image);
         D.Decode (Parts (5), B, S);
         Assert (S in Ok | Malformed | Truncated, "the packet after: " & S'Image);
      end;
      --  Every version with bits changed: a status, samples in range, and never an exception.
      for Item of WMA.Cases when Is_Included (Item) loop
         declare
            Whole : constant Byte_Array := File_Of (Item);
            All_Of_Them : constant WMA.Packet_Lists.Vector := WMA.Packets_In (Whole);
            Last  : constant Positive := Integer'Min (12, All_Of_Them.Last_Index);
         begin
            Open (WMA.Format_Of (Whole), D, Item.Name.all);
            D.Drain (B, S);
            Assert (S = Ok and then B.Frames = 0, "nothing was decoded yet");
            D.Decode (Byte_Array'(1 .. 16_384 => 0), B, S);
            Assert (S in Ok | Malformed | Truncated | Unsupported_Feature, Item.Name.all & ", zeros: " & S'Image);
            for Round in 1 .. 6 loop
               for K in 1 .. Last loop
                  declare
                     Packet : Byte_Array := All_Of_Them (K);
                  begin
                     for Change in 1 .. Dice (4) loop
                        declare
                           Spot : constant Byte_Offset :=
                             Packet'First + Byte_Offset (Dice (65_521)) mod Packet'Length;
                        begin
                           Packet (Spot) := Packet (Spot) xor Byte (2 ** Dice (8));
                        end;
                     end loop;
                     D.Decode (Packet, B, S);
                     Assert (S in Ok | Malformed | Truncated | Unsupported_Feature | Over_Limit,
                             Item.Name.all & " damaged: " & S'Image);
                     Assert (S = Ok or else B.Frames = 0, "no samples with a failure");
                     if B.Kind = Audiolib.Descriptions.Float_Samples then
                        for F in 0 .. B.Frames - 1 loop
                           Assert (abs B.Float_Sample (1, F) <= 16.0, "bounded");
                        end loop;
                     end if;
                  end;
               end loop;
               D.Drain (B, S);
               Assert (S in Ok | Over_Limit, "the rest: " & S'Image);
               D.Reset;
            end loop;
         end;
      end loop;
   end Damage;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Standard'Access, "M24-01 Windows Media Audio 1 and 2 equals FFmpeg");
      if Patented then
         Register_Routine (T, Pro'Access, "M24-02 Windows Media Audio Pro equals FFmpeg");
      end if;
      if Patented then
         Register_Routine (T, Lossless'Access, "M24-03 Windows Media Audio Lossless equals FFmpeg bit for bit");
      end if;
      if Patented then
         Register_Routine (T, Voice'Access, "M24-04 Windows Media Audio Voice equals FFmpeg before the last filter");
      end if;
      Register_Routine (T, Starts'Access, "M24-05 decoding Windows Media Audio from a later packet, and across a gap");
      Register_Routine (T, Damage'Access, "M24-06 damaged packets and configurations of Windows Media Audio");
   end Register_Tests;

end Audiolib.Testing.Test_WMA;
