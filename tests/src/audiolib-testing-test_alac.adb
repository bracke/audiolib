with Ada.Directories;
with Ada.Streams.Stream_IO;
with GNAT.SHA256;
with Interfaces;
with Audiolib.Buffers;
with Audiolib.Decoders;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Limits;
with Audiolib.Testing.Support;
with Audiolib_Fixtures.ALAC;

package body Audiolib.Testing.Test_ALAC is

   use Audiolib.Testing.Support;
   use Interfaces;
   use type Byte;
   use type Byte_Offset;
   use type Byte_Array;
   use type Audiolib.Descriptions.Sample_Kind;
   use type Audiolib.Descriptions.Speaker_Position;

   package DG renames Audiolib.Diagnostics;
   package Desc renames Audiolib.Descriptions;
   package F renames Audiolib_Fixtures.ALAC;

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M9 ALAC"));

   function Load (Name : String) return Byte_Array is
      use Ada.Streams.Stream_IO;
      Path : constant String := F.Directory & "/" & Name;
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

   --  Configure Dec; Status is that of the failing step.
   procedure Setup (Dec : in out Audiolib.Decoders.Decoder; Data : Byte_Array; Status : out Status_Code;
                    Diags : out DG.Diagnostic_List; Id : String := "A_ALAC"; Rate, Channels : Natural := 0;
                    Bounds : Audiolib.Limits.Limits := Audiolib.Limits.Default)
   is
      Config : Audiolib.Decoders.Configuration;
   begin
      Audiolib.Decoders.From_Container (Id, Data, Rate, Channels, 16, Config, Diags, Status);
      if Status = Ok then
         Dec.Configure (Config, Status, Bounds);
         for K in 1 .. Dec.Diagnostics.Count loop
            DG.Add (Diags, Dec.Diagnostics.Items (K).Code, Dec.Diagnostics.Items (K).Severity);
         end loop;
      end if;
   end Setup;

   --  Whether B holds the signal of every channel from First on.
   function Is_Signal (B : Audiolib.Buffers.Buffer; Channels, Bits : Positive; First : Natural; Frames : Positive)
                       return Boolean is
     (B.Channels = Channels and then B.Frames = Frames and then B.Kind = Desc.Integer_Samples and then B.Bits = Bits
      and then (for all C in 1 .. Channels =>
                  (for all N in 0 .. Frames - 1 =>
                     Integer_64 (B.Integer_Sample (C, N)) = F.Signal (C, First + N, Bits))));

   ------------------------------------------------------------------------------------------------------------
   --  M9-01

   procedure Configurations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Plain : constant Byte_Array := F.Cookie ((others => <>), 44_100);
      Box   : constant Byte_Array := Byte_Array'([0, 0, 0, 36, 16#61#, 16#6C#, 16#61#, 16#63#]) & [0, 0, 0, 0] & Plain;
      Old   : constant Byte_Array := Byte_Array'([0, 0, 0, 12, 16#66#, 16#72#, 16#6D#, 16#61#])
        & [16#61#, 16#6C#, 16#61#, 16#63#] & Box;
      Dec   : Audiolib.Decoders.Decoder;
      Diags : DG.Diagnostic_List;
      S     : Status_Code;

      procedure Accepted (Data : Byte_Array; Id : String; Message : String) is
      begin
         Setup (Dec, Data, S, Diags, Id);
         Check_Status (S, Ok, Message);
         Check (Dec.Description.Codec = ALAC and then Dec.Description.Sample_Rate = 44_100
                and then Dec.Description.Channels = 2 and then Dec.Description.Bits_Per_Sample = 16
                and then Diags.Count = 0, Message & ": the description");
      end Accepted;

      procedure Refused (Index : Byte_Offset; Value : Byte; Want : Status_Code; Code : DG.Diagnostic_Code;
                         Message : String) is
         Data : Byte_Array := Plain;
      begin
         Data (Data'First + Index) := Value;
         Setup (Dec, Data, S, Diags);
         Check_Status (S, Want, Message);
         Check_Diagnostic (Diags, Code, Message);
      end Refused;
   begin
      Accepted (Plain, "A_ALAC", "a cookie alone");
      Accepted (Plain, "alac", "a cookie alone in alac");
      Accepted (Byte_Array'([0, 0, 0, 0]) & Plain, "alac", "the payload of an alac box");
      Accepted (Box, "alac", "an alac box");
      Accepted (Old, "A_ALAC", "frma and alac boxes");
      Accepted (Plain & Byte_Array'([1 .. 24 => 7]), "A_ALAC", "a channel layout behind the cookie");
      for Last in Plain'First - 1 .. Plain'Last - 1 loop
         Setup (Dec, Plain (Plain'First .. Last), S, Diags);
         Check_Status (S, Malformed, "a cookie of" & Last'Image & " bytes");
         Check_Diagnostic (Diags, DG.Alac_Bad_Configuration, "a short cookie");
      end loop;
      Setup (Dec, Old (Old'First .. Old'Last - 1), S, Diags);
      Check_Status (S, Malformed, "a short cookie in its boxes");
      Refused (2, 0, Malformed, DG.Alac_Bad_Configuration, "frame length 0");
      Refused (4, 1, Unsupported_Feature, DG.Alac_Unsupported, "version 1");
      Refused (5, 8, Unsupported_Feature, DG.Alac_Unsupported, "8 bits");
      Refused (8, 0, Malformed, DG.Alac_Bad_Configuration, "entropy parameter 0");
      Refused (9, 0, Malformed, DG.Alac_Bad_Configuration, "no channels");
      Refused (9, 9, Unsupported_Feature, DG.Alac_Unsupported, "nine channels");
      Setup (Dec, F.Cookie ((others => <>), 48_000), S, Diags, Rate => 44_100);
      Check_Status (S, Ok, "another rate in the container");
      Check_Diagnostic (Diags, DG.Config_Mismatch, "another rate in the container");
      Check (Dec.Description.Sample_Rate = 48_000, "the cookie's rate is used");
      declare
         Zero_Rate : Byte_Array := Plain;
      begin
         Zero_Rate (Zero_Rate'Last - 3 .. Zero_Rate'Last) := [0, 0, 0, 0];
         Setup (Dec, Zero_Rate, S, Diags);
         Check_Status (S, Malformed, "sampling rate 0");
      end;
      for Channels in 1 .. 8 loop
         Setup (Dec, F.Cookie ((Channels => Channels, others => <>)), S, Diags);
         Check_Status (S, Ok, "channels" & Channels'Image);
         Check ((for all C in 1 .. Channels => Dec.Description.Positions (C) /= Desc.Unassigned)
                and then (Channels < 3 or else Dec.Description.Positions (1) = Desc.Front_Center)
                and then (Channels < 6 or else Dec.Description.Positions (Channels) = Desc.Low_Frequency),
                "the positions of" & Channels'Image & " channels");
      end loop;
      Setup (Dec, Plain, S, Diags, Bounds => (Audiolib.Limits.Default with delta Max_Channels => 1));
      Check_Status (S, Over_Limit, "Max_Channels");
      Setup (Dec, Plain, S, Diags, Bounds => (Audiolib.Limits.Default with delta Max_Sample_Rate => 44_099));
      Check_Status (S, Over_Limit, "Max_Sample_Rate");
      Setup (Dec, Plain, S, Diags, Bounds => (Audiolib.Limits.Default with delta Max_Block_Frames => 1_023));
      Check_Status (S, Over_Limit, "Max_Block_Frames");
      Setup (Dec, Plain, S, Diags, Bounds => (Audiolib.Limits.Default with delta Max_Decoder_Memory => 24_575));
      Check_Status (S, Over_Limit, "Max_Decoder_Memory");
      Setup (Dec, Plain, S, Diags, Bounds => (Audiolib.Limits.Default with delta Max_Decoder_Memory => 24_576));
      Check_Status (S, Ok, "exactly Max_Decoder_Memory");
   end Configurations;

   ------------------------------------------------------------------------------------------------------------
   --  M9-02

   procedure Confirmed_Packets (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Diags : DG.Diagnostic_List;
      S     : Status_Code;
   begin
      for Item of F.Cases loop
         declare
            Dec  : Audiolib.Decoders.Decoder;
            B    : Audiolib.Buffers.Buffer;
            Hash : GNAT.SHA256.Context;
         begin
            Setup (Dec, F.Cookie (Item.Shape), S, Diags);
            Check_Status (S, Ok, Item.Name.all & " is configured");
            for K in 1 .. F.Case_Packets loop
               declare
                  Packet : constant Byte_Array := F.Case_Packet (Item, K);
               begin
                  GNAT.SHA256.Update (Hash, Packet);
                  Dec.Decode (Packet, B, S);
                  Check_Status (S, Ok, Item.Name.all & " packet" & K'Image);
                  Check (Is_Signal (B, Item.Shape.Channels, Item.Shape.Bits, (K - 1) * Item.Shape.Frame_Length,
                                    (if K = F.Case_Packets then 37 else Item.Shape.Frame_Length)),
                         Item.Name.all & " packet" & K'Image & " gives the signal");
               end;
            end loop;
            Check (GNAT.SHA256.Digest (Hash) = Item.Digest.all, Item.Name.all & ": the packets FFmpeg confirmed");
         end;
      end loop;
   end Confirmed_Packets;

   procedure Every_Option (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Hash  : GNAT.SHA256.Context;
      Diags : DG.Diagnostic_List;
      S     : Status_Code;
   begin
      for Seed in 1 .. F.Random_Count loop
         declare
            Item   : constant F.Shape := F.Random_Shape (Seed);
            Packet : constant Byte_Array := F.Random_Packet (Seed);
            Dec    : Audiolib.Decoders.Decoder;
            B      : Audiolib.Buffers.Buffer;
         begin
            GNAT.SHA256.Update (Hash, Packet);
            Setup (Dec, F.Cookie (Item), S, Diags);
            Check_Status (S, Ok, "shape" & Seed'Image);
            Dec.Decode (Packet, B, S);
            Check_Status (S, Ok, "packet" & Seed'Image);
            Check (Is_Signal (B, Item.Channels, Item.Bits, F.Random_First (Seed), F.Random_Frames (Seed)),
                   "packet" & Seed'Image & " gives the signal");
         end;
      end loop;
      Check (GNAT.SHA256.Digest (Hash) = F.Random_Digest, "the packets Apple's decoder confirmed");
   end Every_Option;

   ------------------------------------------------------------------------------------------------------------
   --  M9-03

   procedure Encoder_Files (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Diags : DG.Diagnostic_List;
      S     : Status_Code;
   begin
      for Item of F.Files loop
         declare
            File  : constant Byte_Array := Load (Item.Name.all);
            Dec   : Audiolib.Decoders.Decoder;
            B     : Audiolib.Buffers.Buffer;
            First : Natural := 0;
         begin
            Check (File'Length = Item.Size and then GNAT.SHA256.Digest (File) = Item.Digest.all,
                   Item.Name.all & " is the pinned file");
            Setup (Dec, F.Cookie_Of (File), S, Diags, Rate => Item.Rate, Channels => Item.Channels);
            Check_Status (S, Ok, Item.Name.all & " is configured");
            Check (Diags.Count = 0, Item.Name.all & " agrees with its container");
            for K in 1 .. F.Packets_Of (File) loop
               Dec.Decode (F.Packet_Of (File, K), B, S);
               Check_Status (S, Ok, Item.Name.all & " packet" & K'Image);
               Check (Is_Signal (B, Item.Channels, Item.Bits, First, B.Frames),
                      Item.Name.all & " packet" & K'Image & " gives the signal");
               First := First + B.Frames;
               Dec.Reset;
            end loop;
            Check (First = Item.Frames, Item.Name.all & " has its length:" & First'Image);
         end;
      end loop;
   end Encoder_Files;

   ------------------------------------------------------------------------------------------------------------
   --  M9-04

   procedure Damage (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Dec   : Audiolib.Decoders.Decoder;
      B     : Audiolib.Buffers.Buffer;
      Diags : DG.Diagnostic_List;
      S     : Status_Code;

      procedure Refused (Packet : Byte_Array; Want : Status_Code; Message : String) is
      begin
         Dec.Decode (Packet, B, S);
         Check_Status (S, Want, Message);
         Check (B.Frames = 0, Message & " gives no samples");
         Check_Diagnostic (Dec.Diagnostics, DG.Alac_Bad_Packet, Message);
      end Refused;

      procedure Use_Shape (Item : F.Shape) is
      begin
         Setup (Dec, F.Cookie (Item), S, Diags);
         Check_Status (S, Ok, "the decoder is configured");
      end Use_Shape;

      Stereo : constant F.Shape := (others => <>);
      Good   : constant Byte_Array := F.Packet (Stereo, 0, 1_024);
      Short  : constant Byte_Array := F.Packet (Stereo, 0, 100);

      --  Good with Mask flipped in byte Index.
      function Flipped (Data : Byte_Array; Index : Byte_Offset; Mask : Byte) return Byte_Array is
         Result : Byte_Array := Data;
      begin
         Result (Result'First + Index) := Result (Result'First + Index) xor Mask;
         return Result;
      end Flipped;
   begin
      Use_Shape (Stereo);
      for Last in Good'First - 1 .. Good'First + 40 loop
         Refused (Good (Good'First .. Last), Truncated, "a packet of" & Last'Image & " bytes");
      end loop;
      Refused (Good (Good'First .. Good'First + Good'Length / 2), Truncated, "half a packet");
      --  Bits 0 .. 2 are the element, 3 .. 6 its tag, 7 .. 18 reserved, 19 partial, 20 .. 21 low bytes, 22 raw.
      Refused (Flipped (Good, 1, 1), Malformed, "reserved bits");
      Refused (Flipped (Good, 2, 16#04#), Malformed, "uncoded low bits at 16 bits");
      Refused (Flipped (Good, 2, 16#0C#), Malformed, "three low bytes");
      Refused (Flipped (Good, 0, 16#60#), Malformed, "an undefined element");
      Refused ([16#E0#, 0, 0], Malformed, "an end before the channels");
      Refused (Flipped (Short, 2, 16#01#), Malformed, "too many samples");
      Refused (Byte_Array'([16#00#, 0, 16#12#]) & [1 .. 60 => 0], Malformed, "no samples");
      --  A packet of one channel and then a pair.
      Refused (F.Packet ((Channels => 3, others => <>), 0, 1_024), Malformed, "three channels for two");
      Use_Shape ((Channels => 3, others => <>));
      declare
         Data : Byte_Array := F.Packet ((Channels => 4, Raw => True, others => <>), 0, 10);
      begin
         --  The four raw channels of a frame are 1, 2 and 1; the packet ends behind the pair here.
         Dec.Decode (Data, B, S);
         Check_Status (S, Ok, "channels beyond the configuration are left out");
         Check (B.Channels = 3 and then B.Frames = 10, "three channels");
         Data (Data'First + 5) := Data (Data'First + 5) xor 2;
         Dec.Decode (Data, B, S);
         Check (S in Malformed | Truncated, "elements of different lengths: " & S'Image);
      end;
      Use_Shape ((Bits => 32, Low_Bytes => 1, others => <>));
      Refused (F.Packet ((Bits => 24, others => <>), 0, 1_024), Malformed, "a 32-bit pair without low bytes");
      Use_Shape (Stereo);
      Dec.Decode (Good, B, S);
      Check (S = Ok and then Is_Signal (B, 2, 16, 0, 1_024), "decoding continues behind damage");
      Setup (Dec, F.Cookie (Stereo), S, Diags,
             Bounds => (Audiolib.Limits.Default with delta Max_Packet_Bytes => Good'Length - 1));
      Dec.Decode (Good, B, S);
      Check_Status (S, Over_Limit, "Max_Packet_Bytes");
   end Damage;

   procedure Mutations (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      State   : Unsigned_32 := 77;
      Decoded : Natural := 0;
      Refused : Natural := 0;
      Diags   : DG.Diagnostic_List;
      S       : Status_Code;

      function Next (Count : Positive) return Natural is
      begin
         State := State * 1_664_525 + 1_013_904_223;
         return Natural (Shift_Right (State, 8) mod Unsigned_32 (Count));
      end Next;
   begin
      for Seed in 1 .. 400 loop
         declare
            Item   : constant F.Shape := F.Random_Shape (Seed);
            Packet : Byte_Array := F.Random_Packet (Seed);
            Dec    : Audiolib.Decoders.Decoder;
            B      : Audiolib.Buffers.Buffer;
         begin
            Setup (Dec, F.Cookie (Item), S, Diags);
            for Run in 1 .. 5 loop
               declare
                  At_Byte : constant Byte_Offset :=
                    Packet'First + Byte_Offset (Next (if Run < 4 then Natural'Min (60, Packet'Length)
                                                      else Packet'Length));
               begin
                  Packet (At_Byte) := Packet (At_Byte) xor Byte (2 ** Next (8));
               end;
               Dec.Decode (Packet, B, S);
               Check (S in Ok | Malformed | Truncated, "a mutated packet: " & S'Image);
               if S = Ok then
                  Decoded := Decoded + 1;
                  Check ((for all C in 1 .. B.Channels =>
                            (for all N in 0 .. B.Frames - 1 =>
                               Integer_64 (B.Integer_Sample (C, N)) in
                                 -(2 ** (Item.Bits - 1)) .. 2 ** (Item.Bits - 1) - 1)), "samples within their depth");
               else
                  Refused := Refused + 1;
               end if;
            end loop;
         end;
      end loop;
      Check (Decoded > 100 and then Refused > 100, "both outcomes occur:" & Decoded'Image & Refused'Image);
   end Mutations;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, Configurations'Access, "M9-01 ALAC cookies: wrappers, refusals, layouts and limits");
      Register_Routine (T, Confirmed_Packets'Access, "M9-02 ALAC packets that FFmpeg confirmed give the signal");
      Register_Routine (T, Every_Option'Access, "M9-02 random ALAC packets give the signal exactly");
      Register_Routine (T, Encoder_Files'Access, "M9-03 ALAC written by FFmpeg gives the signal exactly");
      Register_Routine (T, Damage'Access, "M9-04 damaged ALAC packets and limits give their status");
      Register_Routine (T, Mutations'Access, "M9-04 mutated ALAC packets never raise");
   end Register_Tests;

end Audiolib.Testing.Test_ALAC;
