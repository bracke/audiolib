with Ada.Numerics.Long_Elementary_Functions;
with Ada.Unchecked_Deallocation;
with Audiolib.Internal.LSB_Bits;

package body Audiolib.Internal.Vorbis is

   use Interfaces;
   use type Byte;
   use type Byte_Array;
   use Ada.Numerics.Long_Elementary_Functions;

   package D renames Audiolib.Diagnostics;
   package Bits renames Audiolib.Internal.LSB_Bits;

   Pi : constant := Ada.Numerics.Pi;

   --  §10.1.
   Inverse_dB_Table : constant array (0 .. 255) of Long_Float :=
     [
      1.0649863e-07, 1.1341951e-07, 1.2079015e-07, 1.2863978e-07,
      1.3699951e-07, 1.4590251e-07, 1.5538408e-07, 1.6548181e-07,
      1.7623575e-07, 1.8768855e-07, 1.9988561e-07, 2.1287530e-07,
      2.2670913e-07, 2.4144197e-07, 2.5713223e-07, 2.7384213e-07,
      2.9163793e-07, 3.1059021e-07, 3.3077411e-07, 3.5226968e-07,
      3.7516214e-07, 3.9954229e-07, 4.2550680e-07, 4.5315863e-07,
      4.8260743e-07, 5.1396998e-07, 5.4737065e-07, 5.8294187e-07,
      6.2082472e-07, 6.6116941e-07, 7.0413592e-07, 7.4989464e-07,
      7.9862701e-07, 8.5052630e-07, 9.0579828e-07, 9.6466216e-07,
      1.0273513e-06, 1.0941144e-06, 1.1652161e-06, 1.2409384e-06,
      1.3215816e-06, 1.4074654e-06, 1.4989305e-06, 1.5963394e-06,
      1.7000785e-06, 1.8105592e-06, 1.9282195e-06, 2.0535261e-06,
      2.1869758e-06, 2.3290978e-06, 2.4804557e-06, 2.6416497e-06,
      2.8133190e-06, 2.9961443e-06, 3.1908506e-06, 3.3982101e-06,
      3.6190449e-06, 3.8542308e-06, 4.1047004e-06, 4.3714470e-06,
      4.6555282e-06, 4.9580707e-06, 5.2802740e-06, 5.6234160e-06,
      5.9888572e-06, 6.3780469e-06, 6.7925283e-06, 7.2339451e-06,
      7.7040476e-06, 8.2047000e-06, 8.7378876e-06, 9.3057248e-06,
      9.9104632e-06, 1.0554501e-05, 1.1240392e-05, 1.1970856e-05,
      1.2748789e-05, 1.3577278e-05, 1.4459606e-05, 1.5399272e-05,
      1.6400004e-05, 1.7465768e-05, 1.8600792e-05, 1.9809576e-05,
      2.1096914e-05, 2.2467911e-05, 2.3928002e-05, 2.5482978e-05,
      2.7139006e-05, 2.8902651e-05, 3.0780908e-05, 3.2781225e-05,
      3.4911534e-05, 3.7180282e-05, 3.9596466e-05, 4.2169667e-05,
      4.4910090e-05, 4.7828601e-05, 5.0936773e-05, 5.4246931e-05,
      5.7772202e-05, 6.1526565e-05, 6.5524908e-05, 6.9783085e-05,
      7.4317983e-05, 7.9147585e-05, 8.4291040e-05, 8.9768747e-05,
      9.5602426e-05, 0.00010181521, 0.00010843174, 0.00011547824,
      0.00012298267, 0.00013097477, 0.00013948625, 0.00014855085,
      0.00015820453, 0.00016848555, 0.00017943469, 0.00019109536,
      0.00020351382, 0.00021673929, 0.00023082423, 0.00024582449,
      0.00026179955, 0.00027881276, 0.00029693158, 0.00031622787,
      0.00033677814, 0.00035866388, 0.00038197188, 0.00040679456,
      0.00043323036, 0.00046138411, 0.00049136745, 0.00052329927,
      0.00055730621, 0.00059352311, 0.00063209358, 0.00067317058,
      0.00071691700, 0.00076350630, 0.00081312324, 0.00086596457,
      0.00092223983, 0.00098217216, 0.0010459992, 0.0011139742,
      0.0011863665, 0.0012634633, 0.0013455702, 0.0014330129,
      0.0015261382, 0.0016253153, 0.0017309374, 0.0018434235,
      0.0019632195, 0.0020908006, 0.0022266726, 0.0023713743,
      0.0025254795, 0.0026895994, 0.0028643847, 0.0030505286,
      0.0032487691, 0.0034598925, 0.0036847358, 0.0039241906,
      0.0041792066, 0.0044507950, 0.0047400328, 0.0050480668,
      0.0053761186, 0.0057254891, 0.0060975636, 0.0064938176,
      0.0069158225, 0.0073652516, 0.0078438871, 0.0083536271,
      0.0088964928, 0.009474637, 0.010090352, 0.010746080,
      0.011444421, 0.012188144, 0.012980198, 0.013823725,
      0.014722068, 0.015678791, 0.016697687, 0.017782797,
      0.018938423, 0.020169149, 0.021479854, 0.022875735,
      0.024362330, 0.025945531, 0.027631618, 0.029427276,
      0.031339626, 0.033376252, 0.035545228, 0.037855157,
      0.040315199, 0.042935108, 0.045725273, 0.048696758,
      0.051861348, 0.055231591, 0.058820850, 0.062643361,
      0.066714279, 0.071049749, 0.075666962, 0.080584227,
      0.085821044, 0.091398179, 0.097337747, 0.10366330,
      0.11039993, 0.11757434, 0.12521498, 0.13335215,
      0.14201813, 0.15124727, 0.16107617, 0.17154380,
      0.18269168, 0.19456402, 0.20720788, 0.22067342,
      0.23501402, 0.25028656, 0.26655159, 0.28387361,
      0.30232132, 0.32196786, 0.34289114, 0.36517414,
      0.38890521, 0.41417847, 0.44109412, 0.46975890,
      0.50028648, 0.53279791, 0.56742212, 0.60429640,
      0.64356699, 0.68538959, 0.72993007, 0.77736504,
      0.82788260, 0.88168307, 0.9389798, 1.0
];

   function Inverse_dB (Index : Natural) return Long_Float is (Inverse_dB_Table (Index));

   --  Codebook values, floor 0 coefficients and curves and spectral values are kept within this bound, so
   --  that a hostile stream cannot overflow the arithmetic; conforming streams stay far below it.
   Value_Bound : constant := 1.0E30;

   function Bounded (X : Long_Float) return Long_Float is
     (Long_Float'Max (-Value_Bound, Long_Float'Min (Value_Bound, X)));

   procedure Free is new Ada.Unchecked_Deallocation (Int_Array, Int_Access);
   procedure Free is new Ada.Unchecked_Deallocation (MDCT.Real_Array, Real_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Codebook_Array, Codebook_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Floor_Array, Floor_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Residue_Array, Residue_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Mapping_Array, Mapping_Access);

   function Ilog (Value : Unsigned_32) return Natural is
      V      : Unsigned_32 := Value;
      Result : Natural := 0;
   begin
      while V > 0 loop
         Result := Result + 1;
         V := Shift_Right (V, 1);
      end loop;
      return Result;
   end Ilog;

   function Float32_Unpack (Value : Unsigned_32) return Long_Float is
      Mantissa : constant Long_Float := Long_Float (Value and 16#1F_FFFF#);
      Exponent : constant Integer := Integer (Shift_Right (Value and 16#7FE0_0000#, 21));
      Signed   : constant Long_Float := (if (Value and 16#8000_0000#) /= 0 then -Mantissa else Mantissa);
   begin
      return Signed * 2.0 ** (Exponent - 788);
   end Float32_Unpack;

   --  Base ** Exponent, saturated at Limit + 1.
   function Power (Base : Natural; Exponent : Positive; Limit : Natural) return Long_Long_Integer is
      Result : Long_Long_Integer := 1;
   begin
      for K in 1 .. Exponent loop
         Result := Result * Long_Long_Integer (Base);
         if Result > Long_Long_Integer (Limit) then
            return Long_Long_Integer (Limit) + 1;
         end if;
      end loop;
      return Result;
   end Power;

   function Lookup1_Values (Entries : Natural; Dimensions : Positive) return Natural is
      R : Natural := Natural (Long_Float'Floor (Long_Float (Entries) ** (1.0 / Long_Float (Dimensions))));
   begin
      --  The floating point root is only an estimate; settle it with exact integer powers.
      while R > 0 and then Power (R, Dimensions, Entries) > Long_Long_Integer (Entries) loop
         R := R - 1;
      end loop;
      while Power (R + 1, Dimensions, Entries) <= Long_Long_Integer (Entries) loop
         R := R + 1;
      end loop;
      return R;
   end Lookup1_Values;

   function Is_Header (Packet : Byte_Array; Kind : Byte) return Boolean is
     (Packet'Length >= 7 and then Packet (Packet'First) = Kind
      and then Packet (Packet'First + 1 .. Packet'First + 6) = [16#76#, 16#6F#, 16#72#, 16#62#, 16#69#, 16#73#]);

   procedure Parse_Identification
     (Packet : Byte_Array;
      Bounds : Limits.Limits;
      Ident  : out Identification;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      R        : Bits.Reader;
      V        : Unsigned_32;
      Version  : Unsigned_32;
      B0, B1   : Unsigned_32;
      Framing  : Unsigned_32;

      function Hint (Raw : Unsigned_32) return Natural is
        (if Raw = 0 or else Raw >= 16#8000_0000# then 0 else Natural (Raw));
   begin
      Ident := (others => <>);
      if not Is_Header (Packet, 1) then
         D.Add (Diags, D.Vorbis_Bad_Header, D.Error, "the first packet is not a Vorbis identification header");
         Status := Malformed;
         return;
      end if;
      Bits.Start (R, Packet, Packet'First + 7);
      Bits.Read (R, Packet, 32, Version);
      Bits.Read (R, Packet, 8, V);
      Ident.Channels := Natural (V);
      Bits.Read (R, Packet, 32, V);
      Ident.Sample_Rate := (if V > Unsigned_32 (Natural'Last) then Natural'Last else Natural (V));
      Bits.Read (R, Packet, 32, V);
      Ident.Bitrate_Maximum := Hint (V);
      Bits.Read (R, Packet, 32, V);
      Ident.Bitrate_Nominal := Hint (V);
      Bits.Read (R, Packet, 32, V);
      Ident.Bitrate_Minimum := Hint (V);
      Bits.Read (R, Packet, 4, B0);
      Bits.Read (R, Packet, 4, B1);
      Bits.Read (R, Packet, 1, Framing);
      if Bits.Overrun (R) then
         D.Add (Diags, D.Vorbis_Bad_Header, D.Error, "the identification header is cut short");
         Status := Malformed;
         return;
      elsif Version /= 0 then
         D.Add (Diags, D.Vorbis_Bad_Identification, D.Error, "a Vorbis version other than 0");
         Status := Unsupported_Feature;
         return;
      elsif Ident.Channels = 0 or else Ident.Sample_Rate = 0 or else B0 not in 6 .. 13 or else B1 not in 6 .. 13
        or else B0 > B1 or else Framing /= 1
      then
         D.Add (Diags, D.Vorbis_Bad_Identification, D.Error,
                "zero channels or rate, a block size outside 64 to 8192, blocksize_0 above blocksize_1 or no framing");
         Status := Malformed;
         return;
      end if;
      Ident.Blocksize_0 := 2 ** Natural (B0);
      Ident.Blocksize_1 := 2 ** Natural (B1);
      if Ident.Channels > Bounds.Max_Channels or else Ident.Sample_Rate > Bounds.Max_Sample_Rate
        or else Ident.Blocksize_1 > Bounds.Max_Block_Frames
      then
         D.Add (Diags, D.Generic_Limit, D.Error, "the channels, sample rate or block size exceed the limits");
         Status := Over_Limit;
         return;
      end if;
      Status := Ok;
   end Parse_Identification;

   overriding procedure Finalize (Item : in out Decoder) is
   begin
      if Item.Books /= null then
         for B of Item.Books.all loop
            Free (B.Zero_Child);
            Free (B.One_Child);
            Free (B.Values);
         end loop;
         Free (Item.Books);
      end if;
      if Item.Floors /= null then
         for F of Item.Floors.all loop
            Free (F.Map_Short);
            Free (F.Map_Long);
         end loop;
         Free (Item.Floors);
      end if;
      Free (Item.Residues);
      Free (Item.Mappings);
      Free (Item.Spectrum);
      Free (Item.Time);
      Free (Item.Previous);
      Free (Item.Finished);
      Free (Item.Curve);
      Free (Item.Classes);
      Free (Item.Coefs);
      Free (Item.Unused);
      Free (Item.Amplitude);
      Free (Item.Final_Y);
      Free (Item.Step2);
      Item.Ready := False;
      Item.Primed := False;
      Item.Mode_Count := 0;
   end Finalize;

   ---------------------------------------------------------------------------------------------------------------
   --  Setup.

   --  Read the setup header. A failed step gives its status, a diagnostic code and a detail.
   procedure Parse_Setup
     (Item   : in out Decoder;
      Packet : Byte_Array;
      Ident  : Identification;
      Bounds : Limits.Limits;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      R         : Bits.Reader;
      Failed    : Boolean := False;
      --  Of the codebook being read; on the heap, because a header can ask for millions of entries.
      Lengths   : Int_Access;   --  the codeword lengths
      Scratch   : Int_Access;   --  the free depths, then the multiplicands
      Memory    : Long_Long_Integer := 0;
      Fail_Code : D.Diagnostic_Code := D.No_Diagnostic;
      Fail_Text : String (1 .. 120);
      Fail_Len  : Natural := 0;
      Fail_Kind : Status_Code := Malformed;

      --  Record the first failure. Nothing is raised: from here on Get gives 0, and the readers return.
      procedure Fail (Code : D.Diagnostic_Code; Text : String; Kind : Status_Code := Malformed) is
      begin
         if Failed then
            return;
         end if;
         Failed := True;
         Fail_Code := Code;
         Fail_Len := Natural'Min (Text'Length, Fail_Text'Length);
         Fail_Text (1 .. Fail_Len) := Text (Text'First .. Text'First + Fail_Len - 1);
         Fail_Kind := Kind;
      end Fail;

      function Get (Count : Natural) return Natural is
         V : Unsigned_32;
      begin
         if Failed then
            return 0;
         end if;
         Bits.Read (R, Packet, Count, V);
         if Bits.Overrun (R) then
            Fail (D.Vorbis_Bad_Header, "the setup header is cut short");
            return 0;
         end if;
         return Natural (V and 16#7FFF_FFFF#);
      end Get;

      function Get_32 return Unsigned_32 is
         V : Unsigned_32;
      begin
         if Failed then
            return 0;
         end if;
         Bits.Read (R, Packet, 32, V);
         if Bits.Overrun (R) then
            Fail (D.Vorbis_Bad_Header, "the setup header is cut short");
            return 0;
         end if;
         return V;
      end Get_32;

      --  Account Bytes of decoder memory before allocating them.
      procedure Charge (Bytes : Long_Long_Integer) is
      begin
         Memory := Memory + Bytes;
         if Memory > Long_Long_Integer (Bounds.Max_Decoder_Memory) then
            Fail (D.Generic_Limit, "the setup needs more than Max_Decoder_Memory", Over_Limit);
         end if;
      end Charge;

      Book_Count : Natural;

      procedure Read_Codebook (Book : out Codebook) is
         Used    : Natural := 0;
      begin
         Book := (others => <>);
         if Get (24) /= 16#56_4342# then
            Fail (D.Vorbis_Bad_Codebook, "a codebook without its sync pattern");
            return;
         end if;
         declare
            Dimensions : constant Natural := Get (16);
            Entries    : constant Natural := Get (24);
            Ordered    : constant Boolean := Get (1) = 1;
         begin
            if Dimensions = 0 or else Entries = 0 then
               Fail (D.Vorbis_Bad_Codebook, "a codebook with no dimensions or no entries");
               return;
            end if;
            Book.Dimensions := Dimensions;
            Book.Entries := Entries;
            Charge (4 * Long_Long_Integer (Entries));
            if Failed then
               return;
            end if;
            Lengths := new Int_Array'(0 .. Entries - 1 => 0);
            if not Ordered then
               declare
                  Sparse : constant Boolean := Get (1) = 1;
               begin
                  for E in 0 .. Entries - 1 loop
                     if not Sparse or else Get (1) = 1 then
                        Lengths (E) := Get (5) + 1;
                     end if;
                     exit when Failed;
                  end loop;
               end;
            else
               declare
                  Current : Natural := 0;
                  Length  : Natural := Get (5) + 1;
               begin
                  while Current < Entries loop
                     if Length > 32 then
                        Fail (D.Vorbis_Bad_Codebook, "an ordered codebook with codewords over 32 bits");
                        return;
                     end if;
                     declare
                        Number : constant Natural := Get (Ilog (Unsigned_32 (Entries - Current)));
                     begin
                        if Number > Entries - Current then
                           Fail (D.Vorbis_Bad_Codebook, "an ordered codebook with more lengths than entries");
                           return;
                        end if;
                        Lengths (Current .. Current + Number - 1) := [others => Length];
                        Current := Current + Number;
                        Length := Length + 1;
                     end;
                     exit when Failed;
                  end loop;
               end;
            end if;
            if Failed then
               return;
            end if;
            for L of Lengths.all loop
               if L > 0 then
                  Used := Used + 1;
               end if;
            end loop;
            --  The decision tree (§3.2.1): every used entry, in order, takes the lowest unused codeword of its
            --  length. A node records the shallowest relative depth at which its subtree has a free position
            --  (kept in Scratch), so the leftmost position of a given depth is found by one walk from the root.
            if Used = 0 then
               Book.Empty := True;
            elsif Used = 1 then
               for E in Lengths'Range loop
                  if Lengths (E) > 0 then
                     if Lengths (E) /= 1 then
                        Fail (D.Vorbis_Bad_Codebook, "a single-entry codebook whose codeword is not 1 bit");
                        return;
                     end if;
                     Book.Single := E;
                  end if;
               end loop;
            else
               Charge (12 * 2 * Long_Long_Integer (Used));
               if Failed then
                  return;
               end if;
               declare
                  Infinite   : constant := 64;
                  Nodes      : constant Positive := 2 * Used;
                  Zero_Child : constant Int_Access := new Int_Array'(0 .. Nodes => 0);
                  One_Child  : constant Int_Access := new Int_Array'(0 .. Nodes => 0);
                  Last_Node  : Positive := 1;
                  Path       : Int_Array (0 .. 32);

                  function Depth_Of (Child : Integer) return Natural is
                    (if Child = 0 then 0 elsif Child < 0 then Infinite else Scratch (Child));
               begin
                  Scratch := new Int_Array'(0 .. Nodes => 1);
                  Book.Zero_Child := Zero_Child;
                  Book.One_Child := One_Child;
                  for E in Lengths'Range loop
                     if Lengths (E) > 0 then
                        declare
                           Length : constant Positive := Lengths (E);
                           Node   : Positive := 1;
                        begin
                           Path (0) := 1;
                           for Level in 1 .. Length loop
                              declare
                                 Room  : constant Natural := Length - Level;   --  depth left below the child
                                 Left  : constant Integer := Zero_Child (Node);
                                 Right : constant Integer := One_Child (Node);
                                 Go_Zero : constant Boolean := Left >= 0 and then Depth_Of (Left) <= Room;
                                 Child : Integer;
                              begin
                                 if not Go_Zero and then not (Right >= 0 and then Depth_Of (Right) <= Room) then
                                    Fail (D.Vorbis_Bad_Codebook, "an overspecified codebook");
                                    return;
                                 end if;
                                 Child := (if Go_Zero then Left else Right);
                                 if Level = Length then
                                    Child := -(E + 1);
                                 elsif Child = 0 then
                                    Last_Node := Last_Node + 1;
                                    if Last_Node > Nodes then
                                       Fail (D.Vorbis_Bad_Codebook, "an overspecified codebook");
                                       return;
                                    end if;
                                    Child := Last_Node;
                                    Scratch (Child) := 1;
                                 end if;
                                 if Go_Zero then
                                    Zero_Child (Node) := Child;
                                 else
                                    One_Child (Node) := Child;
                                 end if;
                                 exit when Level = Length;
                                 Node := Child;
                                 Path (Level) := Node;
                              end;
                           end loop;
                           for Level in reverse 0 .. Length - 1 loop
                              declare
                                 N : constant Positive := Path (Level);
                              begin
                                 Scratch (N) :=
                                   Natural'Min (Infinite, 1 + Natural'Min (Depth_Of (Zero_Child (N)),
                                                                          Depth_Of (One_Child (N))));
                              end;
                           end loop;
                        end;
                     end if;
                  end loop;
                  if Scratch (1) < Infinite then
                     Fail (D.Vorbis_Bad_Codebook, "an underspecified codebook");
                     return;
                  end if;
               end;
            end if;
            Free (Lengths);
            Free (Scratch);
            Book.Lookup_Type := Get (4);
            if Failed then
               return;
            end if;
            if Book.Lookup_Type > 2 then
               Fail (D.Vorbis_Bad_Codebook, "a reserved codebook lookup type");
               return;
            elsif Book.Lookup_Type in 1 .. 2 then
               declare
                  Minimum    : constant Long_Float := Float32_Unpack (Get_32);
                  Delta_V    : constant Long_Float := Float32_Unpack (Get_32);
                  Value_Bits : constant Positive := Get (4) + 1;
                  Sequence   : constant Boolean := Get (1) = 1;
                  Count      : constant Long_Long_Integer :=
                    (if Book.Lookup_Type = 1 then Long_Long_Integer (Lookup1_Values (Entries, Dimensions))
                     else Long_Long_Integer (Entries) * Long_Long_Integer (Dimensions));
               begin
                  if Count * Long_Long_Integer (Value_Bits) > Bits.Bits_Left (R, Packet) then
                     Fail (D.Vorbis_Bad_Header, "the setup header is cut short");
                     return;
                  end if;
                  if Failed then
                     return;
                  end if;
                  Charge (4 * Count + 8 * Long_Long_Integer (Entries) * Long_Long_Integer (Dimensions));
                  if Failed then
                     return;
                  end if;
                  declare
                     Values        : constant Real_Access := new MDCT.Real_Array (0 .. Entries * Dimensions - 1);
                  begin
                     Scratch := new Int_Array (0 .. Natural (Count) - 1);
                     for M of Scratch.all loop
                        M := Get (Value_Bits);
                     end loop;
                     Book.Values := Values;
                     for E in 0 .. Entries - 1 loop
                        declare
                           Last    : Long_Float := 0.0;
                           Divisor : Long_Long_Integer := 1;
                           Offset  : Natural;
                        begin
                           for I in 0 .. Dimensions - 1 loop
                              Offset := (if Book.Lookup_Type = 1
                                         then Natural ((Long_Long_Integer (E) / Divisor) mod Count)
                                         else E * Dimensions + I);
                              Values (E * Dimensions + I) :=
                                Bounded (Long_Float (Scratch (Offset)) * Delta_V + Minimum + Last);
                              if Sequence then
                                 Last := Values (E * Dimensions + I);
                              end if;
                              if Book.Lookup_Type = 1 then
                                 Divisor := Divisor * Count;
                              end if;
                           end loop;
                        end;
                     end loop;
                     Free (Scratch);
                  end;
               end;
            end if;
         end;
      end Read_Codebook;

      function Bark (X : Long_Float) return Long_Float is
        (13.1 * Arctan (0.000_74 * X) + 2.24 * Arctan (0.000_000_018_5 * X * X) + 0.000_1 * X);

      --  The bark map of floor 0 for an output size N (§6.2.3).
      function Bark_Map (F : Floor; N : Positive) return Int_Access is
         Map   : constant Int_Access := new Int_Array (0 .. N - 1);
         Scale : constant Long_Float := Long_Float (F.Bark_Map_Size) / Bark (0.5 * Long_Float (F.Rate));
      begin
         for I in 0 .. N - 1 loop
            Map (I) := Natural'Min
              (F.Bark_Map_Size - 1,
               Natural (Long_Float'Floor
                 (Bark (Long_Float (F.Rate) * Long_Float (I) / (2.0 * Long_Float (N))) * Scale)));
         end loop;
         return Map;
      end Bark_Map;

      procedure Read_Floor (F : out Floor) is
         Kind : constant Natural := Get (16);
      begin
         F := (others => <>);
         if Kind = 0 then
            F.Kind := Floor_0;
            F.Order := Get (8);
            F.Rate := Get (16);
            F.Bark_Map_Size := Get (16);
            F.Amplitude_Bits := Get (6);
            F.Amplitude_Offset := Get (8);
            F.Book_Count := Get (4) + 1;
            for K in 0 .. F.Book_Count - 1 loop
               F.Books (K) := Get (8);
               if F.Books (K) >= Book_Count then
                  Fail (D.Vorbis_Bad_Floor, "a floor 0 book beyond the codebooks");
                  return;
               end if;
            end loop;
            if F.Rate = 0 or else F.Bark_Map_Size = 0 then
               Fail (D.Vorbis_Bad_Floor, "a floor 0 with rate or bark map size 0");
               return;
            end if;
            Charge (4 * Long_Long_Integer (Ident.Blocksize_0 + Ident.Blocksize_1) / 2);
            if Failed then
               return;
            end if;
            F.Map_Short := Bark_Map (F, Ident.Blocksize_0 / 2);
            F.Map_Long := Bark_Map (F, Ident.Blocksize_1 / 2);
         elsif Kind = 1 then
            F.Kind := Floor_1;
            F.Partitions := Get (5);
            declare
               Maximum_Class : Integer := -1;
               Range_Bits    : Natural;
            begin
               for P in 0 .. F.Partitions - 1 loop
                  F.Partition_Class (P) := Get (4);
                  Maximum_Class := Integer'Max (Maximum_Class, F.Partition_Class (P));
               end loop;
               for C in 0 .. Maximum_Class loop
                  F.Class_Dims (C) := Get (3) + 1;
                  F.Class_Subs (C) := Get (2);
                  if F.Class_Subs (C) /= 0 then
                     F.Class_Master (C) := Get (8);
                     if F.Class_Master (C) >= Book_Count then
                        Fail (D.Vorbis_Bad_Floor, "a floor 1 master book beyond the codebooks");
                        return;
                     end if;
                  end if;
                  for J in 0 .. 2 ** F.Class_Subs (C) - 1 loop
                     F.Sub_Books (C * 8 + J) := Get (8) - 1;
                     if F.Sub_Books (C * 8 + J) >= Book_Count then
                        Fail (D.Vorbis_Bad_Floor, "a floor 1 subclass book beyond the codebooks");
                        return;
                     end if;
                  end loop;
               end loop;
               F.Multiplier := Get (2) + 1;
               Range_Bits := Get (4);
               F.X_List (0) := 0;
               F.X_List (1) := 2 ** Range_Bits;
               F.Values := 2;
               for P in 0 .. F.Partitions - 1 loop
                  for J in 1 .. F.Class_Dims (F.Partition_Class (P)) loop
                     if F.Values > X_Index'Last then
                        Fail (D.Vorbis_Bad_Floor, "a floor 1 with more than 65 X values");
                        return;
                     end if;
                     F.X_List (F.Values) := Get (Range_Bits);
                     F.Values := F.Values + 1;
                  end loop;
               end loop;
               if Failed then
                  return;
               end if;
               for I in 0 .. F.Values - 1 loop
                  for J in 0 .. I - 1 loop
                     if F.X_List (I) = F.X_List (J) then
                        Fail (D.Vorbis_Bad_Floor, "a floor 1 with a repeated X value");
                        return;
                     end if;
                  end loop;
               end loop;
               --  Ascending order (insertion sort of at most 65 values) and the neighbours.
               for I in 0 .. F.Values - 1 loop
                  F.Sorted (I) := I;
               end loop;
               for I in 1 .. F.Values - 1 loop
                  declare
                     V : constant Natural := F.Sorted (I);
                     J : Integer := I - 1;
                  begin
                     while J >= 0 and then F.X_List (F.Sorted (J)) > F.X_List (V) loop
                        F.Sorted (J + 1) := F.Sorted (J);
                        J := J - 1;
                     end loop;
                     F.Sorted (J + 1) := V;
                  end;
               end loop;
               for I in 2 .. F.Values - 1 loop
                  declare
                     Low_At  : Natural := 0;
                     High_At : Natural := 1;
                  begin
                     for N in 0 .. I - 1 loop
                        if F.X_List (N) < F.X_List (I) and then F.X_List (N) > F.X_List (Low_At) then
                           Low_At := N;
                        end if;
                        if F.X_List (N) > F.X_List (I) and then F.X_List (N) < F.X_List (High_At) then
                           High_At := N;
                        end if;
                     end loop;
                     F.Low (I) := Low_At;
                     F.High (I) := High_At;
                  end;
               end loop;
            end;
         else
            Fail (D.Vorbis_Bad_Floor, "a reserved floor type");
            return;
         end if;
      end Read_Floor;

      procedure Read_Residue (Res : out Residue) is
         Cascade : Int_Array (0 .. 63);
      begin
         Res := (others => <>);
         Res.Kind := Get (16);
         if Res.Kind > 2 then
            Fail (D.Vorbis_Bad_Residue, "a reserved residue type");
            return;
         end if;
         Res.Begin_At := Get (24);
         Res.End_At := Get (24);
         Res.Partition_Size := Get (24) + 1;
         Res.Classifications := Get (6) + 1;
         Res.Classbook := Get (8);
         if Res.Classbook >= Book_Count then
            Fail (D.Vorbis_Bad_Residue, "a residue classbook beyond the codebooks");
            return;
         end if;
         declare
            Book : Codebook renames Item.Books (Res.Classbook);
         begin
            if Power (Res.Classifications, Book.Dimensions, Book.Entries) > Long_Long_Integer (Book.Entries) then
               Fail (D.Vorbis_Bad_Residue, "more classification combinations than classbook entries");
               return;
            end if;
         end;
         for I in 0 .. Res.Classifications - 1 loop
            declare
               Low  : constant Natural := Get (3);
               High : constant Natural := (if Get (1) = 1 then Get (5) else 0);
            begin
               Cascade (I) := High * 8 + Low;
            end;
         end loop;
         for I in 0 .. Res.Classifications - 1 loop
            for J in 0 .. 7 loop
               if (Cascade (I) / 2 ** J) mod 2 = 1 then
                  Res.Books (I * 8 + J) := Get (8);
                  if Res.Books (I * 8 + J) >= Book_Count then
                     Fail (D.Vorbis_Bad_Residue, "a residue book beyond the codebooks");
                     return;
                  elsif Item.Books (Res.Books (I * 8 + J)).Lookup_Type = 0 then
                     Fail (D.Vorbis_Bad_Residue, "a residue book without a value mapping");
                     return;
                  end if;
               end if;
            end loop;
         end loop;
      end Read_Residue;

      Channels : constant Positive := Ident.Channels;

      --  Everything behind the header's signature.
      procedure Read_Setup is
      begin
         --  Codebooks.
         Book_Count := Get (8) + 1;
         Item.Books := new Codebook_Array (0 .. Book_Count - 1);
         for B of Item.Books.all loop
            Read_Codebook (B);
            if Failed then
               return;
            end if;
         end loop;
         --  Time domain placeholders.
         for K in 1 .. Get (6) + 1 loop
            if Get (16) /= 0 then
               Fail (D.Vorbis_Bad_Header, "a nonzero time domain transform");
               return;
            end if;
         end loop;
         --  Floors.
         Item.Floors := new Floor_Array (0 .. Get (6));
         for F of Item.Floors.all loop
            Read_Floor (F);
            if Failed then
               return;
            end if;
         end loop;
         --  Residues.
         Item.Residues := new Residue_Array (0 .. Get (6));
         for Res of Item.Residues.all loop
            Read_Residue (Res);
            if Failed then
               return;
            end if;
         end loop;
         --  Mappings.
         Item.Mappings := new Mapping_Array (0 .. Get (6));
         for M of Item.Mappings.all loop
            if Get (16) /= 0 then
               Fail (D.Vorbis_Bad_Mapping, "a reserved mapping type");
               return;
            end if;
            M.Submaps := (if Get (1) = 1 then Get (4) + 1 else 1);
            if Get (1) = 1 then
               M.Steps := Get (8) + 1;
               for J in 0 .. M.Steps - 1 loop
                  M.Magnitude (J) := Get (Ilog (Unsigned_32 (Channels - 1)));
                  M.Angle (J) := Get (Ilog (Unsigned_32 (Channels - 1)));
                  if M.Magnitude (J) = M.Angle (J) or else M.Magnitude (J) >= Channels
                    or else M.Angle (J) >= Channels
                  then
                     Fail (D.Vorbis_Bad_Mapping, "a coupling step with equal or absent channels");
                     return;
                  end if;
               end loop;
            end if;
            if Get (2) /= 0 then
               Fail (D.Vorbis_Bad_Mapping, "a nonzero reserved mapping field");
               return;
            end if;
            if M.Submaps > 1 then
               for C in 0 .. Channels - 1 loop
                  M.Mux (C) := Get (4);
                  if M.Mux (C) >= M.Submaps then
                     Fail (D.Vorbis_Bad_Mapping, "a channel multiplexed to an absent submap");
                     return;
                  end if;
               end loop;
            end if;
            for S in 0 .. M.Submaps - 1 loop
               declare
                  Unused_Time : constant Natural := Get (8) with Unreferenced;
               begin
                  M.Floors (S) := Get (8);
                  M.Residues (S) := Get (8);
                  if M.Floors (S) > Item.Floors'Last or else M.Residues (S) > Item.Residues'Last then
                     Fail (D.Vorbis_Bad_Mapping, "a submap floor or residue beyond the configured ones");
                     return;
                  end if;
               end;
            end loop;
         end loop;
         if Failed then
            return;
         end if;
         --  Modes.
         Item.Mode_Count := Get (6) + 1;
         for M in 0 .. Item.Mode_Count - 1 loop
            Item.Modes (M).Long := Get (1) = 1;
            if Get (16) /= 0 or else Get (16) /= 0 then
               Fail (D.Vorbis_Bad_Mode, "a nonzero mode window or transform type");
               return;
            end if;
            Item.Modes (M).Mapping := Get (8);
            if Item.Modes (M).Mapping > Item.Mappings'Last then
               Fail (D.Vorbis_Bad_Mode, "a mode mapping beyond the configured ones");
               return;
            end if;
         end loop;
         if Get (1) /= 1 then
            Fail (D.Vorbis_Bad_Header, "the setup header has no framing bit");
            return;
         end if;
         Item.Mode_Bits := Ilog (Unsigned_32 (Item.Mode_Count - 1));
         --  Work storage.
         declare
            Half      : constant Positive := Ident.Blocksize_1 / 2;
            Max_Parts : Natural := 0;
            Max_Coefs : Natural := 0;
         begin
            for Res of Item.Residues.all loop
               declare
                  Actual : constant Natural := (if Res.Kind = 2 then Half * Channels else Half);
                  --  A residue that ends before it begins is empty.
                  Span   : constant Natural :=
                    Integer'Max (0, Natural'Min (Res.End_At, Actual) - Natural'Min (Res.Begin_At, Actual));
               begin
                  Max_Parts := Natural'Max
                    (Max_Parts, Span / Res.Partition_Size + Item.Books (Res.Classbook).Dimensions);
               end;
            end loop;
            for F of Item.Floors.all loop
               if F.Kind = Floor_0 then
                  for K in 0 .. F.Book_Count - 1 loop
                     Max_Coefs := Natural'Max (Max_Coefs, F.Order + Item.Books (F.Books (K)).Dimensions);
                  end loop;
               end if;
            end loop;
            Charge (8 * (4 * Long_Long_Integer (Channels) * Long_Long_Integer (Half) + 3 * Long_Long_Integer (Half))
                    + 4 * Long_Long_Integer (Channels) * Long_Long_Integer (Max_Parts)
                    + 8 * Long_Long_Integer (Channels) * Long_Long_Integer (Max_Coefs)
                    + 4 * Long_Long_Integer (Channels) * (2 + 2 * 65));
            if Failed then
               return;
            end if;
            Item.Half := Half;
            Item.Spectrum := new MDCT.Real_Array'(0 .. Channels * Half - 1 => 0.0);
            Item.Time := new MDCT.Real_Array'(0 .. 2 * Half - 1 => 0.0);
            Item.Previous := new MDCT.Real_Array'(0 .. Channels * Half - 1 => 0.0);
            Item.Finished := new MDCT.Real_Array'(0 .. Channels * Half - 1 => 0.0);
            Item.Curve := new MDCT.Real_Array'(0 .. Half - 1 => 0.0);
            Item.Class_Room := Max_Parts;
            Item.Classes := new Int_Array'(0 .. Channels * Natural'Max (Max_Parts, 1) - 1 => 0);
            Item.Coef_Room := Max_Coefs;
            Item.Coefs := new MDCT.Real_Array'(0 .. Channels * Natural'Max (Max_Coefs, 1) - 1 => 0.0);
            Item.Unused := new Int_Array'(0 .. Channels - 1 => 0);
            Item.Amplitude := new Int_Array'(0 .. Channels - 1 => 0);
            Item.Final_Y := new Int_Array'(0 .. Channels * 65 - 1 => 0);
            Item.Step2 := new Int_Array'(0 .. Channels * 65 - 1 => 0);
         end;
         MDCT.Prepare (Item.Short_Plan, Ident.Blocksize_0);
         MDCT.Prepare (Item.Long_Plan, Ident.Blocksize_1);
      end Read_Setup;
   begin
      Finalize (Item);
      if not Is_Header (Packet, 5) then
         D.Add (Diags, D.Vorbis_Bad_Header, D.Error, "the third header is not a Vorbis setup header");
         Status := Malformed;
         return;
      end if;
      Item.Id := Ident;
      Bits.Start (R, Packet, Packet'First + 7);
      Read_Setup;
      Free (Lengths);
      Free (Scratch);
      if Failed then
         D.Add (Diags, Fail_Code, D.Error, Fail_Text (1 .. Fail_Len));
         Finalize (Item);
         Status := Fail_Kind;
         return;
      end if;
      Item.Ready := True;
      Item.Primed := False;
      Item.Out_Frames := 0;
      Status := Ok;
   exception
      when Storage_Error =>
         Free (Lengths);
         Free (Scratch);
         D.Add (Diags, D.Out_Of_Memory_Condition, D.Error, "the Vorbis setup");
         Finalize (Item);
         Status := Out_Of_Memory;
   end Parse_Setup;

   ---------------------------------------------------------------------------------------------------------------
   --  Audio packets.

   function Block_Size (Item : Decoder; Packet : Byte_Array) return Natural is
      R    : Bits.Reader;
      Kind : Unsigned_32;
      M    : Unsigned_32;
   begin
      if Packet'Length = 0 then
         return 0;
      end if;
      Bits.Start (R, Packet, Packet'First);
      Bits.Read (R, Packet, 1, Kind);
      Bits.Read (R, Packet, Item.Mode_Bits, M);
      if Kind /= 0 or else Bits.Overrun (R) or else Natural (M) >= Item.Mode_Count then
         return 0;
      end if;
      return (if Item.Modes (Natural (M)).Long then Item.Id.Blocksize_1 else Item.Id.Blocksize_0);
   end Block_Size;

   procedure Reset (Item : in out Decoder) is
   begin
      Item.Primed := False;
      Item.Out_Frames := 0;
   end Reset;

   function Output (Item : Decoder; Channel : Positive; Index : Natural) return Long_Float is
     (Item.Finished ((Channel - 1) * Item.Half + Index));

   --  Read a codeword with Book in scalar context; Entry_Number is -1 at the end of the packet, and always for a book
   --  without a used entry, which has no codewords.
   procedure Read_Scalar
     (Book : Codebook; R : in out Bits.Reader; Packet : Byte_Array; Entry_Number : out Integer)
     with Inline
   is
      Node : Integer := 1;
      Bit  : Unsigned_32;
   begin
      if Book.Single >= 0 then
         Bits.Read (R, Packet, 1, Bit);
         Entry_Number := (if Bits.Overrun (R) then -1 else Book.Single);
         return;
      elsif Book.Empty then
         Entry_Number := -1;
         return;
      end if;
      loop
         Bits.Read (R, Packet, 1, Bit);
         if Bits.Overrun (R) then
            Entry_Number := -1;
            return;
         end if;
         Node := (if Bit = 0 then Book.Zero_Child (Node) else Book.One_Child (Node));
         if Node < 0 then
            Entry_Number := -Node - 1;
            return;
         elsif Node = 0 then
            Entry_Number := -1;
            return;
         end if;
      end loop;
   end Read_Scalar;

   procedure Decode_Packet
     (Item   : in out Decoder;
      Packet : Byte_Array;
      Frames : out Natural;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
   is
      Channels : constant Positive := Item.Id.Channels;
      Half_Max : constant Positive := Item.Half;
      R        : Bits.Reader;
      V        : Unsigned_32;
      Mode_At  : Natural;
      Long     : Boolean;
      Prev_Long, Next_Long : Boolean := True;
      N        : Positive;

      procedure Ignore (Text : String) is
      begin
         D.Add (Diags, D.Vorbis_Bad_Packet, D.Warning, Text);
         Frames := 0;
         Status := Malformed;
      end Ignore;
   begin
      Frames := 0;
      if Packet'Length = 0 then
         Ignore ("an empty audio packet is ignored");
         return;
      end if;
      Bits.Start (R, Packet, Packet'First);
      Bits.Read (R, Packet, 1, V);
      if V /= 0 then
         Ignore ("a header packet where audio was expected is ignored");
         return;
      end if;
      Bits.Read (R, Packet, Item.Mode_Bits, V);
      Mode_At := Natural (V);
      if Bits.Overrun (R) or else Mode_At >= Item.Mode_Count then
         Ignore ("an audio packet with an absent mode is ignored");
         return;
      end if;
      Long := Item.Modes (Mode_At).Long;
      N := (if Long then Item.Id.Blocksize_1 else Item.Id.Blocksize_0);
      if Long then
         Bits.Read (R, Packet, 1, V);
         Prev_Long := V = 1;
         Bits.Read (R, Packet, 1, V);
         Next_Long := V = 1;
      end if;
      if Bits.Overrun (R) then
         Ignore ("an audio packet that ends before its window flags is ignored");
         return;
      end if;
      declare
         Map    : Mapping renames Item.Mappings (Item.Modes (Mode_At).Mapping);
         Half   : constant Positive := N / 2;
         Spec   : MDCT.Real_Array renames Item.Spectrum.all;
         Undecodable : Boolean := False;

         function Unused (C : Natural) return Boolean is (Item.Unused (C) = 1);

         --  Floor decode of channel C (§4.3.2); sets Item.Unused (C).
         procedure Decode_Floor (C : Natural) is
            F : Floor renames Item.Floors (Map.Floors (Map.Mux (C)));
         begin
            Item.Unused (C) := 1;
            if F.Kind = Floor_0 then
               Bits.Read (R, Packet, F.Amplitude_Bits, V);
               if Bits.Overrun (R) or else V = 0 then
                  return;
               end if;
               Item.Amplitude (C) := Natural (V);
               Bits.Read (R, Packet, Ilog (Unsigned_32 (F.Book_Count)), V);
               if Bits.Overrun (R) then
                  return;
               elsif Natural (V) >= F.Book_Count then
                  Undecodable := True;
                  return;
               end if;
               declare
                  Book  : Codebook renames Item.Books (F.Books (Natural (V)));
                  Base  : constant Natural := C * Item.Coef_Room;
                  Count : Natural := 0;
                  Last  : Long_Float := 0.0;
                  E     : Integer;
               begin
                  if Book.Lookup_Type = 0 then
                     Undecodable := True;
                     return;
                  end if;
                  while Count < F.Order loop
                     Read_Scalar (Book, R, Packet, E);
                     if E < 0 then
                        return;
                     end if;
                     for I in 0 .. Book.Dimensions - 1 loop
                        Item.Coefs (Base + Count + I) := Bounded (Book.Values (E * Book.Dimensions + I) + Last);
                     end loop;
                     Last := Item.Coefs (Base + Count + Book.Dimensions - 1);
                     Count := Count + Book.Dimensions;
                  end loop;
               end;
               Item.Unused (C) := 0;
            else
               Bits.Read (R, Packet, 1, V);
               if Bits.Overrun (R) or else V = 0 then
                  return;
               end if;
               declare
                  Ranges : constant array (1 .. 4) of Positive := [256, 128, 86, 64];
                  Rng    : constant Positive := Ranges (F.Multiplier);
                  Y      : Int_Array (0 .. 64) := [others => 0];
                  Offset : Natural := 2;
                  Base   : constant Natural := C * 65;
                  E      : Integer;
               begin
                  Bits.Read (R, Packet, Ilog (Unsigned_32 (Rng - 1)), V);
                  Y (0) := Natural (V);
                  Bits.Read (R, Packet, Ilog (Unsigned_32 (Rng - 1)), V);
                  Y (1) := Natural (V);
                  if Bits.Overrun (R) then
                     return;
                  end if;
                  for P in 0 .. F.Partitions - 1 loop
                     declare
                        Class : constant Natural := F.Partition_Class (P);
                        Cdim  : constant Positive := F.Class_Dims (Class);
                        Cbits : constant Natural := F.Class_Subs (Class);
                        Csub  : constant Natural := 2 ** Cbits - 1;
                        Cval  : Natural := 0;
                     begin
                        if Cbits > 0 then
                           Read_Scalar (Item.Books (F.Class_Master (Class)), R, Packet, E);
                           if E < 0 then
                              return;
                           end if;
                           Cval := E;
                        end if;
                        for J in 0 .. Cdim - 1 loop
                           declare
                              Book_At : constant Integer := F.Sub_Books (Class * 8 + Cval mod (Csub + 1));
                           begin
                              Cval := Cval / 2 ** Cbits;
                              if Book_At >= 0 then
                                 Read_Scalar (Item.Books (Book_At), R, Packet, E);
                                 if E < 0 then
                                    return;
                                 end if;
                                 Y (J + Offset) := E;
                              else
                                 Y (J + Offset) := 0;
                              end if;
                           end;
                        end loop;
                        Offset := Offset + Cdim;
                     end;
                  end loop;
                  --  Step 1: amplitude value synthesis (§7.2.4).
                  Item.Step2 (Base) := 1;
                  Item.Step2 (Base + 1) := 1;
                  Item.Final_Y (Base) := Y (0);
                  Item.Final_Y (Base + 1) := Y (1);
                  for I in 2 .. F.Values - 1 loop
                     declare
                        Low_At    : constant Natural := F.Low (I);
                        High_At   : constant Natural := F.High (I);
                        X0        : constant Integer := F.X_List (Low_At);
                        Y0        : constant Integer := Item.Final_Y (Base + Low_At);
                        X1        : constant Integer := F.X_List (High_At);
                        Y1        : constant Integer := Item.Final_Y (Base + High_At);
                        Dy        : constant Integer := Y1 - Y0;
                        Off       : constant Integer := (abs Dy) * (F.X_List (I) - X0) / (X1 - X0);
                        Predicted : constant Integer := (if Dy < 0 then Y0 - Off else Y0 + Off);
                        Val       : constant Integer := Y (I);
                        High_Room : constant Integer := Rng - Predicted;
                        Low_Room  : constant Integer := Predicted;
                        Room      : constant Integer :=
                          (if High_Room < Low_Room then High_Room * 2 else Low_Room * 2);
                     begin
                        if Val /= 0 then
                           Item.Step2 (Base + Low_At) := 1;
                           Item.Step2 (Base + High_At) := 1;
                           Item.Step2 (Base + I) := 1;
                           if Val >= Room then
                              Item.Final_Y (Base + I) :=
                                (if High_Room > Low_Room then Val - Low_Room + Predicted
                                 else Predicted - Val + High_Room - 1);
                           elsif Val mod 2 = 1 then
                              Item.Final_Y (Base + I) := Predicted - (Val + 1) / 2;
                           else
                              Item.Final_Y (Base + I) := Predicted + Val / 2;
                           end if;
                        else
                           Item.Step2 (Base + I) := 0;
                           Item.Final_Y (Base + I) := Predicted;
                        end if;
                     end;
                  end loop;
                  for I in 0 .. F.Values - 1 loop
                     Item.Final_Y (Base + I) := Integer'Max (0, Integer'Min (Rng - 1, Item.Final_Y (Base + I)));
                  end loop;
               end;
               Item.Unused (C) := 0;
            end if;
         end Decode_Floor;

         --  The floor curve of channel C into Item.Curve (0 .. Half - 1) (§6.2.3, §7.2.4).
         procedure Floor_Curve (C : Natural) is
            F     : Floor renames Item.Floors (Map.Floors (Map.Mux (C)));
            Curve : MDCT.Real_Array renames Item.Curve.all;
         begin
            if F.Kind = Floor_0 then
               declare
                  Map0   : constant Int_Access := (if Long then F.Map_Long else F.Map_Short);
                  Base   : constant Natural := C * Item.Coef_Room;
                  Amp    : constant Long_Float := Long_Float (Item.Amplitude (C));
                  Offset : constant Long_Float := Long_Float (F.Amplitude_Offset);
                  Top    : constant Long_Float := Long_Float (2 ** F.Amplitude_Bits - 1);
                  I      : Natural := 0;
               begin
                  while I < Half loop
                     declare
                        Omega : constant Long_Float := Pi * Long_Float (Map0 (I)) / Long_Float (F.Bark_Map_Size);
                        Cw    : constant Long_Float := Cos (Omega);
                        P, Q  : Long_Float;
                        Value : Long_Float;
                        Cond  : constant Integer := Map0 (I);
                     begin
                        if F.Order mod 2 = 1 then
                           P := 1.0 - Cw * Cw;
                           for J in 0 .. (F.Order - 3) / 2 loop
                              exit when F.Order < 3;
                              P := P * 4.0 * (Cos (Item.Coefs (Base + 2 * J + 1)) - Cw) ** 2;
                           end loop;
                           Q := 0.25;
                           for J in 0 .. (F.Order - 1) / 2 loop
                              Q := Q * 4.0 * (Cos (Item.Coefs (Base + 2 * J)) - Cw) ** 2;
                           end loop;
                        else
                           P := (1.0 - Cw) / 2.0;
                           Q := (1.0 + Cw) / 2.0;
                           for J in 0 .. (F.Order - 2) / 2 loop
                              exit when F.Order < 2;
                              P := P * 4.0 * (Cos (Item.Coefs (Base + 2 * J + 1)) - Cw) ** 2;
                              Q := Q * 4.0 * (Cos (Item.Coefs (Base + 2 * J)) - Cw) ** 2;
                           end loop;
                        end if;
                        declare
                           Root  : constant Long_Float := Sqrt (Long_Float'Max (0.0, P + Q));
                           Scale : constant Long_Float := Amp * Offset / Top;
                           --  ln (Value_Bound) / 0.11512925, the largest exponent kept.
                           Most  : constant Long_Float := 600.0;
                        begin
                           Value := (if Scale >= (Most + Offset) * Root then Value_Bound
                                     else Exp (0.115_129_25 * (Scale / Root - Offset)));
                        end;
                        loop
                           Curve (I) := Value;
                           I := I + 1;
                           exit when I >= Half or else Map0 (I) /= Cond;
                        end loop;
                     end;
                  end loop;
               end;
            else
               declare
                  Base : constant Natural := C * 65;
                  Mult : constant Positive := F.Multiplier;
                  Lx   : Integer := 0;
                  Ly   : Integer := Item.Final_Y (Base + F.Sorted (0)) * Mult;
                  Hx   : Integer := 0;
                  Hy   : Integer := Ly;

                  procedure Plot (X : Integer; Y : Integer) is
                  begin
                     if X < Half then
                        Curve (X) := Inverse_dB_Table (Natural (Y));
                     end if;
                  end Plot;

                  --  render_line (§9.2.7), integer division rounding toward zero.
                  procedure Render_Line (X0, Y0, X1, Y1 : Integer) is
                     Dy   : constant Integer := Y1 - Y0;
                     Adx  : constant Integer := X1 - X0;
                     Ady  : Integer := abs Dy;
                     Base_Step : constant Integer := Dy / Adx;
                     Sy   : constant Integer := (if Dy < 0 then Base_Step - 1 else Base_Step + 1);
                     Y    : Integer := Y0;
                     Err  : Integer := 0;
                  begin
                     Ady := Ady - abs Base_Step * Adx;
                     Plot (X0, Y);
                     for X in X0 + 1 .. X1 - 1 loop
                        Err := Err + Ady;
                        if Err >= Adx then
                           Err := Err - Adx;
                           Y := Y + Sy;
                        else
                           Y := Y + Base_Step;
                        end if;
                        Plot (X, Y);
                     end loop;
                  end Render_Line;
               begin
                  for I in 1 .. F.Values - 1 loop
                     declare
                        S : constant Natural := F.Sorted (I);
                     begin
                        if Item.Step2 (Base + S) = 1 then
                           Hy := Item.Final_Y (Base + S) * Mult;
                           Hx := F.X_List (S);
                           Render_Line (Lx, Ly, Hx, Hy);
                           Lx := Hx;
                           Ly := Hy;
                        end if;
                     end;
                  end loop;
                  if Hx < Half then
                     Render_Line (Hx, Hy, Half, Hy);
                  end if;
               end;
            end if;
         end Floor_Curve;

         --  Residue decode of the Count vectors of a submap (§8.6.2). Vector J is channel Members (J); vectors
         --  marked in Skip are not decoded. Results go to the spectrum (or, for type 2, through Finished).
         procedure Decode_Residue
           (Res : Residue; Members : Int_Array; Skip : Int_Array; Count : Natural)
         is
            Class_Book : Codebook renames Item.Books (Res.Classbook);
            Per_Word   : constant Positive := Class_Book.Dimensions;
            Interleave : constant Boolean := Res.Kind = 2;
            Vectors    : constant Natural := (if Interleave then 1 else Count);
            Actual     : constant Natural := (if Interleave then Half * Count else Half);
            First      : constant Natural := Natural'Min (Res.Begin_At, Actual);
            Last       : constant Natural := Natural'Min (Res.End_At, Actual);
            To_Read    : constant Natural := (if Last > First then Last - First else 0);
            Parts      : constant Natural := To_Read / Res.Partition_Size;
            Psize      : constant Positive := Res.Partition_Size;
            Stop       : Boolean := False;
            E          : Integer;

            --  The scalar storage of vector J at index K.
            function Slot (J : Natural; K : Natural) return Natural is
              (if Interleave then K else Members (J) * Half_Max + K);

            procedure Add (J : Natural; K : Natural; Value : Long_Float) with Inline is
            begin
               if Interleave then
                  Item.Finished (K) := Item.Finished (K) + Value;
               else
                  Spec (Members (J) * Half_Max + K) := Spec (Members (J) * Half_Max + K) + Value;
               end if;
            end Add;

            pragma Unreferenced (Slot);

            Decode_None : Boolean := True;
         begin
            for J in 0 .. Count - 1 loop
               if Skip (J) = 0 then
                  Decode_None := False;
               end if;
            end loop;
            if Interleave then
               Item.Finished (0 .. Actual - 1) := [others => 0.0];
            end if;
            if To_Read = 0 or else Decode_None then
               null;
            else
               for Pass in 0 .. 7 loop
                  declare
                     Partition : Natural := 0;
                  begin
                     while Partition < Parts loop
                        if Pass = 0 then
                           for J in 0 .. Vectors - 1 loop
                              if Interleave or else Skip (J) = 0 then
                                 Read_Scalar (Class_Book, R, Packet, E);
                                 if E < 0 then
                                    Stop := True;
                                    exit;
                                 end if;
                                 declare
                                    Temp : Natural := E;
                                 begin
                                    for I in reverse 0 .. Per_Word - 1 loop
                                       Item.Classes (J * Item.Class_Room + I + Partition) :=
                                         Temp mod Res.Classifications;
                                       Temp := Temp / Res.Classifications;
                                    end loop;
                                 end;
                              end if;
                           end loop;
                        end if;
                        exit when Stop;
                        for I in 0 .. Per_Word - 1 loop
                           exit when Partition >= Parts;
                           for J in 0 .. Vectors - 1 loop
                              if Interleave or else Skip (J) = 0 then
                                 declare
                                    Class   : constant Natural := Item.Classes (J * Item.Class_Room + Partition);
                                    Book_At : constant Integer := Res.Books (Class * 8 + Pass);
                                    Offset  : constant Natural := First + Partition * Psize;
                                 begin
                                    if Book_At >= 0 then
                                       declare
                                          Book : Codebook renames Item.Books (Book_At);
                                          Dim  : constant Positive := Book.Dimensions;
                                       begin
                                          if Res.Kind = 0 then
                                             declare
                                                Step : constant Natural := Psize / Dim;
                                             begin
                                                for S in 0 .. Step - 1 loop
                                                   Read_Scalar (Book, R, Packet, E);
                                                   if E < 0 then
                                                      Stop := True;
                                                      exit;
                                                   end if;
                                                   for K in 0 .. Dim - 1 loop
                                                      Add (J, Offset + S + K * Step, Book.Values (E * Dim + K));
                                                   end loop;
                                                end loop;
                                             end;
                                          else
                                             declare
                                                At_K : Natural := 0;
                                             begin
                                                while At_K < Psize loop
                                                   Read_Scalar (Book, R, Packet, E);
                                                   if E < 0 then
                                                      Stop := True;
                                                      exit;
                                                   end if;
                                                   for K in 0 .. Dim - 1 loop
                                                      exit when At_K >= Psize;
                                                      Add (J, Offset + At_K, Book.Values (E * Dim + K));
                                                      At_K := At_K + 1;
                                                   end loop;
                                                end loop;
                                             end;
                                          end if;
                                       end;
                                    end if;
                                 end;
                              end if;
                              exit when Stop;
                           end loop;
                           exit when Stop;
                           Partition := Partition + 1;
                        end loop;
                        exit when Stop;
                     end loop;
                  end;
                  exit when Stop;
               end loop;
            end if;
            if Interleave then
               for I in 0 .. Half - 1 loop
                  for J in 0 .. Count - 1 loop
                     Spec (Members (J) * Half_Max + I) := Item.Finished (I * Count + J);
                  end loop;
               end loop;
            end if;
         end Decode_Residue;

         No_Residue : Int_Array (0 .. Channels - 1);
      begin
         for C in 0 .. Channels - 1 loop
            Decode_Floor (C);
            if Undecodable then
               Ignore ("an audio packet with an absent floor 0 book or one without values is ignored");
               return;
            end if;
            No_Residue (C) := Item.Unused (C);
         end loop;
         --  Nonzero vector propagation (§4.3.3).
         for S in 0 .. Map.Steps - 1 loop
            if No_Residue (Map.Magnitude (S)) = 0 or else No_Residue (Map.Angle (S)) = 0 then
               No_Residue (Map.Magnitude (S)) := 0;
               No_Residue (Map.Angle (S)) := 0;
            end if;
         end loop;
         --  Residue decode by submap (§4.3.4).
         for C in 0 .. Channels - 1 loop
            Spec (C * Half_Max .. C * Half_Max + Half - 1) := [others => 0.0];
         end loop;
         for S in 0 .. Map.Submaps - 1 loop
            declare
               Members : Int_Array (0 .. Channels - 1);
               Skip    : Int_Array (0 .. Channels - 1);
               Count   : Natural := 0;
            begin
               for C in 0 .. Channels - 1 loop
                  if Map.Mux (C) = S then
                     Members (Count) := C;
                     Skip (Count) := No_Residue (C);
                     Count := Count + 1;
                  end if;
               end loop;
               if Count > 0 then
                  Decode_Residue (Item.Residues (Map.Residues (S)), Members, Skip, Count);
               end if;
            end;
         end loop;
         --  Inverse coupling (§4.3.5).
         for S in reverse 0 .. Map.Steps - 1 loop
            declare
               M_Base : constant Natural := Map.Magnitude (S) * Half_Max;
               A_Base : constant Natural := Map.Angle (S) * Half_Max;
            begin
               for I in 0 .. Half - 1 loop
                  declare
                     M : constant Long_Float := Spec (M_Base + I);
                     A : constant Long_Float := Spec (A_Base + I);
                  begin
                     if M > 0.0 then
                        if A > 0.0 then
                           Spec (A_Base + I) := M - A;
                        else
                           Spec (A_Base + I) := M;
                           Spec (M_Base + I) := M + A;
                        end if;
                     else
                        if A > 0.0 then
                           Spec (A_Base + I) := M + A;
                        else
                           Spec (A_Base + I) := M;
                           Spec (M_Base + I) := M - A;
                        end if;
                     end if;
                  end;
               end loop;
            end;
         end loop;
         --  Dot product, inverse MDCT, window and overlap-add (§4.3.6 to §4.3.8).
         declare
            Left_Start, Left_End, Left_N, Right_Start, Right_End, Right_N : Natural;
            B0 : constant Positive := Item.Id.Blocksize_0;
            Out_Count : constant Natural := (if Item.Primed then Item.Prev_Size / 4 + N / 4 else 0);

            function Window (I : Natural) return Long_Float is
            begin
               if I < Left_Start then
                  return 0.0;
               elsif I < Left_End then
                  return Sin (Pi / 2.0 * Sin ((Long_Float (I - Left_Start) + 0.5) / Long_Float (Left_N) * Pi / 2.0)
                              ** 2);
               elsif I < Right_Start then
                  return 1.0;
               elsif I < Right_End then
                  return Sin (Pi / 2.0 * Sin ((Long_Float (I - Right_Start) + 0.5) / Long_Float (Right_N) * Pi / 2.0
                                              + Pi / 2.0) ** 2);
               else
                  return 0.0;
               end if;
            end Window;
         begin
            if Long and then not Prev_Long then
               Left_Start := N / 4 - B0 / 4;
               Left_End := N / 4 + B0 / 4;
               Left_N := B0 / 2;
            else
               Left_Start := 0;
               Left_End := N / 2;
               Left_N := N / 2;
            end if;
            if Long and then not Next_Long then
               Right_Start := N * 3 / 4 - B0 / 4;
               Right_End := N * 3 / 4 + B0 / 4;
               Right_N := B0 / 2;
            else
               Right_Start := N / 2;
               Right_End := N;
               Right_N := N / 2;
            end if;
            for C in 0 .. Channels - 1 loop
               declare
                  Base : constant Natural := C * Half_Max;
                  Time : MDCT.Real_Array renames Item.Time (0 .. N - 1);
                  Silent : Boolean := True;
               begin
                  if Item.Unused (C) = 1 then
                     Spec (Base .. Base + Half - 1) := [others => 0.0];
                  else
                     Floor_Curve (C);
                     for I in 0 .. Half - 1 loop
                        Spec (Base + I) := Bounded (Spec (Base + I) * Item.Curve (I));
                        if Spec (Base + I) /= 0.0 then
                           Silent := False;
                        end if;
                     end loop;
                  end if;
                  if Silent then
                     Time := [others => 0.0];
                  else
                     MDCT.Inverse ((if Long then Item.Long_Plan else Item.Short_Plan),
                                   Spec (Base .. Base + Half - 1), Time);
                     for I in 0 .. N - 1 loop
                        Time (I) := Time (I) * Window (I);
                     end loop;
                  end if;
                  if Item.Primed then
                     declare
                        Prev_Half : constant Natural := Item.Prev_Size / 2;
                        Shift     : constant Integer := N / 4 - Item.Prev_Size / 4;
                     begin
                        for T in 0 .. Out_Count - 1 loop
                           declare
                              Value : Long_Float := 0.0;
                              Cur   : constant Integer := Shift + T;
                           begin
                              if T < Prev_Half then
                                 Value := Item.Previous (Base + T);
                              end if;
                              if Cur >= 0 then
                                 Value := Value + Time (Cur);
                              end if;
                              Item.Finished (Base + T) := Value;
                           end;
                        end loop;
                     end;
                  end if;
                  Item.Previous (Base .. Base + Half - 1) := Time (Half .. N - 1);
               end;
            end loop;
            Frames := Out_Count;
            Item.Out_Frames := Out_Count;
            Item.Primed := True;
            Item.Prev_Size := N;
         end;
      end;
      Status := Ok;
   end Decode_Packet;

end Audiolib.Internal.Vorbis;
