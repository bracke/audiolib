with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Unchecked_Conversion;
with Interfaces;

package body Audiolib.Testing.DTS_Support is

   use Interfaces;
   use type Byte_Offset;
   use type Byte_Array;
   use type Audiolib.Descriptions.Speaker_Position;

   function In_Tests (Path : String) return String is
     (if Ada.Directories.Exists (Path) then Path else Path (Path'First + 6 .. Path'Last));

   function Load (Path : String) return Byte_Array is
      use Ada.Streams.Stream_IO;
      File : File_Type;
   begin
      Open (File, In_File, Path);
      declare
         Result : Byte_Array (1 .. Byte_Offset (Size (File)));
         Last   : Byte_Offset;
      begin
         Read (File, Result, Last);
         Close (File);
         return Result (1 .. Last);
      end;
   end Load;

   function To_Float is new Ada.Unchecked_Conversion (Unsigned_32, IEEE_Float_32);

   function F32 (Data : Byte_Array; Index : Natural) return Long_Float is
     (declare
        P : constant Byte_Offset := Data'First + Byte_Offset (4 * Index);
      begin
        Long_Float (To_Float (Unsigned_32 (Data (P)) or Shift_Left (Unsigned_32 (Data (P + 1)), 8)
                              or Shift_Left (Unsigned_32 (Data (P + 2)), 16)
                              or Shift_Left (Unsigned_32 (Data (P + 3)), 24))));

   procedure Append (B : Audiolib.Buffers.Buffer; To : in out Channel_Floats) is
   begin
      for C in 1 .. B.Channels loop
         for N in 0 .. B.Frames - 1 loop
            To (C).Append (B.Normalised_Sample (C, N));
         end loop;
      end loop;
   end Append;

   procedure Collect (List : DG.Diagnostic_List; To : in out DG.Diagnostic_List) is
   begin
      for K in 1 .. List.Count loop
         DG.Add (To, List.Items (K).Code, List.Items (K).Severity, DG.Detail_Text (List.Items (K)));
      end loop;
   end Collect;

   procedure Drain (R : in out Audiolib.Readers.Reader; Samples : in out Channel_Floats; Status : out Status_Code;
                    Diags : in out DG.Diagnostic_List; Step : Positive := 4_096) is
      B : Audiolib.Buffers.Buffer;
   begin
      loop
         R.Read (B, Step, Status);
         Collect (R.Diagnostics, Diags);
         exit when Status /= Ok;
         Append (B, Samples);
      end loop;
   end Drain;

   procedure Decode (Data : Byte_Array; Samples : out Channel_Floats; Status : out Status_Code;
                     Diags : out DG.Diagnostic_List; Step : Positive := 4_096) is
      R : Audiolib.Readers.Reader;
   begin
      Samples := [others => Float_Vectors.Empty_Vector];
      R.Open_Memory (Data, Status);
      Diags := R.Diagnostics;
      if Status = Ok then
         Drain (R, Samples, Status, Diags, Step);
      end if;
   end Decode;

   procedure Setup (Dec : in out Audiolib.Decoders.Decoder; Config_Data : Byte_Array; Status : out Status_Code;
                    Diags : out DG.Diagnostic_List; Id : String := "A_DTS"; Rate, Channels : Natural := 0;
                    Bounds : Audiolib.Limits.Limits := Audiolib.Limits.Default)
   is
      Config : Audiolib.Decoders.Configuration;
   begin
      Audiolib.Decoders.From_Container (Id, Config_Data, Rate, Channels, 16, Config, Diags, Status);
      if Status = Ok then
         Dec.Configure (Config, Status, Bounds);
         if Diags.Count = 0 then
            Diags := Dec.Diagnostics;
         end if;
      end if;
   end Setup;

   function Mask_Order (Info : Desc.Description; K : Positive) return Positive is
      Seen : Natural := 0;
   begin
      if Info.Positions (1) = Desc.Unassigned then
         return K;       --  two programmes, and the low frequency channel last
      end if;
      for Position in Desc.Speaker_Position range Desc.Front_Left .. Desc.Top_Back_Right loop
         for C in 1 .. Info.Channels loop
            if Info.Positions (C) = Position then
               Seen := Seen + 1;
               if Seen = K then
                  return C;
               end if;
            end if;
         end loop;
      end loop;
      return K;
   end Mask_Order;

   function DTS_HD (Data : Byte_Array; Named : String := "STRMDATA") return Byte_Array is
      function Tag (Text : String) return Byte_Array is
        ([for K in 1 .. Byte_Offset (Text'Length) => Character'Pos (Text (Text'First + Natural (K) - 1))]);
      function Size (Value : Natural) return Byte_Array is
        ([0, 0, 0, 0, Byte (Value / 2 ** 24), Byte (Value / 2 ** 16 mod 256), Byte (Value / 256 mod 256),
          Byte (Value mod 256)]);
   begin
      return Tag ("DTSHDHDR") & Size (30) & Byte_Array'([1 .. 30 => 1]) & Tag (Named) & Size (Data'Length) & Data
        & Tag ("BLACKOUT") & Size (500) & Byte_Array'([1 .. 500 => 16#7F#]);
   end DTS_HD;

end Audiolib.Testing.DTS_Support;
