function Audiolib.Internal.Front_Picture (PNG : String) return String is
   V : String (1 .. PNG'Length) with Import, Address => PNG'Address;
   function Word (N : Natural) return String is
      R : String (1 .. 4);
      X : Natural := N;
   begin
      for I in reverse R'Range loop
         R (I) := Character'Val (X mod 256);
         X := X / 256;
      end loop;
      return R;
   end Word;
   function Dimension (At_Byte : Positive) return Boolean is
     (V (At_Byte .. At_Byte + 1) = ASCII.NUL & ASCII.NUL
      and then Character'Pos (V (At_Byte + 2)) * 256 + Character'Pos (V (At_Byte + 3)) in 1 .. 8_192);
begin
   if V'Length < 33 or else V (1 .. 8) /= Character'Val (137) & "PNG" & ASCII.CR & ASCII.LF & ASCII.SUB & ASCII.LF
     or else V (13 .. 16) /= "IHDR" or else V (26) not in ASCII.STX | ASCII.ACK or else V (25) /= ASCII.BS
     or else not Dimension (17) or else not Dimension (21)
   then
      return "";
   end if;
   return Word (3) & Word (9) & "image/png" & Word (0) & V (17 .. 24) &
     Word (if V (26) = ASCII.STX then 24 else 32) & Word (0) & Word (V'Length);
end Audiolib.Internal.Front_Picture;
