with Ada.Containers.Vectors;
with Audiolib.Buffers;
with Audiolib.Decoders;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Limits;
with Audiolib.Readers;

--  What the tests of DTS and DTS-HD share.
package Audiolib.Testing.DTS_Support is

   package DG renames Audiolib.Diagnostics;
   package Desc renames Audiolib.Descriptions;

   package Float_Vectors is new Ada.Containers.Vectors (Natural, Long_Float);
   type Channel_Floats is array (1 .. 12) of Float_Vectors.Vector;

   function Count (Item : Float_Vectors.Vector) return Natural is (Natural (Float_Vectors.Length (Item)));

   function Image (V : Long_Float) return String is (Long_Float'Image (V));

   No_Bytes : constant Byte_Array := [1 .. 0 => 0];

   --  The path of a file of the tests, from the repository or from tests/.
   function In_Tests (Path : String) return String;

   function Load (Path : String) return Byte_Array;

   --  Little-endian 32-bit float number Index of Data.
   function F32 (Data : Byte_Array; Index : Natural) return Long_Float;

   --  Add the samples of B, where integers become fractions of full scale.
   procedure Append (B : Audiolib.Buffers.Buffer; To : in out Channel_Floats);

   --  Add the diagnostics of the last operation to To.
   procedure Collect (List : DG.Diagnostic_List; To : in out DG.Diagnostic_List);

   --  Read R to its end; Diags gets the diagnostics of every read.
   procedure Drain (R : in out Audiolib.Readers.Reader; Samples : in out Channel_Floats; Status : out Status_Code;
                    Diags : in out DG.Diagnostic_List; Step : Positive := 4_096);

   --  Read Data to its end.
   procedure Decode (Data : Byte_Array; Samples : out Channel_Floats; Status : out Status_Code;
                     Diags : out DG.Diagnostic_List; Step : Positive := 4_096);

   function Same (A, B : Channel_Floats; Channels : Positive; Skip : Natural := 0) return Boolean is
     (Count (A (1)) + Skip = Count (B (1))
      and then (for all C in 1 .. Channels =>
                  (for all N in 0 .. Count (A (C)) - 1 => A (C) (N) = B (C) (N + Skip))));

   --  Configure Dec for packets; Status is that of the failing step.
   procedure Setup (Dec : in out Audiolib.Decoders.Decoder; Config_Data : Byte_Array; Status : out Status_Code;
                    Diags : out DG.Diagnostic_List; Id : String := "A_DTS"; Rate, Channels : Natural := 0;
                    Bounds : Audiolib.Limits.Limits := Audiolib.Limits.Default);

   --  The channel of the description written K-th in channel mask order (FFmpeg's order), or K.
   function Mask_Order (Info : Desc.Description; K : Positive) return Positive;

   --  A DTS-HD file with Data in its stream chunk.
   function DTS_HD (Data : Byte_Array; Named : String := "STRMDATA") return Byte_Array;

end Audiolib.Testing.DTS_Support;
