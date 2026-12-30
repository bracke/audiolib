with GNAT.MD5;
with Interfaces;

--  FLAC (RFC 9639): frames of one block size with fixed and linear predictors, Rice-coded residuals in partitions,
--  and stereo decorrelation, within the streamable subset for the usual rates and block sizes.
package Audiolib.Internal.Encoders.FLAC is

   type FLAC_Encoder is new Sound_Encoder with private;

   overriding procedure Configure (Item : in out FLAC_Encoder; Want : Plan);

   overriding procedure Encode
     (Item   : in out FLAC_Encoder;
      Input  : Channel_Rooms;
      Frames : Positive;
      Output : in out Bit_Writers.Writer);

   --  "fLaC", STREAMINFO and, when the channels are not in FLAC's usual order, a comment that says what they are.
   --  Followed by the packets this is a FLAC file.
   overriding function Setup (Item : FLAC_Encoder) return Byte_Array;

   overriding function Packet_Frames (Item : FLAC_Encoder) return Natural;

private

   type Signal is array (Natural range <>) of Interfaces.Integer_64;
   type Signal_Access is access Signal;

   Max_Order : constant := 12;
   type Coefficients is array (1 .. Max_Order) of Interfaces.Integer_64;

   Max_Partition_Order : constant := 8;
   type Parameter_Array is array (0 .. 2 ** Max_Partition_Order - 1) of Natural range 0 .. 30;

   type Subframe_Kind is (Constant_Value, Verbatim, Fixed, Linear);

   --  How one channel of a frame is coded. Cost is in bits, never less than what it takes.
   type Subframe is record
      Kind            : Subframe_Kind := Verbatim;
      Wasted          : Natural := 0;
      Order           : Natural range 0 .. Max_Order := 0;
      Shift           : Natural range 0 .. 15 := 0;
      Weights         : Coefficients := [others => 0];
      Partition_Order : Natural range 0 .. Max_Partition_Order := 0;
      Parameters      : Parameter_Array := [others => 0];
      Cost            : Long_Long_Integer := Long_Long_Integer'Last;
   end record;

   type FLAC_Encoder is new Sound_Encoder with record
      Want       : Plan;
      Work       : Signal_Access := null;
      Residual   : Signal_Access := null;
      Window     : Values_Access := null;
      Digest     : GNAT.MD5.Context;
      Number     : Interfaces.Unsigned_64 := 0;
      Total      : Frame_Count := 0;
      Min_Frame  : Natural := 0;
      Max_Frame  : Natural := 0;
   end record;

   overriding procedure Finalize (Item : in out FLAC_Encoder);

   overriding function Packet_Frames (Item : FLAC_Encoder) return Natural is (Item.Want.Block_Frames);

end Audiolib.Internal.Encoders.FLAC;
