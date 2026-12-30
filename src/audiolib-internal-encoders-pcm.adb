with Ada.Unchecked_Conversion;
with Interfaces;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Internal.PCM;

package body Audiolib.Internal.Encoders.PCM is

   use Interfaces;
   use Audiolib.PCM_Layouts;

   function Bits_Of is new Ada.Unchecked_Conversion (IEEE_Float_32, Unsigned_32);
   function Bits_Of is new Ada.Unchecked_Conversion (IEEE_Float_64, Unsigned_64);

   --  Ask the decoder what every code of G.711 stands for, and sort the codes by it.
   procedure Learn_Codes (Item : in out PCM_Encoder) is
      Room   : Buffers.Buffer;
      Diags  : Diagnostics.Diagnostic_List;
      Status : Status_Code;
      Every  : Byte_Array (0 .. 255);
      Place  : Natural;
      Level  : Integer;
   begin
      for K in Every'Range loop
         Every (K) := Byte (K);
      end loop;
      Room.Prepare (1, 256, Descriptions.Integer_Samples, 16, Status);
      if Status /= Ok then
         raise Storage_Error;
      end if;
      Internal.PCM.Decode (Item.Want.Layout, 1, Every, Room, 0, Diags);
      Room.Set_Frames (256);
      for Code in 0 .. 255 loop
         Level := Integer (Room.Integer_Sample (1, Code));
         Place := Code;
         while Place > 0 and then Item.Levels (Place - 1) > Level loop
            Item.Levels (Place) := Item.Levels (Place - 1);
            Item.Codes (Place) := Item.Codes (Place - 1);
            Place := Place - 1;
         end loop;
         Item.Levels (Place) := Level;
         Item.Codes (Place) := Byte (Code);
      end loop;
   end Learn_Codes;

   overriding procedure Configure (Item : in out PCM_Encoder; Want : Plan) is
   begin
      Item.Want := Want;
      if Want.Layout.Kind in Companded then
         Learn_Codes (Item);
      end if;
   end Configure;

   --  The code of the level nearest to Value.
   function Nearest (Item : PCM_Encoder; Value : Integer) return Byte is
      Low  : Natural := 0;
      High : Natural := 255;
      Half : Natural;
   begin
      --  The first level that is not below Value, or the last.
      while Low < High loop
         Half := (Low + High) / 2;
         if Item.Levels (Half) < Value then
            Low := Half + 1;
         else
            High := Half;
         end if;
      end loop;
      if Low > 0 and then Value - Item.Levels (Low - 1) <= abs (Item.Levels (Low) - Value) then
         Low := Low - 1;
      end if;
      return Item.Codes (Low);
   end Nearest;

   overriding procedure Encode
     (Item   : in out PCM_Encoder;
      Input  : Channel_Rooms;
      Frames : Positive;
      Output : in out Bit_Writers.Writer)
   is
      Layout : PCM_Layouts.Layout renames Item.Want.Layout;
      Size   : constant Positive := Sample_Bytes (Layout);

      procedure Put_Word (Word : Unsigned_64) is
      begin
         if Layout.Order = Big_Endian then
            Output.Put (Word, 8 * Size);
         else
            for K in 0 .. Size - 1 loop
               Output.Put (Shift_Right (Word, 8 * K), 8);
            end loop;
         end if;
      end Put_Word;
   begin
      for F in 0 .. Frames - 1 loop
         for C in Input'Range loop
            case Layout.Kind is
               when Signed_Integer | Unsigned_Integer =>
                  declare
                     Word : Unsigned_64 := Unsigned_64'Mod (Integer_64 (Input (C).Integers (F)));
                  begin
                     if Layout.Kind = Unsigned_Integer then
                        Word := Word + 2 ** (Layout.Valid_Bits - 1);
                     end if;
                     Put_Word (Shift_Left (Word, Layout.Container_Bits - Layout.Valid_Bits));
                  end;
               when IEEE_Float =>
                  if Layout.Container_Bits = 32 then
                     declare
                        Most : constant Long_Float := Long_Float (IEEE_Float_32'Last);
                     begin
                        Put_Word (Unsigned_64 (Bits_Of (IEEE_Float_32
                          (Long_Float'Max (-Most, Long_Float'Min (Most, Input (C).Values (F)))))));
                     end;
                  else
                     Put_Word (Bits_Of (IEEE_Float_64 (Input (C).Values (F))));
                  end if;
               when Companded =>
                  Output.Put (Unsigned_64 (Nearest (Item, Integer (Input (C).Integers (F)))), 8);
            end case;
         end loop;
      end loop;
   end Encode;

   overriding function Setup (Item : PCM_Encoder) return Byte_Array is ([1 .. 0 => 0]);

end Audiolib.Internal.Encoders.PCM;
