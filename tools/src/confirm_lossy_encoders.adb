with Ada.Command_Line;
with Ada.Containers.Indefinite_Vectors;
with Ada.Containers.Vectors;
with Ada.Directories;
with Ada.Numerics.Long_Elementary_Functions;
with Ada.Text_IO;
with Ada.Unchecked_Conversion;
with Interfaces;
with Project_Tools.Processes;
with Audiolib;
with Audiolib.Buffers;
with Audiolib.Decoders;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Encoders;
with Audiolib_Fixtures.Encoded;
with Audiolib_Fixtures.Ogg;
with Audiolib_Tool_Support;

--  Confirms the encoders of AAC, Vorbis and Opus with a decoder that is not the project's (M26-01): FFmpeg decodes
--  their streams, which must give what audiolib decodes, and as many samples as went in. The rates are high enough that
--  AAC holds no noise that each decoder makes for itself. Run by hand when the encoders change; neither the tests nor
--  check_all need FFmpeg.
procedure Confirm_Lossy_Encoders is
   use Ada.Numerics.Long_Elementary_Functions;
   use Audiolib;
   use type Byte;
   use type Byte_Offset;
   use type Byte_Array;
   use type Interfaces.Integer_64;
   use type Interfaces.Unsigned_32;
   package Desc renames Audiolib.Descriptions;
   package Enc renames Audiolib.Encoders;
   package Sounds renames Audiolib_Fixtures.Encoded;
   package Processes renames Project_Tools.Processes;

   package Packet_Lists is new Ada.Containers.Indefinite_Vectors (Positive, Byte_Array);
   package Number_Lists is new Ada.Containers.Vectors (Positive, Natural);
   package Sample_Lists is new Ada.Containers.Vectors (Natural, Long_Float);

   Folder   : constant String := Audiolib_Tool_Support.Root & "/tests/obj/confirm_encoders";
   Failures : Natural := 0;
   Checked  : Natural := 0;

   --  A block of AAC in an ADTS frame.
   function ADTS (Setup, Packet : Byte_Array) return Byte_Array is
      Size  : constant Natural := Packet'Length + 7;
      First : constant Byte := Setup (Setup'First);
      Next  : constant Byte := Setup (Setup'First + 1);
      Rate  : constant Byte := (First and 7) * 2 + Next / 128;
      Form  : constant Byte := (Next / 8) and 15;
   begin
      return Byte_Array'([16#FF#, 16#F1#, 64 + Rate * 4 + Form / 4, (Form and 3) * 64 + Byte (Size / 2_048),
                          Byte (Size / 8 mod 256), Byte (Size mod 8 * 32 + 31), 16#FC#]) & Packet;
   end ADTS;

   --  The stream as a file of its own.
   function File_Of (Codec : Codec_Id; Setup : Byte_Array; Packets : Packet_Lists.Vector; Frames : Number_Lists.Vector;
                     Total : Natural) return Byte_Array
   is
      Ogg     : Audiolib_Fixtures.Ogg.Writer;
      Granule : Interfaces.Integer_64 := 0;
      Size    : Byte_Offset := 0;
   begin
      if Codec = Audiolib.AAC then
         for Packet of Packets loop
            Size := Size + Packet'Length + 7;
         end loop;
         return Result : Byte_Array (1 .. Size) do
            Size := 0;
            for Packet of Packets loop
               Result (Size + 1 .. Size + Packet'Length + 7) := ADTS (Setup, Packet);
               Size := Size + Packet'Length + 7;
            end loop;
         end return;
      end if;
      Ogg.Start (7);
      if Codec = Audiolib.Opus then
         Ogg.Packet (Setup, 0, True);
         Ogg.Packet ([79, 112, 117, 115, 84, 97, 103, 115, 1, 0, 0, 0, 97, 0, 0, 0, 0], 0, True);
      else
         declare
            At_Byte : Byte_Offset := Setup'First + 1;
            Sizes   : array (1 .. 2) of Byte_Offset := [0, 0];
         begin
            for Size of Sizes loop
               loop
                  Size := Size + Byte_Offset (Setup (At_Byte));
                  At_Byte := At_Byte + 1;
                  exit when Setup (At_Byte - 1) < 255;
               end loop;
            end loop;
            Ogg.Packet (Setup (At_Byte .. At_Byte + Sizes (1) - 1), 0, True);
            Ogg.Packet (Setup (At_Byte + Sizes (1) .. At_Byte + Sizes (1) + Sizes (2) - 1), 0);
            Ogg.Packet (Setup (At_Byte + Sizes (1) + Sizes (2) .. Setup'Last), 0, True);
         end;
      end if;
      for K in 1 .. Packets.Last_Index loop
         Granule := Interfaces.Integer_64'Min
           (Granule + Interfaces.Integer_64 (Frames.Element (K)), Interfaces.Integer_64 (Total));
         Ogg.Packet (Packets (K), Granule);
      end loop;
      Ogg.Finish;
      return Audiolib_Fixtures.Ogg.Join (Ogg.Pages);
   end File_Of;

   --  What FFmpeg decodes: 32-bit floating point.
   function By_FFmpeg (Path : String) return Byte_Array is
      Args : Processes.Argument_Vectors.Vector;
      Raw  : constant String := Folder & "/decoded.raw";

      procedure Add (Value : String) is
      begin
         Args.Append (Processes.Argument (Value));
      end Add;
   begin
      Add ("-nostdin"); Add ("-loglevel"); Add ("error"); Add ("-xerror"); Add ("-y"); Add ("-i"); Add (Path);
      Add ("-f"); Add ("f32le"); Add ("-c:a"); Add ("pcm_f32le"); Add (Raw);
      if Processes.Run_Status ("decode " & Path, Folder, Processes.Locate_Command ("ffmpeg"), Args) /= 0 then
         return [1 .. 0 => 0];
      end if;
      return Audiolib_Tool_Support.Read_Bytes (Raw);
   end By_FFmpeg;

   function To_Float is new Ada.Unchecked_Conversion (Interfaces.Unsigned_32, Interfaces.IEEE_Float_32);

   procedure Try (Want : Enc.Settings; Kind : Sounds.Sound_Kind) is
      Name    : constant String :=
        Codec_Image (Want.Codec) & Want.Sample_Rate'Image & " Hz" & Want.Channels'Image & " ch"
        & Want.Bit_Rate'Image & " " & Want.Effort'Image & " " & Kind'Image;
      Length  : constant Positive := 3 * Want.Sample_Rate + 77;
      Rate    : constant Positive := (if Want.Codec = Audiolib.Opus then 48_000 else Want.Sample_Rate);
      Total   : constant Positive := Positive
        ((Long_Long_Integer (Length) * Long_Long_Integer (Rate) + Long_Long_Integer (Want.Sample_Rate) - 1)
         / Long_Long_Integer (Want.Sample_Rate));
      Coder   : Enc.Encoder;
      Decoder : Audiolib.Decoders.Decoder;
      Config  : Audiolib.Decoders.Configuration;
      Diags   : Audiolib.Diagnostics.Diagnostic_List;
      Sound   : Audiolib.Buffers.Buffer;
      Back    : Audiolib.Buffers.Buffer;
      Packets : Packet_Lists.Vector;
      Frames  : Number_Lists.Vector;
      Mine    : Sample_Lists.Vector;                              --  interleaved in the order of WAVE
      Rank    : array (1 .. Want.Channels) of Positive;
      Status  : Status_Code;

      --  Where FFmpeg puts a channel. It takes the front pairs of an AAC stream with channel configuration 7 for front
      --  and side channels.
      function Place (C : Positive) return Natural is
         Position : constant Desc.Speaker_Position := Decoder.Description.Positions (C);
      begin
         return Desc.Speaker_Position'Pos
           (if Want.Codec /= Audiolib.AAC or else Want.Channels /= 8 then Position
            else (case Position is
                     when Desc.Front_Left_Of_Center  => Desc.Front_Left,
                     when Desc.Front_Right_Of_Center => Desc.Front_Right,
                     when Desc.Front_Left            => Desc.Side_Left,
                     when Desc.Front_Right           => Desc.Side_Right,
                     when others                     => Position));
      end Place;

      procedure Receive (Packet : Byte_Array; Count : Natural) is
      begin
         Packets.Append (Packet);
         Frames.Append (Count);
      end Receive;

      procedure Fail (Message : String) is
      begin
         Ada.Text_IO.Put_Line ("confirm_lossy_encoders: " & Name & ": " & Message);
         Failures := Failures + 1;
      end Fail;
   begin
      Checked := Checked + 1;
      Coder.Configure (Want, Status);
      if Status /= Ok then
         Fail ("not configured, " & Status_Image (Status));
         return;
      end if;
      Sounds.Fill (Sound, Kind, Want.Channels, 16, 0, Length);
      Coder.Encode (Sound, Receive'Access, Status);
      Coder.Finish (Receive'Access, Status);
      Audiolib.Decoders.From_Container
        ((case Want.Codec is
             when Audiolib.AAC => "A_AAC", when Audiolib.Vorbis => "A_VORBIS", when others => "A_OPUS"),
         Coder.Setup, Rate, Want.Channels, 0, Config, Diags, Status);
      Decoder.Configure (Config, Status);
      if Status /= Ok then
         Fail ("not decoded, " & Status_Image (Status));
         return;
      end if;
      for C in Rank'Range loop
         Rank (C) := 1;
         for D in Rank'Range loop
            if Place (D) < Place (C) then
               Rank (C) := Rank (C) + 1;
            end if;
         end loop;
      end loop;
      for Packet of Packets loop
         Decoder.Decode (Packet, Back, Status);
         if Status /= Ok then
            Fail ("a packet is not decoded, " & Status_Image (Status));
            return;
         end if;
         for N in 0 .. Back.Frames - 1 loop
            for R in Rank'Range loop
               for C in Rank'Range loop
                  if Rank (C) = R then
                     Mine.Append (Back.Normalised_Sample (C, N));
                  end if;
               end loop;
            end loop;
         end loop;
      end loop;
      declare
         Path   : constant String := Folder & (if Want.Codec = Audiolib.AAC then "/stream.aac" else "/stream.ogg");
         Lead   : constant Natural := Coder.Lead_In * Want.Channels;
         Skip   : constant Natural := (if Want.Codec = Audiolib.AAC then Lead else 0);   --  ADTS cannot tell of it
         Need   : constant Natural := Total * Want.Channels;
         Apart  : Long_Float := 0.0;
         Loud   : Long_Float := 1.0E-9;
         Theirs : Long_Float;
         Bits   : Interfaces.Unsigned_32;
      begin
         Audiolib_Tool_Support.Write_Bytes
           (Path, File_Of (Want.Codec, Coder.Setup, Packets, Frames, Coder.Lead_In + Total));
         declare
            Raw : constant Byte_Array := By_FFmpeg (Path);
         begin
            if Raw'Length = 0 then
               Fail ("FFmpeg refuses the stream");
               return;
            elsif Raw'Length / 4 - Skip < Need
              or else (Want.Codec /= Audiolib.AAC and then Raw'Length / 4 /= Need)
              or else Natural (Mine.Length) < Lead + Need
            then
               Fail ("FFmpeg gives" & Natural'Image (Raw'Length / 4 - Skip) & " samples, not" & Need'Image);
               return;
            end if;
            for K in 0 .. Need - 1 loop
               Bits := 0;
               for B in reverse Byte_Offset range 0 .. 3 loop
                  Bits := Bits * 256 + Interfaces.Unsigned_32 (Raw (Raw'First + 4 * Byte_Offset (K + Skip) + B));
               end loop;
               Theirs := Long_Float (To_Float (Bits));
               Apart := Apart + (Theirs - Mine (Lead + K)) ** 2;
               Loud := Loud + Theirs ** 2;
            end loop;
         end;
         Apart := 10.0 * Log (Loud / Long_Float'Max (Apart, 1.0E-15), 10.0);
         Ada.Text_IO.Put_Line (Name & ": the decoders differ by -" & Integer'Image (Integer (Apart)) & " dB");
         --  Single precision, and in Opus rounded tables, keep FFmpeg from giving the very same.
         if Apart < 70.0 then
            Fail ("FFmpeg decodes something else");
         end if;
      end;
   end Try;

   type Codec_List is array (Positive range <>) of Codec_Id;
   type Rate_List is array (Positive range <>) of Positive;
begin
   Ada.Directories.Create_Path (Folder);
   for Kind in Sounds.Tones .. Sounds.Noise loop
      for Codec of Codec_List'(Audiolib.AAC, Audiolib.Vorbis, Audiolib.Opus) loop
         for Channels in 1 .. 8 loop
            if Codec /= Audiolib.AAC or else Channels /= 7 then
               Try ((Codec => Codec, Channels => Channels, Bit_Rate => 64_000 * Channels, others => <>), Kind);
            end if;
         end loop;
         for Effort in Enc.Effort_Level loop
            Try ((Codec => Codec, Effort => Effort, Bit_Rate => 160_000, others => <>), Kind);
         end loop;
         for Rate of Rate_List'(8_000, 16_000, 22_050, 32_000, 44_100, 96_000) loop
            Try ((Codec => Codec, Sample_Rate => Rate, Bit_Rate => (if Rate = 8_000 then 0 else 120_000), others => <>),
                 Kind);
         end loop;
      end loop;
   end loop;
   Ada.Text_IO.Put_Line ("confirm_lossy_encoders:" & Checked'Image & " streams," & Failures'Image & " failures");
   if Failures > 0 then
      Ada.Command_Line.Set_Exit_Status (Ada.Command_Line.Failure);
   end if;
end Confirm_Lossy_Encoders;
