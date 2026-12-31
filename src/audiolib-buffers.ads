with Interfaces;
with Audiolib.Descriptions;
private with Ada.Finalization;

package Audiolib.Buffers is

   use type Descriptions.Sample_Kind;

   --  @summary
   --  Decoded audio: planar samples of every channel, and interleaving into common byte layouts.
   --  @description
   --  A Buffer holds Frames sample frames of Channels channels, either integers with Bits significant bits
   --  (Integer_Samples) or IEEE double floats in the nominal range -1.0 .. 1.0 (Float_Samples). Readers and
   --  decoders fill it; its storage is reused while it is large enough and released when the buffer is
   --  finalised. The Interleave procedures write little-endian interleaved bytes for a sound device or a WAV
   --  file: integer reductions round to nearest (ties up) and clamp, integer to float conversion divides by
   --  2 ** (Bits - 1) exactly, and float to integer conversion multiplies, rounds to nearest and clamps.

   --  A signed 32-bit sample.
   subtype Sample_32 is Interfaces.Integer_32;

   --  Integer samples of one channel.
   type Integer_Samples is array (Natural range <>) of Sample_32;

   --  Float samples of one channel.
   type Float_Samples is array (Natural range <>) of Long_Float;

   --  Decoded audio.
   type Buffer is tagged limited private;

   --  The channel count.
   --  @param Item The buffer.
   --  @return Its channels.
   function Channels (Item : Buffer) return Channel_Count;

   --  The number of frames held.
   --  @param Item The buffer.
   --  @return Its frames.
   function Frames (Item : Buffer) return Natural;

   --  The form of the samples.
   --  @param Item The buffer.
   --  @return Integer_Samples or Float_Samples.
   function Kind (Item : Buffer) return Descriptions.Sample_Kind;

   --  The significant bits of integer samples (1 .. 32), or 0 for float samples.
   --  @param Item The buffer.
   --  @return The bits.
   function Bits (Item : Buffer) return Natural;

   --  One integer sample.
   --  @param Item The buffer.
   --  @param Channel The channel, from 1.
   --  @param Frame The frame, from 0.
   --  @return The sample.
   function Integer_Sample (Item : Buffer; Channel : Channel_Index; Frame : Natural) return Sample_32
     with Pre => Kind (Item) = Descriptions.Integer_Samples and then Channel <= Channels (Item)
                 and then Frame < Frames (Item);

   --  One float sample.
   --  @param Item The buffer.
   --  @param Channel The channel, from 1.
   --  @param Frame The frame, from 0.
   --  @return The sample.
   function Float_Sample (Item : Buffer; Channel : Channel_Index; Frame : Natural) return Long_Float
     with Pre => Kind (Item) = Descriptions.Float_Samples and then Channel <= Channels (Item)
                 and then Frame < Frames (Item);

   --  One sample as a float: integer samples divided by 2 ** (Bits - 1).
   --  @param Item The buffer.
   --  @param Channel The channel, from 1.
   --  @param Frame The frame, from 0.
   --  @return The sample.
   function Normalised_Sample (Item : Buffer; Channel : Channel_Index; Frame : Natural) return Long_Float
     with Pre => Channel <= Channels (Item) and then Frame < Frames (Item);

   --  Whether a sample is a number: a program may have put infinities and other bit patterns that are none into a
   --  buffer, which the other functions must not be asked for. Decoders never give any.
   --  @param Item The buffer.
   --  @param Channel The channel, from 1.
   --  @param Frame The frame, from 0.
   --  @return False for a float sample that is infinite or not a number.
   function Is_Number (Item : Buffer; Channel : Channel_Index; Frame : Natural) return Boolean
     with Pre => Channel <= Channels (Item) and then Frame < Frames (Item);

   --  Empty the buffer, keeping its storage.
   --  @param Item The buffer.
   procedure Clear (Item : in out Buffer);

   --  Make room for Capacity frames of Channels channels and empty the buffer. Readers and decoders call it;
   --  a caller may too, to fill a buffer with Put. The storage is reused when it is large enough.
   --  @param Item The buffer.
   --  @param Channels The channel count (1 or more).
   --  @param Capacity The frames to hold.
   --  @param Kind The sample form.
   --  @param Bits The significant bits of integer samples (1 .. 32); ignored for float samples.
   --  @param Status Ok, Invalid_Argument for an impossible layout, or Out_Of_Memory.
   procedure Prepare
     (Item     : in out Buffer;
      Channels : Channel_Count;
      Capacity : Natural;
      Kind     : Descriptions.Sample_Kind;
      Bits     : Natural;
      Status   : out Status_Code);

   --  The frames the storage holds since the last Prepare.
   --  @param Item The buffer.
   --  @return The capacity.
   function Capacity (Item : Buffer) return Natural;

   --  Store integer samples of one channel from frame At_Frame.
   --  @param Item The buffer.
   --  @param Channel The channel.
   --  @param At_Frame The first frame.
   --  @param Samples The samples.
   procedure Put
     (Item     : in out Buffer;
      Channel  : Channel_Index;
      At_Frame : Natural;
      Samples  : Integer_Samples)
     with Pre => Kind (Item) = Descriptions.Integer_Samples and then Channel <= Channels (Item)
                 and then At_Frame <= Capacity (Item) and then Samples'Length <= Capacity (Item) - At_Frame;

   --  Store float samples of one channel from frame At_Frame.
   --  @param Item The buffer.
   --  @param Channel The channel.
   --  @param At_Frame The first frame.
   --  @param Samples The samples.
   procedure Put
     (Item     : in out Buffer;
      Channel  : Channel_Index;
      At_Frame : Natural;
      Samples  : Float_Samples)
     with Pre => Kind (Item) = Descriptions.Float_Samples and then Channel <= Channels (Item)
                 and then At_Frame <= Capacity (Item) and then Samples'Length <= Capacity (Item) - At_Frame;

   --  Set the number of frames held, after Put.
   --  @param Item The buffer.
   --  @param Frames The frames.
   procedure Set_Frames (Item : in out Buffer; Frames : Natural)
     with Pre => Frames <= Capacity (Item);

   --  Copy the samples of one channel.
   --  @param Item The buffer.
   --  @param Channel The channel.
   --  @param Into The destination; Into'Length must equal Frames.
   procedure Get
     (Item    : Buffer;
      Channel : Channel_Index;
      Into    : out Integer_Samples)
     with Pre => Kind (Item) = Descriptions.Integer_Samples and then Channel <= Channels (Item)
                 and then Into'Length = Frames (Item);

   --  Copy the samples of one channel.
   --  @param Item The buffer.
   --  @param Channel The channel.
   --  @param Into The destination; Into'Length must equal Frames.
   procedure Get
     (Item    : Buffer;
      Channel : Channel_Index;
      Into    : out Float_Samples)
     with Pre => Kind (Item) = Descriptions.Float_Samples and then Channel <= Channels (Item)
                 and then Into'Length = Frames (Item);

   --  The byte layouts Interleave writes.
   --  @enum Signed_16 Signed 16-bit little-endian.
   --  @enum Signed_24 Signed 24-bit little-endian, packed in three bytes.
   --  @enum Signed_32 Signed 32-bit little-endian (integer samples left-justified).
   --  @enum Float_32 IEEE 754 single precision little-endian.
   type Output_Layout is (Signed_16, Signed_24, Signed_32, Float_32);

   --  The bytes one sample takes in a layout.
   --  @param Layout The layout.
   --  @return 2, 3 or 4.
   function Sample_Bytes (Layout : Output_Layout) return Positive is
     (case Layout is when Signed_16 => 2, when Signed_24 => 3, when Signed_32 | Float_32 => 4);

   --  The bytes Interleave writes for the whole buffer.
   --  @param Item The buffer.
   --  @param Layout The layout.
   --  @return Frames * Channels * Sample_Bytes.
   function Interleaved_Bytes (Item : Buffer; Layout : Output_Layout) return Byte_Count;

   --  Write all frames interleaved (frame by frame, channels in order).
   --  @param Item The buffer.
   --  @param Layout The layout.
   --  @param Into The destination; Into'Length must be Interleaved_Bytes.
   procedure Interleave (Item : Buffer; Layout : Output_Layout; Into : out Byte_Array)
     with Pre => Byte_Count (Into'Length) = Interleaved_Bytes (Item, Layout);

   --  One sample converted to a signed integer of Target_Bits (1 .. 32) bits as Interleave does.
   --  @param Item The buffer.
   --  @param Channel The channel.
   --  @param Frame The frame.
   --  @param Target_Bits The bits of the result.
   --  @return The converted sample.
   function Converted_Sample
     (Item        : Buffer;
      Channel     : Channel_Index;
      Frame       : Natural;
      Target_Bits : Positive) return Sample_32
     with Pre => Channel <= Channels (Item) and then Frame < Frames (Item) and then Target_Bits <= 32;

private

   type Integer_Storage is access Integer_Samples;
   type Float_Storage is access Float_Samples;

   type Buffer is new Ada.Finalization.Limited_Controlled with record
      Channel_Total : Channel_Count := 0;
      Frame_Total   : Natural := 0;
      Room          : Natural := 0;
      Form          : Descriptions.Sample_Kind := Descriptions.Integer_Samples;
      Width         : Natural := 0;
      Ints          : Integer_Storage;
      Floats        : Float_Storage;
   end record;

   --  Release the sample storage.
   --  @param Item The object being finalised.
   overriding procedure Finalize (Item : in out Buffer);

   --  The channel count.
   --  @param Item The buffer.
   --  @return Its channels.
   function Channels (Item : Buffer) return Channel_Count is (Item.Channel_Total);

   --  The frame count.
   --  @param Item The buffer.
   --  @return Its frames.
   function Frames (Item : Buffer) return Natural is (Item.Frame_Total);

   --  The sample kind.
   --  @param Item The buffer.
   --  @return Integer or float samples.
   function Kind (Item : Buffer) return Descriptions.Sample_Kind is (Item.Form);

   --  The significant bits of integer samples.
   --  @param Item The buffer.
   --  @return The bits, or 0 for float samples.
   function Bits (Item : Buffer) return Natural is
     (if Item.Form = Descriptions.Integer_Samples then Item.Width else 0);

   --  The allocated frames per channel.
   --  @param Item The buffer.
   --  @return The capacity.
   function Capacity (Item : Buffer) return Natural is (Item.Room);

end Audiolib.Buffers;
