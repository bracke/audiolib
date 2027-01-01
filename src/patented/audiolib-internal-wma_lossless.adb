with Ada.Unchecked_Conversion;
with Audiolib.Internal.MDCT;
with Audiolib.Internal.MSB_Bits;
with Audiolib.Internal.WMA_Codes;

package body Audiolib.Internal.WMA_Lossless is

   use Audiolib.Internal.Sound_Sinks;
   use Audiolib.Internal.WMA_Sound;

   function Signed is new Ada.Unchecked_Conversion (Unsigned_16, Integer_16);
   function Signed is new Ada.Unchecked_Conversion (Unsigned_32, Integer_32);
   function Bits_Of is new Ada.Unchecked_Conversion (Integer_16, Unsigned_16);
   function Bits_Of is new Ada.Unchecked_Conversion (Integer_32, Unsigned_32);
   function Bits_Of is new Ada.Unchecked_Conversion (Integer_64, Unsigned_64);

   --  The format's arithmetic goes round at 32 bits and at 16.
   function Wrapped (Value : Integer_64) return Integer_32 is
     (Signed (Unsigned_32 (Bits_Of (Value) and 16#FFFF_FFFF#)));

   function Sum (Left, Right : Integer_32) return Integer_32 is (Signed (Bits_Of (Left) + Bits_Of (Right)));

   function Sum (Left, Right : Integer_16) return Integer_16 is (Signed (Bits_Of (Left) + Bits_Of (Right)));

   function Difference (Left, Right : Integer_16) return Integer_16 is (Signed (Bits_Of (Left) - Bits_Of (Right)));

   function Sign (Value : Integer_32) return Integer_16 is
     (if Value > 0 then 1 elsif Value < 0 then -1 else 0);

   --  Value / 2 ** Count, rounded down.
   function Shifted (Value : Integer_32; Count : Natural) return Integer_32 is
     (Signed (Shift_Right_Arithmetic (Bits_Of (Value), Count)));

   function Shifted (Value : Integer_16; Count : Natural) return Integer_16 is
     (Signed (Shift_Right_Arithmetic (Bits_Of (Value), Count)));

   --  The least number of bits that Value different numbers need.
   function Width_For (Value : Unsigned_32) return Natural is
      Rest  : Unsigned_32 := (if Value = 0 then 0 else Value - 1);
      Width : Natural := 0;
   begin
      while Rest > 0 loop
         Rest := Shift_Right (Rest, 1);
         Width := Width + 1;
      end loop;
      return Width;
   end Width_For;

   --  Up to 32 bits.
   function Long_Field (From : in out Reader; Data : Byte_Array; Count : Natural) return Unsigned_32 is
      Value : Unsigned_32 := 0;
   begin
      if Count > 0 then
         MSB_Bits.Read (From, Data, Count, Value);
      end if;
      return Value;
   end Long_Field;

   --  Up to 32 bits, the first of them the sign.
   function Signed_Field (From : in out Reader; Data : Byte_Array; Count : Positive) return Integer_32 is
     (Shifted (Signed (Shift_Left (Long_Field (From, Data, Count), 32 - Count)), 32 - Count));

   overriding procedure Configure
     (Item : in out Lossless_Core; Stream : WMA_Sound.Format; Fault : out WMA_Sound.Problem) is
   begin
      Take_Format
        (Item, Stream,
         Integer'Max (3 * Integer'Min (2 ** 21, Integer'Max (1, Stream.Block_Align)), 2 ** 15 * Stream.Channels),
         Fault);
      if Fault /= No_Problem then
         return;
      elsif Stream.Bits not in 16 | 24 or else Item.Frame > Max_Frame then
         Fault := Unknown_Feature;
         return;
      end if;
      Item.Newer := (Stream.Flags and 16#100#) /= 0;
      Reset (Item);
   end Configure;

   overriding procedure Reset (Item : in out Lossless_Core) is
   begin
      WMA_Frames.Reset (WMA_Frames.Frame_Core (Item));
      Item.Ready := False;
      Item.Ahead := 0;
   end Reset;

   ---------------------------------------------------------------------------------------------------------------
   --  Setting the filters up.

   procedure Read_Setup
     (Item : in out Lossless_Core; From : in out Reader; Data : Byte_Array; Fault : out WMA_Sound.Problem)
   is
      Sent : Boolean;
   begin
      Fault := No_Problem;
      Item.Ready := False;
      if One_Bit (From, Data) then
         --  Another way to code the errors, of which no stream is known.
         Fault := Unknown_Feature;
         return;
      end if;
      Item.Short_On := One_Bit (From, Data);
      Item.Pair_On := One_Bit (From, Data);
      Item.Joint_On := One_Bit (From, Data);
      Item.Short_By := [others => 0];
      if Item.Short_On then
         Item.Short_Order := Field (From, Data, 4) + 1;
         Item.Short_Scale := Field (From, Data, 4);
         for K in 0 .. Item.Short_Order - 1 loop
            Item.Short_By (K) := Integer_32 (Field (From, Data, Item.Short_Scale) + 1);
         end loop;
      end if;
      for C in 1 .. Item.Channels loop
         Item.Joint_By (C) := [others => 0];
      end loop;
      Item.Joint_Now := [others => [others => 0]];
      Item.Joint_Past := [others => 0];
      Item.Joint_Steps := [others => 0];
      if Item.Joint_On then
         Item.Joint_Order := (Field (From, Data, 4) + 1) * 2;
         Item.Joint_Scale := Field (From, Data, 4);
         if One_Bit (From, Data) then
            declare
               Width : constant Positive :=
                 Field (From, Data, Width_For (Unsigned_32 (Item.Joint_Scale + 1))) + 2;
            begin
               for C in 1 .. Item.Channels loop
                  for K in 0 .. Item.Joint_Order * Item.Channels - 1 loop
                     Item.Joint_By (C) (K) :=
                       Signed (Unsigned_16 (Long_Field (From, Data, Width) and 16#FFFF#));
                  end loop;
               end loop;
               for C in 1 .. Item.Channels loop
                  for K in 1 .. C - 1 loop
                     Item.Joint_Now (C, K) := Signed (Unsigned_16 (Long_Field (From, Data, Width) and 16#FFFF#));
                  end loop;
               end loop;
            end;
         end if;
      end if;
      Item.Joint_Place := Item.Joint_Order * Item.Channels;
      --  The filters of every channel.
      Sent := One_Bit (From, Data);
      for C in 1 .. Item.Channels loop
         declare
            State : Channel_State renames Item.States (C);
         begin
            State.Count := Field (From, Data, 3) + 1;
            State.Mean := 0;
            State.Short := [others => 0];
            for F of State.Filters (1 .. State.Count) loop
               declare
                  Order : constant Positive := (Field (From, Data, 7) + 1) * 8;
               begin
                  if Order > Max_Order then
                     Fault := Damaged;
                     return;
                  end if;
                  F.Order := Order;
                  F.Recent := Order;
                  F.Weights := [others => 0];
                  F.Past := [others => 0];
                  F.Steps := [others => 0];
               end;
            end loop;
            for F of State.Filters (1 .. State.Count) loop
               F.Scale := Field (From, Data, 4);
            end loop;
            if Sent then
               for F of State.Filters (1 .. State.Count) loop
                  declare
                     Count : constant Positive := Field (From, Data, Width_For (Unsigned_32 (F.Order))) + 1;
                     Width : constant Positive := Field (From, Data, Width_For (Unsigned_32 (F.Scale + 1))) + 2;
                     Value : Integer_32;
                  begin
                     for K in 0 .. Count - 1 loop
                        --  Fractions of two bits before the point.
                        Value := Shifted
                          (Signed (Shift_Left (Long_Field (From, Data, Width), 32 - Width)), 30 - F.Scale);
                        if K < F.Order then
                           F.Weights (K) := Signed (Unsigned_16 (Bits_Of (Value) and 16#FFFF#));
                        end if;
                     end loop;
                  end;
               end loop;
            end if;
         end;
      end loop;
      Item.Mean_Shift := Field (From, Data, 3);
      Item.Quantum := Field (From, Data, 8) + 1;
      Item.Ready := not MSB_Bits.Overrun (From);
      if not Item.Ready then
         Fault := Damaged;
      end if;
   end Read_Setup;

   ---------------------------------------------------------------------------------------------------------------
   --  Decoding a tile.

   --  The errors of a channel: numbers in unary and binary, whose sizes follow the mean of those before.
   procedure Read_Errors
     (Item  : in out Lossless_Core;
      C     : Channel;
      Count : Positive;
      Anew  : Boolean;                   --  the tile sets the filters up
      From  : in out Reader;
      Data  : Byte_Array;
      Good  : out Boolean)
   is
      Tile  : Sample_List renames Item.Tile (C);
      Mean  : Unsigned_32 := Item.States (C).Mean;
      Shift : constant Natural := Item.Mean_Shift;
      First : Natural := 0;
      Place : Natural;
   begin
      Good := False;
      if One_Bit (From, Data) then
         --  Where the sound changes suddenly; the decoder has no use for it.
         Place := Field (From, Data, WMA_Codes.Log_2 (Count));
         pragma Unreferenced (Place);
      end if;
      if Anew then
         Mean := Shift_Left (Long_Field (From, Data, Item.Bits), Shift + 1);
         Tile (0) := Signed_Field (From, Data, Item.Bits + (if Item.Pair_On then 1 else 0));
         First := 1;
      end if;
      for K in First .. Count - 1 loop
         declare
            High  : Unsigned_32 := 0;
            Usual : Unsigned_32;
            Value : Unsigned_32;
         begin
            while One_Bit (From, Data) loop
               High := High + 1;
               if MSB_Bits.Overrun (From) then
                  return;
               end if;
            end loop;
            if High >= 32 then
               High := High + Long_Field (From, Data, Field (From, Data, 5) + 1);
            end if;
            Usual := Shift_Right (Mean + Shift_Left (1, Shift), Shift + 1);
            if Usual <= 1 then
               Value := High;
            else
               declare
                  Width : constant Natural := Width_For (Usual);
               begin
                  Value := Shift_Left (High, Width) + Long_Field (From, Data, Width);
               end;
            end if;
            Mean := Mean + Value - Shift_Right (Mean, Shift);
            --  Even numbers stand for positive ones.
            Tile (K) := Signed
              (if (Value and 1) = 0 then Shift_Right (Value, 1) else not Shift_Right (Value, 1));
         end;
      end loop;
      Item.States (C).Mean := Mean;
      Good := not MSB_Bits.Overrun (From);
   end Read_Errors;

   --  Double or halve the steps of the filters.
   procedure Set_Speed (Item : in out Lossless_Core; C : Channel; Fast : Boolean) is
      State : Channel_State renames Item.States (C);
   begin
      if State.Fast = Fast then
         return;
      end if;
      State.Fast := Fast;
      for F of State.Filters (1 .. State.Count) loop
         declare
            First : constant Natural := (if Item.Newer then F.Recent else 0);
         begin
            for Step of F.Steps (First .. First + F.Order - 1) loop
               Step := (if Fast then Sum (Step, Step) else Step / 2);
            end loop;
         end;
      end loop;
   end Set_Speed;

   --  Undo one filter for a tile.
   procedure Run_Filter
     (F : in out Filter; Tile : in out Sample_List; Count : Positive; Bits : Positive; Fast : Boolean)
   is
      Order   : constant Positive := F.Order;
      Half    : constant Integer_64 := (if F.Scale = 0 then 0 else 2 ** (F.Scale - 1));
      Highest : constant Integer_32 := 2 ** (Bits - 1) - 1;
      Speed   : constant Integer_16 := (if Fast then 16 else 8);
      Recent  : Natural := F.Recent;
      Total   : Integer_64;
      Value   : Integer_32;
   begin
      for Sample of Tile (0 .. Count - 1) loop
         declare
            Past  : Sample_List renames F.Past (Recent .. Recent + Order - 1);
            Steps : Weight_List renames F.Steps (Recent .. Recent + Order - 1);
         begin
            Total := Half;
            for K in 0 .. Order - 1 loop
               Total := Total + Integer_64 (F.Weights (K)) * Integer_64 (Past (Past'First + K));
            end loop;
            if Sample > 0 then
               for K in 0 .. Order - 1 loop
                  F.Weights (K) := Sum (F.Weights (K), Steps (Steps'First + K));
               end loop;
            elsif Sample < 0 then
               for K in 0 .. Order - 1 loop
                  F.Weights (K) := Difference (F.Weights (K), Steps (Steps'First + K));
               end loop;
            end if;
         end;
         Value := Sum (Sample, Shifted (Wrapped (Total), F.Scale));
         if Recent = 0 then
            F.Past (Order .. 2 * Order - 1) := F.Past (0 .. Order - 1);
            F.Steps (Order .. 2 * Order - 1) := F.Steps (0 .. Order - 1);
            Recent := Order;
         end if;
         Recent := Recent - 1;
         F.Past (Recent) := Integer_32'Max (-Highest - 1, Integer_32'Min (Highest, Value));
         F.Steps (Recent) := Sign (Value) * Speed;
         F.Steps (Recent + Order / 16) := Shifted (F.Steps (Recent + Order / 16), 2);
         F.Steps (Recent + Order / 8) := Shifted (F.Steps (Recent + Order / 8), 1);
         F.Steps (Recent + Order) := 0;
         Sample := Value;
      end loop;
      F.Recent := Recent;
   end Run_Filter;

   type Flags is array (Channel) of Boolean;

   --  Undo the filter across the channels.
   procedure Run_Joint (Item : in out Lossless_Core; Coded : Flags; Count : Positive) is
      Length  : constant Positive := Item.Joint_Order * Item.Channels;
      Highest : constant Integer_32 := 2 ** (Item.Bits - 1) - 1;
      Half    : constant Integer_64 := (if Item.Joint_Scale = 0 then 0 else 2 ** (Item.Joint_Scale - 1));
      Errors  : array (Channel) of Integer_32 := [others => 0];
      Total   : Integer_64;
      Place   : Natural := Item.Joint_Place;
   begin
      for S in 0 .. Count - 1 loop
         for C in 1 .. Item.Channels loop
            Errors (C) := Item.Tile (C) (S);
            if Coded (C) then
               Total := Half;
               for K in 0 .. Length - 1 loop
                  Total := Total + Integer_64 (Item.Joint_Past (Place + K)) * Integer_64 (Item.Joint_By (C) (K));
               end loop;
               for K in 1 .. C - 1 loop
                  Total := Total + Integer_64 (Item.Tile (K) (S)) * Integer_64 (Item.Joint_Now (C, K));
               end loop;
               Item.Tile (C) (S) := Sum (Errors (C), Shifted (Wrapped (Total), Item.Joint_Scale));
            end if;
         end loop;
         for C in 1 .. Item.Channels loop
            if Errors (C) > 0 then
               for K in 0 .. Length - 1 loop
                  Item.Joint_By (C) (K) := Sum (Item.Joint_By (C) (K), Item.Joint_Steps (Place + K));
               end loop;
               for K in 1 .. C - 1 loop
                  Item.Joint_Now (C, K) := Sum (Item.Joint_Now (C, K), Sign (Item.Tile (K) (S)));
               end loop;
            elsif Errors (C) < 0 then
               for K in 0 .. Length - 1 loop
                  Item.Joint_By (C) (K) := Difference (Item.Joint_By (C) (K), Item.Joint_Steps (Place + K));
               end loop;
               for K in 1 .. C - 1 loop
                  Item.Joint_Now (C, K) := Difference (Item.Joint_Now (C, K), Sign (Item.Tile (K) (S)));
               end loop;
            end if;
         end loop;
         for C in reverse 1 .. Item.Channels loop
            Place := Place - 1;
            Item.Joint_Past (Place) :=
              Integer_32'Max (-Highest - 1, Integer_32'Min (Highest, Item.Tile (C) (S)));
            Item.Joint_Steps (Place) := Sign (Item.Tile (C) (S));
         end loop;
         if Place = 0 then
            Item.Joint_Past (Length .. 2 * Length - 1) := Item.Joint_Past (0 .. Length - 1);
            Item.Joint_Steps (Length .. 2 * Length - 1) := Item.Joint_Steps (0 .. Length - 1);
            Place := Length;
         end if;
      end loop;
      Item.Joint_Place := Place;
   end Run_Joint;

   --  Undo the short filter, whose weights do not change.
   procedure Run_Short (Item : in out Lossless_Core; Count : Positive) is
      Order : constant Positive := Item.Short_Order;
      Total : Integer_64;
   begin
      for C in 1 .. Item.Channels loop
         declare
            Tile  : Sample_List renames Item.Tile (C);
            Short : Sample_List renames Item.States (C).Short;
         begin
            for S in 0 .. Count - 1 loop
               Total := 0;
               for K in 0 .. Order - 1 loop
                  Total := Total
                    + Integer_64 (if K < S then Tile (S - K - 1) else Short (K - S)) * Integer_64 (Item.Short_By (K));
               end loop;
               Tile (S) := Sum (Tile (S), Shifted (Wrapped (Total), Item.Short_Scale));
            end loop;
            for K in reverse 0 .. Order - 1 loop
               Short (K) := (if Count <= K then Short (K - Count) else Tile (Count - K - 1));
            end loop;
         end;
      end loop;
   end Run_Short;

   --  Decode the next tile, which holds samples of every channel.
   procedure Decode_Tile
     (Item  : in out Lossless_Core;
      Count : Positive;
      From  : in out Reader;
      Data  : Byte_Array;
      Zeros : out Natural;                --  bits that every sample has at its end
      Known : out Boolean;                --  False when the filters are needed but not set up yet
      Fault : out WMA_Sound.Problem)
   is
      Anew  : constant Boolean := One_Bit (From, Data);
      Plain : Boolean;
      Coded : Flags := [others => True];
      Good  : Boolean;
   begin
      Zeros := 0;
      Known := False;
      Fault := No_Problem;
      if Anew then
         Read_Setup (Item, From, Data, Fault);
         if Fault /= No_Problem then
            return;
         end if;
      end if;
      Plain := One_Bit (From, Data);
      Known := Plain or else Item.Ready;
      if not Known then
         return;
      end if;
      if not Plain then
         for C in 1 .. Item.Channels loop
            Coded (C) := One_Bit (From, Data);
         end loop;
         if Item.Newer and then One_Bit (From, Data) then
            --  A further filter, of which no stream is known.
            Fault := Unknown_Feature;
            return;
         end if;
      end if;
      if One_Bit (From, Data) then
         Zeros := Field (From, Data, 5);
      end if;
      if Zeros >= Item.Bits + (if Plain then 0 else 1) or else MSB_Bits.Overrun (From) then
         Fault := Damaged;
         return;
      end if;
      if Plain then
         for C in 1 .. Item.Channels loop
            for S in 0 .. Count - 1 loop
               Item.Tile (C) (S) := Signed_Field (From, Data, Item.Bits - Zeros);
            end loop;
         end loop;
         return;
      end if;
      for C in 1 .. Item.Channels loop
         if Coded (C) then
            Read_Errors (Item, C, Count, Anew, From, Data, Good);
            if not Good then
               Fault := Damaged;
               return;
            end if;
            Set_Speed (Item, C, Fast => Anew);
            for F in reverse 1 .. Item.States (C).Count loop
               Run_Filter (Item.States (C).Filters (F), Item.Tile (C), Count, Item.Bits, Anew);
            end loop;
         else
            Item.Tile (C) (0 .. Count - 1) := [others => 0];
         end if;
      end loop;
      if Item.Joint_On then
         Run_Joint (Item, Coded, Count);
      end if;
      if Item.Pair_On and then Item.Channels = 2 and then (Coded (1) or else Coded (2)) then
         for S in 0 .. Count - 1 loop
            Item.Tile (1) (S) := Wrapped (Integer_64 (Item.Tile (1) (S)) - Integer_64 (Shifted (Item.Tile (2) (S), 1)));
            Item.Tile (2) (S) := Sum (Item.Tile (2) (S), Item.Tile (1) (S));
         end loop;
      end if;
      if Item.Short_On then
         Run_Short (Item, Count);
      end if;
      if Item.Quantum /= 1 then
         for C in 1 .. Item.Channels loop
            for Sample of Item.Tile (C) (0 .. Count - 1) loop
               Sample := Wrapped (Integer_64 (Sample) * Integer_64 (Item.Quantum));
            end loop;
         end loop;
      end if;
   end Decode_Tile;

   overriding procedure Decode_Frame
     (Item  : in out Lossless_Core;
      From  : in out WMA_Frames.Reader;
      Data  : Byte_Array;
      Start : Long_Long_Integer;
      Into  : in out Sound_Sinks.Sink;
      More  : out Boolean;
      Fault : in out WMA_Sound.Problem)
   is
      Length  : Natural := 0;
      Divided : Block_Lists;
      Good    : Boolean;
      Cut     : Natural := 0;             --  samples to leave out at the end
      Ignored : Natural;
      Given   : Natural;
      Done    : array (Channel) of Natural := [others => 0];
      Next    : array (Channel) of Natural := [others => 0];
      Position_Bits : constant Positive := WMA_Codes.Log_2 (2 * Item.Frame);
   begin
      More := False;
      if Item.Prefixed then
         Length := Field (From, Data, Item.Length_Bits);
      end if;
      Read_Blocks (Item, False, Divided, From, Data, Good);
      if not Good then
         Fault := Damaged;
         return;
      end if;
      if Item.Ranged then
         Ignored := Field (From, Data, 8);
      end if;
      if One_Bit (From, Data) then
         if One_Bit (From, Data) then
            --  Samples to leave out at the start, which players do not.
            Ignored := Field (From, Data, Position_Bits);
         end if;
         if One_Bit (From, Data) then
            Cut := Field (From, Data, Position_Bits);
         end if;
      end if;
      pragma Unreferenced (Ignored);
      while (for some C in 1 .. Item.Channels => Done (C) < Item.Frame) loop
         declare
            Place : Natural := Item.Frame;
            Count : Positive := 1;
            Zeros : Natural;
            Known : Boolean;
         begin
            for C in 1 .. Item.Channels loop
               if Done (C) < Place then
                  Place := Done (C);
                  Count := Divided (C).Lengths (Next (C));
               end if;
            end loop;
            Decode_Tile (Item, Count, From, Data, Zeros, Known, Fault);
            if Fault /= No_Problem then
               return;
            end if;
            --  While the filters are not known, the frame is silent and the next one is looked for.
            exit when not Known;
            for C in 1 .. Item.Channels loop
               if Done (C) = Place and then Divided (C).Lengths (Next (C)) = Count then
                  for S in 0 .. Count - 1 loop
                     --  As a number of 32 bits, whose lowest are not used.
                     Item.Whole (C) (Place + S) :=
                       Signed (Shift_Left (Bits_Of (Item.Tile (C) (S)), Integer'Min (32, 32 - Item.Bits + Zeros)));
                  end loop;
                  Done (C) := Place + Count;
                  Next (C) := Next (C) + 1;
               end if;
            end loop;
         end;
      end loop;
      Given := Item.Frame - Integer'Min (Item.Frame, Cut);
      declare
         First : constant Natural := Frames (Into);
         Sound : MDCT.Real_Array (0 .. Item.Frame - 1);
      begin
         Extend (Into, Given, Good);
         if not Good then
            Fault := Too_Much;
            return;
         end if;
         for C in 1 .. Item.Channels loop
            if Done (C) = Item.Frame then
               for S in Sound'Range loop
                  Sound (S) := Long_Float (Shifted (Item.Whole (C) (S), 32 - Item.Bits));
               end loop;
               Put (Into, C, First, Sound (0 .. Given - 1));
            end if;
         end loop;
      end;
      if (for some C in 1 .. Item.Channels => Done (C) < Item.Frame) then
         if Item.Prefixed and then Start + Long_Long_Integer (Length) > MSB_Bits.Bit_Position (From) then
            MSB_Bits.Skip
              (From, Data, Integer (Start + Long_Long_Integer (Length) - MSB_Bits.Bit_Position (From) - 1));
            More := One_Bit (From, Data);
         else
            --  Where the next frame begins is not known.
            Item.Broken := True;
         end if;
         return;
      end if;
      Read_End (Item, From, Data, Start, Length, More, Good);
      if not Good then
         Fault := Damaged;
      end if;
   end Decode_Frame;

   overriding procedure Decode
     (Item   : in out Lossless_Core;
      Packet : Byte_Array;
      Into   : in out Sound_Sinks.Sink;
      Where  : out WMA_Sound.Place;
      Fault  : out WMA_Sound.Problem)
   is
      Before : constant Natural := Frames (Into);
   begin
      Item.Broken := False;
      WMA_Frames.Frame_Core (Item).Decode (Packet, Into, Where, Fault);
      if Item.Broken then
         --  Silent frames, and nobody knows how many there should be.
         Drop_Last (Into, Frames (Into) - Before);
         Where.Known := False;
         Item.Astray := True;
      elsif Item.Astray and then Where.Known then
         --  So the time of this packet counts, which is that of the first frame that begins in it.
         Where.Strays := False;
         Item.Astray := False;
      end if;
   end Decode;

   overriding procedure Drain (Item : in out Lossless_Core; Into : in out Sound_Sinks.Sink) is
      More  : Boolean;
      Fault : WMA_Sound.Problem := No_Problem;
   begin
      if not Item.Prefixed then
         Decode_Kept (Item, True, Into, More, Fault);
      end if;
      Reset (Item);
   end Drain;

end Audiolib.Internal.WMA_Lossless;
