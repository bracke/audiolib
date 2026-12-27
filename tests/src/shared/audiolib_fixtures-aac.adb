package body Audiolib_Fixtures.AAC is

   use type Ada.Streams.Stream_Element;
   use type Ada.Streams.Stream_Element_Offset;

   subtype Offset is Ada.Streams.Stream_Element_Offset;

   function BE (Data : Byte_Array; At_Byte : Offset; Count : Offset := 4) return Natural is
      Result : Natural := 0;
   begin
      for K in 0 .. Count - 1 loop
         Result := Result * 256 + Natural (Data (At_Byte + K));
      end loop;
      return Result;
   end BE;

   --  A stretch of a file: a box's payload; First > Last when there is no such box.
   type Span is record
      First : Offset := 1;
      Last  : Offset := 0;
   end record;

   --  The payload of the first box Name within Where.
   function Find (Data : Byte_Array; Where : Span; Name : String) return Span is
      Pos : Offset := Where.First;
   begin
      while Pos + 7 <= Where.Last loop
         declare
            Size : constant Offset := Offset (BE (Data, Pos));
         begin
            if (for all K in 0 .. 3 => Character'Val (Data (Pos + 4 + Offset (K))) = Name (Name'First + K)) then
               return (Pos + 8, Pos + Size - 1);
            end if;
            exit when Size < 8;
            Pos := Pos + Size;
         end;
      end loop;
      raise Program_Error with "no " & Name & " box";
   end Find;

   --  The payload of descriptor Tag at Pos, which moves to it; its length is in Size.
   procedure Descriptor (Data : Byte_Array; Pos : in out Offset; Tag : Byte; Size : out Offset) is
   begin
      if Data (Pos) /= Tag then
         raise Program_Error with "descriptor" & Tag'Image & " is missing";
      end if;
      Size := 0;
      loop
         Pos := Pos + 1;
         Size := Size * 128 + Offset (Data (Pos) mod 128);
         exit when Data (Pos) < 128;
      end loop;
      Pos := Pos + 1;
   end Descriptor;

   function Packets_Of_MP4 (Data : Byte_Array) return Packet_Vectors.Vector is
      Whole  : constant Span := (Data'First, Data'Last);
      Track  : constant Span := Find (Data, Find (Data, Whole, "moov"), "trak");
      Media  : constant Span := Find (Data, Find (Data, Track, "mdia"), "minf");
      Table  : constant Span := Find (Data, Media, "stbl");
      Entries : constant Span := Find (Data, Table, "stsd");
      Sizes  : constant Span := Find (Data, Table, "stsz");
      Runs   : constant Span := Find (Data, Table, "stsc");
      Chunks : constant Span := Find (Data, Table, "stco");
      Audio  : constant Span := Find (Data, (Entries.First + 8, Entries.Last), "mp4a");
      --  The boxes follow the 28 bytes of a version 0 audio sample entry.
      Stream : constant Span := Find (Data, (Audio.First + 28, Audio.Last), "esds");
      Pos    : Offset := Stream.First + 4;
      Size   : Offset;
      Result : Packet_Vectors.Vector;
      Fixed  : constant Natural := BE (Data, Sizes.First + 4);
      Total  : constant Natural := BE (Data, Sizes.First + 8);
      Sample : Natural := 0;
      Run    : Natural := 0;
   begin
      Descriptor (Data, Pos, 3, Size);
      Pos := Pos + 3;
      Descriptor (Data, Pos, 4, Size);
      Pos := Pos + 13;
      Descriptor (Data, Pos, 5, Size);
      Result.Append (Data (Pos .. Pos + Size - 1));
      for Chunk in 1 .. BE (Data, Chunks.First + 4) loop
         while Run < BE (Data, Runs.First + 4)
           and then BE (Data, Runs.First + 8 + Offset (12 * Run)) <= Chunk
         loop
            Run := Run + 1;
         end loop;
         Pos := Data'First + Offset (BE (Data, Chunks.First + 4 + Offset (4 * Chunk)));
         for K in 1 .. BE (Data, Runs.First + 8 + Offset (12 * (Run - 1)) + 4) loop
            exit when Sample = Total;
            Size := Offset ((if Fixed > 0 then Fixed else BE (Data, Sizes.First + 12 + Offset (4 * Sample))));
            Result.Append (Data (Pos .. Pos + Size - 1));
            Pos := Pos + Size;
            Sample := Sample + 1;
         end loop;
      end loop;
      return Result;
   end Packets_Of_MP4;

   function Blocks_Of_ADTS (Data : Byte_Array) return Packet_Vectors.Vector is
      Pos    : Offset := Data'First;
      Size   : Offset;
      Result : Packet_Vectors.Vector;
   begin
      while Pos + 6 <= Data'Last loop
         Size := Offset (BE (Data, Pos + 3, 3) / 32 mod 2 ** 13);
         Result.Append (Data (Pos + 7 .. Pos + Size - 1));
         Pos := Pos + Size;
      end loop;
      return Result;
   end Blocks_Of_ADTS;

   function Rate_Index (Rate : Positive) return Natural is
     (case Rate is
         when 96_000 => 0, when 88_200 => 1, when 64_000 => 2, when 48_000 => 3, when 44_100 => 4,
         when 32_000 => 5, when 24_000 => 6, when 22_050 => 7, when 16_000 => 8, when 12_000 => 9,
         when 11_025 => 10, when 8_000 => 11, when 7_350 => 12, when others => 15);

   function ADTS_Frame
     (Blocks      : Packet_Vectors.Vector;
      First, Last : Natural;
      Rate        : Natural;
      Channels    : Natural;
      Checked     : Boolean := False;
      Profile     : Natural := 1) return Byte_Array
   is
      Count  : constant Positive := Last - First + 1;
      Size   : Natural := 7 + (if Checked then 2 * Count else 0);
      Result : Builder;
   begin
      for K in First .. Last loop
         Size := Size + Natural (Byte_Array'(Blocks.Element (K))'Length)
           + (if Checked and then Count > 1 then 2 else 0);
      end loop;
      Result.U8 (16#FF#);
      Result.U8 (if Checked then 16#F0# else 16#F1#);
      Result.U8 (Profile * 64 + Rate * 4 + Channels / 4);
      Result.U8 (Channels mod 4 * 64 + Size / 2_048);
      Result.U8 (Size / 8 mod 256);
      Result.U8 (Size mod 8 * 32 + 31);
      Result.U8 (16#FC# + Count - 1);
      if Checked then
         --  The positions of the other blocks and the header's checksum.
         for K in 1 .. Count loop
            Result.U16_BE (0);
         end loop;
      end if;
      for K in First .. Last loop
         Result.Bytes (Blocks.Element (K));
         if Checked and then Count > 1 then
            Result.U16_BE (0);
         end if;
      end loop;
      return Result.To_Array;
   end ADTS_Frame;

   function ADTS_Stream
     (Blocks    : Packet_Vectors.Vector;
      First     : Natural;
      Rate      : Natural;
      Channels  : Natural;
      Per_Frame : Positive := 1;
      Checked   : Boolean := False;
      Profile   : Natural := 1) return Byte_Array
   is
      Result : Builder;
      Next   : Natural := First;
      Last   : Natural;
   begin
      while Next <= Blocks.Last_Index loop
         Last := Natural'Min (Next + Per_Frame - 1, Blocks.Last_Index);
         Result.Bytes (ADTS_Frame (Blocks, Next, Last, Rate, Channels, Checked, Profile));
         Next := Last + 1;
      end loop;
      return Result.To_Array;
   end ADTS_Stream;

   function From_Bits (Text : String) return Byte_Array is
      Digit_Count : Natural := 0;
   begin
      for C of Text loop
         Digit_Count := Digit_Count + Boolean'Pos (C in '0' | '1');
      end loop;
      declare
         Result : Byte_Array (1 .. Offset ((Digit_Count + 7) / 8)) := [others => 0];
         Place  : Natural := 0;
      begin
         for C of Text loop
            if C in '0' | '1' then
               if C = '1' then
                  Result (1 + Offset (Place / 8)) := Result (1 + Offset (Place / 8)) + Byte (2 ** (7 - Place mod 8));
               end if;
               Place := Place + 1;
            end if;
         end loop;
         return Result;
      end;
   end From_Bits;

   function Bits (Value : Natural; Width : Positive) return String is
     ([for K in 1 .. Width => (if Value / 2 ** (Width - K) mod 2 = 1 then '1' else '0')]);

end Audiolib_Fixtures.AAC;
