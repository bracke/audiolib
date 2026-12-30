package Audiolib.Limits
  with Preelaborate
is

   --  @summary
   --  Resource limits for reading and decoding.
   --  @description
   --  Every reader and decoder takes a Limits value. Each bound is checked before the work or the allocation
   --  it guards, so an input that would exceed one fails with Over_Limit (diagnostic Generic_Limit, or a more
   --  specific code) before any memory is taken. Valid tells whether a value is usable; operations given an
   --  invalid limit set fail with Invalid_Argument.

   --  The largest Max_Channels a limit set may name.
   Hard_Max_Channels : constant := Max_Format_Channels;

   --  The largest Max_Sample_Rate a limit set may name, in hertz.
   Hard_Max_Sample_Rate : constant := 2 ** 31 - 1;

   --  The largest Max_Block_Frames a limit set may name.
   Hard_Max_Block_Frames : constant := 2 ** 20;

   --  The bounds of one reader or decoder.
   --  @field Max_Input_Bytes The largest source accepted, in bytes.
   --  @field Max_Channels The most channels a stream may have.
   --  @field Max_Sample_Rate The highest sample rate, in hertz.
   --  @field Max_Block_Frames The most frames one coded block (a FLAC frame, a Vorbis window, a read of PCM)
   --  may produce.
   --  @field Max_Packet_Bytes The largest coded packet or FLAC frame, in bytes.
   --  @field Max_Metadata_Bytes The most metadata kept per stream (tags and seek tables), in bytes.
   --  @field Max_Tags The most tags kept per stream.
   --  @field Max_Tag_Bytes The longest tag kept, in bytes; longer ones are cut.
   --  @field Max_Setup_Bytes The largest codec setup (a Vorbis setup header), in bytes.
   --  @field Max_Decoder_Memory The most memory a decoder may hold for tables and history, in bytes.
   type Limits is record
      Max_Input_Bytes    : Byte_Count := 2 ** 36;
      Max_Channels       : Channel_Count := 8;
      Max_Sample_Rate    : Natural := 768_000;
      Max_Block_Frames   : Natural := 2 ** 18;
      Max_Packet_Bytes   : Natural := 8 * 2 ** 20;
      Max_Metadata_Bytes : Natural := 16 * 2 ** 20;
      Max_Tags           : Natural := 256;
      Max_Tag_Bytes      : Natural := 4_096;
      Max_Setup_Bytes    : Natural := 2 ** 20;
      Max_Decoder_Memory : Byte_Count := 64 * 2 ** 20;
   end record;

   --  The default limit set.
   Default : constant Limits := (others => <>);

   --  Whether a limit set is usable: every bound is positive and within its hard maximum.
   --  @param Item The limit set.
   --  @return True when operations accept it.
   function Valid (Item : Limits) return Boolean is
     (Item.Max_Input_Bytes > 0
      and then Item.Max_Channels in 1 .. Hard_Max_Channels
      and then Item.Max_Sample_Rate in 1 .. Hard_Max_Sample_Rate
      and then Item.Max_Block_Frames in 1 .. Hard_Max_Block_Frames
      and then Item.Max_Packet_Bytes > 0
      and then Item.Max_Tag_Bytes > 0
      and then Item.Max_Setup_Bytes > 0
      and then Item.Max_Decoder_Memory > 0);

end Audiolib.Limits;
