with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Unchecked_Conversion;
with GNAT.SHA256;
with Interfaces;
with AUnit.Assertions;
with Audiolib.Buffers;
with Audiolib.Capabilities;
with Audiolib.Decoders;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Limits;
with Audiolib_Fixtures.Flash;

package body Audiolib.Testing.Test_Flash is

   use AUnit.Assertions;
   use Interfaces;
   use type Audiolib.Capabilities.Support_Level;
   use type Audiolib.Descriptions.Sample_Kind;
   use type Audiolib_Fixtures.Flash.Case_Kind;
   use type Byte_Array;
   use type Byte_Offset;

   package DG renames Audiolib.Diagnostics;
   package Flash renames Audiolib_Fixtures.Flash;
   package Decoders renames Audiolib.Decoders;

   function To_Float is new Ada.Unchecked_Conversion (Unsigned_32, IEEE_Float_32);

   No_Bytes : constant Byte_Array (1 .. 0) := [others => 0];

   function Name (T : Test) return AUnit.Message_String is (AUnit.Format ("M23 the sound of Flash"));

   function Load (File_Name : String) return Byte_Array is
      use Ada.Streams.Stream_IO;
      Path : constant String := Flash.Directory & "/" & File_Name;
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

   function Identifier (Item : Flash.Case_Info) return String is
     (if Item.Kind = Flash.ADPCM then "adpcm_swf" else "nellymoser");

   procedure Open (Item : Flash.Case_Info; D : in out Decoders.Decoder) is
      Config : Decoders.Configuration;
      Diags  : DG.Diagnostic_List;
      S      : Status_Code;
   begin
      Decoders.From_Container (Identifier (Item), No_Bytes, Item.Rate, Item.Channels, 0, Config, Diags, S);
      Assert (S = Ok, Item.Name.all & " is configured: " & S'Image);
      Assert (Config.Codec = (if Item.Kind = Flash.ADPCM then ADPCM else Nellymoser), "the codec has its name");
      D.Configure (Config, S);
      Assert (S = Ok and then D.Description.Sample_Rate = Item.Rate and then D.Description.Channels = Item.Channels
              and then D.Description.Codec = Config.Codec, Item.Name.all & " is described: " & S'Image);
   end Open;

   ---------------------------------------------------------------------------------------------------------------
   --  M23-01

   procedure ADPCM_Packets (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for Item of Flash.Cases loop
         if Item.Kind = Flash.ADPCM then
            declare
               D    : Decoders.Decoder;
               B    : Audiolib.Buffers.Buffer;
               S    : Status_Code;
               Hash : GNAT.SHA256.Context;
            begin
               Open (Item, D);
               for Packet of Flash.Packets (Item) loop
                  D.Decode (Packet, B, S);
                  Assert (S = Ok and then B.Kind = Audiolib.Descriptions.Integer_Samples,
                          Item.Name.all & ": " & S'Image);
                  for F in 0 .. B.Frames - 1 loop
                     for C in 1 .. B.Channels loop
                        declare
                           Value : constant Unsigned_32 := Unsigned_32 (B.Integer_Sample (C, F) mod 2 ** 16);
                        begin
                           GNAT.SHA256.Update
                             (Hash, Byte_Array'(1 => Byte (Value mod 256), 2 => Byte (Value / 256)));
                        end;
                     end loop;
                  end loop;
               end loop;
               Assert (GNAT.SHA256.Digest (Hash) = Item.PCM_Digest.all,
                       Item.Name.all & " gives the samples of FFmpeg");
            end;
         end if;
      end loop;
   end ADPCM_Packets;

   ---------------------------------------------------------------------------------------------------------------
   --  M23-02

   procedure Nellymoser_Packets (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
   begin
      for Item of Flash.Cases loop
         if Item.Kind /= Flash.ADPCM then
            declare
               D       : Decoders.Decoder;
               B       : Audiolib.Buffers.Buffer;
               S       : Status_Code;
               List    : constant Flash.Packet_Lists.Vector :=
                 (if Item.Kind = Flash.Encoded then Flash.Packets_In (Load (Item.Name.all & ".flv"))
                  else Flash.Packets (Item));
               PCM     : constant Byte_Array := Load (Item.Name.all & ".f32");
               Place   : Byte_Offset := PCM'First;
               Wanted  : Long_Float;
               Largest : Long_Float := 0.0;
               Peak    : Long_Float := 1.0;
            begin
               Assert (GNAT.SHA256.Digest (PCM) = Item.PCM_Digest.all, "the reference is the pinned one");
               Open (Item, D);
               for Packet of List loop
                  D.Decode (Packet, B, S);
                  Assert (S = Ok and then B.Frames = Packet'Length * 4
                          and then B.Kind = Audiolib.Descriptions.Float_Samples, Item.Name.all & ": " & S'Image);
                  for F in 0 .. B.Frames - 1 loop
                     Wanted := Long_Float
                       (To_Float (Unsigned_32 (PCM (Place)) + Shift_Left (Unsigned_32 (PCM (Place + 1)), 8)
                                  + Shift_Left (Unsigned_32 (PCM (Place + 2)), 16)
                                  + Shift_Left (Unsigned_32 (PCM (Place + 3)), 24)));
                     Place := Place + 4;
                     Peak := Long_Float'Max (Peak, abs Wanted);
                     Largest := Long_Float'Max (Largest, abs (B.Float_Sample (1, F) - Wanted));
                  end loop;
               end loop;
               Assert (Place = PCM'Last + 1, Item.Name.all & " has the length of the reference");
               Assert (Largest < 2.0E-6 * Peak,
                       Item.Name.all & " is within single precision of FFmpeg:" & Largest'Image);
            end;
         end if;
      end loop;
   end Nellymoser_Packets;

   ---------------------------------------------------------------------------------------------------------------
   --  M23-03

   procedure Damage (T : in out AUnit.Test_Cases.Test_Case'Class) is
      pragma Unreferenced (T);
      Config : Decoders.Configuration;
      Diags  : DG.Diagnostic_List;
      D      : Decoders.Decoder;
      B, B2  : Audiolib.Buffers.Buffer;
      S      : Status_Code;
      Bounds : Audiolib.Limits.Limits := Audiolib.Limits.Default;

      function Has (List : DG.Diagnostic_List; Code : DG.Diagnostic_Code) return Boolean is
        (for some K in 1 .. List.Count => DG."=" (List.Items (K).Code, Code));
   begin
      Assert (Audiolib.Capabilities.Binding_Support (Unknown_Container, Nellymoser) = Audiolib.Capabilities.Verified,
              "Nellymoser is advertised for packets");
      Decoders.From_Container ("adpcm_swf", No_Bytes, 0, 1, 0, Config, Diags, S);
      Assert (S = Invalid_Argument and then Has (Diags, DG.Flash_Bad_Configuration), "no rate");
      Decoders.From_Container ("adpcm_swf", No_Bytes, 22_050, 3, 0, Config, Diags, S);
      Assert (S = Invalid_Argument and then Has (Diags, DG.Flash_Bad_Configuration), "three channels");
      Decoders.From_Container ("nellymoser", No_Bytes, 0, 1, 0, Config, Diags, S);
      Assert (S = Invalid_Argument, "Nellymoser without a rate");
      --  Nellymoser has one channel, whatever is said.
      Decoders.From_Container ("nellymoser", No_Bytes, 22_050, 2, 0, Config, Diags, S);
      Assert (S = Ok and then Config.Channels = 1, "one channel");
      Bounds.Max_Sample_Rate := 11_025;
      D.Configure (Config, S, Bounds);
      Assert (S = Over_Limit, "the rate exceeds its limit");
      Bounds := Audiolib.Limits.Default;
      Bounds.Max_Block_Frames := 256;
      D.Configure (Config, S, Bounds);
      Assert (S = Ok, "configured");
      D.Decode (Byte_Array'(1 .. 128 => 1), B, S);
      Assert (S = Over_Limit, "two blocks exceed Max_Block_Frames");
      D.Decode (No_Bytes, B, S);
      Assert (S = Malformed and then Has (D.Diagnostics, DG.Flash_Bad_Packet), "nothing");
      D.Decode (Byte_Array'(1 .. 63 => 1), B, S);
      Assert (S = Malformed, "less than a block");
      D.Decode (Byte_Array'(1 .. 65 => 1), B, S);
      Assert (S = Ok and then B.Frames = 256 and then Has (D.Diagnostics, DG.Flash_Bad_Packet), "a block and a byte");
      --  Energies far beyond any sound stay finite, and Reset gives the same again.
      D.Reset;
      D.Decode (Byte_Array'(1 .. 64 => 255), B, S);
      D.Reset;
      D.Decode (Byte_Array'(1 .. 64 => 255), B2, S);
      Assert (S = Ok, "all ones");
      for F in 0 .. 255 loop
         Assert (abs B.Float_Sample (1, F) <= 16.0 and then B.Float_Sample (1, F) = B2.Float_Sample (1, F),
                 "bounded and repeatable");
      end loop;
      --  Any bytes are a block; the energies of some lead the sharing of the bits astray.
      declare
         Block : Byte_Array (1 .. 64);
         Next  : Natural := 1;
      begin
         for N in 1 .. 20_000 loop
            for X of Block loop
               Next := (Next * 16_807 + 11) mod 65_521;
               X := Ada.Streams.Stream_Element
                      (case Next / 128 mod 4 is when 0 | 1 => 0, when 2 => 255, when others => Next / 8 mod 256);
            end loop;
            D.Decode (Block, B, S);
            Assert (S = Ok and then B.Frames = 256, "block" & N'Image);
         end loop;
      end;
      Decoders.From_Container ("adpcm_swf", No_Bytes, 22_050, 2, 0, Config, Diags, S);
      D.Configure (Config, S, Bounds);
      D.Decode (Byte_Array'(1 .. 5 => 0), B, S);
      Assert (S = Malformed and then Has (D.Diagnostics, DG.Flash_Bad_Packet), "less than the first samples");
      D.Decode (Byte_Array'(1 .. 6 => 0), B, S);
      Assert (S = Ok and then B.Frames = 1, "just the first samples");
      D.Decode (Byte_Array'(1 .. 2_000 => 0), B, S);
      Assert (S = Over_Limit, "ADPCM beyond Max_Block_Frames");
   end Damage;

   overriding procedure Register_Tests (T : in out Test) is
      use AUnit.Test_Cases.Registration;
   begin
      Register_Routine (T, ADPCM_Packets'Access, "M23-01 Flash ADPCM with codes of 2 to 5 bits equals FFmpeg");
      Register_Routine (T, Nellymoser_Packets'Access, "M23-02 Nellymoser equals FFmpeg");
      Register_Routine (T, Damage'Access, "M23-03 damaged packets and configurations of Flash sound");
   end Register_Tests;

end Audiolib.Testing.Test_Flash;
