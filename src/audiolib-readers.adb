with Ada.Unchecked_Deallocation;
with Audiolib.Formats;
with Audiolib.Internal.Optional_Formats;
with Audiolib.Internal.Containers.AC3;
with Audiolib.Internal.Containers.ADTS;
with Audiolib.Internal.Containers.AMR;
with Audiolib.Internal.Containers.CAF.AIFF;
with Audiolib.Internal.Containers.CAF.AU;
with Audiolib.Internal.Containers.DTS;
with Audiolib.Internal.Containers.FLAC;
with Audiolib.Internal.Containers.MLP;
with Audiolib.Internal.Containers.MP4;
with Audiolib.Internal.Containers.MPEG_Audio;
with Audiolib.Internal.Containers.Ogg;
with Audiolib.Internal.Containers.TTA;
with Audiolib.Internal.Containers.WAV;
with Audiolib.Internal.Containers.WavPack;

package body Audiolib.Readers is

   package D renames Audiolib.Diagnostics;

   procedure Free is new Ada.Unchecked_Deallocation
     (Internal.Containers.Container_Reader'Class, Internal.Containers.Reader_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Sources.Memory_Source, Owned_Memory_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Sources.File_Source, Owned_File_Access);

   procedure Release (Item : in out Reader) is
   begin
      Free (Item.Impl);
      Free (Item.Memory);
      Free (Item.File);
      Item.Open_Now := False;
   end Release;

   procedure Start (Item : in out Reader; Source : not null Sources.Source_Access; Bounds : Limits.Limits;
                    Status : out Status_Code) is
      Kind  : Container_Kind;
      Start : Byte_Count;
   begin
      Item.Info := (others => <>);
      if not Limits.Valid (Bounds) then
         D.Add (Item.Diags, D.Generic_Limit, D.Error, "the limit set is invalid");
         Status := Invalid_Argument;
         return;
      end if;
      if Source.Size_Known and then Source.Size > Bounds.Max_Input_Bytes then
         D.Add (Item.Diags, D.Source_Too_Large, D.Error, "the source exceeds Max_Input_Bytes");
         Status := Over_Limit;
         return;
      end if;
      Formats.Detect_Source (Source.all, Kind, Start, Status);
      if Status /= Ok then
         D.Add (Item.Diags, D.Source_Read_Failed, D.Error, "the source failed");
         return;
      end if;
      Item.Info.Container := Kind;
      case Kind is
         when WAV | RF64 | Wave64 =>
            Item.Impl := new Internal.Containers.WAV.WAV_Reader;
         when FLAC_Stream =>
            Item.Impl := new Internal.Containers.FLAC.FLAC_Reader;
         when Ogg =>
            Item.Impl := new Internal.Containers.Ogg.Ogg_Reader;
         when AMR_File =>
            Item.Impl := new Internal.Containers.AMR.AMR_Reader;
         when ADTS =>
            Item.Impl := new Internal.Containers.ADTS.ADTS_Reader;
         when AC3_Stream =>
            Item.Impl := new Internal.Containers.AC3.AC3_Reader;
         when CAF =>
            Item.Impl := new Internal.Containers.CAF.CAF_Reader;
         when DTS_Stream =>
            Item.Impl := new Internal.Containers.DTS.DTS_Reader;
         when MP4_File =>
            Item.Impl := new Internal.Containers.MP4.MP4_Reader;
         when MP3_Stream =>
            Item.Impl := new Internal.Containers.MPEG_Audio.MPEG_Reader;
         when Unknown_Container =>
            D.Add (Item.Diags, D.Detect_Need_More, D.Error, "no known container signature");
            Status := Unknown_Format;
            return;
         when AIFF =>
            Item.Impl := new Internal.Containers.CAF.AIFF.AIFF_Reader;
         when AU =>
            Item.Impl := new Internal.Containers.CAF.AU.AU_Reader;
         when TTA_File =>
            Item.Impl := new Internal.Containers.TTA.TTA_Reader;
         when MLP_Stream =>
            Item.Impl := new Internal.Containers.MLP.MLP_Reader;
         when WavPack_File =>
            Item.Impl := new Internal.Containers.WavPack.WavPack_Reader;
      end case;
      Item.Impl.Open (Source, Start, Bounds, Item.Info, Item.Diags, Status);
      if Status = Ok and then Internal.Optional_Formats.Left_Out (Item.Info.Codec) then
         Internal.Optional_Formats.Refuse (Item.Info.Codec, Item.Diags, Status);
      end if;
      if Status = Ok then
         Item.Open_Now := True;
      end if;
   end Start;

   procedure Open
     (Item   : in out Reader;
      Source : not null Sources.Source_Access;
      Status : out Status_Code;
      Bounds : Limits.Limits := Limits.Default) is
   begin
      Release (Item);
      Item.Diags := D.Empty;
      Start (Item, Source, Bounds, Status);
      if Status /= Ok then
         Free (Item.Impl);
      end if;
   end Open;

   procedure Open_File
     (Item   : in out Reader;
      Name   : String;
      Status : out Status_Code;
      Bounds : Limits.Limits := Limits.Default) is
   begin
      Release (Item);
      Item.Diags := D.Empty;
      Item.Info := (others => <>);
      Item.File := new Sources.File_Source;
      Item.File.Open (Name, Status);
      if Status /= Ok then
         D.Add (Item.Diags, D.Source_Open_Failed, D.Error, "the file cannot be opened");
         Release (Item);
         return;
      end if;
      Start (Item, Sources.Source_Access (Item.File), Bounds, Status);
      if Status /= Ok then
         Release (Item);
      end if;
   end Open_File;

   procedure Open_Memory
     (Item   : in out Reader;
      Data   : Byte_Array;
      Status : out Status_Code;
      Bounds : Limits.Limits := Limits.Default) is
   begin
      Release (Item);
      Item.Diags := D.Empty;
      Item.Info := (others => <>);
      Item.Memory := new Sources.Memory_Source;
      Item.Memory.Set (Data);
      Start (Item, Sources.Source_Access (Item.Memory), Bounds, Status);
      if Status /= Ok then
         Release (Item);
      end if;
   end Open_Memory;

   function Is_Open (Item : Reader) return Boolean is (Item.Open_Now);

   function Description (Item : Reader) return Descriptions.Description is (Item.Info);

   procedure Read
     (Item       : in out Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Status     : out Status_Code) is
   begin
      Item.Diags := D.Empty;
      if not Item.Open_Now then
         Into.Clear;
         Status := Invalid_State;
         return;
      end if;
      Item.Impl.Read (Into, Max_Frames, Item.Diags, Status);
   end Read;

   procedure Seek (Item : in out Reader; Frame : Frame_Count; Status : out Status_Code) is
   begin
      Item.Diags := D.Empty;
      if not Item.Open_Now then
         Status := Invalid_State;
         return;
      elsif not Item.Info.Seekable then
         Status := Not_Seekable;
         return;
      end if;
      Item.Impl.Seek (Frame, Item.Diags, Status);
   end Seek;

   function Position (Item : Reader) return Frame_Count is
     (if Item.Open_Now then Item.Impl.Position else 0);

   function Diagnostics (Item : Reader) return Audiolib.Diagnostics.Diagnostic_List is (Item.Diags);

   procedure Close (Item : in out Reader) is
   begin
      Release (Item);
      Item.Diags := D.Empty;
   end Close;

   overriding procedure Finalize (Item : in out Reader) is
   begin
      Release (Item);
   end Finalize;

end Audiolib.Readers;
