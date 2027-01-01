with Interfaces;
with Audiolib.Internal.MDCT;
with Audiolib.Internal.USAC_Bits;

--  The frequency domain tools of Unified Speech and Audio Coding: the bands, the context-based arithmetic coder of
--  the spectral lines, noise filling, temporal noise shaping and complex stereo prediction.
package Audiolib.Internal.USAC_Spectrum is

   subtype Real_Array is MDCT.Real_Array;

   --  The spectral lines of a frame at most, and the line pairs.
   Max_Lines : constant := 1_024;
   Max_Pairs : constant := Max_Lines / 2;

   subtype Frame_Lines is Positive range 768 .. Max_Lines
     with Static_Predicate => Frame_Lines in 768 | 1_024;

   --  The bands of a window: band B is lines Ends (B - 1) .. Ends (B) - 1, where Ends (0) is 0.
   Max_Bands : constant := 51;
   type End_List is array (0 .. Max_Bands) of Natural range 0 .. Max_Lines;
   type Band_Layout is record
      Count         : Natural range 0 .. Max_Bands := 0;
      Shaping_Limit : Natural range 0 .. Max_Bands := 0;   --  the bands temporal noise shaping may reach
      Ends          : End_List := [others => 0];
   end record;

   --  The bands of long and of short windows for a core of Lines lines at Rate.
   procedure Make_Bands (Rate : Positive; Lines : Frame_Lines; Long, Short : out Band_Layout);

   --  The windows of a frame. A frame of short ones has eight, in one to eight groups with common scale factors.
   type Window_Kind is (Long, Long_Start, Eight_Short, Long_Stop, Stop_Start);
   type Window_Shape is (Sine, Kaiser);
   subtype Window_Index is Natural range 0 .. 7;
   subtype Group_Index is Positive range 1 .. 8;
   type Group_Sizes is array (Group_Index) of Natural range 0 .. 8;
   type Window_Layout is record
      Kind   : Window_Kind := Long;
      Shape  : Window_Shape := Sine;
      Groups : Group_Index := 1;
      Sizes  : Group_Sizes := [1, others => 0];
      Bands  : Natural range 0 .. Max_Bands := 0;   --  the bands with scale factors
   end record;

   --  The windows, and the lines of each.
   function Windows (Item : Window_Layout) return Positive is (if Item.Kind = Eight_Short then 8 else 1);

   --  Read what individual channels say of their windows. Long_Bands and Short_Bands bound the band count.
   procedure Read_Layout
     (Bits        : in out USAC_Bits.Reader;
      Data        : Byte_Array;
      Long_Bands  : Natural;
      Short_Bands : Natural;
      Result      : out Window_Layout;
      Valid       : out Boolean);

   --  The kind a start window becomes after a window that ends in a short slope.
   function Following (Kind, Previous : Window_Kind) return Window_Kind is
     (if Kind = Long_Start and then Previous in Long_Start | Eight_Short | Stop_Start then Stop_Start else Kind);

   --  One scale factor for each band of each group.
   type Scale_Table is array (Group_Index, 1 .. Max_Bands) of Integer range -255 .. 511;

   --  What the arithmetic coder remembers of the window before: the size of its pairs, 0 .. 15.
   subtype Magnitude is Natural range 0 .. 15;
   type Magnitude_List is array (Integer range -3 .. Max_Pairs) of Magnitude;
   type Coder_Context is record
      Lines : Positive range 1 .. Max_Lines := Max_Lines;
      Sizes : Magnitude_List := [others => 0];
   end record;

   --  Quantized lines, in one or eight windows.
   type Level_List is array (Natural range <>) of Integer;

   --  The largest magnitude of a quantized line; damaged data may code larger ones, which are refused.
   Max_Level : constant := 2 ** 22;

   --  Prepare Context for windows of Lines lines: forgotten when Reset, otherwise stretched to that size.
   procedure Fit (Context : in out Coder_Context; Lines : Positive; Reset : Boolean)
     with Pre => Lines mod 2 = 0 and then Lines <= Max_Lines;

   --  Decode one window of Context.Lines lines into Levels, of which only the first Coded can differ from zero.
   procedure Read_Window
     (Bits    : in out USAC_Bits.Reader;
      Data    : Byte_Array;
      Context : in out Coder_Context;
      Coded   : Natural;
      Levels  : out Level_List;
      Valid   : out Boolean)
     with Pre => Levels'Length = Context.Lines and then Coded <= Context.Lines and then Coded mod 2 = 0;

   --  The random signs of filled lines.
   First_Seed  : constant Interfaces.Unsigned_32 := 16#3039#;
   Second_Seed : constant Interfaces.Unsigned_32 := 16#10932#;
   function Random_Sign (Seed : in out Interfaces.Unsigned_32) return Long_Float with Inline;

   --  Scale quantized lines and fill the empty ones with noise when Filled. Level and Offset describe the noise.
   procedure Scale_Lines
     (Layout : Window_Layout;
      Bands  : Band_Layout;
      Size   : Positive;
      Levels : Level_List;
      Scales : Scale_Table;
      Filled : Boolean;
      Level  : Natural;
      Offset : Natural;
      Seed   : in out Interfaces.Unsigned_32;
      Lines  : out Real_Array)
     with Pre => Levels'First = 0 and then Lines'First = 0 and then Levels'Length = Lines'Length
                 and then Levels'Length = Size * Windows (Layout) and then Level <= 7 and then Offset <= 31;

   --  Temporal noise shaping: up to three filters in a long window, one in a short one.
   Max_Order : constant := 15;
   type Coefficient_List is array (1 .. Max_Order) of Long_Float;
   type Shaping_Filter is record
      Low, High : Natural range 0 .. Max_Bands := 0;   --  the bands after Low up to High
      Order     : Natural range 0 .. Max_Order := 0;
      Downward  : Boolean := False;
      Taps      : Coefficient_List := [others => 0.0];
   end record;
   type Filter_List is array (Window_Index, 1 .. 3) of Shaping_Filter;
   type Shaping is record
      Used    : Boolean := False;
      Filters : Filter_List;
   end record;

   --  Read the filters of a frame.
   procedure Read_Shaping
     (Bits   : in out USAC_Bits.Reader;
      Data   : Byte_Array;
      Layout : Window_Layout;
      Bands  : Band_Layout;
      Result : out Shaping);

   --  Apply them.
   procedure Shape
     (Item : Shaping; Layout : Window_Layout; Bands : Band_Layout; Size : Positive; Lines : in out Real_Array)
     with Pre => Lines'First = 0 and then Lines'Length = Size * Windows (Layout);

   --  Which bands of a pair are coded together, and the prediction of the difference (or the sum) from the other.
   type Stereo_Kind is (Apart, Some_Together, All_Together, Predicted);
   type Band_Flags is array (Group_Index, 1 .. Max_Bands) of Boolean;
   type Factor_Table is array (Group_Index, 1 .. Max_Bands) of Integer range -8_192 .. 8_191;
   type Earlier_Factors is array (1 .. Max_Bands) of Integer range -8_192 .. 8_191;
   type Stereo is record
      Kind       : Stereo_Kind := Apart;
      Bands      : Natural range 0 .. Max_Bands := 0;
      Together   : Band_Flags := [others => [others => False]];
      Real_Part  : Factor_Table := [others => [others => 0]];
      Imaginary  : Factor_Table := [others => [others => 0]];
      From_Sides : Boolean := False;   --  the first channel holds the difference, and predicts the sum
      Quadrature : Boolean := False;   --  the imaginary part is used
      Previous   : Boolean := False;   --  the window before helps to estimate it
   end record;

   --  Read the flags of a pair, and with Predict what prediction needs. Last holds the factors of the frame before.
   procedure Read_Stereo
     (Bits        : in out USAC_Bits.Reader;
      Data        : Byte_Array;
      Layout      : Window_Layout;
      Bands       : Natural;
      Independent : Boolean;
      Predict     : Boolean;
      Last_Real   : in out Earlier_Factors;
      Last_Other  : in out Earlier_Factors;
      Result      : out Stereo;
      Valid       : out Boolean)
     with Pre => Bands <= Max_Bands;

   --  Turn the two coded spectra into left and right. Before is the downmix spectrum of the window before, and
   --  Before_Shape the shape of its second slope.
   procedure Join
     (Item         : Stereo;
      Layout       : Window_Layout;
      Bands        : Band_Layout;
      Size         : Positive;
      Before       : Real_Array;
      Before_Shape : Window_Shape;
      Left, Right  : in out Real_Array)
     with Pre => Left'First = 0 and then Right'First = 0 and then Left'Length = Right'Length
                 and then Left'Length = Size * Windows (Layout) and then Before'First = 0
                 and then Before'Length >= Size;

end Audiolib.Internal.USAC_Spectrum;
