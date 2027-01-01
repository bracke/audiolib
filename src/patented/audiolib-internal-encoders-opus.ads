with Audiolib.Internal.MDCT;
private with Audiolib.Internal.Encoders.Hearing;
private with Audiolib.Internal.Opus.CELT_Encoder;
private with Audiolib.Internal.Opus.CELT_Mode;
private with Audiolib.Internal.Resampling;

--  Opus, the reverse of Audiolib.Internal.Codecs.Opus: CELT in frames of 20 ms, pairs of channels in a stream of two.
--  The other coder of Opus, SILK for speech at low rates, is not written.
--
--  Opus always has 48000 samples a second; sound at other rates is converted first.
package Audiolib.Internal.Encoders.Opus is

   type Opus_Encoder is new Sound_Encoder with private;

   overriding procedure Configure (Item : in out Opus_Encoder; Want : Plan);

   --  Only collects the sound; the packets come from Continue.
   overriding procedure Encode
     (Item   : in out Opus_Encoder;
      Input  : Channel_Rooms;
      Frames : Positive;
      Output : in out Bit_Writers.Writer);

   overriding procedure Continue
     (Item : in out Opus_Encoder; Final : Boolean; Output : in out Bit_Writers.Writer; Done : out Boolean);

   --  The OpusHead packet.
   overriding function Setup (Item : Opus_Encoder) return Byte_Array;

   overriding function Packet_Frames (Item : Opus_Encoder) return Natural;
   overriding function Lead_In (Item : Opus_Encoder) return Natural;
   overriding function Coded_Frames (Item : Opus_Encoder; Count : Frame_Count) return Frame_Count;

   --  The sound that Encode takes at a time.
   Portion : constant := 960;

private

   subtype Real_Array is MDCT.Real_Array;
   type Real_Access is access Real_Array;

   package CELT renames Internal.Opus.CELT_Encoder;
   subtype Samples is Internal.Opus.CELT_Mode.Float_Array;

   type Channel_Record is record
      Rate  : Resampling.Converter;
      Ear   : Hearing.Listener;
      Sound : Real_Access := null;                 --  at 48 kHz, not yet encoded
   end record;
   type Channel_Records is array (Positive range <>) of Channel_Record;
   type Channel_Records_Access is access Channel_Records;

   --  A stream of one channel or two.
   type Stream_Record is record
      First, Second : Channel_Count := 0;
      State         : CELT.State;
      Found         : CELT.Analysis;
   end record;
   type Stream_Records is array (Positive range <>) of Stream_Record;
   type Stream_Records_Access is access Stream_Records;

   type Opus_Encoder is new Sound_Encoder with record
      Want         : Plan;
      Stop         : Positive := 21;               --  the bands that are coded
      Channels     : Channel_Records_Access := null;
      Streams      : Stream_Records_Access := null;
      Filled       : Natural := 0;                 --  samples in Sound
      Given        : Long_Long_Integer := 0;       --  sample frames received, at their own rate
      Written      : Long_Long_Integer := 0;       --  sample frames in packets
      Settled      : Natural := 0;                 --  packets with sound
      Factor       : Long_Float := 0.0;
      Saved        : Long_Float := 0.0;            --  bits below the average so far
   end record;

   overriding procedure Finalize (Item : in out Opus_Encoder);

   overriding function Packet_Frames (Item : Opus_Encoder) return Natural is (960);
   overriding function Lead_In (Item : Opus_Encoder) return Natural is (120);

end Audiolib.Internal.Encoders.Opus;
