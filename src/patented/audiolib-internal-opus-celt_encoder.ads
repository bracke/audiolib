with Audiolib.Internal.Opus.CELT_Bands;
with Audiolib.Internal.Opus.CELT_Mode;

--  The CELT encoder of Opus (RFC 6716 §5.3): frames of 20 ms at 48 kHz, of one or two channels.
--
--  How the bits go to the bands is fixed by the format, but for a slope and for boosts of single bands. Both are chosen
--  here so that the noise stays as far as possible below what a model of hearing finds hidden.
package Audiolib.Internal.Opus.CELT_Encoder is

   use CELT_Mode;

   Frame_Size : constant := 960;

   subtype Channel_Total is Positive range 1 .. 2;

   --  What an encoder keeps from frame to frame.
   type State is private;

   --  Bands 0 .. Stop - 1 are coded: 13, 17, 19 or 21, for sound up to 4, 8, 12 or 20 kHz.
   procedure Start (S : out State; Channels : Channel_Total; Stop : Positive; Thorough : Boolean);

   --  What was found out about a frame.
   type Analysis is private;

   --  Look at the next frame. PCM holds the samples of the first channel, then those of the second, full scale being 1.
   --  Sudden tells that there is a sudden rise in it.
   procedure Analyse (S : in out State; PCM : Float_Array; Sudden : Boolean; Item : out Analysis)
     with Pre => PCM'First = 0 and then PCM'Length = Frame_Size * Channels (S);

   function Channels (S : State) return Channel_Total;

   function Is_Silent (Item : Analysis) return Boolean;

   --  About how many bits keep the noise at 4 ** Factor times what is hidden.
   function Need (Item : Analysis; Factor : Long_Float) return Long_Float;

   --  Write the frame into all of Data.
   procedure Encode (S : in out State; Item : Analysis; Factor : Long_Float; Data : out Byte_Array)
     with Pre => Data'Length in 2 .. Max_Frame_Bytes;

private

   type State is record
      Channels    : Channel_Total := 1;
      Stop        : Positive := Bands;
      Thorough    : Boolean := True;
      Last_Sample : Float_Array (0 .. 1) := [others => 0.0];
      Before      : Float_Array (0 .. 2 * Overlap - 1) := [others => 0.0];   --  the end of the last frame
      Old_Band_E  : CELT_Bands.Energies := [others => 0.0];
      Last_Coded  : Natural := 0;
      Fresh       : Boolean := True;                                         --  no frame has been written
   end record;

   type Analysis is record
      Channels   : Channel_Total := 1;
      Stop       : Positive := Bands;
      Silent     : Boolean := True;
      Short      : Boolean := False;
      X          : CELT_Bands.Spectrum := [others => 0.0];      --  the shapes, of length 1
      Amplitudes : CELT_Bands.Energies := [others => 0.0];
      Log_E      : CELT_Bands.Energies := [others => 0.0];
      Wanted     : CELT_Bands.Energies := [others => 0.0];      --  bits for each coefficient, below 0 for none
   end record;

   function Channels (S : State) return Channel_Total is (S.Channels);
   function Is_Silent (Item : Analysis) return Boolean is (Item.Silent);

end Audiolib.Internal.Opus.CELT_Encoder;
