with Ada.Numerics.Long_Elementary_Functions;
with Audiolib.Internal.Code_Books;
with Audiolib.Internal.MSB_Bits;
with Audiolib.Internal.WMA_Codes;
with Audiolib.Internal.WMA_Tables;
with Interfaces;

package body Audiolib.Internal.WMA_Pro is

   use Ada.Numerics.Long_Elementary_Functions;
   use Interfaces;
   use Audiolib.Internal.Sound_Sinks;
   use Audiolib.Internal.WMA_Sound;

   package T renames Audiolib.Internal.WMA_Tables;

   --  The limits of the bands in hertz.
   Limits : constant array (1 .. Max_Bands) of Positive :=
     [100, 200, 300, 400, 510, 630, 770, 920, 1_080, 1_270, 1_480, 1_720, 2_000, 2_320, 2_700, 3_150, 3_700, 4_400,
      5_300, 6_400, 7_700, 9_500, 12_000, 15_500, 20_675, 28_575, 41_375, 63_875];

   --  The greatest quantization step that is taken for sound; a step is a twentieth of a decade.
   Max_Step : constant := 2_000;

   ---------------------------------------------------------------------------------------------------------------
   --  Setting up.

   overriding procedure Configure
     (Item : in out Pro_Core; Stream : WMA_Sound.Format; Fault : out WMA_Sound.Problem)
   is
      Rate : constant Positive := Stream.Sample_Rate;
   begin
      Take_Format (Item, Stream, 3 * Integer'Max (1, Stream.Block_Align) + 1, Fault);
      if Fault /= No_Problem then
         return;
      elsif Stream.Bits not in 1 .. 32 or else Item.Frame / 2 ** (Item.Sizes - 1) < 2 ** Min_Bits then
         Fault := Damaged;
         return;
      elsif Item.Frame > Max_Frame then
         Fault := Unknown_Feature;
         return;
      end if;
      Item.Phantom := Stream.Mask = 16#3F#;
      Item.Low_Channel := 0;
      if (Stream.Mask and 8) /= 0 then
         for Bit in 0 .. 3 loop
            if (Shift_Right (Stream.Mask, Bit) and 1) = 1 then
               Item.Low_Channel := Item.Low_Channel + 1;
            end if;
         end loop;
      end if;
      for S in 0 .. Item.Sizes - 1 loop
         declare
            Info  : Size_Info renames Item.Of_Size (S);
            Lines : constant Positive := Item.Frame / 2 ** S;
         begin
            Info := (others => <>);
            for L of Limits loop
               declare
                  Edge : constant Natural :=
                    Natural ((Long_Long_Integer (2 * Lines) * Long_Long_Integer (L) / Long_Long_Integer (Rate) + 2)
                             / 4 * 4);
               begin
                  if Edge > Info.Edges (Info.Bands) then
                     Info.Bands := Info.Bands + 1;
                     Info.Edges (Info.Bands) := Edge;
                  end if;
                  exit when Edge >= Lines;
               end;
            end loop;
            if Info.Bands = 0 then
               Fault := Damaged;
               return;
            end if;
            Info.Edges (Info.Bands) := Lines;
            Info.Low_Lines := Integer'Min
              (Lines, Integer'Max (4, Integer ((440 * Long_Long_Integer (Lines) + 3 * Long_Long_Integer (Rate / 2) - 1)
                                               / Long_Long_Integer (Rate))));
            MDCT.Prepare (Item.Plans (S), 2 * Lines);
            Make_Window (Item.Windows (Lines .. 2 * Lines - 1));
         end;
      end loop;
      for S in 0 .. Item.Sizes - 1 loop
         for B in 0 .. Item.Of_Size (S).Bands - 1 loop
            declare
               Middle : constant Natural :=
                 (Item.Of_Size (S).Edges (B) + Item.Of_Size (S).Edges (B + 1) - 1) * 2 ** S / 2;
            begin
               for Other in 0 .. Item.Sizes - 1 loop
                  declare
                     There : Natural := 0;
                  begin
                     while There < Item.Of_Size (Other).Bands - 1
                       and then Item.Of_Size (Other).Edges (There + 1) * 2 ** Other < Middle
                     loop
                        There := There + 1;
                     end loop;
                     Item.Of_Size (S).Maps (Other) (B) := There;
                  end;
               end loop;
            end;
         end loop;
      end loop;
      Reset (Item);
      Fault := No_Problem;
   end Configure;

   overriding procedure Reset (Item : in out Pro_Core) is
   begin
      for C of Item.Past loop
         C := (Before => Item.Frame, others => <>);
      end loop;
      WMA_Frames.Reset (WMA_Frames.Frame_Core (Item));
      Item.Primed := False;
      Item.Rest := 0;
      Item.Mixed := False;
      Item.Mixed_To := 0;
   end Reset;

   ---------------------------------------------------------------------------------------------------------------
   --  Decoding a block.

   --  The channels of a block, or of a group that is mixed.
   type Channel_List is array (Channel) of Channel;
   type Band_Flags is array (Band) of Boolean;

   type Group is record
      Members : Channel_List := [others => 1];
      Count   : Natural := 0;
      Mixes   : Boolean := False;
      By      : Matrix := [others => [others => 0.0]];
      In_Band : Band_Flags := [others => True];
   end record;

   type Group_List is array (Channel) of Group;

   --  The symbol of Single that a larger number follows.
   Large : constant := 100;

   --  A matrix given as rotations of pairs of channels.
   procedure Read_Rotations (Into : in out Matrix; Count : Positive; From : in out Reader; Data : Byte_Array) is
      Angles : array (0 .. Max_Channels * (Max_Channels - 1) / 2 - 1) of Natural := [others => 0];
      Offset : Natural := 0;
   begin
      for A in 0 .. Count * (Count - 1) / 2 - 1 loop
         Angles (A) := Field (From, Data, 6);
      end loop;
      Into := [others => [others => 0.0]];
      for K in 1 .. Count loop
         Into (K, K) := (if One_Bit (From, Data) then 1.0 else -1.0);
      end loop;
      for I in 2 .. Count loop
         for X in 1 .. I - 1 loop
            declare
               Angle  : constant Long_Float :=
                 Long_Float (Angles (Offset + X - 1)) * Ada.Numerics.Pi / 64.0;
               Sine   : constant Long_Float := Sin (Angle);
               Cosine : constant Long_Float := Cos (Angle);
            begin
               for Y in 1 .. I loop
                  declare
                     First  : constant Long_Float := Into (X, Y);
                     Second : constant Long_Float := Into (I, Y);
                  begin
                     Into (X, Y) := First * Sine - Second * Cosine;
                     Into (I, Y) := First * Cosine + Second * Sine;
                  end;
               end loop;
            end;
         end loop;
         Offset := Offset + I - 1;
      end loop;
   end Read_Rotations;

   --  Which channels are mixed with which others, and how.
   procedure Read_Groups
     (Item    : in out Pro_Core;
      Present : Channel_List;
      Count   : Channel;
      Bands   : Positive;
      From    : in out Reader;
      Data    : Byte_Array;
      Groups  : out Group_List;
      Used    : out Natural;
      Fault   : in out WMA_Sound.Problem)
   is
      Left : Natural := Count;

      procedure Take (Default : T.Mix_List; Size : Positive; By : in out Matrix) is
      begin
         for R in 1 .. Size loop
            for K in 1 .. Size loop
               By (R, K) := Long_Float (Default (Default'First + (R - 1) * Size + K - 1)) / 256.0;
            end loop;
         end loop;
      end Take;
   begin
      Groups := [others => <>];
      Used := 0;
      if Item.Channels = 1 then
         return;
      elsif One_Bit (From, Data) then
         Fault := Unknown_Feature;
         return;
      end if;
      while Left > 0 and then Used < Count loop
         Used := Used + 1;
         declare
            G : Group renames Groups (Used);
         begin
            for K in 1 .. Count loop
               declare
                  C : Channel_State renames Item.Past (Present (K));
               begin
                  if not C.Grouped and then (Left <= 2 or else One_Bit (From, Data)) then
                     C.Grouped := True;
                     G.Count := G.Count + 1;
                     G.Members (G.Count) := Present (K);
                  end if;
               end;
            end loop;
            if G.Count = 2 then
               if One_Bit (From, Data) then
                  if One_Bit (From, Data) then
                     Fault := Unknown_Feature;
                     return;
                  end if;
               else
                  G.Mixes := True;
                  declare
                     Gain : constant Long_Float := (if Item.Channels = 2 then 1.0 else 181.0 / 256.0);
                  begin
                     G.By (1, 1) := Gain;
                     G.By (1, 2) := -Gain;
                     G.By (2, 1) := Gain;
                     G.By (2, 2) := Gain;
                  end;
               end if;
            elsif G.Count > 2 and then One_Bit (From, Data) then
               G.Mixes := True;
               if One_Bit (From, Data) then
                  Read_Rotations (G.By, G.Count, From, Data);
                  for R in 1 .. G.Count loop
                     for K in 1 .. G.Count loop
                        G.By (R, K) := Long_Float'Rounding (G.By (R, K) * 256.0) / 256.0;
                     end loop;
                  end loop;
               else
                  case G.Count is
                     when 3 => Take (T.Mix_3, 3, G.By);
                     when 4 => Take (T.Mix_4, 4, G.By);
                     when 5 => Take (T.Mix_5, 5, G.By);
                     when 6 => Take (T.Mix_6, 6, G.By);
                     when others =>
                        --  No stream is known that shows the matrix of more channels.
                        Fault := Unknown_Feature;
                        return;
                  end case;
               end if;
            end if;
            if G.Mixes and then not One_Bit (From, Data) then
               for B in 0 .. Bands - 1 loop
                  G.In_Band (B) := One_Bit (From, Data);
               end loop;
            end if;
            Left := Left - G.Count;
         end;
      end loop;
   end Read_Groups;

   --  The lines of a block, at First of the channel's room.
   procedure Read_Lines
     (Past  : in out Channel_State;
      First : Natural;
      Lines : Positive;
      Fixed : Boolean;                   --  the number of lines in groups was sent
      From  : in out Reader;
      Data  : Byte_Array;
      Good  : out Boolean)
   is
      Runs   : Code_Books.Run_Book renames WMA_Codes.Pro_Runs (if One_Bit (From, Data) then 2 else 1).all;
      Line   : Natural := 0;
      Zeros  : Natural := 0;
      Sparse : Boolean := False;
      Symbol : Natural;

      type Four is array (0 .. 3) of Unsigned_32;
      Values : Four;

      procedure Read_One (Value : out Unsigned_32) is
         More : Unsigned_32;
      begin
         Code_Books.Read (WMA_Codes.Single, From, Data, Symbol);
         Value := Unsigned_32 (Symbol);
         if Symbol = Large then
            WMA_Codes.Read_Large (From, Data, More);
            Value := Value + More;
         end if;
      end Read_One;
   begin
      Good := False;
      while (Fixed or else not Sparse) and then Line + 3 < Past.Vectors loop
         Code_Books.Read (WMA_Codes.Fours, From, Data, Symbol);
         if Symbol = 0 then
            for K in 0 .. 1 loop
               Code_Books.Read (WMA_Codes.Pairs, From, Data, Symbol);
               if Symbol = 0 then
                  Read_One (Values (2 * K));
                  Read_One (Values (2 * K + 1));
               else
                  Values (2 * K) := Unsigned_32 ((Symbol - 1) / 16);
                  Values (2 * K + 1) := Unsigned_32 ((Symbol - 1) mod 16);
               end if;
            end loop;
         else
            for K in Values'Range loop
               Values (K) := Unsigned_32 ((Symbol - 1) / 16 ** (3 - K) mod 16);
            end loop;
         end if;
         for V of Values loop
            if V = 0 then
               Past.Room (First + Line) := 0.0;
               Zeros := Zeros + 1;
               Sparse := Sparse or else Zeros > Lines / 256;
            else
               Past.Room (First + Line) :=
                 (if One_Bit (From, Data) then Long_Float (V) else -Long_Float (V));
               Zeros := 0;
            end if;
            Line := Line + 1;
         end loop;
         if MSB_Bits.Overrun (From) then
            return;
         end if;
      end loop;
      Past.Room (First + Line .. First + Lines - 1) := [others => 0.0];
      while Line < Lines loop
         Code_Books.Read (Runs.Code, From, Data, Symbol);
         exit when Symbol = 1;
         declare
            Level : Unsigned_32;
         begin
            if Symbol = 0 then
               WMA_Codes.Read_Large (From, Data, Level);
               if One_Bit (From, Data) then
                  if One_Bit (From, Data) then
                     if One_Bit (From, Data) then
                        return;
                     end if;
                     Line := Line + Field (From, Data, WMA_Codes.Log_2 (Lines - 1) + 1) + 4;
                  else
                     Line := Line + Field (From, Data, 2) + 1;
                  end if;
               end if;
            else
               Level := Unsigned_32 (Runs.Levels (Symbol + 1));
               Line := Line + Runs.Runs (Symbol + 1);
            end if;
            if Line >= Lines then
               return;
            end if;
            Past.Room (First + Line) :=
              (if One_Bit (From, Data) then Long_Float (Level) else -Long_Float (Level));
            Line := Line + 1;
         end;
      end loop;
      Good := not MSB_Bits.Overrun (From);
   end Read_Lines;

   --  The scale factors of a block of a channel: sent, or those before stretched to the bands of this size.
   procedure Read_Factors
     (Item : in out Pro_Core;
      Past : in out Channel_State;
      Size : Size_Index;
      From : in out Reader;
      Data : Byte_Array;
      Good : out Boolean)
   is
      Info   : Size_Info renames Item.Of_Size (Size);
      Set    : Factor_List renames Past.Factors (1 - Past.Sent);
      Symbol : Natural;
      Value  : Integer;
      Place  : Natural;
   begin
      Good := False;
      Past.Used := 1 - Past.Sent;
      if Past.Kept then
         for B in 0 .. Info.Bands - 1 loop
            Set (B) := Past.Factors (Past.Sent) (Info.Maps (Past.Sent_For) (B));
         end loop;
      end if;
      if Past.Next = 0 or else One_Bit (From, Data) then
         if not Past.Kept then
            Past.Unit := Field (From, Data, 2) + 1;
            Value := 45 / Past.Unit;
            for B in 0 .. Info.Bands - 1 loop
               Code_Books.Read (WMA_Codes.Scale, From, Data, Symbol);
               Value := Value + Symbol - 60;
               Set (B) := Value;
            end loop;
         else
            Place := 0;
            while Place < Info.Bands loop
               Code_Books.Read (WMA_Codes.Scale_Run, From, Data, Symbol);
               exit when Symbol = 1;
               if Symbol = 0 then
                  Value := Field (From, Data, 8);
                  Place := Place + Field (From, Data, 5);
               else
                  Value := T.Scale_Changes (Symbol);
                  Place := Place + T.Scale_Runs (Symbol);
               end if;
               if not One_Bit (From, Data) then
                  Value := -Value;
               end if;
               if Place >= Info.Bands then
                  return;
               end if;
               Set (Place) := Set (Place) + Value;
               Place := Place + 1;
            end loop;
         end if;
         Past.Sent := 1 - Past.Sent;
         Past.Sent_For := Size;
         Past.Kept := True;
      end if;
      Past.Highest := Integer'First;
      for B in 0 .. Info.Bands - 1 loop
         Past.Highest := Integer'Max (Past.Highest, Past.Factors (Past.Used) (B));
      end loop;
      Good := True;
   end Read_Factors;

   --  Decode the next block of the channels that are furthest behind.
   procedure Decode_Block
     (Item  : in out Pro_Core;
      From  : in out Reader;
      Data  : Byte_Array;
      Count : out Natural;                --  the channels that had one
      Fault : in out WMA_Sound.Problem)
   is
      Place   : Natural := Item.Frame;
      Lines   : Positive := Item.Frame;
      Present : Channel_List := [others => 1];
      Size    : Size_Index;
      Groups  : Group_List;
      Used    : Natural;
      Coded   : Boolean := False;
      Fixed   : Boolean := False;
      Step    : Integer;
      Good    : Boolean;
   begin
      Count := 0;
      for C in 1 .. Item.Channels loop
         Item.Past (C).Grouped := False;
         if Item.Past (C).Done < Place then
            Place := Item.Past (C).Done;
            Lines := Item.Past (C).Blocks.Lengths (Item.Past (C).Next);
         end if;
      end loop;
      for C in 1 .. Item.Channels loop
         if Item.Past (C).Done = Place and then Item.Past (C).Blocks.Lengths (Item.Past (C).Next) = Lines then
            Item.Past (C).Done := Place + Lines;
            Count := Count + 1;
            Present (Count) := C;
         end if;
      end loop;
      Size := WMA_Codes.Log_2 (Item.Frame / Lines);
      Place := Place + Item.Frame / 2;
      --  Bits to be passed over.
      if One_Bit (From, Data) then
         declare
            Extra : Natural := Field (From, Data, 2);
         begin
            if Extra = 0 then
               Extra := Field (From, Data, Field (From, Data, 4)) + 1;
            end if;
            MSB_Bits.Skip (From, Data, Extra);
            if MSB_Bits.Overrun (From) then
               Fault := Damaged;
               return;
            end if;
         end;
      end if;
      if One_Bit (From, Data) then
         Fault := Unknown_Feature;
         return;
      end if;
      Read_Groups (Item, Present, Count, Item.Of_Size (Size).Bands, From, Data, Groups, Used, Fault);
      if Fault /= No_Problem then
         return;
      end if;
      for K in 1 .. Count loop
         Item.Past (Present (K)).Coded := One_Bit (From, Data);
         Coded := Coded or else Item.Past (Present (K)).Coded;
      end loop;
      Fault := Damaged;
      if Coded then
         Fixed := One_Bit (From, Data);
         for K in 1 .. Count loop
            Item.Past (Present (K)).Vectors :=
              (if Fixed then 4 * Field (From, Data, WMA_Codes.Log_2 ((Lines + 3) / 4) + 1) else Lines);
            if Item.Past (Present (K)).Vectors > Lines then
               return;
            end if;
         end loop;
         --  The quantization step.
         Step := Field (From, Data, 6);
         if Step >= 32 then
            Step := Step - 64;
         end if;
         if Step in -32 | 31 then
            declare
               More : Natural;
               Sum  : Natural := 0;
            begin
               loop
                  More := Field (From, Data, 5);
                  Sum := Sum + More;
                  exit when More /= 31 or else Sum > Max_Step;
               end loop;
               Step := (if Step = 31 then Step + Sum else Step - Sum);
            end;
         end if;
         Step := Step + 90 * Item.Bits / 16;
         if Step not in -Max_Step .. Max_Step then
            return;
         end if;
         if Count = 1 then
            Item.Past (Present (1)).Step := Step;
         else
            declare
               Width : constant Natural := Field (From, Data, 3);
            begin
               for K in 1 .. Count loop
                  Item.Past (Present (K)).Step := Step;
                  if One_Bit (From, Data) then
                     Item.Past (Present (K)).Step := Step + Field (From, Data, Width) + 1;
                  end if;
               end loop;
            end;
         end if;
         for K in 1 .. Count loop
            Read_Factors (Item, Item.Past (Present (K)), Size, From, Data, Good);
            if not Good then
               return;
            end if;
         end loop;
      end if;
      for K in 1 .. Count loop
         declare
            Past : Channel_State renames Item.Past (Present (K));
         begin
            if Past.Coded then
               Read_Lines (Past, Place, Lines, Fixed, From, Data, Good);
               if not Good then
                  return;
               end if;
            else
               Past.Room (Place .. Place + Lines - 1) := [others => 0.0];
            end if;
         end;
      end loop;
      Fault := No_Problem;
      if Coded then
         for G of Groups (1 .. Used) loop
            if G.Mixes then
               for B in 0 .. Item.Of_Size (Size).Bands - 1 loop
                  declare
                     Low  : constant Natural := Place + Item.Of_Size (Size).Edges (B);
                     High : constant Natural := Place + Item.Of_Size (Size).Edges (B + 1) - 1;
                     Taken : array (Channel) of Long_Float;
                     Sum   : Long_Float;
                  begin
                     if G.In_Band (B) then
                        for L in Low .. High loop
                           for K in 1 .. G.Count loop
                              Taken (K) := Item.Past (G.Members (K)).Room (L);
                           end loop;
                           for R in 1 .. G.Count loop
                              Sum := 0.0;
                              for K in 1 .. G.Count loop
                                 Sum := Sum + Taken (K) * G.By (R, K);
                              end loop;
                              Item.Past (G.Members (R)).Room (L) := Sum;
                           end loop;
                        end loop;
                     elsif Item.Channels = 2 then
                        for K in 1 .. 2 loop
                           for L in Low .. High loop
                              Item.Past (K).Room (L) := Item.Past (K).Room (L) * (181.0 / 128.0);
                           end loop;
                        end loop;
                     end if;
                  end;
               end loop;
            end if;
         end loop;
         for K in 1 .. Count loop
            declare
               Past  : Channel_State renames Item.Past (Present (K));
               --  The transform of this format has the opposite sign.
               Whole : constant Long_Float := -2.0 / Long_Float (Lines) * 2.0 ** (1 - Item.Bits);
            begin
               for B in 0 .. Item.Of_Size (Size).Bands - 1 loop
                  declare
                     Power : constant Integer :=
                       Past.Step - (Past.Highest - Past.Factors (Past.Used) (B)) * Past.Unit;
                     Scale : constant Long_Float :=
                       (if Power < -Max_Step then 0.0 else Whole * 10.0 ** (Long_Float (Power) / 20.0));
                  begin
                     for L in Item.Of_Size (Size).Edges (B) .. Item.Of_Size (Size).Edges (B + 1) - 1 loop
                        Item.Lines (L) := Past.Room (Place + L) * Scale;
                     end loop;
                  end;
               end loop;
               if Present (K) = Item.Low_Channel then
                  Item.Lines (Item.Of_Size (Size).Low_Lines .. Lines - 1) := [others => 0.0];
               end if;
               MDCT.Inverse (Item.Plans (Size), Item.Lines (0 .. Lines - 1), Item.Sound (0 .. 2 * Lines - 1));
               Past.Room (Place .. Place + Lines - 1) := Item.Sound (Lines / 2 .. Lines / 2 + Lines - 1);
            end;
         end loop;
      end if;
      --  Blend with the block before.
      for K in 1 .. Count loop
         declare
            Past   : Channel_State renames Item.Past (Present (K));
            Length : constant Positive := Integer'Min (Lines, Past.Before);
            From_S : constant Natural := Place - Length / 2;
            To_S   : constant Natural := Place + Length / 2 - 1;
         begin
            for I in 0 .. Length / 2 - 1 loop
               declare
                  Old  : constant Long_Float := Past.Room (From_S + I);
                  Now  : constant Long_Float := Past.Room (To_S - I);
                  Rise : constant Long_Float := Item.Windows (Length + I);
                  Fall : constant Long_Float := Item.Windows (2 * Length - 1 - I);
               begin
                  Past.Room (From_S + I) := Old * Fall - Now * Rise;
                  Past.Room (To_S - I) := Old * Rise + Now * Fall;
               end;
            end loop;
            Past.Before := Lines;
            Past.Next := Past.Next + 1;
         end;
      end loop;
   end Decode_Block;

   ---------------------------------------------------------------------------------------------------------------
   --  Frames and packets.

   --  Mix the channels as the frame's matrix says, in the samples that no later block changes. The matrix of the frame
   --  before goes over into this one.
   procedure Mix (Item : in out Pro_Core; By : Matrix; Settled : Natural) is
      From   : constant Natural := Item.Mixed_To;
      To     : constant Natural := Item.Frame + Settled;
      Glides : constant Boolean := Item.Mixed and then Item.Last_Mix /= By;
      Share  : Long_Float := 1.0;
      Taken  : array (Channel) of Long_Float;
      Sum    : Long_Float;
   begin
      for S in From .. To - 1 loop
         if Glides then
            Share := Long_Float (S - From) / Long_Float (To - From);
         end if;
         for C in 1 .. Item.Channels loop
            Taken (C) := Item.Past (C).Room (S);
         end loop;
         for R in 1 .. Item.Channels loop
            Sum := 0.0;
            for K in 1 .. Item.Channels loop
               Sum := Sum + Taken (K)
                 * (if Glides then Item.Last_Mix (R, K) * (1.0 - Share) + By (R, K) * Share else By (R, K));
            end loop;
            Item.Past (R).Room (S) := Sum;
         end loop;
      end loop;
   end Mix;

   --  The first frame gives no samples: it lacks the block before.
   overriding procedure Decode_Frame
     (Item  : in out Pro_Core;
      From  : in out Reader;
      Data  : Byte_Array;
      Start : Long_Long_Integer;
      Into  : in out Sound_Sinks.Sink;
      More  : out Boolean;
      Fault : in out WMA_Sound.Problem)
   is
      Length  : Natural := 0;
      Divided : Block_Lists;
      Good    : Boolean;
      Mixes   : Boolean := False;
      By      : Matrix := [others => [others => 0.0]];
      Cut     : Natural := 0;             --  samples to leave out at the end
      Blocks  : Natural := 0;
      Longest : Natural := 0;             --  the longest first block of a channel
      Last    : Natural := 0;             --  and last one
      Settled : Natural;
      Given   : Natural;
      Ignored : Natural;
      Position_Bits : constant Positive := WMA_Codes.Log_2 (2 * Item.Frame);
   begin
      More := False;
      if Item.Prefixed then
         Length := Field (From, Data, Item.Length_Bits);
      end if;
      Read_Blocks (Item, True, Divided, From, Data, Good);
      if not Good then
         Fault := Damaged;
         return;
      end if;
      if Item.Channels > 1 and then One_Bit (From, Data) then
         if One_Bit (From, Data) then
            Mixes := True;
            for R in 1 .. Item.Channels loop
               for K in 1 .. Item.Channels loop
                  declare
                     Value : constant Natural := Field (From, Data, 4);
                  begin
                     By (R, K) := Long_Float (if Value >= 8 then 16 - Value else -Value) / 8.0;
                  end;
               end loop;
            end loop;
         elsif Item.Phantom and then Item.Channels = 6 then
            Mixes := True;
            for K in 1 .. Item.Channels loop
               By (K, K) := (if K = 3 then 0.0 else 1.0);
            end loop;
            By (3, 1) := 0.5;
            By (3, 2) := 0.5;
         end if;
      end if;
      if Item.Ranged then
         Ignored := Field (From, Data, 8);
      end if;
      if One_Bit (From, Data) then
         if One_Bit (From, Data) then
            --  Samples to leave out at the start: that is the frame that is left out anyway.
            Ignored := Field (From, Data, Position_Bits);
         end if;
         if One_Bit (From, Data) then
            Cut := Field (From, Data, Position_Bits);
         end if;
      end if;
      pragma Unreferenced (Ignored);
      for C in 1 .. Item.Channels loop
         declare
            Past : Channel_State renames Item.Past (C);
         begin
            Past.Blocks := Divided (C);
            Past.Done := 0;
            Past.Next := 0;
            Past.Kept := False;
            Blocks := Blocks + Past.Blocks.Count;
            Longest := Natural'Max (Longest, Past.Blocks.Lengths (0));
            Last := Natural'Max (Last, Past.Blocks.Lengths (Past.Blocks.Count - 1));
         end;
      end loop;
      while Blocks > 0 loop
         declare
            Count : Natural;
         begin
            Decode_Block (Item, From, Data, Count, Fault);
            if Fault /= No_Problem then
               return;
            end if;
            Blocks := Blocks - Count;
         end;
      end loop;
      Settled := (Item.Frame - Last) / 2;
      if Mixes then
         Mix (Item, By, Settled);
         Item.Last_Mix := By;
      end if;
      Item.Mixed := Mixes;
      Item.Mixed_To := Settled;
      Item.Rest := Integer'Max (Settled - Cut, 0);
      if Item.Primed then
         Given := Item.Frame - Integer'Min (Item.Frame, Integer'Max (Cut - Settled, 0));
         declare
            First : constant Natural := Frames (Into);
         begin
            Extend (Into, Given, Good);
            if not Good then
               Fault := Too_Much;
               return;
            end if;
            for C in 1 .. Item.Channels loop
               Put (Into, C, First, Item.Past (C).Room (0 .. Given - 1));
            end loop;
         end;
      end if;
      --  The time of a packet is that of the end of the first window that begins in it.
      Item.Ahead := (Item.Frame + Longest) / 2 - (if Item.Primed then 0 else Item.Frame);
      Item.Primed := True;
      for C in 1 .. Item.Channels loop
         Item.Past (C).Room (0 .. Item.Frame / 2 - 1) :=
           Item.Past (C).Room (Item.Frame .. Item.Frame + Item.Frame / 2 - 1);
      end loop;
      if not Item.Prefixed then
         loop
            exit when One_Bit (From, Data);
            if MSB_Bits.Overrun (From) then
               return;
            end if;
         end loop;
      end if;
      Read_End (Item, From, Data, Start, Length, More, Good);
      if not Good then
         Fault := Damaged;
      end if;
   end Decode_Frame;

   overriding procedure Drain (Item : in out Pro_Core; Into : in out Sound_Sinks.Sink) is
      First : Natural;
      Fits  : Boolean;
      Fault : WMA_Sound.Problem := No_Problem;
   begin
      if not Item.Prefixed then
         Decode_Kept (Item, True, Into, Fits, Fault);
      end if;
      First := Frames (Into);
      if Item.Rest > 0 then
         Extend (Into, Item.Rest, Fits);
         if Fits then
            for C in 1 .. Item.Channels loop
               Put (Into, C, First, Item.Past (C).Room (0 .. Item.Rest - 1));
            end loop;
         end if;
      end if;
      Reset (Item);
   end Drain;

end Audiolib.Internal.WMA_Pro;
