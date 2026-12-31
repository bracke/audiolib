with Ada.Unchecked_Deallocation;

package body Audiolib.Internal.Encoders.Opus is

   use type Byte_Array;
   use type Byte_Offset;

   Frame   : constant := CELT.Frame_Size;
   Overlap : constant := 120;
   Room    : constant := 32_768;

   Largest : constant := Internal.Opus.Max_Frame_Bytes;

   procedure Free is new Ada.Unchecked_Deallocation (Real_Array, Real_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Channel_Records, Channel_Records_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Stream_Records, Stream_Records_Access);

   overriding procedure Finalize (Item : in out Opus_Encoder) is
   begin
      if Item.Channels /= null then
         for C of Item.Channels.all loop
            Free (C.Sound);
         end loop;
         Free (Item.Channels);
      end if;
      Free (Item.Streams);
   end Finalize;

   overriding procedure Configure (Item : in out Opus_Encoder; Want : Plan) is
      Per_Channel : constant Natural := Want.Bit_Rate / Want.Channels;

      --  The streams of RFC 7845 §5.1.1.2, those of two channels first.
      type Pair is record
         First, Second : Channel_Count;
      end record;
      type Pair_List is array (Positive range <>) of Pair;
      Pairs : constant Pair_List :=
        (case Want.Channels is
            when 1 => [(1, 0)],
            when 2 => [(1, 2)],
            when 3 => [(1, 3), (2, 0)],
            when 4 => [(1, 2), (3, 4)],
            when 5 => [(1, 3), (4, 5), (2, 0)],
            when 6 => [(1, 3), (4, 5), (2, 0), (6, 0)],
            when 7 => [(1, 3), (4, 5), (6, 0), (2, 0), (7, 0)],
            when others => [(1, 3), (4, 5), (6, 7), (2, 0), (8, 0)]);
   begin
      Finalize (Item);
      Item.Want := Want;
      Item.Stop :=
        (if Per_Channel < 12_000 or else Want.Sample_Rate <= 8_000 then 13
         elsif Per_Channel < 20_000 or else Want.Sample_Rate <= 16_000 then 17
         elsif Per_Channel < 28_000 or else Want.Sample_Rate <= 24_000 then 19 else 21);
      Item.Channels := new Channel_Records (1 .. Want.Channels);
      for C of Item.Channels.all loop
         C.Sound := new Real_Array'(0 .. Room - 1 => 0.0);
         Resampling.Start (C.Rate, Want.Sample_Rate, 48_000);
      end loop;
      Item.Streams := new Stream_Records (Pairs'Range);
      for S in Pairs'Range loop
         Item.Streams (S).First := Pairs (S).First;
         Item.Streams (S).Second := Pairs (S).Second;
         CELT.Start (Item.Streams (S).State, (if Pairs (S).Second > 0 then 2 else 1), Item.Stop, Want.Effort /= Fast);
      end loop;
      Item.Filled := 0;
      Item.Given := 0;
      Item.Written := 0;
      Item.Settled := 0;
      Item.Saved := 0.0;
      Item.Factor := 0.0;
   end Configure;

   overriding function Setup (Item : Opus_Encoder) return Byte_Array is
      Channels : constant Channel_Count := Item.Want.Channels;
      Rate     : constant Natural := Item.Want.Sample_Rate;
      Signature : constant String := "OpusHead";
      Common   : Byte_Array (0 .. 18) := [others => 0];
      Coupled  : Natural := 0;
      Extra    : Byte_Array (0 .. Byte_Offset (Channels) + 1) := [others => 0];
   begin
      for K in Signature'Range loop
         Common (Byte_Offset (K - 1)) := Character'Pos (Signature (K));
      end loop;
      Common (8) := 1;
      Common (9) := Byte (Channels);
      Common (10) := Byte (Lead_In (Item));
      for K in 0 .. 3 loop
         Common (12 + Byte_Offset (K)) := Byte (Rate / 256 ** K mod 256);
      end loop;
      if Channels <= 2 then
         return Common;
      end if;
      Common (18) := 1;
      for S in Item.Streams'Range loop
         declare
            One : Stream_Record renames Item.Streams (S);
         begin
            if One.Second > 0 then
               Extra (Byte_Offset (One.First) + 1) := Byte (2 * Coupled);
               Extra (Byte_Offset (One.Second) + 1) := Byte (2 * Coupled + 1);
               Coupled := Coupled + 1;
            else
               Extra (Byte_Offset (One.First) + 1) := Byte (Coupled + S - 1);
            end if;
         end;
      end loop;
      Extra (0) := Byte (Item.Streams'Length);
      Extra (1) := Byte (Coupled);
      return Common & Extra;
   end Setup;

   overriding function Coded_Frames (Item : Opus_Encoder; Count : Frame_Count) return Frame_Count is
     (Frame_Count (Resampling.Converted (Item.Channels (1).Rate, Long_Long_Integer (Count))));

   --  Add samples of every channel at their own rate, all given by Value.
   procedure Add
     (Item : in out Opus_Encoder; Count : Positive;
      Value : not null access function (Channel : Channel_Index; K : Natural) return Long_Float)
   is
      Input : Real_Array (0 .. Count - 1);
      Last  : Integer := Item.Filled - 1;
   begin
      for C in Item.Channels'Range loop
         for K in Input'Range loop
            Input (K) := Value (C, K);
         end loop;
         Resampling.Convert (Item.Channels (C).Rate, Input, Item.Channels (C).Sound (Item.Filled .. Room - 1), Last);
      end loop;
      Item.Filled := Last + 1;
   end Add;

   overriding procedure Encode
     (Item   : in out Opus_Encoder;
      Input  : Channel_Rooms;
      Frames : Positive;
      Output : in out Bit_Writers.Writer)
   is
      pragma Unreferenced (Output);
      function Sample (Channel : Channel_Index; K : Natural) return Long_Float is (Input (Channel).Values (K));
   begin
      Add (Item, Frames, Sample'Access);
      Item.Given := Item.Given + Long_Long_Integer (Frames);
   end Encode;

   --  Analyse and write the first frame of what is collected.
   procedure Encode_Frame (Item : in out Opus_Encoder; Output : in out Bit_Writers.Writer) is
      Average : constant Long_Float := Long_Float (Item.Want.Bit_Rate) * Long_Float (Frame) / 48_000.0;
      Streams : Stream_Records renames Item.Streams.all;
      Sizes   : array (Streams'Range) of Positive := [others => 2];
      Attacks : array (Item.Channels'Range) of Boolean := [others => False];
      Quiet   : Boolean := True;
      Used    : Long_Float := 0.0;
      Low, High, Sum, Due : Long_Float;
      Middle  : Long_Float := 0.0;
      Sudden  : Boolean;
   begin
      for C in Item.Channels'Range loop
         for P in 0 .. Frame / Overlap - 1 loop
            Hearing.Follow (Item.Channels (C).Ear, Item.Channels (C).Sound (P * Overlap .. (P + 1) * Overlap - 1),
                            Sudden);
            Attacks (C) := Attacks (C) or else Sudden;
         end loop;
      end loop;
      for S of Streams loop
         declare
            Two : constant Boolean := S.Second > 0;
            PCM : Samples (0 .. (if Two then 2 else 1) * Frame - 1);
         begin
            for K in 0 .. Frame - 1 loop
               PCM (K) := Float (Item.Channels (S.First).Sound (K));
               if Two then
                  PCM (Frame + K) := Float (Item.Channels (S.Second).Sound (K));
               end if;
            end loop;
            CELT.Analyse (S.State, PCM, Attacks (S.First) or else (Two and then Attacks (S.Second)), S.Found);
            Quiet := Quiet and then CELT.Is_Silent (S.Found);
         end;
      end loop;
      if not Quiet then
         --  The factor that would give this frame its due, and the running one that follows it.
         Due := Average * Long_Float'Max (0.7, Long_Float'Min (1.5, 1.0 + Item.Saved / (Average * 25.0)));
         Low := -12.0;
         High := 12.0;
         for Round in 1 .. 16 loop
            Middle := 0.5 * (Low + High);
            Sum := 0.0;
            for S of Streams loop
               if not CELT.Is_Silent (S.Found) then
                  Sum := Sum + CELT.Need (S.Found, Middle);
               end if;
            end loop;
            if Sum > Due then
               Low := Middle;
            else
               High := Middle;
            end if;
         end loop;
         Item.Factor := Item.Factor
           + (High - Item.Factor) * Long_Float'Max (0.03, 1.0 / Long_Float (Item.Settled + 1));
         Item.Settled := Natural'Min (Item.Settled + 1, 1_000);
         --  A frame can differ from its due, but not without bounds.
         Middle := Long_Float'Max (High - 0.6, Long_Float'Min (High + 0.8, Item.Factor));
         for S in Streams'Range loop
            if not CELT.Is_Silent (Streams (S).Found) then
               Sizes (S) := Integer'Max
                 (12, Integer'Min (Largest, Integer (CELT.Need (Streams (S).Found, Middle) / 8.0)));
            end if;
         end loop;
      end if;
      for S in Streams'Range loop
         declare
            Data  : Byte_Array (1 .. Byte_Offset (Sizes (S)));
            Kind  : constant Natural :=
              (case Item.Stop is when 13 => 19, when 17 => 23, when 19 => 27, when others => 31);
            Count : constant Natural := Sizes (S);
         begin
            Output.Put_Bytes ([Byte (8 * Kind + (if Streams (S).Second > 0 then 4 else 0))]);
            if S < Streams'Last then
               --  All but the last tell their length.
               if Count < 252 then
                  Output.Put_Bytes ([Byte (Count)]);
               else
                  Output.Put_Bytes ([Byte (252 + Count mod 4), Byte ((Count - 252 - Count mod 4) / 4)]);
               end if;
            end if;
            CELT.Encode (Streams (S).State, Streams (S).Found, Middle, Data);
            Output.Put_Bytes (Data);
            Used := Used + Long_Float (8 * (Count + 1));
         end;
      end loop;
      if not Quiet then
         Item.Saved := Long_Float'Max (-100.0 * Average, Long_Float'Min (100.0 * Average, Item.Saved + Average - Used));
      end if;
      for C of Item.Channels.all loop
         C.Sound (0 .. Item.Filled - Frame - 1) := C.Sound (Frame .. Item.Filled - 1);
      end loop;
      Item.Filled := Item.Filled - Frame;
      Item.Written := Item.Written + Frame;
   end Encode_Frame;

   overriding procedure Continue
     (Item : in out Opus_Encoder; Final : Boolean; Output : in out Bit_Writers.Writer; Done : out Boolean)
   is
      function Silence (Channel : Channel_Index; K : Natural) return Long_Float is
         pragma Unreferenced (Channel, K);
      begin
         return 0.0;
      end Silence;

      Wanted : Long_Long_Integer;
   begin
      Done := False;
      if Final then
         Wanted := Resampling.Converted (Item.Channels (1).Rate, Item.Given) + Long_Long_Integer (Lead_In (Item));
         if Item.Given = 0 or else Item.Written >= Wanted then
            Done := True;
            return;
         end if;
         while Item.Filled < Frame loop
            Add (Item, Portion, Silence'Access);
         end loop;
      elsif Item.Filled < Frame then
         Done := True;
         return;
      end if;
      Encode_Frame (Item, Output);
   end Continue;

end Audiolib.Internal.Encoders.Opus;
