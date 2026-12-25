with Ada.Command_Line;
with Ada.Text_IO;
with Audiolib;
with Audiolib.Buffers;
with Audiolib.Capabilities;
with Audiolib.Decoders;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Formats;
with Audiolib.Limits;
with Audiolib.PCM_Layouts;
with Audiolib.Readers;
with Audiolib.Sources;

--  An external consumer that uses only the public packages: it reads a small WAV file from memory, decodes
--  a PCM packet and interleaves the result.
procedure Public_Api_Smoke is
   use type Audiolib.Status_Code;
   use type Audiolib.Container_Kind;
   use type Audiolib.Capabilities.Support_Level;
   use type Audiolib.Byte_Array;
   use type Audiolib.Frame_Count;
   use type Audiolib.Buffers.Sample_32;

   procedure Require (Condition : Boolean; What : String) is
   begin
      if not Condition then
         Ada.Text_IO.Put_Line ("public_api_smoke: " & What);
         Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
         raise Program_Error;
      end if;
   end Require;

   --  A mono 16-bit WAV file with two samples, 1 and -2.
   Wav : constant Audiolib.Byte_Array :=
     [82, 73, 70, 70, 40, 0, 0, 0, 87, 65, 86, 69,          --  RIFF 40 WAVE
      102, 109, 116, 32, 16, 0, 0, 0,                         --  fmt 16
      1, 0, 1, 0, 16#40#, 16#1F#, 0, 0, 16#80#, 16#3E#, 0, 0, 2, 0, 16, 0,
      100, 97, 116, 97, 4, 0, 0, 0,                           --  data 4
      1, 0, 16#FE#, 16#FF#];
   Reader : Audiolib.Readers.Reader;
   Buffer : Audiolib.Buffers.Buffer;
   Status : Audiolib.Status_Code;
   Source : aliased Audiolib.Sources.Memory_Source;
begin
   Require (Audiolib.Formats.Detect (Wav) = Audiolib.WAV, "detect");
   Require (Audiolib.Limits.Valid (Audiolib.Limits.Default), "limits");
   Require (Audiolib.Capabilities.Container_Support (Audiolib.WAV) = Audiolib.Capabilities.Verified, "support");
   Reader.Open_Memory (Wav, Status);
   Require (Status = Audiolib.Ok, "open: " & Audiolib.Status_Image (Status));
   declare
      Info : constant Audiolib.Descriptions.Description := Reader.Description;
   begin
      Require (Info.Sample_Rate = 8_000 and then Info.Channels = 1 and then Info.Total_Frames = 2, "describe");
   end;
   Reader.Read (Buffer, 10, Status);
   Require (Status = Audiolib.Ok and then Buffer.Frames = 2 and then Buffer.Integer_Sample (1, 1) = -2, "read");
   declare
      Bytes : Audiolib.Byte_Array (1 .. 8);
   begin
      Buffer.Interleave (Audiolib.Buffers.Float_32, Bytes);
      Require (Bytes (5 .. 8) = [0, 0, 16#80#, 16#B8#], "interleave");  --  -2 ** -14
   end;
   Reader.Close;
   Source.Set (Wav);
   Reader.Open (Source'Unchecked_Access, Status);
   Require (Status = Audiolib.Ok, "open a caller source");
   Reader.Seek (1, Status);
   Reader.Read (Buffer, 10, Status);
   Require (Status = Audiolib.Ok and then Buffer.Frames = 1, "seek");
   declare
      Config : Audiolib.Decoders.Configuration;
      Diags  : Audiolib.Diagnostics.Diagnostic_List;
      Dec    : Audiolib.Decoders.Decoder;
      Layout : constant Audiolib.PCM_Layouts.Layout := (others => <>);
   begin
      Audiolib.Decoders.From_Container ("sowt", [1 .. 0 => 0], 8_000, 1, 16, Config, Diags, Status);
      Require (Status = Audiolib.Ok and then Audiolib.PCM_Layouts.Valid (Layout), "configuration");
      Dec.Configure (Config, Status);
      Dec.Decode ([16#FF#, 16#7F#], Buffer, Status);
      Require (Status = Audiolib.Ok and then Buffer.Integer_Sample (1, 0) = 32_767, "packet");
   end;
   Ada.Text_IO.Put_Line ("public_api_smoke: all public packages usable");
end Public_Api_Smoke;
