with Audiolib.Buffers;
with Audiolib.Diagnostics;
with Audiolib.PCM_Layouts;

--  Conversion of stored PCM frames to buffer samples.
package Audiolib.Internal.PCM is

   --  Decode Frames whole frames of Channels channels from Data (Data'Length = Frames * Channels *
   --  Sample_Bytes) into Into from frame At_Frame. Into has been prepared for the layout's sample kind with
   --  Decoded_Bits bits (or float). Non-finite floats become 0.0 and nonzero padding bits are dropped, each
   --  reported once per call as a warning.
   procedure Decode
     (Layout   : Audiolib.PCM_Layouts.Layout;
      Channels : Channel_Count;
      Data     : Byte_Array;
      Into     : in out Buffers.Buffer;
      At_Frame : Natural;
      Diags    : in out Diagnostics.Diagnostic_List)
     with Pre => Audiolib.PCM_Layouts.Valid (Layout) and then Channels >= 1;

end Audiolib.Internal.PCM;
