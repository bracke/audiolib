--  Random MLP and TrueHD streams that use every coding tool, and what FFmpeg's decoder makes of them (docs/TESTING.md):
--  the values, filters, matrices and block lengths are drawn from a seed, so the sound is noise. The checksums over the
--  sound that restart headers hold are zero, as only a decoder could tell them; decoders warn about that.
package Audiolib_Fixtures.MLP is

   type Text is access constant String;

   --  Units between two major syncs.
   Interval : constant := 8;

   --  What a stream looks like.
   --  @field TrueHD Dolby TrueHD, otherwise MLP.
   --  @field Rate_Code The sampling rate: 48 kHz times 1, 2 and 4 are 0, 1 and 2; 8 to 10 are 44.1 kHz times these.
   --  @field Arrangement The channel arrangement of MLP.
   --  @field Map The channel map of all substreams of TrueHD together.
   --  @field Channels The channels of Arrangement or Map.
   --  @field Depth 16, 20 or 24 bits (0 to 2); 2 for TrueHD.
   --  @field Substreams 1 or 2 of MLP, 1 to 4 of TrueHD; the fourth is no sound.
   --  @field Overlap The last substream has all channels, so the ones before it are not needed;
   --    FFmpeg reads the beginning of these nevertheless and may complain about them.
   --  @field Table_Noise The noise of the matrices comes from the table.
   --  @field Extended Longer major syncs, and further words in the directory of a unit.
   --  @field Lengths Blocks tell their length.
   --  @field Checked Substreams end with a parity byte and a checksum.
   --  @field Ends The mark of the end of the stream.
   --  @field Trim The samples of the last unit that the mark cuts off (TrueHD).
   type Shape is record
      TrueHD      : Boolean := True;
      Rate_Code   : Natural := 0;
      Arrangement : Natural := 1;
      Map         : Natural := 1;
      Channels    : Positive := 2;
      Depth       : Natural := 2;
      Substreams  : Positive := 1;
      Overlap     : Boolean := False;
      Table_Noise : Boolean := False;
      Extended    : Boolean := False;
      Lengths     : Boolean := False;
      Checked     : Boolean := True;
      Ends        : Boolean := False;
      Trim        : Natural := 0;
   end record;

   --  The sampling rate, the bits of a sample, and the samples of a unit and of a stream of Units units.
   function Rate (Item : Shape) return Positive;
   function Bits (Item : Shape) return Positive is (16 + 4 * Item.Depth);
   function Unit_Frames (Item : Shape) return Positive is (40 * 2 ** (Item.Rate_Code mod 8));
   function Frames (Item : Shape; Units : Positive) return Positive is (Units * Unit_Frames (Item) - Item.Trim);

   --  A stream of Units units.
   function Stream (Item : Shape; Seed, Units : Positive) return Byte_Array;

   --  One case.
   --  @field Name Its name.
   --  @field Item The shape.
   --  @field Seed The seed.
   --  @field Units The units.
   --  @field Digest The SHA-256 of the stream.
   --  @field Sound The SHA-256 of the samples of FFmpeg, as signed 32-bit little-endian numbers: the highest Bits.
   type Case_Info is record
      Name   : Text;
      Item   : Shape;
      Seed   : Positive;
      Units  : Positive;
      Digest : Text;
      Sound  : Text;
   end record;

   type Case_Array is array (Positive range <>) of Case_Info;

   function Cases return Case_Array;

end Audiolib_Fixtures.MLP;
