package body Audiolib_Fixtures.Ogg is

   use Interfaces;
   use type Ada.Containers.Count_Type;
   use type Ada.Streams.Stream_Element_Offset;
   use type Ada.Streams.Stream_Element;

   function CRC_32 (Data : Byte_Array) return Unsigned_32 is
      CRC : Unsigned_32 := 0;
   begin
      for B of Data loop
         CRC := CRC xor Shift_Left (Unsigned_32 (B), 24);
         for K in 1 .. 8 loop
            CRC := (if (CRC and 16#8000_0000#) /= 0 then Shift_Left (CRC, 1) xor 16#04C1_1DB7#
                    else Shift_Left (CRC, 1));
         end loop;
      end loop;
      return CRC;
   end CRC_32;

   function With_CRC (Page : Byte_Array) return Byte_Array is
      Result : Byte_Array := Page;
      F      : constant Ada.Streams.Stream_Element_Offset := Result'First;
      Value  : Unsigned_32;
   begin
      Result (F + 22 .. F + 25) := [0, 0, 0, 0];
      Value := CRC_32 (Result);
      for K in 0 .. 3 loop
         Result (F + 22 + Ada.Streams.Stream_Element_Offset (K)) := Byte (Shift_Right (Value, 8 * K) and 16#FF#);
      end loop;
      return Result;
   end With_CRC;

   procedure Start (W : in out Writer; Serial : Unsigned_32; Max_Body : Positive := 4_096) is
   begin
      W := (Serial => Serial, Max_Body => Max_Body, others => <>);
   end Start;

   procedure Emit (W : in out Writer; Last : Boolean) is
      B : Builder;
   begin
      B.Text ("OggS");
      B.U8 (0);
      B.U8 ((if W.Continued then 1 else 0) + (if W.First then 2 else 0) + (if Last then 4 else 0));
      B.Word (Unsigned_64'Mod (W.Granule), 8, Big_Endian => False);
      B.U32_LE (W.Serial);
      B.U32_LE (W.Sequence);
      B.U32_LE (0);
      B.U8 (Natural (W.Lacing.Length));
      for L of W.Lacing loop
         B.U8 (Natural (L));
      end loop;
      for C of W.Content loop
         B.U8 (Natural (C));
      end loop;
      W.Output.Append (With_CRC (B.To_Array));
      W.Sequence := W.Sequence + 1;
      W.First := False;
      --  The next page continues a packet when this one ends inside it (a page without segments changes
      --  nothing).
      if not W.Lacing.Is_Empty then
         W.Continued := W.Lacing.Last_Element = 255;
      end if;
      W.Granule := -1;
      W.Lacing.Clear;
      W.Content.Clear;
   end Emit;

   procedure Packet
     (W       : in out Writer;
      Data    : Byte_Array;
      Granule : Integer_64;
      Flush   : Boolean := False)
   is
      Pos  : Ada.Streams.Stream_Element_Offset := Data'First;
      Left : Natural := Data'Length;
   begin
      loop
         declare
            Size : constant Natural := Natural'Min (Left, 255);
         begin
            if W.Lacing.Length = 255 or else Natural (W.Content.Length) + Size > W.Max_Body then
               Emit (W, Last => False);
            end if;
            W.Lacing.Append (Byte (Size));
            for K in 0 .. Size - 1 loop
               W.Content.Append (Data (Pos + Ada.Streams.Stream_Element_Offset (K)));
            end loop;
            Pos := Pos + Ada.Streams.Stream_Element_Offset (Size);
            Left := Left - Size;
            exit when Size < 255;
         end;
      end loop;
      if Granule >= 0 then
         W.Granule := Granule;
      end if;
      if Flush then
         Emit (W, Last => False);
      end if;
   end Packet;

   procedure Flush (W : in out Writer) is
   begin
      if not W.Lacing.Is_Empty then
         Emit (W, Last => False);
      end if;
   end Flush;

   procedure Empty_Page (W : in out Writer) is
   begin
      Flush (W);
      Emit (W, Last => False);
   end Empty_Page;

   procedure Finish (W : in out Writer) is
   begin
      if not W.Lacing.Is_Empty then
         Emit (W, Last => True);
      elsif not W.Output.Is_Empty then
         W.Output.Replace_Element
           (W.Output.Last_Index,
            Patched (W.Output.Last_Element, Flags => Natural (W.Output.Last_Element (5)) mod 4 + 4));
      end if;
   end Finish;

   function Pages (W : Writer) return Page_Vectors.Vector is (W.Output);

   function Join (Pages : Page_Vectors.Vector) return Byte_Array is
      B : Builder;
   begin
      for P of Pages loop
         B.Bytes (P);
      end loop;
      return B.To_Array;
   end Join;

   function Multiplex (A, B : Page_Vectors.Vector) return Page_Vectors.Vector is
      Result : Page_Vectors.Vector;
      I, J   : Natural := 0;
   begin
      --  Both beginning-of-stream pages first.
      Result.Append (A (0));
      Result.Append (B (0));
      I := 1;
      J := 1;
      while I < Natural (A.Length) or else J < Natural (B.Length) loop
         if I < Natural (A.Length) then
            Result.Append (A (I));
            I := I + 1;
         end if;
         if J < Natural (B.Length) then
            Result.Append (B (J));
            J := J + 1;
         end if;
      end loop;
      return Result;
   end Multiplex;

   function Patched
     (Page     : Byte_Array;
      Flags    : Integer := -1;
      Granule  : Integer_64 := Integer_64'First;
      Sequence : Integer := -1) return Byte_Array
   is
      Result : Byte_Array := Page;
      F      : constant Ada.Streams.Stream_Element_Offset := Result'First;
   begin
      if Flags >= 0 then
         Result (F + 5) := Byte (Flags);
      end if;
      if Granule /= Integer_64'First then
         for K in 0 .. 7 loop
            Result (F + 6 + Ada.Streams.Stream_Element_Offset (K)) :=
              Byte (Shift_Right (Unsigned_64'Mod (Granule), 8 * K) and 16#FF#);
         end loop;
      end if;
      if Sequence >= 0 then
         for K in 0 .. 3 loop
            Result (F + 18 + Ada.Streams.Stream_Element_Offset (K)) :=
              Byte (Shift_Right (Unsigned_32 (Sequence), 8 * K) and 16#FF#);
         end loop;
      end if;
      return With_CRC (Result);
   end Patched;

   function U32_At (Data : Byte_Array; At_Byte : Ada.Streams.Stream_Element_Offset) return Unsigned_32 is
     (Unsigned_32 (Data (At_Byte)) or Shift_Left (Unsigned_32 (Data (At_Byte + 1)), 8)
      or Shift_Left (Unsigned_32 (Data (At_Byte + 2)), 16) or Shift_Left (Unsigned_32 (Data (At_Byte + 3)), 24));

   function First_Serial (Data : Byte_Array) return Unsigned_32 is (U32_At (Data, Data'First + 14));

   function Packets_Of (Data : Byte_Array; Serial : Unsigned_32) return Page_Vectors.Vector is
      Result  : Page_Vectors.Vector;
      Pending : Builder;
      Pos     : Ada.Streams.Stream_Element_Offset := Data'First;
   begin
      while Pos + 27 <= Data'Last + 1 loop
         declare
            Segments : constant Natural := Natural (Data (Pos + 26));
            Body_At  : Ada.Streams.Stream_Element_Offset := Pos + 27 + Ada.Streams.Stream_Element_Offset (Segments);
            Mine     : constant Boolean := U32_At (Data, Pos + 14) = Serial;
         begin
            for K in 0 .. Segments - 1 loop
               declare
                  L : constant Natural := Natural (Data (Pos + 27 + Ada.Streams.Stream_Element_Offset (K)));
               begin
                  if Mine then
                     Pending.Bytes (Data (Body_At .. Body_At + Ada.Streams.Stream_Element_Offset (L) - 1));
                     if L < 255 then
                        Result.Append (Pending.To_Array);
                        Pending.Data.Clear;
                     end if;
                  end if;
                  Body_At := Body_At + Ada.Streams.Stream_Element_Offset (L);
               end;
            end loop;
            Pos := Body_At;
         end;
      end loop;
      return Result;
   end Packets_Of;

   function Ogg_FLAC
     (Spec          : Audiolib_Fixtures.FLAC.Stream_Spec;
      Serial        : Unsigned_32 := 16#F1AC#;
      Max_Body      : Positive := 4_096;
      Count_Headers : Boolean := True) return Page_Vectors.Vector
   is
      package FF renames Audiolib_Fixtures.FLAC;
      File        : Builder;
      Audio_Start : Natural;
      Starts      : FF.Offset_Vectors.Vector;
      W           : Writer;
   begin
      FF.Encode (Spec, File, Audio_Start, Starts);
      declare
         Bytes  : constant Byte_Array := File.To_Array;
         Base   : constant Ada.Streams.Stream_Element_Offset := Bytes'First;
         Blocks : Natural := 0;
         Pos    : Natural := 4 + 38;
         Head   : Builder;
         Done   : Integer_64 := 0;
      begin
         --  The metadata blocks after STREAMINFO.
         while Pos < Audio_Start loop
            Blocks := Blocks + 1;
            Pos := Pos + 4 + Natural (Bytes (Base + Ada.Streams.Stream_Element_Offset (Pos + 1))) * 65_536
              + Natural (Bytes (Base + Ada.Streams.Stream_Element_Offset (Pos + 2))) * 256
              + Natural (Bytes (Base + Ada.Streams.Stream_Element_Offset (Pos + 3)));
         end loop;
         Start (W, Serial, Max_Body);
         Head.Bytes ([16#7F#, 16#46#, 16#4C#, 16#41#, 16#43#, 1, 0]);
         Head.U16_BE (if Count_Headers then Blocks else 0);
         Head.Text ("fLaC");
         Head.Bytes (Bytes (Base + 4 .. Base + 4 + 37));
         Packet (W, Head.To_Array, 0, Flush => True);
         Pos := 4 + 38;
         for K in 1 .. Blocks loop
            declare
               Length : constant Natural :=
                 Natural (Bytes (Base + Ada.Streams.Stream_Element_Offset (Pos + 1))) * 65_536
                 + Natural (Bytes (Base + Ada.Streams.Stream_Element_Offset (Pos + 2))) * 256
                 + Natural (Bytes (Base + Ada.Streams.Stream_Element_Offset (Pos + 3)));
               First  : constant Ada.Streams.Stream_Element_Offset := Base + Ada.Streams.Stream_Element_Offset (Pos);
            begin
               Packet (W, Bytes (First .. First + Ada.Streams.Stream_Element_Offset (4 + Length) - 1), 0,
                       Flush => K = Blocks);
               Pos := Pos + 4 + Length;
            end;
         end loop;
         for K in Starts.First_Index .. Starts.Last_Index loop
            declare
               From : constant Ada.Streams.Stream_Element_Offset :=
                 Base + Ada.Streams.Stream_Element_Offset (Natural'(Starts.Element (K)));
               To   : constant Ada.Streams.Stream_Element_Offset :=
                 (if K = Starts.Last_Index then Bytes'Last
                  else Base + Ada.Streams.Stream_Element_Offset (Natural'(Starts.Element (K + 1))) - 1);
            begin
               Done := Done + Integer_64 (FF.Block_Size (Spec, K));
               Packet (W, Bytes (From .. To), Done);
            end;
         end loop;
         Finish (W);
      end;
      return W.Output;
   end Ogg_FLAC;

end Audiolib_Fixtures.Ogg;
