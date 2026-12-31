with Ada.Unchecked_Deallocation;

package body Audiolib.Internal.Containers.Packet_Files is

   use type Byte_Offset;
   use type Descriptions.Sample_Kind;

   package D renames Audiolib.Diagnostics;

   procedure Free is new Ada.Unchecked_Deallocation (Codecs.Packet_Decoder'Class, Codecs.Decoder_Access);

   overriding procedure Finalize (Item : in out Packet_Reader) is
   begin
      Free (Item.Core);
   end Finalize;

   procedure Restart (Item : in out Packet_Reader; Source : not null Sources.Source_Access) is
   begin
      Free (Item.Core);
      Item.Source := Source;
      Item.Places.Clear;
      Item.Total := 0;
      Item.Next := 0;
      Item.Held := -1;
      Item.Followed := -1;
   end Restart;

   procedure Check_Source
     (Source : Sources.Source'Class;
      Bounds : Limits.Limits;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      Status := Ok;
      if not Source.Size_Known then
         D.Add (Diags, D.Generic_Unsupported, D.Error, "a file of this kind from a source of unknown size");
         Status := Unsupported_Feature;
      elsif Source.Size > Bounds.Max_Input_Bytes then
         D.Add (Diags, D.Source_Too_Large, D.Error, "the source exceeds Max_Input_Bytes");
         Status := Over_Limit;
      end if;
   end Check_Source;

   --  The packet that gives a sample frame.
   function Packet_Of (Item : Packet_Reader; Frame : Frame_Count) return Natural is
      Low  : Natural := 0;
      High : Natural := Item.Places.Last_Index;
      Half : Natural;
   begin
      while Low < High loop
         Half := Low + (High - Low + 1) / 2;
         if Item.Places (Half).First <= Frame then
            Low := Half;
         else
            High := Half - 1;
         end if;
      end loop;
      return Low;
   end Packet_Of;

   --  Decode packet Index into Block, after those it depends on.
   procedure Hold (Item : in out Packet_Reader; Index : Natural; Diags : in out Diagnostics.Diagnostic_List) is
      From : Natural := Index;
   begin
      if Item.Followed < 0 or else Item.Followed + 1 /= Index then
         Item.Core.Reset;
         From := Integer'Max (0, Index - Item.History);
         Item.Core.Pass (Item.Places (From).First);
      end if;
      Item.Held := -1;
      Item.Followed := -1;
      for K in From .. Index loop
         declare
            Place : constant Packet_Place := Item.Places (K);
            Last  : constant Byte_Offset := Byte_Offset (Place.Bytes) - 1;
            Got   : Natural;
            Quiet : D.Diagnostic_List;
         begin
            Item.Bytes.Reserve (Byte_Count (Place.Bytes));
            Reads.Read_Exact (Item.Source.all, Place.Offset, Item.Bytes.Data (0 .. Last), Got, Diags, Item.Failure);
            if Item.Failure = Ok then
               if K = Index then
                  Item.Core.Decode (Item.Bytes.Data (0 .. Last), Item.Block, Diags, Item.Failure);
               else
                  Item.Core.Decode (Item.Bytes.Data (0 .. Last), Item.Block, Quiet, Item.Failure);
               end if;
            end if;
         exception
            when Storage_Error =>
               D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the bytes of a packet");
               Item.Failure := Out_Of_Memory;
         end;
         exit when Item.Failure in Io_Error | Out_Of_Memory;
      end loop;
      if Item.Failure not in Io_Error | Out_Of_Memory then
         Item.Held := Index;
         Item.Followed := Index;
      end if;
   end Hold;

   overriding procedure Read
     (Item       : in out Packet_Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Diags      : in out Diagnostics.Diagnostic_List;
      Status     : out Status_Code)
   is
      Index  : Natural;
      Stop   : Frame_Count;
      Inside : Natural;
      Count  : Natural;
   begin
      Into.Clear;
      if Item.Next >= Item.Total then
         Status := End_Of_Stream;
         return;
      end if;
      Index := Packet_Of (Item, Item.Next);
      Stop := (if Index = Item.Places.Last_Index then Item.Total
               else Frame_Count'Min (Item.Total, Item.Places (Index + 1).First));
      Inside := Natural (Item.Next - Item.Places (Index).First);
      if Item.Held /= Index then
         Hold (Item, Index, Diags);
         if Item.Held /= Index then
            Status := Item.Failure;
            return;
         end if;
      end if;
      --  A damaged packet, or one with too few frames, costs its own frames; the time after it is kept.
      if Item.Failure /= Ok or else Item.Block.Frames <= Inside then
         if Item.Failure = Ok then
            D.Add (Diags, Item.Bad_Code, D.Warning, "a packet holds fewer frames than the file states",
                   Frame => Long_Long_Integer (Item.Next));
         end if;
         Item.Next := Stop;
         Status := (if Item.Failure = Ok then Malformed else Item.Failure);
         return;
      end if;
      Count := Natural (Frame_Count'Min
        (Frame_Count (Natural'Min (Max_Frames, Item.Block.Frames - Inside)), Stop - Item.Next));
      Into.Prepare (Item.Block.Channels, Count, Item.Block.Kind, Item.Block.Bits, Status);
      if Status /= Ok then
         return;
      end if;
      for C in 1 .. Item.Block.Channels loop
         if Item.Block.Kind = Descriptions.Integer_Samples then
            declare
               Samples : Buffers.Integer_Samples (0 .. Count - 1);
            begin
               for N in Samples'Range loop
                  Samples (N) := Item.Block.Integer_Sample (C, Inside + N);
               end loop;
               Into.Put (C, 0, Samples);
            end;
         else
            declare
               Samples : Buffers.Float_Samples (0 .. Count - 1);
            begin
               for N in Samples'Range loop
                  Samples (N) := Item.Block.Float_Sample (C, Inside + N);
               end loop;
               Into.Put (C, 0, Samples);
            end;
         end if;
      end loop;
      Into.Set_Frames (Count);
      Item.Next := Item.Next + Frame_Count (Count);
   end Read;

   overriding procedure Seek
     (Item   : in out Packet_Reader;
      Frame  : Frame_Count;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      if Frame > Item.Total then
         D.Add (Diags, D.Seek_Out_Of_Range, D.Error, "the target is beyond the end",
                Frame => Long_Long_Integer (Frame));
         Status := Invalid_Argument;
         return;
      end if;
      Item.Next := Frame;
      Status := Ok;
   end Seek;

end Audiolib.Internal.Containers.Packet_Files;
