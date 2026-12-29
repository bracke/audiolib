with Ada.Unchecked_Deallocation;
with Audiolib.Internal.AAC;
with Audiolib.Internal.AC3;
with Audiolib.Internal.Codecs.AAC;
with Audiolib.Internal.Codecs.AC3;
with Audiolib.Internal.Codecs.DTS;
with Audiolib.Internal.Codecs.MPEG_Audio;
with Audiolib.Internal.DTS;
with Audiolib.Internal.DTS_Frames;
with Audiolib.Internal.MPEG_Audio;

package body Audiolib.Internal.Codecs.Streams is

   use type Byte;
   use type Byte_Offset;
   use type Internal.AC3.Problem;
   use type Internal.DTS.Problem;
   use type Descriptions.Sample_Kind;

   package D renames Audiolib.Diagnostics;
   package M renames Audiolib.Internal.MPEG_Audio;
   package A renames Audiolib.Internal.AC3;
   package T renames Audiolib.Internal.AAC;
   package Frames renames Audiolib.Internal.DTS_Frames;

   procedure Free is new Ada.Unchecked_Deallocation (Byte_Array, Byte_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Packet_Decoder'Class, Decoder_Access);

   --  A frame of DTS-HD has no such limit; one of eight channels at 192 kHz stays below this.
   Largest_DTS_Frame : constant := 2 ** 18;

   --  Leftovers never exceed the longest frame and its successor's header, but for the extensions of DTS.
   function Longest_Rest (Form : Framing) return Byte_Offset is
     (if Form = DTS_Frames then Internal.DTS.Max_Stored + Internal.DTS.Header_Bytes
      else 2 * T.Max_ADTS_Frame + 16);

   --  What there is at a position of the data.
   type Finding is
     (Nothing,      --  no frame
      Whole,        --  a frame, all of it there
      Cut);         --  the start of what may be a frame; more data is needed

   --  Look for a frame at From of Data. After tells whether one follows on: it is Cut when the data ends too early to
   --  say, and Whole when a header of the same stream follows or the data ends right behind the frame.
   procedure Look
     (Item  : Stream_Decoder;
      Data  : Byte_Array;
      From  : Byte_Offset;
      Found : out Unit;
      Here  : out Finding;
      After : out Finding)
   is
      Left  : constant Byte_Offset := Data'Last - From + 1;
      Valid : Boolean;
   begin
      Found := (From => From, others => <>);
      Here := Nothing;
      After := Nothing;
      case Item.Form is
         when MPEG_Frames =>
            declare
               Header : M.Frame_Header;
               Next   : M.Frame_Header;
            begin
               if Left < M.Header_Bytes then
                  Here := (if Data (From) = 16#FF# then Cut else Nothing);
                  return;
               end if;
               M.Parse_Header (Data, From, Header, Valid);
               if not Valid or else Header.Sample_Rate /= Item.Sample_Rate then
                  return;
               end if;
               Found.Samples := Header.Samples;
               --  A free-format frame does not tell its length: it is what is left of its piece.
               Found.Size := (if Header.Frame_Bytes = 0 then Left else Byte_Offset (Header.Frame_Bytes));
               if Found.Size > Left then
                  Here := Cut;
                  return;
               end if;
               Here := Whole;
               if Found.Size = Left then
                  After := Whole;
               elsif Left - Found.Size < M.Header_Bytes then
                  After := Cut;
               else
                  M.Parse_Header (Data, From + Found.Size, Next, Valid);
                  After := (if Valid and then M.Same_Stream (Header, Next) then Whole else Nothing);
               end if;
            end;
         when AC3_Units =>
            declare
               Header : A.Frame_Header;
               Result : A.Problem;
            begin
               if Left < A.Header_Bytes then
                  Here := (if Data (From) = 16#0B# then Cut else Nothing);
                  return;
               end if;
               A.Parse_Header (Data, From, Header, Result);
               if Result /= A.No_Problem or else not A.Starts_Unit (Header)
                 or else A.Sample_Rate (Header) /= Item.Sample_Rate
               then
                  return;
               end if;
               Found.Samples := Header.Blocks * 256;
               Found.Size := Byte_Offset (Header.Frame_Bytes);
               --  The unit goes on over the frames that start no other.
               loop
                  if Found.Size > Left then
                     Here := Cut;
                     return;
                  end if;
                  Here := Whole;
                  if Found.Size = Left then
                     After := Whole;
                     return;
                  elsif Left - Found.Size < A.Header_Bytes then
                     After := Cut;
                     return;
                  end if;
                  A.Parse_Header (Data, From + Found.Size, Header, Result);
                  if Result /= A.No_Problem then
                     return;
                  elsif A.Starts_Unit (Header) then
                     After := Whole;
                     return;
                  end if;
                  Found.Size := Found.Size + Byte_Offset (Header.Frame_Bytes);
               end loop;
            end;
         when DTS_Frames =>
            declare
               Stream : constant Frames.Stream_Info := Codecs.DTS.DTS_Decoder (Item.Inner.all).Stream;

               --  What starts at a place: a core at the rate of the stream, or a substream alone where there are such.
               procedure Start_At
                 (Place : Byte_Offset; Alone : out Boolean; Samples : out Natural; Size : out Natural;
                  Result : out Finding)
               is
                  One   : Frames.Unit;
                  Error : Internal.DTS.Problem;
                  Known : Boolean;
               begin
                  Alone := False;
                  Samples := 0;
                  Size := 0;
                  Result := Nothing;
                  if Data'Last - Place + 1 < Internal.DTS.Header_Bytes then
                     Result := (if Data (Place) in 16#7F# | 16#FE# | 16#1F# | 16#FF# | 16#64# then Cut else Nothing);
                     return;
                  end if;
                  Internal.DTS.Parse_Header (Data, Place, One.Header, Error);
                  if Error = Internal.DTS.No_Problem then
                     One.Has_Core := True;
                     Samples := Frames.Frames_Of (One, Stream);
                     Size := One.Header.Stored_Bytes;
                     Result := (if Samples > 0 then Whole else Nothing);
                  elsif not Item.Cored then
                     Internal.DTS.Measure_Extension (Data, Place, Size, Known);
                     Alone := True;
                     Samples := Stream.Unit_Frames;
                     Result := (if Size > 0 then Whole else Nothing);
                  end if;
               end Start_At;

               Alone, Next_Alone : Boolean;
               Samples, Bytes    : Natural;
               Known             : Boolean;
               Place             : Byte_Offset;
               Skip              : Byte_Offset := 0;
               Number            : Integer := -1;
            begin
               Start_At (From, Alone, Found.Samples, Bytes, Here);
               if Here /= Whole then
                  return;
               elsif Alone then
                  Number := Frames.Substream_Number (Data, From);
               end if;
               Place := From + Byte_Offset (Bytes);
               loop
                  if Place > Data'Last + 1 then
                     Here := Cut;
                     return;
                  end if;
                  Here := Whole;
                  Found.Size := Place - From;
                  if Place > Data'Last then
                     After := Whole;
                     return;
                  elsif Data (Place) = 0 and then Data'Last - Place < 4 then
                     --  A byte that fills up may come before what goes with the frame.
                     Here := Cut;
                     return;
                  end if;
                  Skip := Byte_Offset (Internal.DTS.Padding (Data, Place));
                  Internal.DTS.Measure_Extension (Data, Place + Skip, Bytes, Known);
                  if not Known then
                     Here := Cut;
                     return;
                  end if;
                  exit when Bytes = 0 or else Frames.Substream_Number (Data, Place + Skip) <= Number;
                  Number := Frames.Substream_Number (Data, Place + Skip);
                  Place := Place + Skip + Byte_Offset (Bytes);
               end loop;
               Found.Size := Place + Skip - From;
               Start_At (Place + Skip, Next_Alone, Samples, Bytes, After);
               if After = Whole and then Next_Alone /= Alone then
                  After := Nothing;
               elsif After = Nothing and then Data'Last - Place - Skip + 1 < Internal.DTS.Header_Bytes then
                  After := Cut;
               end if;
            end;
         when ADTS_Frames =>
            declare
               Header : T.ADTS_Header;
               Next   : T.ADTS_Header;
            begin
               if Left < T.ADTS_Header_Bytes then
                  Here := (if Data (From) = 16#FF# then Cut else Nothing);
                  return;
               end if;
               T.Parse_ADTS (Data, From, Header, Valid);
               if not Valid then
                  return;
               end if;
               Found.Samples := Header.Blocks * Codecs.AAC.AAC_Decoder (Item.Inner.all).ADTS_Block_Length (Header);
               Found.Size := Byte_Offset (Header.Frame_Bytes);
               if Found.Size > Left then
                  Here := Cut;
                  return;
               end if;
               Here := Whole;
               if Found.Size = Left then
                  After := Whole;
               elsif Left - Found.Size < T.ADTS_Header_Bytes then
                  After := Cut;
               else
                  T.Parse_ADTS (Data, From + Found.Size, Next, Valid);
                  After := (if Valid and then T.Same_Stream (Header, Next) then Whole else Nothing);
               end if;
            end;
         when AAC_Unknown | Raw_Blocks =>
            Found.Size := Left;
            Found.Samples := Codecs.AAC.AAC_Decoder (Item.Inner.all).Block_Length;
            Here := Whole;
            After := Whole;
      end case;
   end Look;

   overriding procedure Configure
     (Item   : in out Stream_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      Free (Item.Inner);
      case Config.Codec is
         when Audiolib.MPEG_Audio =>
            Item.Inner := new Codecs.MPEG_Audio.MPEG_Decoder;
            Item.Form := MPEG_Frames;
            --  A Layer III frame of MPEG-2 is half as long; the filters remember as much.
            Item.Settle_For := (if Config.Sample_Rate < 32_000 then 2 else 1);
         when Audiolib.AC3 | Audiolib.EAC3 =>
            Item.Inner := new Codecs.AC3.AC3_Decoder;
            Item.Form := AC3_Units;
            Item.Settle_For := 1;
         when Audiolib.DTS =>
            Item.Inner := new Codecs.DTS.DTS_Decoder;
            Item.Form := DTS_Frames;
            Item.Settle_For := 1;
         when Audiolib.AAC =>
            Item.Inner := new Codecs.AAC.AAC_Decoder;
            Item.Form := (if Config.Setup_Given then AAC_Unknown else ADTS_Frames);
            Item.Settle_For := 1;
         when others =>
            Info := (others => <>);
            Info.Codec := Config.Codec;
            D.Add (Diags, D.Generic_Unsupported, D.Error, Codec_Image (Config.Codec) & " is not framed in a stream");
            Status := Unsupported_Codec;
            return;
      end case;
      Item.Inner.Configure (Config, Bounds, Info, Diags, Status);
      Item.Sample_Rate := Info.Sample_Rate;
      Item.Channels := Info.Channels;
      Item.Kind := Info.Kind;
      Item.Bits := Info.Bits_Per_Sample;
      Item.Cored := False;
      if Status = Ok and then Item.Form = DTS_Frames then
         declare
            Stream : constant Frames.Stream_Info := Codecs.DTS.DTS_Decoder (Item.Inner.all).Stream;
         begin
            Item.Cored := Stream.Known and then Stream.Unit_Frames = 0;
         end;
      end if;
      Item.Max_Packet := Bounds.Max_Packet_Bytes;
      Item.Max_Frames := Bounds.Max_Block_Frames;
      Item.Settling := Item.Settle_For;
      Item.Synced := False;
      Item.Passed := 0;
      Item.Kept := 0;
      Item.Where := (others => <>);
      if Status /= Ok then
         Free (Item.Inner);
      end if;
   end Configure;

   overriding procedure Decode
     (Item   : in out Stream_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Before : constant Byte_Offset := Item.Kept;
      Length : constant Byte_Offset := Before + Packet'Length;
      Units  : Unit_Vectors.Vector;
      Total  : Natural := 0;
      Next   : Byte_Offset := 0;       --  the data before it is dealt with
      Lost   : Boolean := False;

      --  Find the whole frames in Data.
      procedure Find (Data : Byte_Array) is
         Found : Unit;
         Here  : Finding;
         After : Finding;
      begin
         while Next <= Data'Last loop
            Look (Item, Data, Next, Found, Here, After);
            if Here = Whole and then not Item.Synced and then After = Cut then
               --  Not sure yet: the next piece tells.
               exit;
            elsif Here = Cut then
               exit;
            elsif Here = Whole and then (Item.Synced or else After = Whole) then
               if Item.Form = DTS_Frames and then not Item.Cored then
                  if Data (Next) = 16#64# then
                     Codecs.DTS.DTS_Decoder (Item.Inner.all).Learn_Length (Data, Next);
                     Found.Samples := Codecs.DTS.DTS_Decoder (Item.Inner.all).Stream.Unit_Frames;
                  else
                     Item.Cored := True;
                  end if;
               end if;
               if Found.Samples > 0 then
                  Units.Append (Found);
                  Total := Total + Found.Samples;
               else
                  --  A damaged first frame of DTS Express: nothing tells its length.
                  Lost := True;
               end if;
               exit when Total > Item.Max_Frames;
               Next := Next + Found.Size;
               Item.Synced := True;
               Item.Passed := 0;
            else
               Lost := Lost or else Item.Synced;
               Item.Synced := False;
               Next := Next + 1;
               Item.Passed := Byte_Offset'Min (Item.Passed + 1, Longest_Rest (Item.Form));
            end if;
         end loop;
      end Find;

      --  Decode Frame into Part.
      procedure Decode_Unit
        (Frame  : Byte_Array;
         Part   : in out Buffers.Buffer;
         Notes  : in out D.Diagnostic_List;
         Result : out Status_Code) is
      begin
         if Item.Form = ADTS_Frames then
            Codecs.AAC.AAC_Decoder (Item.Inner.all).Decode_ADTS (Frame, Part, Notes, Result);
         else
            Item.Inner.Decode (Frame, Part, Notes, Result);
         end if;
      end Decode_Unit;

      Done     : Natural := 0;
      Good     : Natural := 0;
      Leading  : Boolean := True;
      Failure  : Status_Code := Ok;
      Part     : Buffers.Buffer;
      Rest     : Byte_Offset;
   begin
      Into.Clear;
      Item.Where := (others => <>);
      if Item.Inner = null then
         Status := Invalid_State;
         return;
      elsif Packet'Length > Item.Max_Packet then
         D.Add (Diags, D.Generic_Limit, D.Error, "the packet exceeds Max_Packet_Bytes");
         Status := Over_Limit;
         return;
      end if;
      Status := Ok;
      if Packet'Length = 0 then
         return;
      end if;
      if Item.Work = null or else Item.Work'Length < Length then
         declare
            Larger : constant Byte_Access := new Byte_Array (0 .. Length + Longest_Rest (Item.Form) - 1);
         begin
            if Item.Kept > 0 then
               Larger (0 .. Item.Kept - 1) := Item.Work (0 .. Item.Kept - 1);
            end if;
            Free (Item.Work);
            Item.Work := Larger;
         end;
      end if;
      Item.Work (Before .. Length - 1) := Packet;
      if Item.Form = AAC_Unknown then
         declare
            Header : T.ADTS_Header;
            Valid  : Boolean;
         begin
            T.Parse_ADTS (Packet, Packet'First, Header, Valid);
            Item.Form := (if Valid then ADTS_Frames else Raw_Blocks);
         end;
      end if;

      Find (Item.Work (0 .. Length - 1));
      if Total > Item.Max_Frames then
         D.Add (Diags, D.Generic_Limit, D.Error, "the frames of the packet exceed Max_Block_Frames");
         Item.Reset;
         Status := Over_Limit;
         return;
      end if;
      if Lost then
         D.Add (Diags, D.Generic_Malformed, D.Warning, "bytes between the frames of the stream were passed over");
      end if;

      if Total > 0 then
         Into.Prepare (Item.Channels, Total, Item.Kind, Item.Bits, Status);
         if Status /= Ok then
            D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the output buffer");
            return;
         end if;
         Item.Where.First_Byte := Long_Long_Integer (Units.First_Element.From) - Long_Long_Integer (Before);
      end if;
      for U of Units loop
         declare
            Notes  : D.Diagnostic_List := D.Empty;
            Result : Status_Code;
            Exact  : constant Boolean := Item.Kind = Descriptions.Integer_Samples;
            Plane  : Buffers.Float_Samples (0 .. (if Exact then 0 else U.Samples) - 1) := [others => 0.0];
            Levels : Buffers.Integer_Samples (0 .. (if Exact then U.Samples else 0) - 1) := [others => 0];
            Right  : Boolean;
         begin
            Decode_Unit (Item.Work (U.From .. U.From + U.Size - 1), Part, Notes, Result);
            for K in 1 .. Notes.Count loop
               D.Add (Diags, Notes.Items (K));
            end loop;
            Right := Result = Ok and then Part.Frames = U.Samples and then Part.Channels = Item.Channels
              and then Part.Kind = Item.Kind;
            if Right then
               Good := Good + 1;
            else
               Failure := (if Result = Ok then Malformed else Result);
            end if;
            for C in 1 .. Item.Channels loop
               if Exact then
                  if Right then
                     Part.Get (C, Levels);
                  end if;
                  Into.Put (C, Done, Levels);
               else
                  if Right then
                     Part.Get (C, Plane);
                  end if;
                  Into.Put (C, Done, Plane);
               end if;
            end loop;
            Done := Done + U.Samples;
            if Leading then
               if not Right or else D.Contains (Notes, D.Mpeg_Missing_Data) then
                  Item.Where.Unsettled := Done;
               elsif Item.Settling > 0 then
                  Item.Settling := Item.Settling - 1;
                  Item.Where.Unsettled := Done;
               else
                  Leading := False;
               end if;
            end if;
         end;
      end loop;

      Rest := Length - Next;
      if Rest > (if Item.Form = DTS_Frames then Largest_DTS_Frame else Longest_Rest (Item.Form))
        or else Item.Form = Raw_Blocks
      then
         Rest := 0;
      end if;
      if Rest > 0 then
         Item.Work (0 .. Rest - 1) := Byte_Array'(Item.Work (Length - Rest .. Length - 1));
      end if;
      Item.Kept := Rest;

      if Units.Is_Empty and then Item.Passed = Longest_Rest (Item.Form) then
         --  Less than that may be the inside of a frame that started before the first piece.
         D.Add (Diags, D.Generic_Malformed, D.Warning, "the stream holds no frame here");
         Status := Malformed;
      elsif not Units.Is_Empty and then Good = 0 then
         --  Nothing usable: say why.
         Into.Clear;
         Item.Where := (others => <>);
         Status := Failure;
      else
         Into.Set_Frames (Total);
         Status := Ok;
      end if;
   end Decode;

   overriding procedure Reset (Item : in out Stream_Decoder) is
   begin
      if Item.Inner /= null then
         Item.Inner.Reset;
      end if;
      Item.Settling := Item.Settle_For;
      Item.Synced := False;
      Item.Passed := 0;
      Item.Kept := 0;
      Item.Where := (others => <>);
   end Reset;

   overriding function Place (Item : Stream_Decoder) return Output_Place is (Item.Where);

   overriding procedure Finalize (Item : in out Stream_Decoder) is
   begin
      Free (Item.Inner);
      Free (Item.Work);
   end Finalize;

end Audiolib.Internal.Codecs.Streams;
