with Ada.Unchecked_Deallocation;
with Interfaces;
with Audiolib.Internal.Speech_Arithmetic;

package body Audiolib.Internal.Codecs.AMR is

   use type Byte_Offset;

   package D renames Audiolib.Diagnostics;

   procedure Free is new Ada.Unchecked_Deallocation (Narrow_States, Narrow_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Wide_States, Wide_Access);

   function Blocks_Of (Packet : Byte_Array; Wide : Boolean; Channels : Channel_Count) return Natural is
      Place  : Byte_Offset := Packet'First;
      Blocks : Natural := 0;
      Kind   : Frame_Kind;
   begin
      if Channels = 0 then
         return 0;
      end if;
      while Place <= Packet'Last loop
         if Blocks = Max_Blocks then
            return 0;
         end if;
         for C in 1 .. Channels loop
            if Place > Packet'Last then
               return 0;
            end if;
            Kind := Kind_Of (Packet (Place));
            if not Is_Defined (Wide, Kind)
              or else Byte_Offset (Stored_Bytes (Wide, Kind)) > Packet'Last - Place + 1
            then
               return 0;
            end if;
            Place := Place + Byte_Offset (Stored_Bytes (Wide, Kind));
         end loop;
         Blocks := Blocks + 1;
      end loop;
      return Blocks;
   end Blocks_Of;

   overriding procedure Finalize (Item : in out AMR_Decoder) is
   begin
      Free (Item.Narrow);
      Free (Item.Broad);
   end Finalize;

   --  The speakers of RFC 3551 section 4.1.
   function Positions (Channels : Channel_Count) return Descriptions.Position_Array is
      use Descriptions;
      Result : Position_Array := Default_Positions (Channels);

      procedure Set (Given : Position_Array) is
      begin
         Result (1 .. Channels) := Given (1 .. Channels);
      end Set;
   begin
      case Channels is
         when 3 => Set ([Front_Left, Front_Right, Front_Center, others => Unassigned]);
         when 4 => Set ([Front_Left, Front_Center, Front_Right, Back_Center, others => Unassigned]);
         when 5 => Set ([Front_Left, Front_Right, Front_Center, Side_Left, Side_Right, others => Unassigned]);
         when 6 => Set ([Front_Left, Front_Left_Of_Center, Front_Center, Front_Right, Front_Right_Of_Center,
                         Back_Center, others => Unassigned]);
         when others => null;
      end case;
      return Result;
   end Positions;

   overriding procedure Configure
     (Item   : in out AMR_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code) is
   begin
      Info := (others => <>);
      Info.Codec := Config.Codec;
      Finalize (Item);
      Item.Wide := Config.Codec = Audiolib.AMR_WB;
      if Config.Channels not in 1 .. Max_Channels then
         D.Add (Diags, D.Amr_Bad_Header, D.Error, "AMR has one to six channels");
         Status := Invalid_Argument;
         return;
      elsif Config.Channels > Bounds.Max_Channels then
         D.Add (Diags, D.Generic_Limit, D.Error, "the AMR stream has more channels than Max_Channels");
         Status := Over_Limit;
         return;
      elsif Sample_Rate (Item.Wide) > Bounds.Max_Sample_Rate then
         D.Add (Diags, D.Generic_Limit, D.Error, "the AMR sample rate exceeds Max_Sample_Rate");
         Status := Over_Limit;
         return;
      end if;
      Item.Channels := Config.Channels;
      if Item.Wide then
         Item.Broad := new Wide_States (1 .. Item.Channels);
      else
         Item.Narrow := new Narrow_States (1 .. Item.Channels);
      end if;
      Reset (Item);
      Info.Sample_Rate := Sample_Rate (Item.Wide);
      Info.Channels := Item.Channels;
      Info.Positions := Positions (Item.Channels);
      Info.Kind := Descriptions.Integer_Samples;
      Info.Bits_Per_Sample := 16;
      Status := Ok;
   exception
      when Storage_Error =>
         Finalize (Item);
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the state of an AMR decoder");
         Status := Out_Of_Memory;
   end Configure;

   overriding procedure Decode
     (Item   : in out AMR_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Size   : constant Positive := Frame_Samples (Item.Wide);
      Blocks : constant Natural := Blocks_Of (Packet, Item.Wide, Item.Channels);
      Place  : Byte_Offset := Packet'First;
      Output : Speech_Arithmetic.Words (0 .. Size - 1);
      Plane  : Buffers.Integer_Samples (0 .. Size - 1);
   begin
      Into.Clear;
      if Blocks = 0 then
         D.Add (Diags, D.Amr_Bad_Packet, D.Warning,
                "an AMR packet holds a frame of a reserved kind, ends within a frame, or is longer than five seconds");
         Status := Malformed;
         return;
      end if;
      Into.Prepare (Item.Channels, Blocks * Size, Descriptions.Integer_Samples, 16, Status);
      if Status /= Ok then
         return;
      end if;
      for Block in 0 .. Blocks - 1 loop
         for C in 1 .. Item.Channels loop
            declare
               Header : constant Byte := Packet (Place);
               Kind   : constant Frame_Kind := Kind_Of (Header);
               Last   : constant Byte_Offset := Place + Byte_Offset (Stored_Bytes (Item.Wide, Kind)) - 1;
               Intact : constant Boolean := (Header and 4) /= 0;
            begin
               if Item.Wide then
                  AMR_Wideband.Decode (Item.Broad (C), Kind, Intact, Packet (Place + 1 .. Last), Output);
               else
                  AMR_Narrowband.Decode (Item.Narrow (C), Kind, Intact, Packet (Place + 1 .. Last), Output);
               end if;
               Place := Last + 1;
            end;
            for K in Plane'Range loop
               Plane (K) := Interfaces.Integer_32 (Output (K));
            end loop;
            Into.Put (C, Block * Size, Plane);
         end loop;
      end loop;
      Into.Set_Frames (Blocks * Size);
   end Decode;

   overriding procedure Reset (Item : in out AMR_Decoder) is
   begin
      if Item.Wide then
         for One of Item.Broad.all loop
            AMR_Wideband.Start (One);
         end loop;
      else
         for One of Item.Narrow.all loop
            AMR_Narrowband.Start (One);
         end loop;
      end if;
   end Reset;

   overriding procedure Pass (Item : in out AMR_Decoder; Frames : Frame_Count) is
      --  The generator comes round after 1024 frames.
      Passed : constant Natural := Natural (Frames / Frame_Count (Frame_Samples (Item.Wide)) mod 1_024);
   begin
      if Item.Wide then
         for One of Item.Broad.all loop
            AMR_Wideband.Start (One, Passed);
         end loop;
      end if;
   end Pass;

end Audiolib.Internal.Codecs.AMR;
