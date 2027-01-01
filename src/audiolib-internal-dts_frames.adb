with Audiolib.Internal.Build_Options;
with Audiolib.Internal.DTS_Assets;

package body Audiolib.Internal.DTS_Frames is

   use DTS_Speakers;
   use type Byte;
   use type DTS.Problem;
   use type DTS_Assets.Problem;
   use type DTS_Express.Problem;
   use type DTS_Lossless.Problem;
   use type Buffers.Sample_32;

   --  What the lossless decoder holds besides its samples: its state and the data of frames to come.
   Lossless_State : constant := 2 ** 19;

   --------------
   --  Frames  --
   --------------

   function Is_Substream (Data : Byte_Array; From : Byte_Offset) return Boolean is
      Bytes : Natural;
      Known : Boolean;
   begin
      DTS.Measure_Extension (Data, From, Bytes, Known);
      return Bytes > 0;
   end Is_Substream;

   function Substream_Number (Data : Byte_Array; From : Byte_Offset) return Natural is
     (Natural (Data (From + 5) / 64));

   procedure Measure (Data : Byte_Array; From : Byte_Offset; Item : out Unit; Problem : out DTS.Problem) is
      Place  : Byte_Offset := From;
      Bytes  : Natural;
      Known  : Boolean;
      Number : Integer := -1;
   begin
      Item := (others => <>);
      Item.Behind := From;
      DTS.Parse_Header (Data, From, Item.Header, Problem);
      Item.Has_Core := Problem = DTS.No_Problem;
      if Item.Has_Core then
         Place := From + Byte_Offset (Item.Header.Stored_Bytes);
      elsif Problem /= DTS.No_Core or else not Is_Substream (Data, From) then
         return;
      end if;
      Problem := DTS.No_Problem;
      while Place <= Data'Last loop
         Place := Place + Byte_Offset (DTS.Padding (Data, Place));
         DTS.Measure_Extension (Data, Place, Bytes, Known);
         exit when Bytes = 0 or else (not Item.Has_Core and then Substream_Number (Data, Place) <= Number);
         Number := Substream_Number (Data, Place);
         Place := Place + Byte_Offset (Bytes);
      end loop;
      Item.Behind := Byte_Offset'Min (Place, Data'Last + 1);
   end Measure;

   function Frames_Of (Item : Unit; Stream : Stream_Info) return Natural is
      Rate : constant Natural := Item.Header.Sample_Rate;
   begin
      if not Item.Has_Core then
         return Stream.Unit_Frames;
      elsif Rate = 0 or else Stream.Sample_Rate mod Rate /= 0 or else Stream.Sample_Rate / Rate not in 1 | 2 | 4 | 8
      then
         return 0;
      end if;
      return Item.Header.Blocks * DTS.Block_Length * (Stream.Sample_Rate / Rate);
   end Frames_Of;

   ---------------
   --  Decoder  --
   ---------------

   procedure Prepare (Item : in out Decoder; Room : Byte_Count) is
   begin
      Item.Core.Prepare;
      Item.Room := Room;
      Item.Has_Lossless := False;
      Item.Mapped := True;
      Reset (Item);
   end Prepare;

   procedure Reset (Item : in out Decoder) is
   begin
      Item.Core.Reset;
      if Item.Has_Lossless then
         Item.Lossless.Reset;
      end if;
      if Item.Express.Initialized then
         Item.Express.Reset;
      end if;
      Item.Source := No_Source;
      Item.Past := [others => 0.0];
      Item.Followed := False;
      Item.Frames := 0;
      Item.Text_Length := 0;
   end Reset;

   procedure Say (Item : in out Decoder; Text : String) is
      Length : constant Natural := Natural'Min (Text'Length, Item.Text'Length);
   begin
      Item.Text (1 .. Length) := Text (Text'First .. Text'First + Length - 1);
      Item.Text_Length := Length;
   end Say;

   --  Samples of a channel of the last frame; full scale is 1.0.
   procedure Get
     (Item : Decoder; Channel : Positive; First : Natural; Into : out Buffers.Float_Samples)
   is
      From : constant Natural := Item.Routes (Channel);

      function Core_Sample (N : Natural) return Long_Float is
        (if Item.Source = Exact_Core then Long_Float (Item.Core.Exact_Sample (From, N)) / 2.0 ** 23
         else Item.Core.Sample (From, N));

      N : Natural := First;
   begin
      if From = 0 then
         Into := [others => 0.0];
         return;
      end if;
      case Item.Source is
         when No_Source =>
            Into := [others => 0.0];
         when Whole =>
            declare
               Unit : constant Long_Float := 2.0 ** (1 - Item.Lossless.Bits);
            begin
               for Value of Into loop
                  Value := Long_Float (Item.Lossless.Sample (From, N)) * Unit;
                  N := N + 1;
               end loop;
            end;
         when Low_Rate =>
            for Value of Into loop
               Value := Item.Express.Sample (From, N);
               N := N + 1;
            end loop;
         when Plain_Core | Exact_Core =>
            for Value of Into loop
               Value := Core_Sample (N / Item.Times);
               if Item.Times > 1 then
                  declare
                     Before : constant Long_Float :=
                       (if N < Item.Times then Item.Past (Channel) else Core_Sample (N / Item.Times - 1));
                  begin
                     Value := Before
                       + (Value - Before) * Long_Float (N mod Item.Times + 1) / Long_Float (Item.Times);
                  end;
               end if;
               N := N + 1;
            end loop;
      end case;
   end Get;

   procedure Get
     (Item : Decoder; Channel : Positive; First : Natural; Bits : Positive; Into : out Buffers.Integer_Samples)
   is
      From  : constant Natural := Item.Routes (Channel);
      Limit : constant Long_Float := 2.0 ** (Bits - 1);
      Reals : Buffers.Float_Samples (Into'Range);
      N     : Natural := First;
   begin
      if From > 0 and then Item.Source = Whole and then Item.Lossless.Bits <= Bits then
         for Value of Into loop
            Value := Buffers.Sample_32 (Item.Lossless.Sample (From, N)) * 2 ** (Bits - Item.Lossless.Bits);
            N := N + 1;
         end loop;
         return;
      end if;
      Get (Item, Channel, First, Reals);
      for K in Into'Range loop
         Into (K) := Buffers.Sample_32
           (Long_Float'Max (-Limit, Long_Float'Min (Limit - 1.0, Long_Float'Rounding (Reals (K) * Limit))));
      end loop;
   end Get;

   procedure Decode_Unit
     (Item     : in out Decoder;
      Data     : Byte_Array;
      From     : Byte_Offset;
      Stream   : in out Stream_Info;
      Learning : Boolean;
      Adopted  : out Boolean;
      Result   : out Failure)
   is
      Where    : Unit;
      Core     : DTS.Problem;
      Whole_Of : DTS_Lossless.Problem := DTS_Lossless.No_Problem;
      Asset    : DTS_Assets.Asset;
      Problem  : DTS_Assets.Problem := DTS_Assets.No_Problem;
      Ready    : Boolean := False;
      Exact    : Boolean;
      Fitting  : Boolean;
      Place    : Byte_Offset;

      function Has (Part : DTS_Assets.Component) return Boolean is (Asset.Parts (Part).Bytes > 0);

      procedure Fail (Kind : Failure; Text : String) is
      begin
         Result := Kind;
         Item.Source := No_Source;
         Item.Frames := 0;
         Say (Item, Text);
      end Fail;

      --  Take the sound of Source with this form, if it goes with the stream.
      procedure Take (Source : Source_Kind; Layout : Channel_Layout; Rate, Frames, Bits : Natural) is
         Wanted : Channel_Layout := Layout;
      begin
         Fitting := False;
         if Learning then
            Stream.Sample_Rate := Rate;
            Stream.Layout := Layout;
            Stream.Bits := Bits;
            Stream.Unit_Frames := (if Where.Has_Core then 0 else Frames);
            Stream.Known := True;
         elsif Rate = 0 or else Stream.Sample_Rate mod Rate /= 0
           or else Stream.Sample_Rate / Rate not in 1 | 2 | 4 | 8
           or else (Source not in Plain_Core | Exact_Core and then Stream.Sample_Rate /= Rate)
         then
            return;
         end if;
         if Stream.Unit_Frames = 0 and then not Where.Has_Core then
            Stream.Unit_Frames := Frames;
         end if;
         Item.Times := Stream.Sample_Rate / Rate;
         if Frames * Item.Times /= Frames_Of (Where, Stream) then
            return;
         end if;
         Route (Stream.Layout, Wanted, Item.Routes, Fitting);
         if not Fitting and then not Stream.Known and then Layout.Count = Stream.Layout.Count then
            Stream.Layout := Layout;
            Adopted := True;
            Route (Stream.Layout, Wanted, Item.Routes, Fitting);
         end if;
         if not Fitting and then Source in Plain_Core | Exact_Core then
            --  The surround channels of a core are the side ones of a larger layout.
            for S of Wanted.Speakers (1 .. Wanted.Count) loop
               S := (case S is when Left_Surround => Left_Side, when Right_Surround => Right_Side, when others => S);
            end loop;
            Route (Stream.Layout, Wanted, Item.Routes, Fitting);
         end if;
         if Fitting then
            Stream.Known := True;
            Item.Source := Source;
            Item.Frames := Frames * Item.Times;
         end if;
      end Take;

      procedure Take_Core is
      begin
         Take ((if Exact then Exact_Core else Plain_Core), Item.Core.Layout,
               Where.Header.Sample_Rate * (if Item.Core.Doubled then 2 else 1), Item.Core.Frames, 0);
      end Take_Core;
   begin
      Adopted := False;
      Result := Nothing;
      Item.Source := No_Source;
      Item.Frames := 0;
      Item.Text_Length := 0;
      Measure (Data, From, Where, Core);
      if Core /= DTS.No_Problem then
         Item.Core.Reset;
         Fail ((if Core = DTS.Truncated then Cut_Off
                elsif Core in DTS.Unsupported_Problem then Unsupported
                else Damaged), DTS.Image (Core));
         return;
      end if;

      --  The first substream; others hold sound for other listeners.
      Place := From + (if Where.Has_Core then Byte_Offset (Where.Header.Stored_Bytes) else 0);
      if Place <= Data'Last then
         Place := Place + Byte_Offset (DTS.Padding (Data, Place));
      end if;
      if Place <= Data'Last and then Is_Substream (Data, Place)
        and then not (Where.Has_Core and then Stream.Extent = Core_Only)
      then
         DTS_Assets.Parse (Data, Place, Item.Mapped, Asset, Problem);
         if Problem /= DTS_Assets.No_Problem then
            Asset := (others => <>);
            Say (Item, (case Problem is
                           when DTS_Assets.Truncated      => "an extension substream is cut off",
                           when DTS_Assets.Bad_Checksum   => "the checksum of an extension substream is wrong",
                           when DTS_Assets.Several_Assets =>
                             "a substream with several programmes, which are not supported, is left out",
                           when others                    => "the sizes in an extension substream are wrong"));
         end if;
      end if;

      if not Build_Options.Patented_Formats and then Where.Has_Core then
         --  The core is played without what DTS-HD adds to it.
         Asset := (others => <>);
      end if;

      if Has (DTS_Assets.Lossless) then
         if not Item.Has_Lossless and then Item.Room - Memory > Lossless_State then
            Item.Lossless.Prepare (Item.Room - Memory - Lossless_State);
            Item.Has_Lossless := True;
         end if;
         if Item.Has_Lossless then
            Item.Lossless.Leave_Heights (Stream.Extent = Without_Heights);
            Item.Lossless.Parse (Data, Asset, Whole_Of);
         else
            Whole_Of := DTS_Lossless.No_Room;
         end if;
         Ready := Whole_Of = DTS_Lossless.No_Problem;
      end if;

      --  A low frequency channel of the higher rate has no integer synthesis.
      Exact := Where.Has_Core and then (Has (DTS_Assets.Lossless) or else Stream.Bits > 0)
        and then Where.Header.Low_Frequency /= 1;
      if Where.Has_Core then
         if Ready then
            Item.Rate :=
              (if Item.Lossless.Core_Rate = 2 * Where.Header.Sample_Rate then DTS.Doubled_Rate else DTS.Core_Rate);
         end if;
         Item.Core.Decode_Frame
           (Data, From, Where.Header, Core,
            Exact    => Exact,
            Beside   => Asset,
            Rate     => (if Has (DTS_Assets.Lossless) and then not Learning then Item.Rate
                         elsif Ready then Item.Rate
                         elsif Stream.Extent = Core_Only then DTS.Core_Rate
                         else DTS.As_Coded),
            Apart    => not Ready,
            Extended => Stream.Extent /= Core_Only);
      end if;
      if Ready then
         Item.Lossless.Finish
           (Item.Core, Exact and then Core = DTS.No_Problem, not Item.Followed and then Item.Lossless.Needs_Core,
            Whole_Of);
      end if;
      Item.Followed := Exact and then Core = DTS.No_Problem;

      if Ready and then Whole_Of = DTS_Lossless.No_Problem then
         Take (Whole, Item.Lossless.Layout, Item.Lossless.Sample_Rate, Item.Lossless.Frames, Item.Lossless.Bits);
         if Fitting then
            if Item.Lossless.Damaged then
               Say (Item, "a part of the lossless sound is damaged");
            end if;
            return;
         elsif not Stream.Known and then Where.Has_Core then
            Stream.Extent := Core_Only;
         else
            Say (Item, "the channels, the rate or the length of the lossless sound change");
         end if;
      elsif Whole_Of not in DTS_Lossless.No_Problem | DTS_Lossless.Waiting then
         Say (Item, DTS_Lossless.Image (Whole_Of));
      end if;

      if Where.Has_Core then
         if Core /= DTS.No_Problem then
            Fail ((if Core = DTS.Truncated then Cut_Off
                   elsif Core in DTS.Unsupported_Problem then Unsupported
                   else Damaged), DTS.Image (Core));
            return;
         end if;
         Take_Core;
         if not Fitting and then not Stream.Known then
            --  The container describes the core alone.
            Stream.Extent := Core_Only;
            Item.Core.Reset;
            Item.Core.Decode_Frame (Data, From, Where.Header, Core, Exact => Exact, Rate => DTS.Core_Rate,
                                    Extended => False);
            Take_Core;
         end if;
         if not Fitting then
            Item.Core.Reset;
            Fail (Unsupported, DTS.Image (DTS.Layout_Change));
         elsif Item.Core.Dropped and then Item.Text_Length = 0 then
            Say (Item, "an extension of the core is damaged");
         end if;
         return;
      end if;

      if Has (DTS_Assets.Low_Bit_Rate) then
         declare
            Express : DTS_Express.Problem;
         begin
            if not Item.Express.Initialized then
               if Item.Room - Memory < DTS_Express.Memory then
                  Fail (Too_Large, "DTS Express needs more memory than allowed");
                  return;
               end if;
               Item.Express.Prepare;
            end if;
            Item.Express.Decode_Frame (Data, Asset.Parts (DTS_Assets.Low_Bit_Rate), Express);
            if Express /= DTS_Express.No_Problem then
               Fail ((if Express in DTS_Express.Unsupported_Problem then Unsupported else Damaged),
                     DTS_Express.Image (Express));
               return;
            end if;
            Take (Low_Rate, Item.Express.Layout, Item.Express.Sample_Rate, Item.Express.Frames, 0);
            if not Fitting then
               Item.Express.Reset;
               Fail (Unsupported, DTS.Image (DTS.Layout_Change));
            end if;
         end;
      elsif Has (DTS_Assets.Lossless) then
         Fail ((if Whole_Of = DTS_Lossless.No_Room then Too_Large
                elsif Whole_Of = DTS_Lossless.No_Problem or else Whole_Of in DTS_Lossless.Unsupported_Problem
                then Unsupported
                else Damaged),
               (if Whole_Of = DTS_Lossless.No_Problem then DTS.Image (DTS.Layout_Change)
                else DTS_Lossless.Image (Whole_Of)));
      elsif Problem = DTS_Assets.No_Problem then
         Fail (Unsupported,
               (if Has (DTS_Assets.Substream_Core) then "a core within an extension substream is not supported"
                else "the DTS-HD stream holds a kind of sound that is not supported"));
      else
         Fail ((case Problem is
                   when DTS_Assets.Truncated      => Cut_Off,
                   when DTS_Assets.Several_Assets => Unsupported,
                   when others                    => Damaged), Reason (Item));
      end if;
   exception
      when Storage_Error =>
         Item.Core.Reset;
         Fail (Too_Large, "there is not enough memory for the DTS-HD decoder");
   end Decode_Unit;

   procedure Learn
     (Item          : in out Decoder;
      Data          : Byte_Array;
      From          : Byte_Offset;
      Most_Channels : Natural;
      Highest_Rate  : Natural;
      Stream        : out Stream_Info;
      Later         : out Boolean;
      Result        : out Failure)
   is
      Ignored : Boolean;
   begin
      for Extent in Extent_Of_Sound loop
         Reset (Item);
         Stream := (Extent => Extent, others => <>);
         Decode_Unit (Item, Data, From, Stream, Learning => True, Adopted => Ignored, Result => Result);
         exit when Result /= Nothing
           or else (Stream.Layout.Count <= Most_Channels and then Stream.Sample_Rate <= Highest_Rate);
      end loop;
      Later := Item.Has_Lossless and then Item.Source /= Whole;
      Reset (Item);
   end Learn;

   procedure Decode
     (Item    : in out Decoder;
      Data    : Byte_Array;
      From    : Byte_Offset;
      Stream  : in out Stream_Info;
      Adopted : out Boolean;
      Result  : out Failure)
   is
      Ends : Channel_Values := Item.Past;
      One  : Buffers.Float_Samples (1 .. 1);
   begin
      --  Where the lines between the samples of a core start.
      if Item.Frames > 0 then
         for C in 1 .. Stream.Layout.Count loop
            Get (Item, C, Item.Frames - 1, One);
            Ends (C) := One (1);
         end loop;
      end if;
      Item.Past := Ends;
      Decode_Unit (Item, Data, From, Stream, Learning => False, Adopted => Adopted, Result => Result);
   end Decode;

end Audiolib.Internal.DTS_Frames;
