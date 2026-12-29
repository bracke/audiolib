with Interfaces;

package body Audiolib_Fixtures.MLP is

   use Interfaces;
   use type Ada.Streams.Stream_Element_Offset;

   subtype Offset is Ada.Streams.Stream_Element_Offset;

   function Rate (Item : Shape) return Positive is
     ((if Item.Rate_Code >= 8 then 44_100 else 48_000) * 2 ** (Item.Rate_Code mod 8));

   --  Bits, one in each element.
   Most_Bits : constant := 8 * 8_190;
   type Bit_List is array (1 .. Most_Bits) of Unsigned_8 range 0 .. 1;
   type Bit_String is record
      Count : Natural := 0;
      Bits  : Bit_List := [others => 0];
   end record;

   procedure Put (Into : in out Bit_String; Value : Unsigned_32; Width : Natural) is
   begin
      for K in reverse 0 .. Width - 1 loop
         Into.Count := Into.Count + 1;
         Into.Bits (Into.Count) := Unsigned_8 (Shift_Right (Value, K) and 1);
      end loop;
   end Put;

   procedure Put_Signed (Into : in out Bit_String; Value : Integer; Width : Positive) is
   begin
      Put (Into, Unsigned_32'Mod (Value) and (Shift_Left (1, Width) - 1), Width);
   end Put_Signed;

   procedure Put (Into : in out Bit_String; Value : Boolean) is
   begin
      Put (Into, Boolean'Pos (Value), 1);
   end Put;

   --  Byte K (0 ..) of a string of whole bytes.
   function Byte_Of (Text : Bit_String; K : Natural) return Unsigned_32 is
      Result : Unsigned_32 := 0;
   begin
      for J in 1 .. 8 loop
         Result := 2 * Result + Unsigned_32 (Text.Bits (8 * K + J));
      end loop;
      return Result;
   end Byte_Of;

   --  The remainder of bits From .. Until divided by the polynomial Divisor of Degree, from the remainder Before on.
   function Remainder
     (Text : Bit_String; From, Until_Bit : Natural; Divisor : Unsigned_32; Degree : Positive; Before : Unsigned_32 := 0)
      return Unsigned_32
   is
      Result : Unsigned_32 := Before;
   begin
      for K in From .. Until_Bit loop
         Result := 2 * Result + Unsigned_32 (Text.Bits (K));
         if (Shift_Right (Result, Degree) and 1) = 1 then
            Result := Result xor Divisor;
         end if;
      end loop;
      return Result;
   end Remainder;

   type Channel_State is record
      Step, Codebook, Low : Natural := 0;
      Fir, Iir            : Natural := 0;
   end record;
   type Channel_List is array (0 .. 7) of Channel_State;
   type Presence is array (0 .. 7) of Boolean;

   --  What a decoder knows of a substream.
   type Substream_State is record
      Block   : Positive := 8;
      Present : Presence := [others => True];
      Channel : Channel_List;
      Bypass  : Natural := 0;      --  the matrices whose lowest bits are sent
      Seed    : Unsigned_32 := 1;
   end record;
   type Substream_List is array (0 .. 3) of Substream_State;

   function Stream (Item : Shape; Seed, Units : Positive) return Byte_Array is
      State : Unsigned_64 := Unsigned_64 (Seed) * 16#9E37_79B9_7F4A_7C15#;
      Subs  : Substream_List;
      Whole : Builder;
      Count : constant Positive := Unit_Frames (Item);

      --  A number in 0 .. Limit - 1.
      function Pick (Limit : Positive) return Natural is
      begin
         State := State xor Shift_Left (State, 13);
         State := State xor Shift_Right (State, 7);
         State := State xor Shift_Left (State, 17);
         return Natural (Shift_Right (State, 20) mod Unsigned_64 (Limit));
      end Pick;

      Final : constant Natural := Natural'Min (Item.Substreams, 3) - 1;

      --  The channels of substream S, and the last one of its matrices.
      function First_Of (S : Natural) return Natural is
        (if S = 0 or else (Item.Overlap and then S = Final) then 0 elsif S = 1 then 2 else 6);
      function Last_Of (S : Natural) return Natural is
        (if S = Final then Item.Channels - 1 elsif S = 0 then 1 else 5);

      procedure Put_Restart (Into : in out Bit_String; S : Natural) is
         Begun  : constant Natural := Into.Count + 1;
         Last   : constant Natural := Last_Of (S);
         Places : array (0 .. 7) of Natural := [for K in 0 .. 7 => K];
         Other  : Natural;
         Held   : Natural;
      begin
         Put (Into, 16#18F5#, 13);
         Put (Into, Item.Table_Noise);
         Put (Into, Unsigned_32 (Pick (65_536)), 16);
         Put (Into, Unsigned_32 (First_Of (S)), 4);
         Put (Into, Unsigned_32 (Last), 4);
         Put (Into, Unsigned_32 (Last), 4);
         Put (Into, Unsigned_32 (Pick (9)), 4);
         Put (Into, Unsigned_32 (Pick (2 ** 23)), 23);
         Put (Into, 0, 19);
         Put (Into, Item.Lengths);
         Put (Into, 0, 8);
         Put (Into, 0, 16);
         if S = Final then
            for K in reverse 1 .. Last loop
               Other := Pick (K + 1);
               Held := Places (K);
               Places (K) := Places (Other);
               Places (Other) := Held;
            end loop;
         end if;
         for K in 0 .. Last loop
            Put (Into, Unsigned_32 (Places (K)), 6);
         end loop;
         Put (Into, Remainder (Into, Begun, Into.Count, 16#11D#, 8), 8);
         Subs (S) := (others => <>);
         for Ch of Subs (S).Channel loop
            Ch.Low := 24;
         end loop;
      end Put_Restart;

      procedure Put_Filter (Into : in out Bit_String; Order, Shift : Natural; Has_State : Boolean) is
         Scale : constant Natural := Pick (3);
         Width : constant Positive := Shift - 3 - Scale;
         Bits  : Natural;
      begin
         Put (Into, Unsigned_32 (Order), 4);
         if Order = 0 then
            return;
         end if;
         Put (Into, Unsigned_32 (Shift), 4);
         Put (Into, Unsigned_32 (Width), 5);
         Put (Into, Unsigned_32 (Scale), 3);
         for K in 1 .. Order loop
            Put (Into, Unsigned_32 (Pick (2 ** Width)), Width);
         end loop;
         Put (Into, Has_State);
         if Has_State then
            Bits := Pick (13);
            Put (Into, Unsigned_32 (Bits), 4);
            Put (Into, Unsigned_32 (Pick (4)), 4);
            for K in 1 .. Order loop
               Put (Into, Unsigned_32 (Pick (2 ** Bits)), Bits);
            end loop;
         end if;
      end Put_Filter;

      --  The parameters before a block of Length samples. Early says that filters and matrices may still change; First
      --  that the block follows a restart header, where a filter only has the past that it brings.
      procedure Put_Parameters
        (Into : in out Bit_String; S : Natural; Length : Positive; Early : Boolean; First : Boolean := False)
      is
         Sub  : Substream_State renames Subs (S);
         Last : constant Natural := Last_Of (S);

         --  Whether a kind of parameters is sent, one time in Odds.
         function Sent (Kind : Natural; Odds : Positive; Allowed : Boolean := True) return Boolean is
         begin
            if not Sub.Present (Kind) then
               return False;
            end if;
            return Result : constant Boolean := Allowed and then Pick (Odds) = 0 do
               Put (Into, Result);
            end return;
         end Sent;
      begin
         if Sent (0, 6) then
            for K in reverse Sub.Present'Range loop
               Sub.Present (K) := K in 0 | 7 or else Pick (5) > 0;
               Put (Into, Sub.Present (K));
            end loop;
         end if;
         Put (Into, Length /= Sub.Block);
         if Length /= Sub.Block then
            Put (Into, Unsigned_32 (Length), 9);
            Sub.Block := Length;
         end if;
         if Sent (6, 2, Early) then
            declare
               Matrices : constant Natural := Pick (if Item.TrueHD then 9 else 7);
               Fraction : Natural;
               Bypass   : Boolean;
            begin
               Put (Into, Unsigned_32 (Matrices), 4);
               Sub.Bypass := 0;
               for K in 1 .. Matrices loop
                  Put (Into, Unsigned_32 (Pick (Last + 1)), 4);
                  Fraction := Pick (15);
                  Put (Into, Unsigned_32 (Fraction), 4);
                  Bypass := Pick (3) = 0;
                  Put (Into, Bypass);
                  Sub.Bypass := Sub.Bypass + Boolean'Pos (Bypass);
                  for J in 0 .. Last + (if Item.Table_Noise then 0 else 2) loop
                     if Pick (2) = 0 then
                        Put (Into, 1, 1);
                        --  One in size mostly, up to two at times.
                        Put_Signed (Into, (if Pick (4) = 0 then Pick (2 ** (Fraction + 2)) - 2 ** (Fraction + 1)
                                           else Pick (2 ** Fraction + 1) - 2 ** Fraction / 2), Fraction + 2);
                     else
                        Put (Into, 0, 1);
                     end if;
                  end loop;
                  if Item.Table_Noise then
                     Put (Into, Unsigned_32 (Pick (2) * Pick (12)), 4);
                  end if;
               end loop;
            end;
         end if;
         if Sent (5, 4) then
            for K in 0 .. Last loop
               Put (Into, Unsigned_32 (Pick (4)), 4);
            end loop;
         end if;
         if Sent (4, 3) then
            for K in 0 .. Last loop
               Sub.Channel (K).Step := Pick (1 + Natural'Min (6, Sub.Channel (K).Low));
               Put (Into, Unsigned_32 (Sub.Channel (K).Step), 4);
            end loop;
         end if;
         for K in First_Of (S) .. Last loop
            if Pick (3) = 0 then
               Put (Into, 0, 1);
            else
               declare
                  Ch       : Channel_State renames Sub.Channel (K);
                  Shift    : constant Positive := 8 + K;
                  With_Iir : constant Boolean := Sub.Present (2) and then Early and then Pick (2) = 0;
               begin
                  Put (Into, 1, 1);
                  if Sent (3, 2, Early) then
                     Ch.Fir := (if First then 0 else Pick (9 - (if With_Iir then 0 else Ch.Iir)));
                     Put_Filter (Into, Ch.Fir, Shift, False);
                  end if;
                  if Sub.Present (2) then
                     Put (Into, With_Iir);
                     if With_Iir then
                        Ch.Iir := Pick (Natural'Min (4, 8 - Ch.Fir) + 1);
                        Put_Filter (Into, Ch.Iir, Shift, First or else Pick (2) = 0);
                     end if;
                  end if;
                  if Sent (1, 2) then
                     Put_Signed (Into, Pick (4_001) - 2_000, 15);
                  end if;
                  Ch.Codebook := Pick (4);
                  Ch.Low := (if Ch.Codebook = 0 and then Pick (8) = 0 then 24 else Ch.Step + Pick (12));
                  Put (Into, Unsigned_32 (Ch.Codebook), 2);
                  Put (Into, Unsigned_32 (Ch.Low), 5);
               end;
            end if;
         end loop;
      end Put_Parameters;

      --  A value: a prefix code and lower bits.
      procedure Put_Value (Into : in out Bit_String; Ch : Channel_State) is
         Codes : constant Natural := (if Ch.Codebook = 0 then 0 else 2 ** (3 - Ch.Codebook));
         Value : Natural;
      begin
         if Ch.Codebook > 0 then
            Value := Pick (14 + Codes);
            if Value < 7 then
               Put (Into, 1, 9 - Value);
            elsif Value < 7 + Codes then
               Put (Into, 1, 1);
               Put (Into, Unsigned_32 (Value - 7), 3 - Ch.Codebook);
            else
               Put (Into, 1, 2);
               Put (Into, 1, Value - 7 - Codes + 1);
            end if;
         end if;
         for K in 1 .. Ch.Low - Ch.Step loop
            Put (Into, Unsigned_32 (Pick (2)), 1);
         end loop;
      end Put_Value;

      procedure Put_Substream (Into : in out Bit_String; S : Natural; Restart, Last_Unit : Boolean) is
         Sub    : Substream_State renames Subs (S);
         Left   : Natural := Count;
         Length : Positive;
         Block  : Natural := 0;
         Place  : Natural;
         Bits   : Natural;
         Even   : Unsigned_32 := 0;
      begin
         while Left > 0 loop
            Block := Block + 1;
            Length := (if Left < 16 or else Block = 4 or else Pick (3) = 0 then Left else 8 + Pick (Left - 15));
            if Block = 1 and then Restart then
               Put (Into, 3, 2);
               Put_Restart (Into, S);
               Put_Parameters (Into, S, Length, True, First => True);
            elsif Length /= Sub.Block or else Pick (2) = 0 then
               Put (Into, 2, 2);
               Put_Parameters (Into, S, Length, Block <= 2);
            else
               Put (Into, 0, 1);
            end if;
            Place := Into.Count;
            if Item.Lengths then
               Put (Into, 0, 16);
            end if;
            for N in 1 .. Length loop
               Put (Into, Unsigned_32 (Pick (2 ** Sub.Bypass)), Sub.Bypass);
               for K in First_Of (S) .. Last_Of (S) loop
                  Put_Value (Into, Sub.Channel (K));
               end loop;
            end loop;
            if Item.Lengths then
               Bits := Into.Count - Place;
               Into.Count := Place;
               Put (Into, Unsigned_32 (Bits), 16);
               Into.Count := Place + Bits;
               Put (Into, 0, 8);
            end if;
            Left := Left - Length;
            Put (Into, Left = 0);
         end loop;
         Put (Into, 0, (-Into.Count) mod 16);
         if Last_Unit and then Item.Ends then
            Put (Into, 16#D234#, 16);
            Put (Into, (if Item.TrueHD then 16#2000# + Unsigned_32 (Item.Trim) else 16#D234#), 16);
         end if;
         if Item.Checked then
            for K in 0 .. Into.Count / 8 - 1 loop
               Even := Even xor Byte_Of (Into, K);
            end loop;
            Length := Into.Count;
            Put (Into, Even xor 16#A9#, 8);
            --  The checksum starts from a value: that of the first byte, changed.
            declare
               Changed : Bit_String := Into;
            begin
               for K in 1 .. 8 loop
                  Changed.Bits (K) := Changed.Bits (K) xor Unsigned_8 (Shift_Right (Unsigned_32'(16#3C#), 8 - K) and 1);
               end loop;
               Put (Into, Remainder (Changed, 1, Length, 16#163#, 8), 8);
            end;
         end if;
      end Put_Substream;

      procedure Put_Sync (Into : in out Bit_String) is
         Begun : constant Natural := Into.Count + 1;
         More  : constant Natural := (if Item.Extended then 3 else 0);
         Sum   : Unsigned_32;
      begin
         if Item.TrueHD then
            Put (Into, 16#F872_6FBA#, 32);
            Put (Into, Unsigned_32 (Item.Rate_Code), 4);
            Put (Into, 0, 8);
            --  The six channels of three substreams, or those of all.
            Put (Into, (if Item.Substreams > 2 then 16#0F# else Unsigned_32 (Item.Map) and 31), 5);
            Put (Into, 0, 2);
            Put (Into, Unsigned_32 (Item.Map), 13);
         else
            Put (Into, 16#F872_6FBB#, 32);
            Put (Into, Unsigned_32 (Item.Depth), 4);
            Put (Into, (if Item.Substreams = 2 then 0 else 15), 4);
            Put (Into, Unsigned_32 (Item.Rate_Code), 4);
            Put (Into, (if Item.Substreams = 2 then Unsigned_32 (Item.Rate_Code) else 15), 4);
            Put (Into, 0, 11);
            Put (Into, Unsigned_32 (Item.Arrangement), 5);
         end if;
         Put (Into, 16#B752#, 16);
         Put (Into, 0, 32);
         Put (Into, 16#8FFF#, 16);
         Put (Into, Unsigned_32 (Item.Substreams), 4);
         Put (Into, 0, 4);
         Put (Into, (if Item.Substreams = 4 then 16#FC# elsif Item.TrueHD then 16#7C# else 0), 8);
         --  The rest on the channels. The last bit of the 26th byte announces an extension; without one it is the last
         --  bit of the number that is added to the checksum.
         Put (Into, 0, 32);
         Put (Into, 0, 16);
         if Item.Extended then
            Put (Into, 1, 16);
            Put (Into, Unsigned_32 (More), 4);
            Put (Into, 0, 12 + 16 * More - 16);
         end if;
         Sum := Remainder (Into, Begun, Into.Count, 16#1_002D#, 16);
         Sum := Shift_Left (Sum, 16);
         --  Sixteen more bits of the division, then the number that is added.
         for K in 1 .. 16 loop
            Sum := Shift_Left (Sum, 1) xor (if (Sum and 16#8000_0000#) /= 0 then 16#002D_0000# else 0);
         end loop;
         Put (Into, 16#1234#, 16);
         Put (Into, Shift_Right (Sum, 16) xor 16#1234#, 16);
      end Put_Sync;

      type Substream_Texts is array (0 .. 3) of Bit_String;
      type Texts_Access is access Substream_Texts;
      Texts : constant Texts_Access := new Substream_Texts;
      Unit  : Bit_String;
      Stop  : Natural;
      Even  : Unsigned_32;
      Major : Boolean;
      Head  : Natural;
   begin
      for U in 1 .. Units loop
         Major := U mod Interval = 1;
         for S in 0 .. Item.Substreams - 1 loop
            Texts (S).Count := 0;
            if S = 3 then
               --  A substream that no decoder of sound looks at.
               for K in 1 .. 20 loop
                  Put (Texts (S), Unsigned_32 (Pick (65_536)), 16);
               end loop;
            else
               Put_Substream (Texts (S), S, Major, U = Units);
            end if;
         end loop;
         Unit.Count := 0;
         Put (Unit, 0, 16);
         Put (Unit, Unsigned_32 (U * Count mod 65_536), 16);
         if Major then
            Put_Sync (Unit);
         end if;
         Head := Unit.Count / 8;
         Stop := 0;
         for S in 0 .. Item.Substreams - 1 loop
            Stop := Stop + Texts (S).Count / 16;
            Put (Unit, Item.Extended and then Item.TrueHD);
            Put (Unit, not Major);
            Put (Unit, Item.Checked and then S < 3);
            Put (Unit, 0, 1);
            Put (Unit, Unsigned_32 (Stop), 12);
            if Item.Extended and then Item.TrueHD then
               Put (Unit, Unsigned_32 (Pick (65_536)), 16);
            end if;
         end loop;
         Stop := Stop + Unit.Count / 16;
         --  The length and the parity over the header.
         for K in 5 .. 16 loop
            Unit.Bits (K) := Unsigned_8 (Shift_Right (Unsigned_32 (Stop), 16 - K) and 1);
         end loop;
         Even := 0;
         for K in 0 .. Unit.Count / 8 - 1 loop
            if K < 4 or else K >= Head then
               Even := Even xor Byte_Of (Unit, K);
            end if;
         end loop;
         Even := (Even xor Shift_Right (Even, 4) xor 15) and 15;
         for K in 1 .. 4 loop
            Unit.Bits (K) := Unsigned_8 (Shift_Right (Even, 4 - K) and 1);
         end loop;
         for S in 0 .. Item.Substreams - 1 loop
            Unit.Bits (Unit.Count + 1 .. Unit.Count + Texts (S).Count) := Texts (S).Bits (1 .. Texts (S).Count);
            Unit.Count := Unit.Count + Texts (S).Count;
         end loop;
         declare
            Bytes : Byte_Array (0 .. Offset (Unit.Count / 8) - 1);
         begin
            for K in Bytes'Range loop
               Bytes (K) := Ada.Streams.Stream_Element (Byte_Of (Unit, Natural (K)));
            end loop;
            Whole.Bytes (Bytes);
         end;
      end loop;
      return Whole.To_Array;
   end Stream;

   function C (Name : String; Seed, Units : Positive; Item : Shape; Digest, Sound : String) return Case_Info is
     (Name => new String'(Name), Item => Item, Seed => Seed, Units => Units, Digest => new String'(Digest),
      Sound => new String'(Sound));

   Table : constant Case_Array :=
     [C ("truehd_mono", 1, 24,
         (Map => 2, Channels => 1, Ends => True, Trim => 7, others => <>),
         "da689f66d2786b47b54a2f8b7369c073a4be37fa1aa4ff71eba010fa2af781f1",
         "683b8b3706162df4296dfa2c903ca736e577b7c329cccb8c809e13da3b4d34dc"),
      C ("truehd_stereo_table", 2, 24,
         (Rate_Code => 8, Table_Noise => True, others => <>),
         "6c2bbc969c62a9bf1e9647bf6d60b0a3ba44aaf8021b65722ee32eab903e35ab",
         "049d6c7aea466e7f26c16417067bdfc3e9950f841f9eef1fe3cc87ec0918d12e"),
      C ("truehd_stereo_lengths", 3, 24,
         (Rate_Code => 1, Lengths => True, Checked => False, others => <>),
         "fb00ae62bd9b59ce17cae8df9209c46cef3ddab6d4467959945538849e328875",
         "b889c3c7361d4657ba2716c68b46f97f087846b5c00685801f4e26a2a1cfe2c4"),
      C ("truehd_51", 4, 24,
         (Map => 16#0F#, Channels => 6, Substreams => 2, Ends => True, Trim => 23, others => <>),
         "112b9153b63ee19d6034a130392887f3ed66ea52e4cf48a0c09ba05c8119a0d7",
         "a6c692362a6bb029235f2e60c03ace9596fdd6249083762a59ed5d3e7f326c46"),
      C ("truehd_51_table", 5, 24,
         (Map => 16#0F#, Channels => 6, Substreams => 2, Table_Noise => True, Rate_Code => 9, Extended
          => True, others => <>),
         "d4dcd194d3e4ccf4f5631816045f2a5a7af1875195dba8000a81b31a54ec0599",
         "5263a4fe96882653540d2519493ae42919fe6f9441e1bb0a65b9f3ac722035a0"),
      C ("truehd_71", 6, 24,
         (Map => 16#4F#, Channels => 8, Substreams => 3, Table_Noise => True, others => <>),
         "e9c67e8d3684ecbf2b4af47de6eceb3b77da74a31250380dbc2c4817f29fc576",
         "eacf0601272ec1680f06ef40f9f8ca25e1bdb509a3994500c869cf4f86051076"),
      C ("truehd_71_overlap", 7, 24,
         (Map => 16#4F#, Channels => 8, Substreams => 3, Table_Noise => True, Overlap => True, Rate_Code
          => 1, others => <>),
         "701d983485fca6ff12baf7742b95751d0141d7ec1dc10918452c340af772cf0a",
         "76e33ab3bfdb4c9d4cea3a0323db84054a5f9fb091d868fde8fffba6f1fef9c2"),
      C ("truehd_71_objects", 8, 24,
         (Map => 16#4F#, Channels => 8, Substreams => 4, Table_Noise => True, Extended => True, others
          => <>),
         "51b479d570bba0ba99bef0ea32f8860f2e5f5c6d94531d42aa5d489e2dcecc9c",
         "23dee827adaf7d3be6ef828d39b2ff7abf432c4b2344302f04cb1f26155965f4"),
      C ("truehd_high", 9, 24,
         (Map => 16#1B1#, Channels => 8, Substreams => 2, Table_Noise => True, others => <>),
         "cf02b175446366697f76aec405aa3a7f914044da99d6071263ac3e83812d9d6c",
         "cd9d674ae0cb910250eed9ef3b66a8595423970b7020c5cf9340e4192e126fdf"),
      C ("truehd_50_192k", 10, 10,
         (Map => 16#0B#, Channels => 5, Substreams => 2, Rate_Code => 2, others => <>),
         "b42f138592c3ca68fa41528c789cd007e339b8de1fbf3784d8936acf911a13bf",
         "14408457ddf669a4a19a5f86e3560efa6094b2e690f49dd36007a9006a887ece"),
      C ("mlp_0", 11, 16,
         (TrueHD => False, Arrangement => 0, Channels => 1, Depth => 0, Rate_Code => 0, Ends => True,
          others => <>),
         "c8d445ad6cedd32eb4a0898ec112022a3ed6157044f514e5055fb6c89183b107",
         "21fdfa04ea1fa0586479791bf17277b39902b46807a0c5234bdeca189fc0578f"),
      C ("mlp_1", 12, 16,
         (TrueHD => False, Arrangement => 1, Channels => 2, Depth => 1, Rate_Code => 8, others => <>),
         "7689777dcc5ceb0ef6d29803877847ee928bc3f143dca54a2c662a790d946b33",
         "8cf8d59254165309d1a03b3e300843de3b78bcdd859ad74f8e8e86244f5a127c"),
      C ("mlp_2", 13, 16,
         (TrueHD => False, Arrangement => 2, Channels => 3, Depth => 2, Rate_Code => 1, Substreams => 2,
          others => <>),
         "5cc08fdc291d14cc2ff87798a52f8f647b7be54ac3e7f0f90c2be8eaecd4d593",
         "361899041254cef08908dbbce4c8c4aafeec1a2522c116f564a780ac7e91c3e7"),
      C ("mlp_3", 14, 16,
         (TrueHD => False, Arrangement => 3, Channels => 4, Depth => 0, Rate_Code => 9, Lengths => True,
          others => <>),
         "899cf7a4067a0e51f6fa86b97b5f654496f905bc023b0cd5f6639a6ac1ac70ba",
         "ea97e6ccc3e828aa4b2409fc4a5abc7010f53d372eb9b5c42979c3fa241413b6"),
      C ("mlp_4", 15, 10,
         (TrueHD => False, Arrangement => 4, Channels => 3, Depth => 1, Rate_Code => 2, Substreams => 2,
          Ends => True, others => <>),
         "781967da7347051afc8fb5efe367eee55cbf82d94c0f1bdeb876b04db9ade8a9",
         "b7f868e4bab5f4b07febd1342c2d471b3e78486f2f28b1f5ef57683a099d8b0f"),
      C ("mlp_5", 16, 10,
         (TrueHD => False, Arrangement => 5, Channels => 4, Depth => 2, Rate_Code => 10, Checked =>
          False, others => <>),
         "aac54dbbd0a8387ab78066a7415c4c0d1392fdfd869309e47c78e10e496eb500",
         "5a657f285b269b21783dbb9fc44c12393270ed669ad6ab25988a68935d5a6d98"),
      C ("mlp_6", 17, 16,
         (TrueHD => False, Arrangement => 6, Channels => 5, Depth => 0, Rate_Code => 0, Substreams => 2,
          others => <>),
         "3ffc6d0cc6e1b55dc6101a7f15c88f37518d9e8fdf95e122aa51450dc0fb15da",
         "8f06b969b6a15f5ba684dd919d7aac7aeff5065f3a1ce9eb9c6998333292c915"),
      C ("mlp_7", 18, 16,
         (TrueHD => False, Arrangement => 7, Channels => 3, Depth => 1, Rate_Code => 8, others => <>),
         "8b3ec6dcf1bb91e9773dae72f455dbe0eadf12ba621034b0e112b240cf9f9e48",
         "37257bd16042796ab9ab5f9d92d9745df344dad3f744b4105e761b805030e63c"),
      C ("mlp_8", 19, 16,
         (TrueHD => False, Arrangement => 8, Channels => 4, Depth => 2, Rate_Code => 1, Substreams => 2,
          Ends => True, Lengths => True, others => <>),
         "855bf797d56ad9eaa4385caa18e6bcbf9cb6031cdd7e3969773161bfd9b41c4b",
         "d769b1c2633d46b67589b77676d5ff36342a388947f0fb52301e7337d07fffd3"),
      C ("mlp_9", 20, 16,
         (TrueHD => False, Arrangement => 9, Channels => 5, Depth => 0, Rate_Code => 9, others => <>),
         "6009bd8b66516b4295a2a1b3c2afb8e9ff86a5f74772462b0c06faf4bb641274",
         "6e2fe0275b1dfb1dc7d78563ccbba3cfe6a5f1a9d8e681b8ef52e5b6f6e1a4f0"),
      C ("mlp_10", 21, 10,
         (TrueHD => False, Arrangement => 10, Channels => 4, Depth => 1, Rate_Code => 2, Substreams =>
          2, others => <>),
         "39a3e8a3cdfc4625c612aea98bb724bf9f2ef974e3038af8a620520e64fefb96",
         "7e8f5b7d30d6bc20a9cd3e07c006e3d32db5cca323408ed94349193c98e56364"),
      C ("mlp_11", 22, 10,
         (TrueHD => False, Arrangement => 11, Channels => 5, Depth => 2, Rate_Code => 10, others => <>),
         "5622af98f0dc561938bc769855897a8824060c3a5c6298b81d55e89ac294b5f9",
         "93983cdabd8daba65978e93f6e4e06384f57173631db88849fbe0c13773d3760"),
      C ("mlp_12", 23, 16,
         (TrueHD => False, Arrangement => 12, Channels => 6, Depth => 0, Rate_Code => 0, Substreams =>
          2, Ends => True, Checked => False, others => <>),
         "3b6d5dea4b32b918014ba1b4e0359588e997e6174132d6de5354784e937ea347",
         "d663e71cf2194588e8a4d595a18779074ae036b921ec193f7f0e548c00da1fb1"),
      C ("mlp_13", 24, 16,
         (TrueHD => False, Arrangement => 13, Channels => 4, Depth => 1, Rate_Code => 8, Lengths =>
          True, others => <>),
         "fe6ac4a692cb0f28357de70212f42a1539620635676bf764e600a8d7fdfdd2f5",
         "f1458ecfb52a96ce26e14c57102096f593f94469ee9e6c6f6053779822fd8715"),
      C ("mlp_14", 25, 16,
         (TrueHD => False, Arrangement => 14, Channels => 5, Depth => 2, Rate_Code => 1, Substreams =>
          2, others => <>),
         "5a2cab916350948baf1d93e0db47e69a251d369750a0ec287dd49df3c03f3440",
         "e5b58ac29fc67fa7f25a221737452f68255e543d2f27ac1fc7e4385eac37c52e"),
      C ("mlp_15", 26, 16,
         (TrueHD => False, Arrangement => 15, Channels => 4, Depth => 0, Rate_Code => 9, others => <>),
         "42c1e5480eabd0d1fd1026bddd5fd01cbc4136e676a47c6681308e7a312e4b33",
         "2373e3c6e41c0cb8a91a68d19b1c5cb169de57c36efb2101b016cc48be09400b"),
      C ("mlp_16", 27, 10,
         (TrueHD => False, Arrangement => 16, Channels => 5, Depth => 1, Rate_Code => 2, Substreams =>
          2, Ends => True, others => <>),
         "975776896f6e360546c149ca576465955f056e52db13ca69ed721c39392ebfce",
         "f4fd9435582e7199212602bc8a7854a7e93757da2e9bc6dc3a0fdd1e3d34ee72"),
      C ("mlp_17", 28, 10,
         (TrueHD => False, Arrangement => 17, Channels => 6, Depth => 2, Rate_Code => 10, others => <>),
         "2d3432ce117bcf12813fd4fef8f4cbcade3165320aa95dd686b78b1d1bd6a0c5",
         "c7a57e7febc220f1925e3ccf4332dba1ddad5f531d9819ca9db494b488d46c19"),
      C ("mlp_18", 29, 16,
         (TrueHD => False, Arrangement => 18, Channels => 5, Depth => 0, Rate_Code => 0, Substreams =>
          2, Lengths => True, others => <>),
         "3cd138eb6b4bccf2c9c73b703d37b9ccdfaaeff9e6ba2a2d282e071d0f100c17",
         "264b45a5549a5dced5e82aeafac8f0e4e7030f78fdfa511b6d6fe70523122cdc"),
      C ("mlp_19", 30, 16,
         (TrueHD => False, Arrangement => 19, Channels => 5, Depth => 1, Rate_Code => 8, Checked =>
          False, others => <>),
         "83d3edba801d495f4c723902ce9a9de1622f1a9fbccbb07d19b490f39a5498be",
         "1a9fb42b2433bc3852105498449725a6fa994b806ad7f459bfa43d556347c58d"),
      C ("mlp_20", 31, 16,
         (TrueHD => False, Arrangement => 20, Channels => 6, Depth => 2, Rate_Code => 1, Substreams =>
          2, Ends => True, others => <>),
         "33c2cc8998334598974e7a9e73b7bdff1a8f0bf1faa077035a2d1798f9e7b0ad",
         "e2867d5ecadfd3f8a70e17b6afabb9c9cec9d1504d42518e8e4837d690cb6268")];

   function Cases return Case_Array is (Table);

end Audiolib_Fixtures.MLP;
