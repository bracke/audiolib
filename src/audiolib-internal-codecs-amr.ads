with Audiolib.Internal.AMR_Narrowband;
with Audiolib.Internal.AMR_Wideband;

--  Packet-level AMR, narrowband and wideband. A packet holds frames as files and 3GP tracks store them (RFC 4867
--  section 5.3): a byte with the kind of the frame, then its bits; with several channels a frame of each in turn.
package Audiolib.Internal.Codecs.AMR is

   use type Byte;

   --  The most channels there are positions for (RFC 3551 section 4.1).
   Max_Channels : constant := 6;

   --  The most sample times (one frame of every channel) a packet may hold: five seconds.
   Max_Blocks : constant := 256;

   --  What the byte before a frame states.
   subtype Frame_Kind is Natural range 0 .. 15;

   --  The kind of the frame behind a header byte.
   function Kind_Of (Header : Byte) return Frame_Kind is (Natural (Header / 8 mod 16));

   --  Whether files may hold a kind: the others are reserved, and nothing tells their length.
   function Is_Defined (Wide : Boolean; Kind : Frame_Kind) return Boolean is
     (if Wide then Kind not in 10 .. 13 else Kind not in 9 .. 14);

   --  The bytes of a frame with its header byte.
   function Stored_Bytes (Wide : Boolean; Kind : Frame_Kind) return Positive is
     (1 + (if Wide then AMR_Wideband.Frame_Bytes (Kind) else AMR_Narrowband.Frame_Bytes (Kind)));

   --  The samples of a frame, and how many there are in a second.
   function Frame_Samples (Wide : Boolean) return Positive is
     (if Wide then AMR_Wideband.Frame_Samples else AMR_Narrowband.Frame_Samples);
   function Sample_Rate (Wide : Boolean) return Positive is (50 * Frame_Samples (Wide));

   --  The frames decoded before the target of a seek: after them, speech is as if the whole stream had been decoded.
   History : constant := 100;

   --  How many sample times a packet holds, or 0 when it is damaged, empty or too long.
   function Blocks_Of (Packet : Byte_Array; Wide : Boolean; Channels : Channel_Count) return Natural;

   --  The decoder.
   type AMR_Decoder is new Packet_Decoder with private;

   overriding procedure Configure
     (Item   : in out AMR_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Decode
     (Item   : in out AMR_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   overriding procedure Reset (Item : in out AMR_Decoder);

   overriding procedure Pass (Item : in out AMR_Decoder; Frames : Frame_Count);

private

   type Narrow_States is array (Channel_Index range <>) of AMR_Narrowband.State;
   type Narrow_Access is access Narrow_States;
   type Wide_States is array (Channel_Index range <>) of AMR_Wideband.State;
   type Wide_Access is access Wide_States;

   --  One of the two holds a state for each channel.
   type AMR_Decoder is new Packet_Decoder with record
      Wide     : Boolean := False;
      Channels : Channel_Count := 0;
      Narrow   : Narrow_Access;
      Broad    : Wide_Access;
   end record;

   overriding procedure Finalize (Item : in out AMR_Decoder);

end Audiolib.Internal.Codecs.AMR;
