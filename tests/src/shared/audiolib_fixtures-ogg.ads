with Ada.Containers.Indefinite_Vectors;
with Interfaces;
with Audiolib_Fixtures.FLAC;

--  An Ogg page writer (RFC 3533) for test streams, written from the RFC: lacing, continued packets, flushing,
--  granule positions and the CRC-32, computed bit by bit. Pages are kept apart so that tests can reorder,
--  multiplex, chain, drop or damage them.
package Audiolib_Fixtures.Ogg is

   use type Interfaces.Unsigned_32;
   use type Interfaces.Integer_64;

   package Page_Vectors is new Ada.Containers.Indefinite_Vectors (Natural, Byte_Array, Ada.Streams."=");

   --  The writer of one logical stream.
   type Writer is tagged private;

   --  Begin a logical stream; its first page carries the beginning-of-stream flag.
   procedure Start (W : in out Writer; Serial : Interfaces.Unsigned_32; Max_Body : Positive := 4_096);

   --  Add a packet whose end position is Granule (-1 when it has none, as for a packet that leaves no samples
   --  to its page). Pages are emitted when Max_Body bytes or 255 segments are reached; Flush ends the page
   --  after the packet.
   procedure Packet
     (W       : in out Writer;
      Data    : Byte_Array;
      Granule : Interfaces.Integer_64;
      Flush   : Boolean := False);

   --  Emit the pending segments as a page (nothing when none are pending).
   procedure Flush (W : in out Writer);

   --  Emit the pending segments, then a page with no segments and granule -1 (continuing a packet when the
   --  previous page ends inside one).
   procedure Empty_Page (W : in out Writer);

   --  Emit the pending segments with the end-of-stream flag (marking the last page when none are pending).
   procedure Finish (W : in out Writer);

   --  The pages so far.
   function Pages (W : Writer) return Page_Vectors.Vector;

   --  The pages one after another.
   function Join (Pages : Page_Vectors.Vector) return Byte_Array;

   --  Interleave two streams' pages: one of A, then one of B, as long as both have pages. Beginning-of-stream
   --  pages come first as RFC 3533 §4 requires.
   function Multiplex (A, B : Page_Vectors.Vector) return Page_Vectors.Vector;

   --  A page rebuilt with a new flag byte, granule or sequence number, its CRC recomputed.
   function Patched
     (Page     : Byte_Array;
      Flags    : Integer := -1;
      Granule  : Interfaces.Integer_64 := Interfaces.Integer_64'First;
      Sequence : Integer := -1) return Byte_Array;

   --  The packets of the logical stream Serial in Data, in order (pages of other streams are skipped).
   function Packets_Of (Data : Byte_Array; Serial : Interfaces.Unsigned_32) return Page_Vectors.Vector;

   --  The serial number of the first page.
   function First_Serial (Data : Byte_Array) return Interfaces.Unsigned_32;

   --  The CRC-32 of RFC 3533 (polynomial 16#04C11DB7#, initial 0, no reflection), bit by bit.
   function CRC_32 (Data : Byte_Array) return Interfaces.Unsigned_32;

   --  An Ogg FLAC stream (RFC 9639 §10.1) of a fixture FLAC stream: the mapping header with STREAMINFO, one
   --  packet per metadata block, one packet per frame. Count_Headers false writes a header count of 0.
   function Ogg_FLAC
     (Spec          : Audiolib_Fixtures.FLAC.Stream_Spec;
      Serial        : Interfaces.Unsigned_32 := 16#F1AC#;
      Max_Body      : Positive := 4_096;
      Count_Headers : Boolean := True) return Page_Vectors.Vector;

private

   type Writer is tagged record
      Serial    : Interfaces.Unsigned_32 := 0;
      Sequence  : Interfaces.Unsigned_32 := 0;
      Max_Body  : Positive := 4_096;
      First     : Boolean := True;
      Continued : Boolean := False;
      Granule   : Interfaces.Integer_64 := -1;
      Lacing    : Byte_Vectors.Vector;
      Content   : Byte_Vectors.Vector;
      Output    : Page_Vectors.Vector;
   end record;

end Audiolib_Fixtures.Ogg;
