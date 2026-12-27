with Audiolib.Internal.Reads;

package body Audiolib.Internal.ADPCM is

   use Interfaces;
   use Audiolib.Internal.Reads;

   subtype Code is Natural range 0 .. 15;

   --  The step sizes of IMA ADPCM, and how a code moves through them (IMA recommended practices, section 6).
   Steps : constant array (Natural range 0 .. 88) of Integer_32 :=
     [7, 8, 9, 10, 11, 12, 13, 14, 16, 17, 19, 21, 23, 25, 28, 31, 34, 37, 41, 45, 50, 55, 60, 66, 73, 80, 88, 97, 107,
      118, 130, 143, 157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963,
      1_060, 1_166, 1_282, 1_411, 1_552, 1_707, 1_878, 2_066, 2_272, 2_499, 2_749, 3_024, 3_327, 3_660, 4_026, 4_428,
      4_871, 5_358, 5_894, 6_484, 7_132, 7_845, 8_630, 9_493, 10_442, 11_487, 12_635, 13_899, 15_289, 16_818, 18_500,
      20_350, 22_385, 24_623, 27_086, 29_794, 32_767];

   Moves : constant array (Natural range 0 .. 7) of Integer := [-1, -1, -1, -1, 2, 4, 6, 8];

   --  How a code changes the step of Microsoft ADPCM, in 256ths, and the coefficient pairs every stream has.
   Growth : constant array (Code) of Integer_64 :=
     [230, 230, 230, 230, 307, 409, 512, 614, 768, 614, 512, 409, 307, 230, 230, 230];

   Standard : constant array (Natural range 0 .. Standard_Pairs - 1) of Coefficient_Pair :=
     [(256, 0), (512, -256), (0, 0), (192, 64), (240, 0), (460, -208), (392, -232)];

   Smallest_Step : constant := 16;
   Largest_Step  : constant := 2 ** 40;

   function Clipped (Value : Integer_64) return Integer_32 is
     (Integer_32 (Integer_64'Max (-32_768, Integer_64'Min (32_767, Value))));

   --  The bytes of one channel's header in a block.
   function Header_Bytes (Kind : Variant) return Positive is
     (case Kind is when Microsoft => 7, when DVI => 4, when QuickTime => 2);

   --  A signed 16-bit number.
   function Signed (Value : Unsigned_16) return Integer is
     (if Value >= 2 ** 15 then Integer (Value) - 2 ** 16 else Integer (Value));

   ---------------------------------------------------------------------------------------------------------------

   function Frames_In (Format : Block_Format; Bytes : Natural) return Natural is
      Body_Bytes : constant Integer := Bytes - Header_Bytes (Format.Kind) * Format.Channels;
   begin
      if Body_Bytes < 0 then
         return 0;
      end if;
      return
        (case Format.Kind is
            --  Two samples in the header, then the codes of the channels in turn.
            when Microsoft => Natural'Min (Format.Block_Frames, 2 + 2 * Body_Bytes / Format.Channels),
            --  One sample in the header, then groups of eight codes.
            when DVI       => Natural'Min (Format.Block_Frames, 1 + 8 * (Body_Bytes / (4 * Format.Channels))),
            --  The channels follow each other whole.
            when QuickTime => (if Bytes >= Format.Block_Bytes then Format.Block_Frames else 0));
   end Frames_In;

   procedure Parse (Data : Byte_Array; Result : out Block_Format; Fault : out Problem) is
      Kind     : constant Variant := (if U16_LE (Data, 0) = 2 then Microsoft else DVI);
      Channels : constant Natural := Natural (U16_LE (Data, 2));
      Align    : constant Natural := Natural (U16_LE (Data, 12));
      Extra    : constant Natural :=
        (if Data'Length < 18 then 0 else Natural'Min (Natural (U16_LE (Data, 16)), Natural (Data'Length) - 18));
      Stated   : Natural;
   begin
      Result := (Kind => Kind, others => <>);
      if U16_LE (Data, 14) /= 4 then
         Fault := Bad_Bits;
         return;
      elsif Channels not in 1 .. (if Kind = Microsoft then 2 else Max_Format_Channels) then
         Fault := Bad_Channels;
         return;
      elsif Align <= Header_Bytes (Kind) * Channels then
         Fault := Bad_Align;
         return;
      end if;
      Result.Channels := Channels;
      Result.Block_Bytes := Align;
      Result.Block_Frames := Positive'Last;
      Result.Block_Frames := Frames_In (Result, Align);
      if Extra >= 2 then
         Stated := Natural (U16_LE (Data, 18));
         --  A block may end with codes that are not used; it cannot hold more than its bytes.
         if Stated in 1 .. Result.Block_Frames - 1 then
            Result.Block_Frames := Stated;
         end if;
      end if;
      for K in Standard'Range loop
         Result.Coefficients (K) := Standard (K);
      end loop;
      if Kind = Microsoft and then Extra >= 4 then
         declare
            Count : constant Natural := Natural (U16_LE (Data, 20));
         begin
            if Count > Result.Coefficients'Length or else Extra < 4 + 4 * Count then
               Fault := Bad_Coefficients;
               return;
            elsif Count > 0 then
               Result.Pairs := Count;
               for K in 0 .. Count - 1 loop
                  Result.Coefficients (K) :=
                    (Signed (U16_LE (Data, 22 + 4 * K)), Signed (U16_LE (Data, 24 + 4 * K)));
               end loop;
            end if;
         end;
      end if;
      Fault := No_Problem;
   end Parse;

   ---------------------------------------------------------------------------------------------------------------

   procedure Reset (Item : in out State) is
   begin
      Item.Known := False;
   end Reset;

   --  One step of the IMA decoder.
   procedure Step (Item : in out IMA_State; Next : Code) is
      Size  : constant Integer_32 := Steps (Item.Index);
      Delta_Value : Integer_32 := Size / 8;
   begin
      if Next mod 2 = 1 then
         Delta_Value := Delta_Value + Size / 4;
      end if;
      if Next / 2 mod 2 = 1 then
         Delta_Value := Delta_Value + Size / 2;
      end if;
      if Next / 4 mod 2 = 1 then
         Delta_Value := Delta_Value + Size;
      end if;
      Item.Predictor :=
        Clipped (Integer_64 (Item.Predictor) + Integer_64 (if Next >= 8 then -Delta_Value else Delta_Value));
      Item.Index := Integer'Max (0, Integer'Min (88, Item.Index + Moves (Next mod 8)));
   end Step;

   procedure Decode
     (Item     : in out State;
      Format   : Block_Format;
      Data     : Byte_Array;
      Into     : in out Buffers.Buffer;
      At_Frame : Natural;
      Valid    : out Boolean)
   is
      Count : constant Natural := Frames_In (Format, Data'Length);
      Heads : constant Natural := Header_Bytes (Format.Kind) * Format.Channels;

      --  The code in the low or the high half of a byte.
      function Code_At (Offset : Natural; High : Boolean) return Code is
         Value : constant Natural := Natural (Data (Data'First + Byte_Offset (Offset)));
      begin
         return (if High then Value / 16 else Value mod 16);
      end Code_At;

      procedure Decode_Microsoft (C : Channel_Index; Samples : out Buffers.Integer_Samples) is
         Pair   : constant Natural := Natural (Data (Data'First + Byte_Offset (C - 1)));
         Size   : Integer_64 := Integer_64 (Signed (U16_LE (Data, Format.Channels + 2 * (C - 1))));
         Latest : Integer_64 := Integer_64 (Signed (U16_LE (Data, 3 * Format.Channels + 2 * (C - 1))));
         Before : Integer_64 := Integer_64 (Signed (U16_LE (Data, 5 * Format.Channels + 2 * (C - 1))));
         Place  : Natural;
         Next   : Code;
         Value  : Integer_32;
      begin
         if Pair >= Format.Pairs then
            Samples := [others => 0];
            Valid := False;
            return;
         end if;
         for N in Samples'Range loop
            if N = 0 then
               Samples (N) := Integer_32 (Before);
            elsif N = 1 then
               Samples (N) := Integer_32 (Latest);
            else
               --  The codes of the frames in turn, and in a frame of its channels, the high half first.
               Place := (N - 2) * Format.Channels + C - 1;
               Next := Code_At (Heads + Place / 2, High => Place mod 2 = 0);
               Value := Clipped
                 ((Latest * Integer_64 (Format.Coefficients (Pair).First)
                   + Before * Integer_64 (Format.Coefficients (Pair).Second)) / 256
                  + Size * Integer_64 (if Next >= 8 then Next - 16 else Next));
               Samples (N) := Value;
               Before := Latest;
               Latest := Integer_64 (Value);
               Size := Integer_64'Max
                 (Smallest_Step, Integer_64'Min (Largest_Step, Growth (Next) * Size / 256));
            end if;
         end loop;
      end Decode_Microsoft;

      procedure Decode_DVI (C : Channel_Index; Samples : out Buffers.Integer_Samples) is
         Head  : constant Natural := 4 * (C - 1);
         Index : constant Natural := Natural (Data (Data'First + Byte_Offset (Head + 2)));
         Track : IMA_State;
      begin
         if Index > 88 then
            Samples := [others => 0];
            Valid := False;
            return;
         end if;
         Track := (Predictor => Integer_32 (Signed (U16_LE (Data, Head))), Index => Index);
         Samples (0) := Track.Predictor;
         for N in 1 .. Samples'Last loop
            --  Groups of four bytes for each channel, the low half of a byte first.
            Step (Track, Code_At (Heads + (N - 1) / 8 * 4 * Format.Channels + 4 * (C - 1) + (N - 1) mod 8 / 2,
                                  High => (N - 1) mod 2 = 1));
            Samples (N) := Track.Predictor;
         end loop;
      end Decode_DVI;

      procedure Decode_QuickTime (C : Channel_Index; Samples : out Buffers.Integer_Samples) is
         First  : constant Natural := 34 * (C - 1);
         Head   : constant Integer := Signed (U16_BE (Data, First));
         --  The predictor without its lowest 7 bits, which make way for the step index.
         Index  : constant Natural := Head mod 128;
         Coarse : constant Integer_32 := Integer_32 (Head - Index);
         Track  : IMA_State renames Item.Channels (C);
      begin
         if Index > 88 then
            Samples := [others => 0];
            Valid := False;
            return;
         end if;
         --  When the header agrees with where the block before ended, that is known more finely.
         if not Item.Known or else Track.Index /= Index or else abs (Track.Predictor - Coarse) > 127 then
            Track := (Predictor => Coarse, Index => Index);
         end if;
         for N in Samples'Range loop
            Step (Track, Code_At (First + 2 + N / 2, High => N mod 2 = 1));
            Samples (N) := Track.Predictor;
         end loop;
      end Decode_QuickTime;
   begin
      Valid := True;
      if Count = 0 then
         Item.Known := False;
         return;
      end if;
      for C in 1 .. Format.Channels loop
         declare
            Samples : Buffers.Integer_Samples (0 .. Count - 1);
         begin
            case Format.Kind is
               when Microsoft => Decode_Microsoft (C, Samples);
               when DVI       => Decode_DVI (C, Samples);
               when QuickTime => Decode_QuickTime (C, Samples);
            end case;
            Into.Put (C, At_Frame, Samples);
         end;
      end loop;
      --  After a block without a valid header, the next one starts from its own.
      Item.Known := Valid;
   end Decode;

end Audiolib.Internal.ADPCM;
