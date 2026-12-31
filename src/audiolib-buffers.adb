with Ada.Unchecked_Conversion;
with Ada.Unchecked_Deallocation;

package body Audiolib.Buffers is

   use type Byte_Offset;

   use type Interfaces.Integer_64;
   use type Interfaces.Unsigned_32;

   procedure Free is new Ada.Unchecked_Deallocation (Integer_Samples, Integer_Storage);
   procedure Free is new Ada.Unchecked_Deallocation (Float_Samples, Float_Storage);

   function Place (Item : Buffer; Channel : Channel_Index; Frame : Natural) return Natural is
     ((Channel - 1) * Item.Room + Frame);

   function Integer_Sample (Item : Buffer; Channel : Channel_Index; Frame : Natural) return Sample_32 is
     (Item.Ints (Place (Item, Channel, Frame)));

   function Float_Sample (Item : Buffer; Channel : Channel_Index; Frame : Natural) return Long_Float is
     (Item.Floats (Place (Item, Channel, Frame)));

   function Normalised_Sample (Item : Buffer; Channel : Channel_Index; Frame : Natural) return Long_Float is
     (if Item.Form = Descriptions.Float_Samples then Float_Sample (Item, Channel, Frame)
      else Long_Float (Integer_Sample (Item, Channel, Frame)) / 2.0 ** (Item.Width - 1));

   function Is_Number (Item : Buffer; Channel : Channel_Index; Frame : Natural) return Boolean is
     (Item.Form = Descriptions.Integer_Samples or else Item.Floats (Place (Item, Channel, Frame))'Valid);

   procedure Clear (Item : in out Buffer) is
   begin
      Item.Frame_Total := 0;
   end Clear;

   procedure Prepare
     (Item     : in out Buffer;
      Channels : Channel_Count;
      Capacity : Natural;
      Kind     : Descriptions.Sample_Kind;
      Bits     : Natural;
      Status   : out Status_Code)
   is
      Needed : Long_Long_Integer;
   begin
      Item.Frame_Total := 0;
      if Channels = 0 or else (Kind = Descriptions.Integer_Samples and then Bits not in 1 .. 32) then
         Status := Invalid_Argument;
         return;
      end if;
      Needed := Long_Long_Integer (Channels) * Long_Long_Integer (Natural'Max (Capacity, 1));
      if Needed > Long_Long_Integer (Natural'Last) then
         Status := Invalid_Argument;
         return;
      end if;
      if Kind = Descriptions.Integer_Samples then
         Free (Item.Floats);
         if Item.Ints = null or else Long_Long_Integer (Item.Ints'Length) < Needed then
            Free (Item.Ints);
            Item.Ints := new Integer_Samples (0 .. Natural (Needed) - 1);
         end if;
      else
         Free (Item.Ints);
         if Item.Floats = null or else Long_Long_Integer (Item.Floats'Length) < Needed then
            Free (Item.Floats);
            Item.Floats := new Float_Samples (0 .. Natural (Needed) - 1);
         end if;
      end if;
      Item.Channel_Total := Channels;
      Item.Room := Capacity;
      Item.Form := Kind;
      Item.Width := (if Kind = Descriptions.Integer_Samples then Bits else 0);
      Status := Ok;
   exception
      when Storage_Error =>
         Free (Item.Ints);
         Free (Item.Floats);
         Item.Channel_Total := 0;
         Item.Room := 0;
         Status := Out_Of_Memory;
   end Prepare;

   procedure Put
     (Item     : in out Buffer;
      Channel  : Channel_Index;
      At_Frame : Natural;
      Samples  : Integer_Samples)
   is
      First : constant Natural := Place (Item, Channel, At_Frame);
   begin
      Item.Ints (First .. First + Samples'Length - 1) := Samples;
   end Put;

   procedure Put
     (Item     : in out Buffer;
      Channel  : Channel_Index;
      At_Frame : Natural;
      Samples  : Float_Samples)
   is
      First : constant Natural := Place (Item, Channel, At_Frame);
   begin
      Item.Floats (First .. First + Samples'Length - 1) := Samples;
   end Put;

   procedure Set_Frames (Item : in out Buffer; Frames : Natural) is
   begin
      Item.Frame_Total := Frames;
   end Set_Frames;

   procedure Get
     (Item    : Buffer;
      Channel : Channel_Index;
      Into    : out Integer_Samples)
   is
      First : constant Natural := Place (Item, Channel, 0);
   begin
      Into := Item.Ints (First .. First + Into'Length - 1);
   end Get;

   procedure Get
     (Item    : Buffer;
      Channel : Channel_Index;
      Into    : out Float_Samples)
   is
      First : constant Natural := Place (Item, Channel, 0);
   begin
      Into := Item.Floats (First .. First + Into'Length - 1);
   end Get;

   function Interleaved_Bytes (Item : Buffer; Layout : Output_Layout) return Byte_Count is
     (Byte_Count (Item.Frame_Total) * Byte_Count (Item.Channel_Total) * Byte_Count (Sample_Bytes (Layout)));

   --  Round a float scaled to Target_Bits to nearest (ties up) and clamp it to the signed range.
   function Float_To_Integer (Value : Long_Float; Target_Bits : Positive) return Sample_32 is
      Scale : constant Long_Float := 2.0 ** (Target_Bits - 1);
      Least : constant Long_Float := -Scale;
      Most  : constant Long_Float := Scale - 1.0;
      Y     : constant Long_Float := Long_Float'Floor (Value * Scale + 0.5);
   begin
      if Y <= Least then
         return Sample_32 (Least);
      elsif Y >= Most then
         return Sample_32 (Most);
      else
         return Sample_32 (Y);
      end if;
   end Float_To_Integer;

   function Converted_Sample
     (Item        : Buffer;
      Channel     : Channel_Index;
      Frame       : Natural;
      Target_Bits : Positive) return Sample_32 is
   begin
      if Item.Form = Descriptions.Float_Samples then
         return Float_To_Integer (Float_Sample (Item, Channel, Frame), Target_Bits);
      end if;
      declare
         V     : constant Interfaces.Integer_64 := Interfaces.Integer_64 (Integer_Sample (Item, Channel, Frame));
         Width : constant Positive := Item.Width;
      begin
         if Width = Target_Bits then
            return Sample_32 (V);
         elsif Width < Target_Bits then
            return Sample_32 (V * 2 ** (Target_Bits - Width));
         else
            declare
               Shift   : constant Positive := Width - Target_Bits;
               Scale   : constant Interfaces.Integer_64 := 2 ** Shift;
               Biased  : constant Interfaces.Integer_64 := V + 2 ** (Shift - 1);
               --  Floor division: round to nearest with ties up.
               Rounded : constant Interfaces.Integer_64 :=
                 (if Biased >= 0 then Biased / Scale else -((-Biased + Scale - 1) / Scale));
               Most    : constant Interfaces.Integer_64 := 2 ** (Target_Bits - 1) - 1;
            begin
               return Sample_32 (Interfaces.Integer_64'Min (Rounded, Most));
            end;
         end if;
      end;
   end Converted_Sample;

   function To_Bits is new Ada.Unchecked_Conversion (Float, Interfaces.Unsigned_32);
   function To_Unsigned is new Ada.Unchecked_Conversion (Sample_32, Interfaces.Unsigned_32);

   procedure Interleave (Item : Buffer; Layout : Output_Layout; Into : out Byte_Array) is
      Width : constant Positive := Sample_Bytes (Layout);
      Next  : Byte_Offset := Into'First;
      Word  : Interfaces.Unsigned_32;
   begin
      for Frame in 0 .. Item.Frame_Total - 1 loop
         for Channel in 1 .. Item.Channel_Total loop
            case Layout is
               when Signed_16 =>
                  Word := To_Unsigned (Converted_Sample (Item, Channel, Frame, 16));
               when Signed_24 =>
                  Word := To_Unsigned (Converted_Sample (Item, Channel, Frame, 24));
               when Signed_32 =>
                  Word := To_Unsigned (Converted_Sample (Item, Channel, Frame, 32));
               when Float_32 =>
                  declare
                     Value : constant Long_Float := Normalised_Sample (Item, Channel, Frame);
                     Limit : constant Long_Float := Long_Float (Float'Last);
                  begin
                     Word := To_Bits (Float (Long_Float'Max (-Limit, Long_Float'Min (Limit, Value))));
                  end;
            end case;
            for K in 0 .. Width - 1 loop
               Into (Next + Byte_Offset (K)) := Byte (Interfaces.Shift_Right (Word, 8 * K) and 16#FF#);
            end loop;
            Next := Next + Byte_Offset (Width);
         end loop;
      end loop;
   end Interleave;

   overriding procedure Finalize (Item : in out Buffer) is
   begin
      Free (Item.Ints);
      Free (Item.Floats);
   end Finalize;

end Audiolib.Buffers;
