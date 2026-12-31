with Audiolib.Internal.WMA_Codes;
with Interfaces;

package body Audiolib.Internal.WMA_Frames is

   use type Byte_Offset;
   use Interfaces;
   use Audiolib.Internal.Sound_Sinks;
   use Audiolib.Internal.WMA_Sound;

   function One_Bit (From : in out Reader; Data : Byte_Array) return Boolean is
      Value : Unsigned_32;
   begin
      MSB_Bits.Read (From, Data, 1, Value);
      return Value = 1;
   end One_Bit;

   function Field (From : in out Reader; Data : Byte_Array; Count : Natural) return Natural is
      Value : Unsigned_32;
   begin
      if Count = 0 then
         return 0;
      end if;
      MSB_Bits.Read (From, Data, Count, Value);
      return Natural (Value);
   end Field;

   procedure Take_Format
     (Item     : in out Frame_Core'Class;
      Stream   : WMA_Sound.Format;
      Capacity : Positive;
      Fault    : out WMA_Sound.Problem)
   is
      Halvings : constant Natural := Natural (Shift_Right (Stream.Flags, 3) and 7);
   begin
      --  A packet of one byte has no room for the packet header.
      if Stream.Block_Align not in 2 .. 2 ** 21 or else Halvings > Size_Index'Last then
         Fault := Damaged;
         return;
      elsif Stream.Channels > Max_Channels then
         Fault := Unknown_Feature;
         return;
      end if;
      Item.Channels := Stream.Channels;
      Item.Align := Stream.Block_Align;
      Item.Bits := Integer'Max (1, Stream.Bits);
      Item.Length_Bits := WMA_Codes.Log_2 (Item.Align) + 4;
      Item.Frame := 2 ** WMA_Codes.Frame_Bits (Stream.Sample_Rate, 3, Stream.Flags);
      Item.Sizes := Halvings + 1;
      Item.Prefixed := (Stream.Flags and 16#40#) /= 0;
      Item.Ranged := (Stream.Flags and 16#80#) /= 0;
      Bit_Stores.Prepare (Item.Kept, Capacity);
      Fault := No_Problem;
   end Take_Format;

   procedure Read_Blocks
     (Item   : Frame_Core'Class;
      Halved : Boolean;
      Blocks : out Block_Lists;
      From   : in out Reader;
      Data   : Byte_Array;
      Good   : out Boolean)
   is
      Shortest : constant Positive := Item.Frame / 2 ** (Item.Sizes - 1);
      Width    : constant Natural := (if Item.Sizes = 1 then 0 else WMA_Codes.Log_2 (Item.Sizes - 1) + 1);
      Uniform  : Boolean;
      Reached  : Natural := 0;                             --  by the channels furthest behind
      Behind   : Natural := Item.Channels;                 --  how many they are
      Lengths  : array (Channel) of Natural := [others => 0];
      Has      : array (Channel) of Boolean := [others => False];
      Lines    : Positive;
   begin
      Good := False;
      Blocks := [others => <>];
      Uniform := (if Halved and then Item.Sizes = 1 then True else One_Bit (From, Data)) or else Item.Sizes = 1;
      while Reached < Item.Frame loop
         for C in 1 .. Item.Channels loop
            Has (C) := Lengths (C) = Reached
              and then (Uniform or else Behind = 1 or else Reached = Item.Frame - Shortest
                        or else One_Bit (From, Data));
         end loop;
         if Reached = Item.Frame - Shortest then
            Lines := Shortest;
         elsif Halved then
            declare
               --  One bit can say that the block is as long as the frame.
               Halvings : constant Natural :=
                 (if Item.Sizes not in 3 | 5 then Field (From, Data, Width)
                  elsif One_Bit (From, Data) then 1 + Field (From, Data, Width - 1)
                  else 0);
            begin
               if Halvings >= Item.Sizes then
                  return;
               end if;
               Lines := Item.Frame / 2 ** Halvings;
            end;
         else
            Lines := Shortest * (Field (From, Data, Item.Sizes - 1) + 1);
         end if;
         if MSB_Bits.Overrun (From) then
            return;
         end if;
         Reached := Reached + Lines;
         for C in 1 .. Item.Channels loop
            if Has (C) then
               if Blocks (C).Count = Max_Blocks or else Lengths (C) + Lines > Item.Frame then
                  return;
               end if;
               Blocks (C).Lengths (Blocks (C).Count) := Lines;
               Blocks (C).Count := Blocks (C).Count + 1;
               Lengths (C) := Lengths (C) + Lines;
            elsif Lengths (C) <= Reached then
               if Lengths (C) < Reached then
                  Behind := 0;
                  Reached := Lengths (C);
               end if;
               Behind := Behind + 1;
            end if;
         end loop;
      end loop;
      Good := (for all C in 1 .. Item.Channels => Lengths (C) = Item.Frame);
   end Read_Blocks;

   procedure Read_End
     (Item   : Frame_Core'Class;
      From   : in out Reader;
      Data   : Byte_Array;
      Start  : Long_Long_Integer;
      Length : Natural;
      More   : out Boolean;
      Good   : out Boolean) is
   begin
      More := False;
      Good := True;
      if Item.Prefixed then
         if Long_Long_Integer (Length) /= MSB_Bits.Bit_Position (From) - Start + 2 then
            Good := False;
            return;
         end if;
         MSB_Bits.Skip (From, Data, 1);
      end if;
      More := One_Bit (From, Data);
   end Read_End;

   overriding procedure Reset (Item : in out Frame_Core) is
   begin
      Bit_Stores.Clear (Item.Kept);
      Item.Number := -1;
      Item.Lost := False;
   end Reset;

   procedure Decode_Kept
     (Item        : in out Frame_Core'Class;
      All_Of_Them : Boolean;
      Into        : in out Sound_Sinks.Sink;
      More        : out Boolean;
      Fault       : in out WMA_Sound.Problem)
   is
      Whole  : constant Byte_Array := Bit_Stores.Bytes (Item.Kept);
      Bits   : constant Long_Long_Integer := Long_Long_Integer (Bit_Stores.Count (Item.Kept));
      Source : Reader;
      Start  : Long_Long_Integer;
   begin
      Bit_Stores.Clear (Item.Kept);
      More := False;
      if Bits = 0 then
         return;
      end if;
      MSB_Bits.Start (Source, Whole, Whole'First);
      loop
         declare
            Before : constant Natural := Frames (Into);
         begin
            Start := MSB_Bits.Bit_Position (Source);
            Item.Decode_Frame (Source, Whole, Start, Into, More, Fault);
            if Fault = No_Problem and then MSB_Bits.Bit_Position (Source) > Bits then
               Fault := Short;
            end if;
            if Fault in WMA_Sound.Failure then
               --  Only whole frames.
               Drop_Last (Into, Frames (Into) - Before);
               return;
            end if;
         end;
         exit when not (All_Of_Them and then More) or else MSB_Bits.Bit_Position (Source) >= Bits;
      end loop;
   end Decode_Kept;

   overriding procedure Decode
     (Item   : in out Frame_Core;
      Packet : Byte_Array;
      Into   : in out Sound_Sinks.Sink;
      Where  : out WMA_Sound.Place;
      Fault  : out WMA_Sound.Problem)
   is
      From     : Reader;
      Number   : Natural;
      Before   : Natural;                 --  bits that belong to the frame that began in a packet before
      Left     : Natural;
      Gapped   : Boolean := False;
      More     : Boolean;
      Fits     : Boolean;
      First    : constant Natural := Frames (Into);

      procedure Fail (Why : WMA_Sound.Failure) is
      begin
         Fault := Why;
         Bit_Stores.Clear (Item.Kept);
         Item.Lost := True;
      end Fail;

      procedure Keep (Data : Byte_Array; Count : Natural) is
      begin
         Bit_Stores.Append (Item.Kept, From, Data, Count, Fits);
         if not Fits then
            Fail (Damaged);
         end if;
      end Keep;

      procedure Give_Kept (All_Of_Them : Boolean) is
      begin
         Decode_Kept (Frame_Core'Class (Item), All_Of_Them, Into, More, Fault);
         if Fault /= No_Problem then
            Fail (Fault);
         end if;
      end Give_Kept;

      --  Whether the frame collected is all there, as its length says.
      function Complete return Boolean is
         Whole  : constant Byte_Array := Bit_Stores.Bytes (Item.Kept);
         Source : Reader;
      begin
         if not Item.Prefixed or else Bit_Stores.Count (Item.Kept) < Item.Length_Bits then
            return False;
         end if;
         MSB_Bits.Start (Source, Whole, Whole'First);
         return Bit_Stores.Count (Item.Kept) >= Field (Source, Whole, Item.Length_Bits);
      end Complete;

      --  The bits of the packet that have not been read.
      function Rest return Natural is
        (Integer (Long_Long_Integer (Item.Align) * 8 - MSB_Bits.Bit_Position (From)));
   begin
      Where := (others => <>);
      Fault := No_Problem;
      if Packet'Length < Item.Align then
         Fail (Short);
         return;
      end if;
      declare
         --  Positions are counted from the first byte.
         Data   : constant Byte_Array (0 .. Byte_Offset (Item.Align) - 1) :=
           Packet (Packet'First .. Packet'First + Byte_Offset (Item.Align) - 1);
         Resync : Boolean;
      begin
         MSB_Bits.Start (From, Data, 0);
         Number := Field (From, Data, 4);
         MSB_Bits.Skip (From, Data, 2);
         Before := Field (From, Data, Item.Length_Bits);
         if Item.Lost or else (Item.Number >= 0 and then Number /= (Item.Number + 1) mod 16) then
            Gapped := not Item.Lost;
            Frame_Core'Class (Item).Reset;
         end if;
         Resync := Item.Number < 0;
         Item.Number := Number;
         Left := Natural'Min (Before, Rest);
         if Resync then
            MSB_Bits.Skip (From, Data, Left);
         else
            if Left > 0 then
               Keep (Data, Left);
               if Fault /= No_Problem then
                  return;
               end if;
            elsif Item.Prefixed then
               --  What followed the last frame of the packet before was no frame.
               Bit_Stores.Clear (Item.Kept);
            end if;
            if Rest > 0 or else Complete then
               --  The frame is complete; otherwise it goes on in the next packet.
               Give_Kept (All_Of_Them => not Item.Prefixed);
               if Fault /= No_Problem then
                  return;
               end if;
            end if;
         end if;
         --  The time of a packet is that of the first frame that begins in it, or a little after its first sample.
         Where.Strays := not Resync;
         Where.Known := Resync;
         if Rest > 0 then
            if Item.Prefixed then
               More := True;
               declare
                  Leads    : constant Natural := Frames (Into) - First;
                  Anchored : Boolean := False;
                  Length   : Unsigned_32;
               begin
                  while More and then Rest > Item.Length_Bits loop
                     MSB_Bits.Peek (From, Data, Item.Length_Bits, Length);
                     exit when Length = 0 or else Length > Unsigned_32 (Rest);
                     Keep (Data, Natural (Length));
                     if Fault = No_Problem then
                        Give_Kept (All_Of_Them => False);
                     end if;
                     if Fault /= No_Problem then
                        return;
                     end if;
                     --  At the start of the stream, where nothing comes before it, a packet has the time of the first
                     --  sample given.
                     if not Anchored and then (not Resync or else Before > 0) then
                        Where.Known := True;
                        Where.Early := Leads + Item.Ahead;
                     end if;
                     Anchored := True;
                  end loop;
               end;
            elsif not Resync then
               --  The frames that begin here follow all that were given.
               Where.Known := True;
               Where.Early := Frames (Into) - First + Item.Ahead;
            end if;
            if Rest > 0 then
               Keep (Data, Rest);
               if Fault /= No_Problem then
                  return;
               end if;
            end if;
         end if;
      end;
      if Gapped then
         Fault := Gap;
      end if;
   end Decode;

end Audiolib.Internal.WMA_Frames;
