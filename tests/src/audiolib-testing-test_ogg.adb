with Ada.Containers.Vectors;
with Interfaces;
with Ada.Strings.Unbounded;
with Audiolib.Ogg_Tags;
with Audiolib.Pictures;
with Audiolib.Sources;
with Audiolib.Flac_Tags;
with Audiolib.Buffers;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Readers;
with Audiolib.Testing.Support;
with Audiolib_Fixtures.FLAC;
with Audiolib_Fixtures.Ogg;
with Audiolib_Fixtures.Vorbis;

package body Audiolib.Testing.Test_Ogg is

   use Audiolib.Testing.Support;
   use Interfaces;
   use type Byte;
   use type Byte_Offset;
   use type Byte_Array;
   use type Audiolib.Diagnostics.Diagnostic_Code;

   package V renames Audiolib_Fixtures.Vorbis;
   package FF renames Audiolib_Fixtures.FLAC;
   package OG renames Audiolib_Fixtures.Ogg;
   package DG renames Audiolib.Diagnostics;

   subtype Pages is OG.Page_Vectors.Vector;
   type Natural_List is array (Positive range <>) of Natural;

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M3 Ogg"));

   package Float_Vectors is new Ada.Containers.Vectors (Natural, Long_Float);
   type Channel_Floats is array (1 .. 8) of Float_Vectors.Vector;
   package Code_Vectors is new Ada.Containers.Vectors (Positive, DG.Diagnostic_Code);

   function Count (Item : Float_Vectors.Vector) return Natural is (Natural (Float_Vectors.Length (Item)));

   --  The result of reading a stream to its end, through damage.
   type Outcome is record
      Samples  : Channel_Floats;
      Channels : Natural := 0;
      Opened   : Status_Code := Ok;
      Last     : Status_Code := Ok;            --  End_Of_Stream, or the status that stopped the read
      Damages  : Natural := 0;                 --  reads that reported a damage status and went on
      Codes    : Code_Vectors.Vector;          --  every diagnostic seen
      Info     : Audiolib.Descriptions.Description;
   end record;

   function Has (Item : Outcome; Code : DG.Diagnostic_Code) return Boolean is (Item.Codes.Contains (Code));

   procedure Collect (Item : in out Outcome; List : DG.Diagnostic_List) is
   begin
      for K in 1 .. List.Count loop
         Item.Codes.Append (List.Items (K).Code);
      end loop;
   end Collect;

   --  Read R to its end; damage statuses are counted and reading goes on, other failures stop it.
   procedure Drain (R : in out Audiolib.Readers.Reader; Result : in out Outcome; Block : Positive := 1_000) is
      B  : Audiolib.Buffers.Buffer;
      St : Status_Code;
   begin
      for Calls in 1 .. 100_000 loop
         R.Read (B, Block, St);
         Collect (Result, R.Diagnostics);
         for C in 1 .. B.Channels loop
            for N in 0 .. B.Frames - 1 loop
               Result.Samples (C).Append (B.Normalised_Sample (C, N));
            end loop;
         end loop;
         Result.Last := St;
         exit when St = End_Of_Stream;
         if St /= Ok then
            exit when St not in Malformed | Integrity_Error | Truncated or else Result.Damages >= 50;
            Result.Damages := Result.Damages + 1;
         end if;
      end loop;
   end Drain;

   function Run (Data : Byte_Array; Hide_Size : Boolean := False) return Outcome is
      Result : Outcome;
      R      : Audiolib.Readers.Reader;
      Source : aliased Scripted_Source (Data'Length);
   begin
      Source.Data := Data;
      Source.Hide_Size := Hide_Size;
      R.Open (Source'Unchecked_Access, Result.Opened);
      Collect (Result, R.Diagnostics);
      Result.Info := R.Description;
      if Result.Opened = Ok then
         Result.Channels := R.Description.Channels;
         Drain (R, Result);
      end if;
      return Result;
   end Run;

   function Same (A, B : Outcome; From : Natural := 0) return Boolean is
     (A.Channels = B.Channels and then Count (A.Samples (1)) + From <= Count (B.Samples (1))
      and then (for all C in 1 .. A.Channels =>
                  (for all N in 0 .. Count (A.Samples (1)) - 1 =>
                     A.Samples (C).Element (N) = B.Samples (C).Element (N + From))));

   function Frames (Item : Outcome) return Natural is (Count (Item.Samples (1)));

   --  The outcome in a line, for the failure messages.
   function Summary (Item : Outcome) return String is
      function Codes (From : Positive) return String is
        (if From > Natural (Item.Codes.Length) then ""
         else " " & DG.Code_Image (Item.Codes.Element (From)) & Codes (From + 1));
   begin
      return " [opened " & Item.Opened'Image & ", last " & Item.Last'Image & "," & Frames (Item)'Image
        & " frames," & Item.Damages'Image & " damages;" & Codes (1) & "]";
   end Summary;

   Spec : constant V.Stream_Spec :=
     (Channels => 2, Floor => V.Floor_One, Residue => 2, Coupling => True, Level => 62, Packets => 40, Seed => 31,
      Max_Body => 4_096, others => <>);

   --  The FLAC stream of the Ogg FLAC tests.
   F_Spec : constant FF.Stream_Spec :=
     (Channels => 2, Frames => 30_000, Block => 2_048, Seek_Table => False, Comments => True, others => <>);

   function Equal_To_FLAC (Item : Outcome; Of_Spec : FF.Stream_Spec; From : Natural := 0) return Boolean is
     (Item.Channels = Of_Spec.Channels
      and then (for all C in 1 .. Of_Spec.Channels =>
                  (for all N in 0 .. Count (Item.Samples (1)) - 1 =>
                     Item.Samples (C).Element (N)
                       = Long_Float (FF.Sample (Of_Spec, C, N + From)) / Long_Float (2 ** (Of_Spec.Bits - 1)))));

   --  The pages of Spec as a writer writes them, with Extra called before each audio packet K.
   generic
      with procedure Extra (W : in out OG.Writer; K : Positive; Packet : in out OG.Page_Vectors.Vector) is <>;
   function Written (Of_Spec : V.Stream_Spec; Serial : Unsigned_32; Max_Body : Positive) return Pages;

   function Written (Of_Spec : V.Stream_Spec; Serial : Unsigned_32; Max_Body : Positive) return Pages is
      W : OG.Writer;
   begin
      W.Start (Serial, Max_Body);
      W.Packet (V.Identification (Of_Spec), 0, Flush => True);
      W.Packet (V.Comment (Of_Spec), 0);
      W.Packet (V.Setup (Of_Spec), 0, Flush => True);
      for K in 1 .. Of_Spec.Packets loop
         declare
            Packet : OG.Page_Vectors.Vector;
         begin
            Packet.Append (V.Audio_Packet (Of_Spec, K));
            Extra (W, K, Packet);
            for P of Packet loop
               W.Packet (P, Integer_64 (V.Decoded_Frames (Of_Spec, K)));
            end loop;
         end;
      end loop;
      W.Finish;
      return W.Pages;
   end Written;

   ---------------------------------------------------------------------------------------------------------------
   --  M3-01

   --  Page structure: packets spanning pages, 255-multiple packets, empty and continued pages, flushes.
   procedure Structure (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Plain : constant Outcome := Run (V.Ogg_File (Spec));

      procedure Pad (W : in out OG.Writer; K : Positive; Packet : in out OG.Page_Vectors.Vector) is
         Original : constant Byte_Array := Packet.Element (0);
         Target   : constant Natural := 255 * (1 + Original'Length / 255) * (1 + K mod 2);
      begin
         --  Vorbis ignores the bytes after a packet's last coded bit: pad to a multiple of 255 so that the
         --  lacing ends in a 0, and put empty pages and flushes between packets.
         Packet.Replace_Element (0, Original & Byte_Array'(1 .. Byte_Offset (Target - Original'Length) => 0));
         if K mod 5 = 0 then
            W.Empty_Page;
         elsif K mod 7 = 0 then
            W.Flush;
         end if;
      end Pad;

      procedure None (W : in out OG.Writer; K : Positive; Packet : in out OG.Page_Vectors.Vector) is null;

      function Padded is new Written (Pad);
      function Plain_Pages is new Written (None);
   begin
      Check_Status (Plain.Opened, Ok, "the plain stream opens");
      Check_Status (Plain.Last, End_Of_Stream, "the plain stream decodes");
      Check (Plain.Info.Container = Ogg and then Plain.Info.Codec = Vorbis, "an Ogg Vorbis description");
      Check (Plain.Info.Total_Known and then Natural (Plain.Info.Total_Frames) = V.Total_Frames (Spec),
             "the total from the last granule");
      Check (Frames (Plain) = V.Total_Frames (Spec), "the length of the plain stream");
      --  The identification header must end on the first page (Vorbis I, section A.2).
      Check (Run (OG.Join (Plain_Pages (Spec, 16#514F#, 17))).Opened /= Ok,
             "an identification header spanning two pages is refused");
      for Max_Body of Natural_List'[30, 100, 255, 256, 600, 65_025] loop
         declare
            Got : constant Outcome := Run (OG.Join (Plain_Pages (Spec, 16#5150#, Max_Body)));
         begin
            Check (Got.Last = End_Of_Stream and then Frames (Got) = Frames (Plain) and then Same (Got, Plain),
                   "page bodies of" & Max_Body'Image & " bytes decode the same" & Summary (Got));
         end;
      end loop;
      declare
         Got : constant Outcome := Run (OG.Join (Padded (Spec, 16#5151#, 700)));
      begin
         Check (Got.Last = End_Of_Stream and then Frames (Got) = Frames (Plain) and then Same (Got, Plain),
                "255-multiple packets, empty pages and flushes decode the same");
         Check (Got.Damages = 0, "without damage");
      end;
      declare
         Got : constant Outcome := Run (V.Ogg_File (Spec), Hide_Size => True);
      begin
         Check (not Got.Info.Total_Known, "no total without a size");
         Check (Got.Last = End_Of_Stream and then Same (Got, Plain) and then Frames (Got) = Frames (Plain),
                "an unknown size decodes the same");
      end;
   end Structure;

   --  The page CRC: a wrong CRC skips the page and reports it; garbage between pages is skipped; a lost page
   --  is reported.
   procedure Damage (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Base  : constant V.Stream_Spec := (Spec with delta Max_Body => 600);
      P     : constant Pages := V.Ogg_Pages (Base);
      Plain : constant Outcome := Run (OG.Join (P));
      Mid   : constant Natural := Natural (P.Length) / 2;
   begin
      Check (OG.CRC_32 (Byte_Array'([16#4F#, 16#67#, 16#67#, 16#53#])) /= 0, "the CRC of RFC 3533");
      --  A wrong CRC.
      declare
         Broken : Pages := P;
         Page   : Byte_Array := P.Element (Mid);
      begin
         Page (Page'Last) := Page (Page'Last) xor 16#40#;
         Broken.Replace_Element (Mid, Page);
         declare
            Got : constant Outcome := Run (OG.Join (Broken));
         begin
            Check_Status (Got.Last, End_Of_Stream, "a wrong CRC: decoding goes on to the end");
            Check (Got.Damages >= 1 and then Has (Got, DG.Ogg_Page_Crc), "a wrong CRC is reported");
            Check (Frames (Got) < Frames (Plain), "the samples of the skipped page are lost");
         end;
      end;
      --  A missing page.
      declare
         Broken : Pages := P;
      begin
         Broken.Delete (Mid);
         declare
            Got : constant Outcome := Run (OG.Join (Broken));
         begin
            Check_Status (Got.Last, End_Of_Stream, "a missing page: decoding goes on to the end");
            Check (Has (Got, DG.Ogg_Missing_Page), "a missing page is reported");
         end;
      end;
      --  Garbage between pages, without and with a false capture pattern.
      for False_Capture in Boolean loop
         declare
            Broken : Pages := P;
         begin
            Broken.Insert (Before => Mid, New_Item =>
                             (if False_Capture then Byte_Array'([16#4F#, 16#67#, 16#67#, 16#53#, 0, 9, 9, 9, 1, 2, 3])
                              else Byte_Array'([16#4F#, 16#67#, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11])));
            declare
               Got : constant Outcome := Run (OG.Join (Broken));
            begin
               Check_Status (Got.Last, End_Of_Stream, "garbage: decoding goes on to the end");
               Check (Has (Got, (if False_Capture then DG.Ogg_Bad_Page else DG.Ogg_Lost_Sync)),
                      "garbage between pages is reported" & Summary (Got));
               Check (Frames (Got) = Frames (Plain) and then Same (Got, Plain),
                      "no samples are lost to the garbage" & Summary (Got));
            end;
         end;
      end loop;
      --  A stream cut short.
      declare
         Data : constant Byte_Array := OG.Join (P);
         Got  : constant Outcome := Run (Data (Data'First .. Data'First + (Data'Length * 2) / 3));
      begin
         Check (Got.Opened = Ok and then Got.Last in End_Of_Stream | Truncated, "a cut stream ends");
         Check (Frames (Got) > 0 and then Frames (Got) < Frames (Plain) and then Same (Got, Plain),
                "a cut stream decodes its whole pages");
      end;
   end Damage;

   --  Multiplexed streams: the first Vorbis or FLAC stream is decoded, the others ignored and reported.
   procedure Multiplexed (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      A     : constant Pages := V.Ogg_Pages (Spec, 16#A#);
      F     : constant Pages := OG.Ogg_FLAC (F_Spec, 16#F#, 1_000);
      Plain : constant Outcome := Run (OG.Join (A));
      Theora : OG.Writer;
   begin
      declare
         Got : constant Outcome := Run (OG.Join (OG.Multiplex (A, F)));
      begin
         Check (Got.Info.Codec = Vorbis and then Has (Got, DG.Ogg_Stream_Ignored), "Vorbis first: FLAC ignored");
         Check (Got.Last = End_Of_Stream and then Frames (Got) = Frames (Plain) and then Same (Got, Plain),
                "the multiplexed Vorbis decodes as alone");
      end;
      declare
         Got : constant Outcome := Run (OG.Join (OG.Multiplex (F, A)));
      begin
         Check (Got.Info.Codec = FLAC and then Has (Got, DG.Ogg_Stream_Ignored), "FLAC first: Vorbis ignored");
         Check (Got.Last = End_Of_Stream and then Frames (Got) = F_Spec.Frames and then Equal_To_FLAC (Got, F_Spec),
                "the multiplexed FLAC decodes exactly");
      end;
      Theora.Start (16#5EE#, 4_096);
      Theora.Packet (Byte_Array'([16#80#, 16#74#, 16#68#, 16#65#, 16#6F#, 16#72#, 16#61#, 3]) &
                      Byte_Array'(1 .. 72 => 0), 0, Flush => True);
      Theora.Packet (Byte_Array'(1 .. 30 => 1), 100);
      Theora.Finish;
      declare
         Got : constant Outcome := Run (OG.Join (OG.Multiplex (Theora.Pages, A)));
      begin
         Check (Got.Info.Codec = Vorbis and then Has (Got, DG.Ogg_Stream_Ignored), "Theora first: ignored");
         Check (Got.Last = End_Of_Stream and then Same (Got, Plain) and then Frames (Got) = Frames (Plain),
                "Vorbis after Theora decodes as alone");
      end;
      declare
         Got : constant Outcome := Run (OG.Join (Theora.Pages));
      begin
         Check_Status (Got.Opened, Unsupported_Codec, "only Theora");
         Check (Has (Got, DG.Ogg_No_Audio_Stream), "only Theora is reported");
      end;
   end Multiplexed;

   --  Chained streams: links of the same format play in sequence; a change of format stops with a status.
   procedure Chained (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Second : constant V.Stream_Spec := (Spec with delta Seed => 32, Packets => 25, Floor => V.Floor_Zero, Level => 9);
      First_Link  : constant Outcome := Run (V.Ogg_File (Spec, 1));
      Second_Link : constant Outcome := Run (V.Ogg_File (Second, 2));
      Both        : constant Byte_Array := V.Ogg_File (Spec, 1) & V.Ogg_File (Second, 2);
   begin
      for Hidden in Boolean loop
         declare
            Got : constant Outcome := Run (Both, Hide_Size => Hidden);
            N   : constant Natural := Frames (First_Link);
         begin
            Check (Got.Last = End_Of_Stream and then Frames (Got) = N + Frames (Second_Link),
                   "a chain of two links plays both" & (if Hidden then " (unknown size)" else ""));
            Check (Hidden or else (Got.Info.Total_Known and then Natural (Got.Info.Total_Frames) = Frames (Got)),
                   "the total of a chain is the sum of its links");
            Check (Same (First_Link, Got) and then Same (Second_Link, Got, From => N), "each link decodes as alone");
         end;
      end loop;
      --  Seeking across the links.
      declare
         R   : Audiolib.Readers.Reader;
         B   : Audiolib.Buffers.Buffer;
         St  : Status_Code;
         N   : constant Natural := Frames (First_Link);
      begin
         R.Open_Memory (Both, St);
         for Target of Natural_List'[N + 1_000, 500, N, N - 1, N + Frames (Second_Link) - 10] loop
            R.Seek (Frame_Count (Target), St);
            Check_Status (St, Ok, "chain seek to" & Target'Image);
            R.Read (B, 20, St);
            Check (St = Ok and then
                     (for all K in 0 .. B.Frames - 1 =>
                        B.Normalised_Sample (1, K) =
                          (if Target + K < N then First_Link.Samples (1).Element (Target + K)
                           else Second_Link.Samples (1).Element (Target + K - N))),
                   "chain seek to" & Target'Image & " reads the right link");
         end loop;
      end;
      --  A link with another channel count.
      declare
         Mono : constant V.Stream_Spec := (Spec with delta Channels => 1, Coupling => False);
         Got  : constant Outcome := Run (V.Ogg_File (Spec, 1) & V.Ogg_File (Mono, 2), Hide_Size => True);
      begin
         Check_Status (Got.Last, Unsupported_Feature, "a change of channel count stops");
         Check (Has (Got, DG.Ogg_Link_Change), "a change of format is reported");
         Check (Frames (Got) = Frames (First_Link) and then Same (Got, First_Link), "the first link plays whole");
      end;
      --  A Vorbis link followed by a FLAC link of the same rate and channels (FLAC samples convert).
      declare
         FLAC_Link : constant FF.Stream_Spec := (F_Spec with delta Rate => Spec.Rate);
         Got       : constant Outcome := Run (V.Ogg_File (Spec, 1) & OG.Join (OG.Ogg_FLAC (FLAC_Link, 9)));
      begin
         Check (Got.Last in End_Of_Stream | Unsupported_Feature, "a change of codec ends or stops");
         Check (Frames (Got) >= Frames (First_Link) and then Same (First_Link, Got), "the Vorbis link plays whole");
      end;
   end Chained;

   --  Ogg FLAC: exact decoding, with a known and an unknown header count.
   procedure FLAC_In_Ogg (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for Counted in Boolean loop
         for Max_Body of Natural_List'[300, 5_000] loop
            declare
               Got : constant Outcome := Run (OG.Join (OG.Ogg_FLAC (F_Spec, 7, Max_Body, Counted)));
            begin
               Check (Got.Info.Container = Ogg and then Got.Info.Codec = FLAC, "an Ogg FLAC description");
               Check (Got.Info.Total_Known and then Natural (Got.Info.Total_Frames) = F_Spec.Frames, "its length");
               Check (Got.Last = End_Of_Stream and then Frames (Got) = F_Spec.Frames and then
                        Equal_To_FLAC (Got, F_Spec),
                      "Ogg FLAC decodes exactly" & (if Counted then "" else " (header count 0)") & Max_Body'Image);
               Check (not Has (Got, DG.Flac_Md5_Mismatch), "the MD5 matches");
            end;
         end loop;
      end loop;
   end FLAC_In_Ogg;

   ---------------------------------------------------------------------------------------------------------------
   --  M3-04

   procedure FLAC_Seeks (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      type Spec_List is array (1 .. 2) of FF.Stream_Spec;
      Specs : constant Spec_List := [F_Spec, (F_Spec with delta Variable => True, Block => 1_500)];
   begin
      for S of Specs loop
         declare
            R  : Audiolib.Readers.Reader;
            B  : Audiolib.Buffers.Buffer;
            St : Status_Code;
         begin
            R.Open_Memory (OG.Join (OG.Ogg_FLAC (S, 3, 1_000)), St);
            Check_Status (St, Ok, "Ogg FLAC opens");
            for Target of Natural_List'[0, 1, 2_047, 2_048, 2_049, 12_345, 29_000, 29_999, 15_000, 3] loop
               R.Seek (Frame_Count (Target), St);
               Check_Status (St, Ok, "Ogg FLAC seek to" & Target'Image);
               declare
                  Pos   : Natural := Target;
                  Exact : Boolean := True;
               begin
                  while Pos < Natural'Min (S.Frames, Target + 3_000) loop
                     R.Read (B, 3_000, St);
                     exit when St /= Ok;
                     for C in 1 .. 2 loop
                        for K in 0 .. B.Frames - 1 loop
                           Exact := Exact and then Integer_64 (B.Integer_Sample (C, K)) = FF.Sample (S, C, Pos + K);
                        end loop;
                     end loop;
                     Pos := Pos + B.Frames;
                  end loop;
                  Check (St = Ok and then Exact and then Pos >= Natural'Min (S.Frames, Target + 3_000),
                         "Ogg FLAC seek to" & Target'Image & " is exact" & (if S.Variable then " (variable)" else ""));
               end;
            end loop;
            R.Seek (Frame_Count (S.Frames), St);
            Check_Status (St, Ok, "Ogg FLAC seek to the end");
            R.Read (B, 10, St);
            Check_Status (St, End_Of_Stream, "nothing after the end");
            R.Seek (Frame_Count (S.Frames + 1), St);
            Check_Status (St, Invalid_Argument, "Ogg FLAC seek beyond the end");
         end;
      end loop;
   end FLAC_Seeks;

   ---------------------------------------------------------------------------------------------------------------
   --  M3-05

   procedure FLAC_MD5 (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      P      : Pages := OG.Ogg_FLAC (F_Spec, 5, 2_000);
      Header : Byte_Array := P.Element (0);
   begin
      declare
         Good : constant Outcome := Run (OG.Join (P));
      begin
         Check (Good.Last = End_Of_Stream and then Good.Damages = 0 and then not Has (Good, DG.Flac_Md5_Mismatch)
                and then not Has (Good, DG.Flac_Md5_Unchecked),
                "Ogg FLAC decodes with its MD5 checked" & Summary (Good));
      end;
      Check (Header'Length = 79, "STREAMINFO alone on the first page");
      Header (Header'First + 70) := Header (Header'First + 70) xor 1;
      P.Replace_Element (0, OG.Patched (Header));
      declare
         Got : constant Outcome := Run (OG.Join (P));
      begin
         Check (Got.Last = End_Of_Stream and then Got.Damages = 1 and then Has (Got, DG.Flac_Md5_Mismatch),
                "a wrong MD5 is an integrity error" & Summary (Got));
         Check (Frames (Got) = F_Spec.Frames and then Equal_To_FLAC (Got, F_Spec), "all samples are delivered");
      end;
      declare
         R  : Audiolib.Readers.Reader;
         Re : Outcome;
         St : Status_Code;
      begin
         R.Open_Memory (OG.Join (P), St);
         R.Seek (100, St);
         Drain (R, Re);
         Check (Re.Last = End_Of_Stream and then Has (Re, DG.Flac_Md5_Unchecked), "after a seek the MD5 is unchecked");
      end;
   end FLAC_MD5;

   ---------------------------------------------------------------------------------------------------------------
   --  M3-06

   procedure Malformed_Pages (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      P : constant Pages := V.Ogg_Pages (Spec);

      function With_First (Page : Byte_Array) return Byte_Array is
         Result : Pages := P;
      begin
         Result.Replace_Element (0, Page);
         return OG.Join (Result);
      end With_First;

      First : Byte_Array := P.Element (0);
   begin
      --  Version 1.
      First (First'First + 4) := 1;
      declare
         Got : constant Outcome := Run (With_First (OG.Patched (First)));
      begin
         Check_Status (Got.Opened, Malformed, "a page of version 1");
         Check (Has (Got, DG.Ogg_Bad_Page), "a page of version 1 is reported");
      end;
      --  No beginning-of-stream flag.
      declare
         Got : constant Outcome := Run (With_First (OG.Patched (P.Element (0), Flags => 0)));
      begin
         Check (Got.Opened /= Ok, "a first page without the BOS flag is refused");
      end;
      --  Not a Vorbis identification header.
      declare
         Page : Byte_Array := P.Element (0);
         Got  : Outcome;
      begin
         Page (Page'First + 29) := Character'Pos ('w');
         Got := Run (With_First (OG.Patched (Page)));
         Check_Status (Got.Opened, Unsupported_Codec, "an unknown first packet");
         Check (Has (Got, DG.Ogg_No_Audio_Stream), "an unknown first packet is reported");
      end;
      --  The headers end before the setup.
      declare
         Data : constant Byte_Array := OG.Join (P);
         Got  : constant Outcome := Run (Data (Data'First .. Data'First + Byte_Offset (P.Element (0)'Length) + 20));
      begin
         Check (Got.Opened in Truncated | Malformed, "the stream ends in its headers");
      end;
      --  Empty and tiny inputs.
      Check (Run (Byte_Array'(1 .. 0 => 0)).Opened /= Ok, "an empty input");
      Check (Run (Byte_Array'([16#4F#, 16#67#, 16#67#, 16#53#, 0])).Opened /= Ok, "a cut page header");
      --  An Ogg FLAC first packet of mapping version 2.
      declare
         F    : Pages := OG.Ogg_FLAC (F_Spec, 4, 2_000);
         Page : Byte_Array := F.Element (0);
         Got  : Outcome;
      begin
         Page (Page'First + 28 + 5) := 2;
         F.Replace_Element (0, OG.Patched (Page));
         Got := Run (OG.Join (F));
         Check (Got.Opened in Unsupported_Feature | Malformed, "Ogg FLAC mapping version 2 is refused");
      end;
   end Malformed_Pages;

   procedure Mutations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Seed : Unsigned_64 := 16#0665#;

      function Next return Natural is
      begin
         Seed := Seed * 6_364_136_223_846_793_005 + 1_442_695_040_888_963_407;
         return Natural (Shift_Right (Seed, 33));
      end Next;

      type Bytes_Access is access constant Byte_Array;
      Originals : constant array (1 .. 3) of Bytes_Access :=
        [new Byte_Array'(OG.Join (OG.Multiplex (V.Ogg_Pages ((Spec with delta Packets => 12, Max_Body => 300), 1),
                                                OG.Ogg_FLAC ((F_Spec with delta Frames => 5_000), 2, 300)))),
         new Byte_Array'(V.Ogg_File ((Spec with delta Packets => 10), 1)
                         & V.Ogg_File ((Spec with delta Packets => 10, Seed => 9), 2)),
         new Byte_Array'(OG.Join (OG.Ogg_FLAC ((F_Spec with delta Frames => 6_000, Block => 512), 3, 200)))];
      Runs : Natural := 0;
   begin
      for Index in Originals'Range loop
         for Iteration in 1 .. 100 loop
            declare
               Data : Byte_Array := Originals (Index).all;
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
               declare
                  Got : constant Outcome := Run (Data (Data'First .. Cut), Hide_Size => Next mod 3 = 0);
                  R   : Audiolib.Readers.Reader;
                  St  : Status_Code;
               begin
                  if Got.Opened = Ok then
                     R.Open_Memory (Data (Data'First .. Cut), St);
                     if St = Ok and then R.Description.Total_Known then
                        R.Seek (Frame_Count (Next mod (Natural (R.Description.Total_Frames) + 1)), St);
                     end if;
                  end if;
               end;
               Runs := Runs + 1;
            end;
         end loop;
      end loop;
      Check (Runs = 300, "every mutation ran without an exception");
   end Mutations;

   procedure Edit_Comments (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Ada.Strings.Unbounded;
      W : OG.Writer;
      Head : constant String := "OpusHead" & ASCII.SOH & ASCII.STX & [1 .. 9 => ASCII.NUL];
      Tags : constant String := "OpusTags" & Character'Val (240) & [1 .. 3 => ASCII.NUL]
        & [1 .. 240 => 'v'] & [1 .. 4 => ASCII.NUL];
      Id : Byte_Array (1 .. Head'Length) with Import, Address => Head'Address;
      Comments : Byte_Array (1 .. Tags'Length) with Import, Address => Tags'Address;
      Header : Unbounded_String;
      Used : Natural;
      Status : Status_Code;
      Diags : DG.Diagnostic_List;
   begin
      W.Start (91, Max_Body => 255);
      W.Packet (Id, 0, True);
      W.Packet (Comments, 0, True);
      W.Packet ([1, 2, 3], 960);
      W.Finish;
      declare
         Data : constant Byte_Array := OG.Join (W.Pages);
         Source : String (1 .. Data'Length) with Import, Address => Data'Address;
      begin
         Ogg_Tags.Rewrite (Source, Flac_Tags.Title, [1 .. 244 => 'x'], Header, Used, Status, Diags);
         Check (Status = Ok, "spanning OpusTags edit " & Status'Image);
         declare
            Edited : String := To_String (Header) & Source (Used + 1 .. Source'Last);
         begin
            Ogg_Tags.Rewrite (Edited, Flac_Tags.Title, "", Header, Used, Status, Diags);
            Check (Status = Ok and then To_String (Header) & Edited (Used + 1 .. Edited'Last) = Source,
                   "zero terminating segment, checksum and exact restoration");
            Edited (Edited'Last) := ASCII.NUL;
            Ogg_Tags.Rewrite (Edited, Flac_Tags.Title, "X", Header, Used, Status, Diags);
            Check (Status = Integrity_Error and Used = 0 and Length (Header) = 0, "reject damaged audio");
         end;
         Ogg_Tags.Rewrite (Source & Source, Flac_Tags.Title, "X", Header, Used, Status, Diags);
         Check (Status /= Ok and Used = 0, "reject chained streams");
      end;
   end Edit_Comments;

   procedure Cover_Comments (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      use Ada.Strings.Unbounded;
      W : OG.Writer;
      Head : constant String := "OpusHead" & ASCII.SOH & ASCII.STX & [1 .. 9 => ASCII.NUL];
      Back : constant String := "metadata_block_picture=AAAABA==";
      Tags : constant String := "OpusTags" & [1 .. 4 => ASCII.NUL] & ASCII.SOH & [1 .. 3 => ASCII.NUL]
        & Character'Val (Back'Length) & [1 .. 3 => ASCII.NUL] & Back;
      Id : Byte_Array (1 .. Head'Length) with Import, Address => Head'Address;
      Comments : Byte_Array (1 .. Tags'Length) with Import, Address => Tags'Address;
      PNG : constant String := Character'Val (137) & "PNG" & ASCII.CR & ASCII.LF & ASCII.SUB & ASCII.LF &
        [1 .. 4 => ASCII.NUL] & "IHDR" & [1 .. 3 => ASCII.NUL] & ASCII.SOH &
        [1 .. 3 => ASCII.NUL] & ASCII.SOH & ASCII.BS & ASCII.ACK & [1 .. 112_000 => ASCII.NUL];
      Header, Restored : Unbounded_String;
      Used : Natural;
      Status : Status_Code;
      Diags : DG.Diagnostic_List;
   begin
      W.Start (91);
      W.Packet (Id, 0, True);
      W.Packet (Comments, 0, True);
      W.Packet ([1, 2, 3], 960, True);
      W.Packet ([4, 5, 6], 1_920);
      W.Finish;
      declare
         Data : constant Byte_Array := OG.Join (W.Pages);
         Source : String (1 .. Data'Length) with Import, Address => Data'Address;
      begin
         Ogg_Tags.Rewrite (Source, Flac_Tags.Front_Cover, "invalid", Header, Used, Status, Diags);
         Check (Status = Invalid_Argument and Used = 0, "reject unsupported image");
         Ogg_Tags.Rewrite (Source, Flac_Tags.Front_Cover, PNG, Header, Used, Status, Diags);
         Check (Status = Ok and then Used = Source'Length and then Index (Header, Back) > 0,
                "three comment pages preserve back cover");
         declare
            Stream : constant String := To_String (Header);
            Octets : Byte_Array (1 .. Stream'Length) with Import, Address => Stream'Address;
            File : Sources.Memory_Source;
            Found : Boolean := False;
            procedure Receive (Image : Byte_Array; Accepted : out Boolean) is
               Bytes : String (1 .. Image'Length) with Import, Address => Image'Address;
            begin
               Found := Bytes = PNG;
               Accepted := True;
            end Receive;
         begin
            File.Set (Octets);
            Pictures.Embedded (File, Receive'Access);
            Check (Found, "exact front picture across three pages");
         end;
         Ogg_Tags.Rewrite (To_String (Header), Flac_Tags.Front_Cover, "", Restored, Used, Status, Diags);
         Check (Status = Ok and then Used = Length (Header) and then To_String (Restored) = Source,
                "renumbering and checksums round trip through two audio pages");
      end;
   end Cover_Comments;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Cover_Comments'Access, "M3 Ogg front picture repagination");
      Register_Routine (T, Edit_Comments'Access, "M3 Ogg metadata edits across continued pages");
      Register_Routine (T, Structure'Access, "M3-01 lacing, spanning packets, empty and continued pages");
      Register_Routine (T, Damage'Access, "M3-01 CRC, lost sync, missing pages and cut streams are reported");
      Register_Routine (T, Multiplexed'Access, "M3-01 multiplexed streams choose the first Vorbis or FLAC stream");
      Register_Routine (T, Chained'Access, "M3-01 chained streams play, seek and stop at a change of format");
      Register_Routine (T, FLAC_In_Ogg'Access, "M3-01 Ogg FLAC decodes exactly");
      Register_Routine (T, FLAC_Seeks'Access, "M3-04 Ogg FLAC seeks are exact");
      Register_Routine (T, FLAC_MD5'Access, "M3-05 Ogg FLAC MD5 is verified after a full decode");
      Register_Routine (T, Malformed_Pages'Access, "M3-06 malformed Ogg pages and headers");
      Register_Routine (T, Mutations'Access, "M3-06 mutated Ogg streams never raise");
   end Register_Tests;

end Audiolib.Testing.Test_Ogg;
