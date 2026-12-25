with Ada.Strings.Unbounded;

package body Audiolib.Internal.Text is

   use type Byte;
   use type Byte_Offset;

   use Ada.Strings.Unbounded;

   Replacement : constant String :=
     Character'Val (16#EF#) & Character'Val (16#BF#) & Character'Val (16#BD#);

   --  The length of the well-formed sequence starting at Data (At), or 0 when it is malformed.
   function Sequence_Length (Data : Byte_Array; At_Byte : Byte_Offset) return Natural is
      B0 : constant Byte := Data (At_Byte);

      function Continuation (K : Byte_Offset; Low, High : Byte := 16#80#) return Boolean;

      function Continuation (K : Byte_Offset; Low, High : Byte := 16#80#) return Boolean is
         Last : constant Byte := (if High = 16#80# then 16#BF# else High);
      begin
         return At_Byte + K <= Data'Last and then Data (At_Byte + K) in Low .. Last;
      end Continuation;
   begin
      case B0 is
         when 16#00# .. 16#7F# =>
            return 1;
         when 16#C2# .. 16#DF# =>
            return (if Continuation (1) then 2 else 0);
         when 16#E0# =>
            return (if Continuation (1, 16#A0#, 16#BF#) and then Continuation (2) then 3 else 0);
         when 16#E1# .. 16#EC# | 16#EE# .. 16#EF# =>
            return (if Continuation (1) and then Continuation (2) then 3 else 0);
         when 16#ED# =>
            return (if Continuation (1, 16#80#, 16#9F#) and then Continuation (2) then 3 else 0);
         when 16#F0# =>
            return (if Continuation (1, 16#90#, 16#BF#) and then Continuation (2) and then Continuation (3)
                    then 4 else 0);
         when 16#F1# .. 16#F3# =>
            return (if Continuation (1) and then Continuation (2) and then Continuation (3) then 4 else 0);
         when 16#F4# =>
            return (if Continuation (1, 16#80#, 16#8F#) and then Continuation (2) and then Continuation (3)
                    then 4 else 0);
         when others =>
            return 0;
      end case;
   end Sequence_Length;

   function Sanitise
     (Data      : Byte_Array;
      Max_Bytes : Natural;
      Changed   : out Boolean;
      Cut       : out Boolean) return String
   is
      Result : Unbounded_String;
      Size   : Natural := 0;
      At_Byte : Byte_Offset := Data'First;
   begin
      Changed := False;
      Cut := False;
      while At_Byte <= Data'Last loop
         exit when Data (At_Byte) = 0;
         declare
            Length : constant Natural := Sequence_Length (Data, At_Byte);
            Piece  : String (1 .. (if Length = 0 then 3 else Length));
         begin
            if Length = 0 then
               Piece := Replacement;
               Changed := True;
            else
               for K in 1 .. Length loop
                  Piece (K) := Character'Val (Data (At_Byte + Byte_Offset (K - 1)));
               end loop;
            end if;
            if Size + Piece'Length > Max_Bytes then
               Cut := True;
               exit;
            end if;
            Append (Result, Piece);
            Size := Size + Piece'Length;
            At_Byte := At_Byte + Byte_Offset (Natural'Max (Length, 1));
         end;
      end loop;
      return To_String (Result);
   end Sanitise;

   function Is_UTF8 (Data : Byte_Array) return Boolean is
      At_Byte : Byte_Offset := Data'First;
   begin
      while At_Byte <= Data'Last loop
         declare
            Length : constant Natural := Sequence_Length (Data, At_Byte);
         begin
            if Length = 0 then
               return False;
            end if;
            At_Byte := At_Byte + Byte_Offset (Length);
         end;
      end loop;
      return True;
   end Is_UTF8;

end Audiolib.Internal.Text;
