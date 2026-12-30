with Ada.Finalization;
with Interfaces;
with Audiolib.Diagnostics;
with Audiolib.Internal.MDCT;
with Audiolib.Limits;

--  Vorbis I (Xiph.Org, Vorbis I specification, 2020-07-04): the identification and setup headers (§4.2),
--  codebooks (§3), floors 0 and 1 (§6, §7), residues 0, 1 and 2 (§8), mappings and modes, and the synthesis
--  of audio packets (§4.3) in double precision. The comment header is parsed by Vorbis_Comments.
--
--  A decoder holds one stream's setup and the right half of the previous window. Decode_Packet returns the
--  finished samples of a packet (none for the first packet after Configure or Reset, which primes the
--  overlap); Block_Size gives a packet's block size from its mode alone, for granule bookkeeping.
package Audiolib.Internal.Vorbis is

   use type Byte_Offset;

   --  The identification header (§4.2.2).
   --  @field Channels The channel count (1 .. 255).
   --  @field Sample_Rate The sample rate in hertz.
   --  @field Bitrate_Maximum The maximum bitrate hint (0 when absent or not positive).
   --  @field Bitrate_Nominal The nominal bitrate hint.
   --  @field Bitrate_Minimum The minimum bitrate hint.
   --  @field Blocksize_0 The short block size.
   --  @field Blocksize_1 The long block size.
   type Identification is record
      Channels        : Natural := 0;
      Sample_Rate     : Natural := 0;
      Bitrate_Maximum : Natural := 0;
      Bitrate_Nominal : Natural := 0;
      Bitrate_Minimum : Natural := 0;
      Blocksize_0     : Natural := 0;
      Blocksize_1     : Natural := 0;
   end record;

   --  Whether Packet starts with the common header of type Kind (§4.2.1): Kind followed by "vorbis".
   function Is_Header (Packet : Byte_Array; Kind : Byte) return Boolean;

   --  Parse an identification header packet.
   procedure Parse_Identification
     (Packet : Byte_Array;
      Bounds : Limits.Limits;
      Ident  : out Identification;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   --  A Vorbis decoder: one stream's setup, the transform tables and the overlap state.
   type Decoder is new Ada.Finalization.Limited_Controlled with private;

   --  Parse the setup header packet for Ident and prepare Item. Status: Ok; Malformed; Unsupported_Feature;
   --  Over_Limit (Max_Decoder_Memory); Out_Of_Memory.
   procedure Parse_Setup
     (Item   : in out Decoder;
      Packet : Byte_Array;
      Ident  : Identification;
      Bounds : Limits.Limits;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code);

   --  Whether Parse_Setup succeeded.
   function Configured (Item : Decoder) return Boolean;

   --  The stream's identification.
   function Ident (Item : Decoder) return Identification;

   --  The block size of an audio packet from its mode (0 when Packet is not a decodable audio packet).
   function Block_Size (Item : Decoder; Packet : Byte_Array) return Natural
     with Pre => Configured (Item);

   --  Forget the overlap: the next packet primes the decoder and returns no samples.
   procedure Reset (Item : in out Decoder);

   --  Decode an audio packet. Frames is the number of finished samples per channel, read with Output.
   --  Status: Ok; Malformed when the packet is ignored (not an audio packet, an invalid mode, an
   --  end-of-packet before the window flags, an undecodable floor book): the overlap state is unchanged.
   procedure Decode_Packet
     (Item   : in out Decoder;
      Packet : Byte_Array;
      Frames : out Natural;
      Diags  : in out Diagnostics.Diagnostic_List;
      Status : out Status_Code)
     with Pre => Configured (Item);

   --  Finished sample Index of Channel from the last Decode_Packet.
   function Output (Item : Decoder; Channel : Positive; Index : Natural) return Long_Float
     with Pre => Configured (Item);

   --  ilog (§9.2.1): the position of the highest set bit, 0 for 0.
   function Ilog (Value : Interfaces.Unsigned_32) return Natural;

   --  float32_unpack (§9.2.2).
   function Float32_Unpack (Value : Interfaces.Unsigned_32) return Long_Float;

   --  lookup1_values (§9.2.3): the greatest R with R ** Dimensions <= Entries.
   function Lookup1_Values (Entries : Natural; Dimensions : Positive) return Natural;

   --  The inverse dB table of floor 1 (§10.1).
   function Inverse_dB (Index : Natural) return Long_Float
     with Pre => Index <= 255;

private

   type Int_Array is array (Natural range <>) of Integer;
   type Int_Access is access Int_Array;
   type Real_Access is access MDCT.Real_Array;

   --  A codebook (§3.2). The decision tree: node 1 is the root; a child above 0 is a node, below 0 the leaf of
   --  entry -child - 1, 0 absent. Values holds Entries * Dimensions scalars for lookup types 1 and 2.
   type Codebook is record
      Dimensions  : Positive := 1;
      Entries     : Natural := 0;
      Lookup_Type : Natural := 0;
      Single      : Integer := -1;     --  the entry of a single-entry codebook, else -1
      Empty       : Boolean := False;  --  no entry is used: some encoders write such books and use none of them
      Zero_Child  : Int_Access;
      One_Child   : Int_Access;
      Values      : Real_Access;
   end record;

   type Codebook_Array is array (Natural range <>) of Codebook;
   type Codebook_Access is access Codebook_Array;

   type Floor_Kind is (Floor_0, Floor_1);

   subtype X_Index is Natural range 0 .. 64;
   type X_Array is array (X_Index) of Integer;

   --  A floor configuration (§6.2.1, §7.2.2). Floor 1's X list is in list order; Sorted holds list indices in
   --  ascending X order; Low and High are the neighbours of §9.2.4 and §9.2.5.
   type Floor is record
      Kind             : Floor_Kind := Floor_1;
      --  Floor 0.
      Order            : Natural := 0;
      Rate             : Natural := 0;
      Bark_Map_Size    : Natural := 0;
      Amplitude_Bits   : Natural := 0;
      Amplitude_Offset : Natural := 0;
      Book_Count       : Natural := 0;
      Books            : Int_Array (0 .. 15) := [others => 0];
      Map_Short        : Int_Access;      --  the bark maps for n = blocksize_0 / 2 and blocksize_1 / 2
      Map_Long         : Int_Access;
      --  Floor 1.
      Partitions       : Natural := 0;
      Partition_Class  : Int_Array (0 .. 30) := [others => 0];
      Class_Dims       : Int_Array (0 .. 15) := [others => 0];
      Class_Subs       : Int_Array (0 .. 15) := [others => 0];
      Class_Master     : Int_Array (0 .. 15) := [others => 0];
      Sub_Books        : Int_Array (0 .. 127) := [others => -1];   --  class * 8 + subclass
      Multiplier       : Natural := 1;
      Values           : Natural := 0;
      X_List           : X_Array := [others => 0];
      Sorted           : X_Array := [others => 0];
      Low              : X_Array := [others => 0];
      High             : X_Array := [others => 0];
   end record;

   type Floor_Array is array (Natural range <>) of Floor;
   type Floor_Access is access Floor_Array;

   --  A residue configuration (§8.6.1); Books holds class * 8 + pass, the book or -1.
   type Residue is record
      Kind            : Natural := 0;
      Begin_At        : Natural := 0;
      End_At          : Natural := 0;
      Partition_Size  : Positive := 1;
      Classifications : Positive := 1;
      Classbook       : Natural := 0;
      Books           : Int_Array (0 .. 511) := [others => -1];
   end record;

   type Residue_Array is array (Natural range <>) of Residue;
   type Residue_Access is access Residue_Array;

   --  A mapping (§4.2.4): coupling steps, the submap of each channel and each submap's floor and residue.
   type Mapping is record
      Submaps   : Positive := 1;
      Steps     : Natural := 0;
      Magnitude : Int_Array (0 .. 255) := [others => 0];
      Angle     : Int_Array (0 .. 255) := [others => 0];
      Mux       : Int_Array (0 .. 254) := [others => 0];
      Floors    : Int_Array (0 .. 15) := [others => 0];
      Residues  : Int_Array (0 .. 15) := [others => 0];
   end record;

   type Mapping_Array is array (Natural range <>) of Mapping;
   type Mapping_Access is access Mapping_Array;

   --  A mode (§4.2.4).
   type Mode is record
      Long    : Boolean := False;
      Mapping : Natural := 0;
   end record;

   type Mode_Array is array (0 .. 63) of Mode;

   type Decoder is new Ada.Finalization.Limited_Controlled with record
      Ready       : Boolean := False;
      Id          : Identification;
      Books       : Codebook_Access;
      Floors      : Floor_Access;
      Residues    : Residue_Access;
      Mappings    : Mapping_Access;
      Modes       : Mode_Array;
      Mode_Count  : Natural := 0;
      Mode_Bits   : Natural := 0;
      Short_Plan  : MDCT.Plan;
      Long_Plan   : MDCT.Plan;
      Half        : Natural := 0;          --  blocksize_1 / 2: the stride of the per-channel arrays
      Spectrum    : Real_Access;           --  channels * Half
      Time        : Real_Access;           --  blocksize_1
      Previous    : Real_Access;           --  channels * Half: the windowed right half of the previous block
      Finished    : Real_Access;           --  channels * Half: the output, and residue 2 scratch
      Curve       : Real_Access;           --  Half
      Classes     : Int_Access;            --  residue classifications
      Class_Room  : Natural := 0;          --  classifications per vector
      Coefs       : Real_Access;           --  floor 0 coefficients, channels * Coef_Room
      Coef_Room   : Natural := 0;
      Unused      : Int_Access;            --  per channel: 1 when the floor is unused
      Amplitude   : Int_Access;            --  per channel, floor 0
      Final_Y     : Int_Access;            --  per channel * 65, floor 1
      Step2       : Int_Access;            --  per channel * 65, floor 1
      Primed      : Boolean := False;
      Prev_Size   : Natural := 0;
      Out_Frames  : Natural := 0;
   end record;

   overriding procedure Finalize (Item : in out Decoder);

   function Configured (Item : Decoder) return Boolean is (Item.Ready);

   function Ident (Item : Decoder) return Identification is (Item.Id);

end Audiolib.Internal.Vorbis;
