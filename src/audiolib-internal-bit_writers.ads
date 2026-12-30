with Ada.Finalization;
with Interfaces;

--  Bits written most significant first into bytes that grow as needed, or only counted.
package Audiolib.Internal.Bit_Writers is

   type Writer is new Ada.Finalization.Limited_Controlled with private;

   --  Drop what was written. With Count_Only nothing is stored: Length_In_Bits tells what it would take.
   procedure Start (Item : in out Writer; Count_Only : Boolean := False);

   --  Write the low Count bits of Value.
   procedure Put (Item : in out Writer; Value : Interfaces.Unsigned_64; Count : Natural)
     with Pre => Count <= 64;

   --  Write Value in two's complement of Count bits.
   procedure Put_Signed (Item : in out Writer; Value : Interfaces.Integer_64; Count : Natural)
     with Pre => Count <= 64;

   --  Write Count bits that are all One.
   procedure Put_Run (Item : in out Writer; Count : Natural; One : Boolean);

   --  Write whole bytes.
   procedure Put_Bytes (Item : in out Writer; Data : Byte_Array);

   --  Fill the last byte with zeros.
   procedure Align (Item : in out Writer);

   function Length_In_Bits (Item : Writer) return Long_Long_Integer;

   --  The whole bytes written.
   function Data (Item : Writer) return Byte_Array;

private

   type Bytes_Access is access Byte_Array;

   --  Held has the last Filled (0 .. 7) bits that make no byte yet.
   type Writer is new Ada.Finalization.Limited_Controlled with record
      Store    : Bytes_Access := null;
      Used     : Byte_Offset := 0;
      Held     : Interfaces.Unsigned_64 := 0;
      Filled   : Natural range 0 .. 7 := 0;
      Total    : Long_Long_Integer := 0;
      Counting : Boolean := False;
   end record;

   overriding procedure Finalize (Item : in out Writer);

end Audiolib.Internal.Bit_Writers;
