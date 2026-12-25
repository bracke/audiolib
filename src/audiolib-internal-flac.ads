with Ada.Finalization;
with Interfaces;
with Audiolib.Buffers;
with Audiolib.Diagnostics;
with Audiolib.Limits;

--  FLAC stream and frame decoding (RFC 9639): STREAMINFO, frame headers, subframes, residuals and interchannel
--  decorrelation. Containers (native FLAC, Ogg) and the packet decoder share it.
package Audiolib.Internal.FLAC is

   --  The STREAMINFO block length.
   Streaminfo_Bytes : constant := 34;

   --  The frames FLAC allows in one channel.
   subtype FLAC_Channels is Channel_Count range 1 .. 8;

   --  STREAMINFO (RFC 9639 §8.2).
   type Stream_Info is record
      Min_Block   : Natural := 0;
      Max_Block   : Natural := 0;
      Min_Frame   : Natural := 0;
      Max_Frame   : Natural := 0;
      Sample_Rate : Natural := 0;
      Channels    : FLAC_Channels := 1;
      Bits        : Positive range 4 .. 32 := 16;
      Total       : Frame_Count := 0;
      MD5         : Byte_Array (0 .. 15) := [others => 0];
      MD5_Known   : Boolean := False;
   end record;

   --  Parse a STREAMINFO block body and check it against the limits. Status is Ok, Malformed or Over_Limit.
   procedure Parse_Streaminfo
     (Data   : Byte_Array;
      Bounds : Limits.Limits;
      Info   : out Stream_Info;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
     with Pre => Data'Length = Streaminfo_Bytes;

   --  How the channels of a frame are coded (RFC 9639 §9.1.3).
   type Channel_Assignment is (Independent, Left_Side, Side_Right, Mid_Side);

   --  A parsed frame header (RFC 9639 §9.1).
   type Frame_Header is record
      Variable    : Boolean := False;
      Block_Size  : Positive := 1;
      Sample_Rate : Natural := 0;  --  0: as STREAMINFO says
      Channels    : FLAC_Channels := 1;
      Assignment  : Channel_Assignment := Independent;
      Bits        : Natural := 0;  --  0: as STREAMINFO says
      Number      : Interfaces.Unsigned_64 := 0;
      Length      : Positive := 1;  --  header bytes including the CRC-8
   end record;

   --  Parse the frame header at From. Status: Ok; Truncated when Data ends inside the header; Malformed (no sync,
   --  a reserved or forbidden value; Code tells which); Integrity_Error when the CRC-8 differs.
   procedure Parse_Header
     (Data   : Byte_Array;
      From   : Byte_Offset;
      Header : out Frame_Header;
      Code   : out Diagnostics.Diagnostic_Code;
      Status : out Status_Code);

   --  Whether the two bytes at From are a frame sync code (16#FFF8# or 16#FFF9#).
   function Is_Sync (Data : Byte_Array; From : Byte_Offset) return Boolean;

   --  Decoding storage for up to Channels channels of Capacity samples.
   type Work_Area is new Ada.Finalization.Limited_Controlled with private;

   --  Allocate Work for Channels channels of Capacity samples. Status is Ok or Out_Of_Memory.
   procedure Allocate (Work : in out Work_Area; Channels : FLAC_Channels; Capacity : Positive;
                       Status : out Status_Code);

   --  The samples Work holds per channel.
   function Capacity (Work : Work_Area) return Natural;

   --  Decode the frame whose header (already parsed) starts at From, with Bits bits per sample, into Work.
   --  Next is the byte after the frame footer. Status: Ok; Truncated when Data ends inside the frame;
   --  Malformed (Code tells which); Integrity_Error when the CRC-16 differs (the samples are decoded but not to
   --  be trusted); Over_Limit when the block exceeds Work.
   procedure Decode_Frame
     (Data   : Byte_Array;
      From   : Byte_Offset;
      Header : Frame_Header;
      Bits   : Positive;
      Work   : in out Work_Area;
      Next   : out Byte_Offset;
      Code   : out Diagnostics.Diagnostic_Code;
      Status : out Status_Code)
     with Pre => Bits <= 32;

   --  Copy Count decoded samples of Channel, starting at sample First, into Target.
   procedure Copy_Out
     (Work    : Work_Area;
      Channel : FLAC_Channels;
      First   : Natural;
      Target  : out Buffers.Integer_Samples);

   --  The decoded sample Index of Channel.
   function Sample (Work : Work_Area; Channel : FLAC_Channels; Index : Natural) return Interfaces.Integer_32;

private

   type Sample_Store is array (Natural range <>) of Interfaces.Integer_64;
   type Store_Access is access Sample_Store;

   type Work_Area is new Ada.Finalization.Limited_Controlled with record
      Room  : Natural := 0;
      Store : Store_Access;
   end record;

   overriding procedure Finalize (Work : in out Work_Area);

   function Capacity (Work : Work_Area) return Natural is (Work.Room);

end Audiolib.Internal.FLAC;
