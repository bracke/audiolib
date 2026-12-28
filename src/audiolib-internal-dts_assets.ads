with Interfaces;

--  The header of a DTS extension substream (ETSI TS 102 114 V1.6.1, clause 7.4), which says where the parts of its
--  audio asset lie: the extensions of the core, lossless sound and low bit rate sound.
package Audiolib.Internal.DTS_Assets is

   use type Byte_Offset;

   --  The parts of an asset, in the order in which they are stored.
   type Component is
     (Substream_Core, Higher_Resolution, More_Channels, Double_Rate, Low_Bit_Rate, Lossless);

   --  Where a part lies: Bytes from First on; none when Bytes is 0.
   type Extent is record
      First : Byte_Offset := 0;
      Bytes : Natural := 0;
   end record;
   type Extent_List is array (Component) of Extent;

   --  What the header says.
   --  @field Bytes The length of the substream with its header.
   --  @field Mapped Whether each channel belongs to one loudspeaker; otherwise the asset is a stereo rendering.
   --  @field Stream The number of the lossless stream, which changes where another one was joined on.
   --  @field Sync_Known Whether the next two fields were given.
   --  @field Sync_Place Where the first frame starts within the lossless part.
   --  @field Sync_Delay The frames to wait before that frame is decoded.
   type Asset is record
      Bytes      : Natural := 0;
      Parts      : Extent_List;
      Mapped     : Boolean := True;
      Stream     : Natural range 0 .. 7 := 0;
      Sync_Known : Boolean := False;
      Sync_Place : Natural := 0;
      Sync_Delay : Natural := 0;
   end record;

   type Problem is (No_Problem, No_Substream, Truncated, Bad_Checksum, Bad_Sizes, Several_Assets);

   --  Read the header at From. Static_Mapped carries what an earlier header said for headers that leave it out.
   procedure Parse
     (Data : Byte_Array; From : Byte_Offset; Static_Mapped : in out Boolean; Item : out Asset; Result : out Problem)
     with Pre => From >= Data'First;

   --  The check of DTS headers: the CRC of Data with polynomial x^16 + x^12 + x^5 + 1, starting from ones. Data that
   --  end with their check word give 0.
   function Check (Data : Byte_Array) return Interfaces.Unsigned_16;

end Audiolib.Internal.DTS_Assets;
