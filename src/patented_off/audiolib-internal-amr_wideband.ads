with Audiolib.Internal.Speech_Arithmetic;

--  Wideband AMR where it is left out (MEDIA_PATENTED_FORMATS=disabled): the sizes of its frames, by which its streams
--  are recognised. The decoder gives silence; audiolib refuses the streams before it is asked.
package Audiolib.Internal.AMR_Wideband is

   use Audiolib.Internal.Speech_Arithmetic;

   --  The samples of a frame.
   Frame_Samples : constant := 320;

   subtype Frame_Kind is Natural range 0 .. 15;

   --  The bytes of a frame without the byte before it that states its kind (TS 26.201).
   function Frame_Bytes (Kind : Frame_Kind) return Natural is
     (case Kind is
         when 0      => 17,
         when 1      => 23,
         when 2      => 32,
         when 3      => 36,
         when 4      => 40,
         when 5      => 46,
         when 6      => 50,
         when 7      => 58,
         when 8      => 60,
         when 9      => 5,
         when others => 0);

   type State is private;

   procedure Start (Item : out State; Passed : Natural := 0);
   procedure Decode
     (Item   : in out State;
      Kind   : Frame_Kind;
      Intact : Boolean;
      Data   : Byte_Array;
      Output : out Words);

private

   type State is null record;

end Audiolib.Internal.AMR_Wideband;
