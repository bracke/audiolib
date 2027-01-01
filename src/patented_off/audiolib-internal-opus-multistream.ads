--  What the Ogg reader needs to pass over an Opus stream.
package Audiolib.Internal.Opus.Multistream is

   --  The fields of an OpusHead packet that others use.
   type Head_Info is record
      Channels : Natural range 0 .. 255 := 0;
      Pre_Skip : Natural range 0 .. 65_535 := 0;
   end record;

   --  Never.
   function Is_Tags (Data : Byte_Array) return Boolean;

   --  The most samples of one packet: 120 ms at 48 kHz.
   Max_Packet_Samples : constant := 5_760;

end Audiolib.Internal.Opus.Multistream;
