with Ada.Numerics.Long_Elementary_Functions;
with Ada.Unchecked_Deallocation;

package body Audiolib.Testing.Opus_Compare is

   use Ada.Numerics.Long_Elementary_Functions;

   Window_Size : constant := 480;
   Window_Step : constant := 120;
   Band_Count  : constant := 21;
   Freqs       : constant := 240;

   type Band_Edges is array (0 .. Band_Count) of Natural;
   Bands : constant Band_Edges :=
     [0, 2, 4, 6, 8, 10, 12, 14, 16, 20, 24, 28, 32, 40, 48, 56, 68, 80, 96, 120, 156, 200];

   type Float_Access is access Sample_Array;
   procedure Free is new Ada.Unchecked_Deallocation (Sample_Array, Float_Access);

   type Complex is record
      Re, Im : Long_Float := 0.0;
   end record;
   type Complex_Array is array (Natural range <>) of Complex;

   --  e ** (-2 pi i k / 480).
   function Make_Twiddles return Complex_Array is
     ([for K in 0 .. Window_Size - 1 =>
         (Cos (-2.0 * Ada.Numerics.Pi * Long_Float (K) / Long_Float (Window_Size)),
          Sin (-2.0 * Ada.Numerics.Pi * Long_Float (K) / Long_Float (Window_Size)))]);
   Twiddles : constant Complex_Array (0 .. Window_Size - 1) := Make_Twiddles;

   --  The forward DFT, sum of x (n) e ** (-2 pi i k n / N), by mixed-radix decimation in time over the factors
   --  2, 3 and 5 (N divides 480).
   procedure FFT (X : in out Complex_Array)
     with Pre => Window_Size mod X'Length = 0
   is
      N : constant Natural := X'Length;
      P : Positive;
   begin
      if N <= 1 then
         return;
      end if;
      P := (if N mod 2 = 0 then 2 elsif N mod 3 = 0 then 3 elsif N mod 5 = 0 then 5 else N);
      declare
         M    : constant Positive := N / P;
         Subs : array (0 .. P - 1) of Complex_Array (0 .. M - 1);
      begin
         for R in 0 .. P - 1 loop
            for J in 0 .. M - 1 loop
               Subs (R) (J) := X (X'First + P * J + R);
            end loop;
            FFT (Subs (R));
         end loop;
         for K in 0 .. N - 1 loop
            declare
               Sum : Complex;
            begin
               for R in 0 .. P - 1 loop
                  declare
                     W : constant Complex := Twiddles (((R * K) mod N) * (Window_Size / N));
                     Y : constant Complex := Subs (R) (K mod M);
                  begin
                     Sum.Re := Sum.Re + W.Re * Y.Re - W.Im * Y.Im;
                     Sum.Im := Sum.Im + W.Re * Y.Im + W.Im * Y.Re;
                  end;
               end loop;
               X (X'First + K) := Sum;
            end;
         end loop;
      end;
   end FFT;

   --  band_energy: the power spectrum of each window (Ps, Freqs bins) and, when Out is not null, the mean power
   --  of each band.
   procedure Band_Energy
     (Output   : Float_Access;
      Ps       : Float_Access;
      Input    : Sample_Array;
      Channels : Positive;
      Frames   : Natural)
   is
      Window : array (0 .. Window_Size - 1) of Long_Float;
      Buffer : Complex_Array (0 .. Window_Size - 1);
   begin
      for J in Window'Range loop
         Window (J) := 0.5 - 0.5 * Cos ((2.0 * Ada.Numerics.Pi / Long_Float (Window_Size - 1)) * Long_Float (J));
      end loop;
      for Xi in 0 .. Frames - 1 loop
         for Ci in 0 .. Channels - 1 loop
            for K in 0 .. Window_Size - 1 loop
               Buffer (K) :=
                 (Window (K) * Long_Float (Input (Input'First + (Xi * Window_Step + K) * Channels + Ci)), 0.0);
            end loop;
            FFT (Buffer);
            for J in 0 .. Freqs - 1 loop
               Ps ((Xi * Freqs + J) * Channels + Ci) :=
                 Float (Buffer (J).Re * Buffer (J).Re + Buffer (J).Im * Buffer (J).Im + 100_000.0);
            end loop;
         end loop;
         if Output /= null then
            for Bi in 0 .. Band_Count - 1 loop
               for Ci in 0 .. Channels - 1 loop
                  declare
                     P : Float := 0.0;
                  begin
                     for J in Bands (Bi) .. Bands (Bi + 1) - 1 loop
                        P := P + Ps ((Xi * Freqs + J) * Channels + Ci);
                     end loop;
                     Output ((Xi * Band_Count + Bi) * Channels + Ci) := P / Float (Bands (Bi + 1) - Bands (Bi));
                  end;
               end loop;
            end loop;
         end if;
      end loop;
   end Band_Energy;

   function Quality (Reference, Test : Sample_Array; Channels : Positive) return Long_Float is
      Length : constant Natural := Reference'Length / Channels;
      Frames : constant Natural := (Length - Window_Size + Window_Step) / Window_Step;
      Xb     : Float_Access := new Sample_Array (0 .. Frames * Band_Count * Channels - 1);
      X      : Float_Access := new Sample_Array (0 .. Frames * Freqs * Channels - 1);
      Y      : Float_Access := new Sample_Array (0 .. Frames * Freqs * Channels - 1);
      Err    : Long_Float := 0.0;
      function XB_At (Xi, Bi, Ci : Natural) return Natural is ((Xi * Band_Count + Bi) * Channels + Ci);
      function F_At (Xi, J, Ci : Natural) return Natural is ((Xi * Freqs + J) * Channels + Ci);
   begin
      Band_Energy (Xb, X, Reference, Channels, Frames);
      Band_Energy (null, Y, Test, Channels, Frames);
      for Xi in 0 .. Frames - 1 loop
         --  Frequency masking, low to high (10 dB/Bark) and high to low (15 dB/Bark).
         for Bi in 1 .. Band_Count - 1 loop
            for Ci in 0 .. Channels - 1 loop
               Xb (XB_At (Xi, Bi, Ci)) := Xb (XB_At (Xi, Bi, Ci)) + 0.1 * Xb (XB_At (Xi, Bi - 1, Ci));
            end loop;
         end loop;
         for Bi in reverse 0 .. Band_Count - 2 loop
            for Ci in 0 .. Channels - 1 loop
               Xb (XB_At (Xi, Bi, Ci)) := Xb (XB_At (Xi, Bi, Ci)) + 0.03 * Xb (XB_At (Xi, Bi + 1, Ci));
            end loop;
         end loop;
         --  Temporal masking, -3 dB per 2.5 ms.
         if Xi > 0 then
            for Bi in 0 .. Band_Count - 1 loop
               for Ci in 0 .. Channels - 1 loop
                  Xb (XB_At (Xi, Bi, Ci)) := Xb (XB_At (Xi, Bi, Ci)) + 0.5 * Xb (XB_At (Xi - 1, Bi, Ci));
               end loop;
            end loop;
         end if;
         --  Some cross-talk.
         if Channels = 2 then
            for Bi in 0 .. Band_Count - 1 loop
               declare
                  L : constant Float := Xb (XB_At (Xi, Bi, 0));
                  R : constant Float := Xb (XB_At (Xi, Bi, 1));
               begin
                  Xb (XB_At (Xi, Bi, 0)) := L + 0.01 * R;
                  Xb (XB_At (Xi, Bi, 1)) := R + 0.01 * L;
               end;
            end loop;
         end if;
         --  The masking applied to both spectra.
         for Bi in 0 .. Band_Count - 1 loop
            for J in Bands (Bi) .. Bands (Bi + 1) - 1 loop
               for Ci in 0 .. Channels - 1 loop
                  X (F_At (Xi, J, Ci)) := X (F_At (Xi, J, Ci)) + 0.1 * Xb (XB_At (Xi, Bi, Ci));
                  Y (F_At (Xi, J, Ci)) := Y (F_At (Xi, J, Ci)) + 0.1 * Xb (XB_At (Xi, Bi, Ci));
               end loop;
            end loop;
         end loop;
      end loop;
      --  Each frame plus the one before it.
      for J in 0 .. Bands (Band_Count) - 1 loop
         for Ci in 0 .. Channels - 1 loop
            declare
               X_Previous : Float := X (F_At (0, J, Ci));
               Y_Previous : Float := Y (F_At (0, J, Ci));
            begin
               for Xi in 1 .. Frames - 1 loop
                  declare
                     X_Now : constant Float := X (F_At (Xi, J, Ci));
                     Y_Now : constant Float := Y (F_At (Xi, J, Ci));
                  begin
                     X (F_At (Xi, J, Ci)) := X_Now + X_Previous;
                     Y (F_At (Xi, J, Ci)) := Y_Now + Y_Previous;
                     X_Previous := X_Now;
                     Y_Previous := Y_Now;
                  end;
               end loop;
            end;
         end loop;
      end loop;
      for Xi in 0 .. Frames - 1 loop
         declare
            Ef : Long_Float := 0.0;
         begin
            for Bi in 0 .. Band_Count - 1 loop
               declare
                  Eb : Long_Float := 0.0;
               begin
                  for J in Bands (Bi) .. Bands (Bi + 1) - 1 loop
                     for Ci in 0 .. Channels - 1 loop
                        declare
                           Ratio : constant Float := Y (F_At (Xi, J, Ci)) / X (F_At (Xi, J, Ci));
                           Im    : Float := Float (Long_Float (Ratio) - Log (Long_Float (Ratio)) - 1.0);
                        begin
                           --  Less weight around the SILK/CELT cross-over.
                           if J in 79 .. 81 then
                              Im := Im * 0.1;
                           end if;
                           if J = 80 then
                              Im := Im * 0.1;
                           end if;
                           Eb := Eb + Long_Float (Im);
                        end;
                     end loop;
                  end loop;
                  Eb := Eb / Long_Float ((Bands (Bi + 1) - Bands (Bi)) * Channels);
                  Ef := Ef + Eb * Eb;
               end;
            end loop;
            Ef := Ef / Long_Float (Band_Count);
            Ef := Ef * Ef;
            Err := Err + Ef * Ef;
         end;
      end loop;
      Free (Xb);
      Free (X);
      Free (Y);
      Err := (Err / Long_Float (Frames)) ** (1.0 / 16.0);
      return 100.0 * (1.0 - 0.5 * Log (1.0 + Err) / Log (1.13));
   end Quality;

   function Downmix (Stereo : Sample_Array) return Sample_Array is
      Result : Sample_Array (0 .. Stereo'Length / 2 - 1);
   begin
      for I in Result'Range loop
         Result (I) := 0.5 * (Stereo (Stereo'First + 2 * I) + Stereo (Stereo'First + 2 * I + 1));
      end loop;
      return Result;
   end Downmix;

end Audiolib.Testing.Opus_Compare;
