with Ada.Unchecked_Deallocation;
with Audiolib.Internal.Reads;

package body Audiolib.Internal.Opus.Multistream is

   use type Byte_Array;
   use type Byte_Offset;
   use type Packets.Violation;

   Head_Magic : constant Byte_Array := [16#4F#, 16#70#, 16#75#, 16#73#, 16#48#, 16#65#, 16#61#, 16#64#];
   Tags_Magic : constant Byte_Array := [16#4F#, 16#70#, 16#75#, 16#73#, 16#54#, 16#61#, 16#67#, 16#73#];

   procedure Free is new Ada.Unchecked_Deallocation (Elementary_Array, Elementary_Access);

   function Starts_With (Data, Prefix : Byte_Array) return Boolean is
     (Data'Length >= Prefix'Length and then Data (Data'First .. Data'First + Prefix'Length - 1) = Prefix);

   function Is_Head (Data : Byte_Array) return Boolean is (Starts_With (Data, Head_Magic));
   function Is_Tags (Data : Byte_Array) return Boolean is (Starts_With (Data, Tags_Magic));

   procedure Parse_Head (Data : Byte_Array; Head : out Head_Info; Problem : out Head_Problem) is
      function At_Byte (Offset : Natural) return Natural is (Natural (Data (Data'First + Byte_Offset (Offset))));
   begin
      Head := (others => <>);
      if not Is_Head (Data) then
         Problem := Bad_Signature;
         return;
      elsif Data'Length < 19 then
         Problem := Too_Short;
         return;
      end if;
      Head.Version := At_Byte (8);
      if Head.Version >= 16 then
         Problem := Unsupported_Version;
         return;
      end if;
      Head.Channels := At_Byte (9);
      Head.Pre_Skip := Natural (Reads.U16_LE (Data, 10));
      Head.Input_Rate := Long_Long_Integer (Reads.U32_LE (Data, 12));
      declare
         Raw : constant Natural := Natural (Reads.U16_LE (Data, 16));
      begin
         Head.Gain := (if Raw >= 32_768 then Raw - 65_536 else Raw);
      end;
      Head.Family := At_Byte (18);
      if Head.Channels = 0 then
         Problem := No_Channels;
         return;
      end if;
      if Head.Family = 0 then
         if Head.Channels > 2 then
            Problem := Bad_Family_Channels;
            return;
         end if;
         Head.Streams := 1;
         Head.Coupled := Head.Channels - 1;
         Head.Mapping (1) := 0;
         Head.Mapping (2) := 1;
         Head.Length := 19;
         Problem := No_Problem;
         return;
      end if;
      if Head.Family = 1 and then Head.Channels > 8 then
         Problem := Bad_Family_Channels;
         return;
      elsif Data'Length < 21 + Head.Channels then
         Problem := Too_Short;
         return;
      end if;
      Head.Streams := At_Byte (19);
      Head.Coupled := At_Byte (20);
      if Head.Streams = 0 then
         Problem := No_Streams;
         return;
      elsif Head.Coupled > Head.Streams then
         Problem := Bad_Coupled;
         return;
      elsif Head.Streams + Head.Coupled > 255 then
         Problem := Too_Many_Decoded;
         return;
      end if;
      for C in 1 .. Head.Channels loop
         Head.Mapping (C) := At_Byte (20 + C);
         if Head.Mapping (C) /= Silent and then Head.Mapping (C) >= Head.Streams + Head.Coupled then
            Problem := Bad_Mapping;
            return;
         end if;
      end loop;
      Head.Length := 21 + Head.Channels;
      Problem := No_Problem;
   end Parse_Head;

   function Duration (Head : Head_Info; Data : Byte_Array) return Natural is
      Info    : Packets.Packet_Info;
      Problem : Packets.Violation;
   begin
      if Data'Length = 0 then
         return 0;
      end if;
      Packets.Parse (Data, Head.Streams > 1, Info, Problem);
      if Problem /= Packets.None or else Info.Count * Info.TOC.Samples > Max_Packet_Samples then
         return 0;
      end if;
      return Info.Count * Info.TOC.Samples;
   end Duration;

   function Memory (Head : Head_Info) return Byte_Count is
     (Byte_Count (Head.Streams) * Byte_Count (Elementary.Decoder'Size / 8) + Byte_Count (Decoder'Size / 8));

   overriding procedure Finalize (D : in out Decoder) is
   begin
      Free (D.Streams);
   end Finalize;

   procedure Initialize (D : in out Decoder; Head : Head_Info) is
   begin
      Free (D.Streams);
      D.Head := Head;
      D.Streams := new Elementary_Array (1 .. Head.Streams);
      for S in 1 .. Head.Streams loop
         Elementary.Initialize (D.Streams (S), (if S <= Head.Coupled then 2 else 1));
      end loop;
   end Initialize;

   procedure Reset (D : in out Decoder) is
   begin
      if D.Streams /= null then
         for S of D.Streams.all loop
            Elementary.Reset (S);
         end loop;
      end if;
   end Reset;

   procedure Decode
     (D       : in out Decoder;
      Packet  : Byte_Array;
      PCM     : out Float_Array;
      Samples : out Natural;
      Status  : out Decode_Status;
      Problem : out Packets.Violation)
   is
      Head     : Head_Info renames D.Head;
      C_Out    : constant Positive := Head.Channels;
      Pos      : Byte_Offset := Packet'First;
      Count    : Natural;
      Consumed : Natural;
      Result   : Elementary.Decode_Status;
      use type Elementary.Decode_Status;
   begin
      PCM := [others => 0.0];
      Samples := 0;
      Problem := Packets.None;
      Status := OK;
      if Packet'Length < 2 * Head.Streams - 1 then
         Problem := Packets.R1_Empty;
         Status := Invalid_Packet;
         return;
      end if;
      for S in 1 .. Head.Streams loop
         if Pos > Packet'Last then
            Problem := Packets.R1_Empty;
            Status := Invalid_Packet;
            Samples := 0;
            return;
         end if;
         Elementary.Decode
           (D.Streams (S), Packet (Pos .. Packet'Last), S /= Head.Streams, D.Buffer, Count, Consumed, Result,
            Problem);
         if Result = Elementary.Buffer_Too_Small then
            Status := Too_Long;
            Samples := 0;
            return;
         elsif Result /= Elementary.OK then
            Status := Invalid_Packet;
            Samples := 0;
            return;
         elsif S > 1 and then Count /= Samples then
            Status := Duration_Mismatch;
            Samples := 0;
            return;
         end if;
         Samples := Count;
         Pos := Pos + Byte_Offset (Consumed);
         --  The output channels this stream feeds.
         for C in 1 .. C_Out loop
            declare
               M : constant Natural := Head.Mapping (C);
            begin
               if M /= Silent and then M < 2 * Head.Coupled and then M / 2 = S - 1 then
                  for I in 0 .. Count - 1 loop
                     PCM (PCM'First + I * C_Out + C - 1) := D.Buffer (2 * I + M mod 2);
                  end loop;
               elsif M /= Silent and then M >= 2 * Head.Coupled and then M - Head.Coupled = S - 1 then
                  for I in 0 .. Count - 1 loop
                     PCM (PCM'First + I * C_Out + C - 1) := D.Buffer (I);
                  end loop;
               end if;
            end;
         end loop;
      end loop;
   end Decode;

end Audiolib.Internal.Opus.Multistream;
