with Interfaces;
with Audiolib.Internal.Vorbis_Comments;

package body Audiolib.Internal.Codecs.Vorbis is

   use type Byte;
   use type Byte_Offset;
   package D renames Audiolib.Diagnostics;
   package V renames Audiolib.Internal.Vorbis;

   procedure Unlace (Data : Byte_Array; Firsts, Lasts : out Bound_Array; Status : out Status_Code) is
      Pos     : Byte_Offset := Data'First;
      Lengths : array (1 .. 2) of Byte_Offset := [0, 0];
   begin
      --  Empty ranges that need no index near Data'First, which may be Byte_Offset'First.
      Firsts := [others => 1];
      Lasts := [others => 0];
      Status := Malformed;
      if Data'Length < 1 or else Data (Pos) /= 2 then
         return;
      end if;
      Pos := Pos + 1;
      for K in Lengths'Range loop
         loop
            if Pos > Data'Last then
               return;
            end if;
            Lengths (K) := Lengths (K) + Byte_Offset (Data (Pos));
            Pos := Pos + 1;
            exit when Data (Pos - 1) < 255;
         end loop;
      end loop;
      if Lengths (1) + Lengths (2) > Data'Last - Pos + 1 then
         return;
      end if;
      Firsts (1) := Pos;
      Lasts (1) := Pos + Lengths (1) - 1;
      Firsts (2) := Lasts (1) + 1;
      Lasts (2) := Firsts (2) + Lengths (2) - 1;
      Firsts (3) := Lasts (2) + 1;
      Lasts (3) := Data'Last;
      Status := Ok;
   end Unlace;

   function Positions (Channels : Channel_Count) return Descriptions.Position_Array is
      use Descriptions;
      Result : Position_Array := [others => Unassigned];
      procedure Set (List : Position_Array) is
      begin
         Result (1 .. Channels) := List (1 .. Channels);
      end Set;
   begin
      case Channels is
         when 1 => Result (1) := Mono;
         when 2 => Result (1 .. 2) := [Front_Left, Front_Right];
         when 3 => Result (1 .. 3) := [Front_Left, Front_Center, Front_Right];
         when 4 => Result (1 .. 4) := [Front_Left, Front_Right, Back_Left, Back_Right];
         when 5 => Result (1 .. 5) := [Front_Left, Front_Center, Front_Right, Back_Left, Back_Right];
         when 6 =>
            Set ([Front_Left, Front_Center, Front_Right, Back_Left, Back_Right, Low_Frequency, others => Unassigned]);
         when 7 =>
            Set ([Front_Left, Front_Center, Front_Right, Side_Left, Side_Right, Back_Center, Low_Frequency,
                  others => Unassigned]);
         when 8 =>
            Set ([Front_Left, Front_Center, Front_Right, Side_Left, Side_Right, Back_Left, Back_Right,
                  Low_Frequency, others => Unassigned]);
         when others => null;
      end case;
      return Result;
   end Positions;

   overriding procedure Configure
     (Item   : in out Vorbis_Decoder;
      Config : Setup;
      Bounds : Limits.Limits;
      Info   : out Descriptions.Description;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Firsts, Lasts : Bound_Array;
      Ident         : V.Identification;
      Mask_Known    : Boolean := False;
      Mask          : Interfaces.Unsigned_32 := 0;
   begin
      Info := (others => <>);
      Info.Codec := Audiolib.Vorbis;
      Unlace (Config.Data, Firsts, Lasts, Status);
      if Status /= Ok then
         D.Add (Diags, D.Config_Bad_Private, D.Error, "the Vorbis headers are not three Xiph-laced packets");
         return;
      end if;
      if Natural (Lasts (3) - Firsts (3) + 1) > Bounds.Max_Setup_Bytes then
         D.Add (Diags, D.Generic_Limit, D.Error, "the Vorbis setup header exceeds Max_Setup_Bytes");
         Status := Over_Limit;
         return;
      end if;
      V.Parse_Identification (Config.Data (Firsts (1) .. Lasts (1)), Bounds, Ident, Diags, Status);
      if Status /= Ok then
         return;
      end if;
      declare
         Comment : Byte_Array renames Config.Data (Firsts (2) .. Lasts (2));
      begin
         if not V.Is_Header (Comment, 3) then
            D.Add (Diags, D.Vorbis_Bad_Header, D.Error, "the second header is not a Vorbis comment header");
            Status := Malformed;
            return;
         end if;
         --  An end of packet in the comment header is not fatal (§4.2): the comments are then dropped.
         Vorbis_Comments.Parse (Comment (Comment'First + 7 .. Comment'Last), Bounds, "Vorbis comment header",
                                Info, Mask_Known, Mask, Diags, Status);
         if Status /= Ok then
            Info.Tags.Clear;
            Mask_Known := False;
         end if;
      end;
      V.Parse_Setup (Item.Core, Config.Data (Firsts (3) .. Lasts (3)), Ident, Bounds, Diags, Status);
      if Status /= Ok then
         return;
      end if;
      Info.Sample_Rate := Ident.Sample_Rate;
      Info.Channels := Ident.Channels;
      Info.Kind := Descriptions.Float_Samples;
      Info.Bits_Per_Sample := 0;
      Info.Channel_Mask_Known := Mask_Known;
      Info.Channel_Mask := Mask;
      Info.Positions := (if Mask_Known then Descriptions.Positions_Of_Mask (Mask, Info.Channels)
                         else Positions (Info.Channels));
      if (Config.Sample_Rate /= 0 and then Config.Sample_Rate /= Ident.Sample_Rate)
        or else (Config.Channels /= 0 and then Config.Channels /= Ident.Channels)
      then
         D.Add (Diags, D.Config_Mismatch, D.Warning,
                "the identification header disagrees with the container; the header is used");
      end if;
      Status := Ok;
   end Configure;

   overriding procedure Decode
     (Item   : in out Vorbis_Decoder;
      Packet : Byte_Array;
      Into   : in out Buffers.Buffer;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Frames   : Natural;
      Channels : Positive;
   begin
      if not V.Configured (Item.Core) then
         Status := Invalid_State;
         return;
      end if;
      Channels := V.Ident (Item.Core).Channels;
      V.Decode_Packet (Item.Core, Packet, Frames, Diags, Status);
      if Status /= Ok then
         Into.Clear;
         return;
      end if;
      Into.Prepare (Channels, Frames, Descriptions.Float_Samples, 0, Status);
      if Status /= Ok then
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the output buffer");
         return;
      end if;
      declare
         Samples : Buffers.Float_Samples (0 .. Frames - 1);
      begin
         for C in 1 .. Channels loop
            for I in 0 .. Frames - 1 loop
               Samples (I) := V.Output (Item.Core, C, I);
            end loop;
            Into.Put (C, 0, Samples);
         end loop;
      end;
      Into.Set_Frames (Frames);
      Status := Ok;
   end Decode;

   overriding procedure Reset (Item : in out Vorbis_Decoder) is
   begin
      V.Reset (Item.Core);
   end Reset;

   function Block_Size (Item : Vorbis_Decoder; Packet : Byte_Array) return Natural is
     (if V.Configured (Item.Core) then V.Block_Size (Item.Core, Packet) else 0);

   function Ident (Item : Vorbis_Decoder) return Internal.Vorbis.Identification is (V.Ident (Item.Core));

end Audiolib.Internal.Codecs.Vorbis;
