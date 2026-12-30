package body Audiolib.Internal.WMA_Codes is

   use Interfaces;

   procedure Read_Large (From : in out MSB_Bits.Reader; Data : Byte_Array; Value : out Unsigned_32) is
      More : Natural;
   begin
      MSB_Bits.Read_Ones (From, Data, 3, More);
      MSB_Bits.Read (From, Data, (case More is when 0 => 8, when 1 => 16, when 2 => 24, when others => 31), Value);
   end Read_Large;

   function Log_2 (Value : Positive) return Natural is
      Left   : Positive := Value;
      Result : Natural := 0;
   begin
      while Left > 1 loop
         Left := Left / 2;
         Result := Result + 1;
      end loop;
      return Result;
   end Log_2;

   function Frame_Bits (Sample_Rate : Positive; Version : Positive; Flags : Unsigned_16 := 0) return Positive is
      Bits : constant Positive :=
        (if Sample_Rate <= 16_000 then 9
         elsif Sample_Rate <= 22_050 or else (Sample_Rate <= 32_000 and then Version = 1) then 10
         elsif Sample_Rate <= 48_000 or else Version < 3 then 11
         elsif Sample_Rate <= 96_000 then 12
         else 13);
   begin
      if Version < 3 then
         return Bits;
      end if;
      return (case Flags and 6 is when 2 => Bits + 1, when 4 => Bits - 1, when 6 => Bits - 2, when others => Bits);
   end Frame_Bits;

end Audiolib.Internal.WMA_Codes;
