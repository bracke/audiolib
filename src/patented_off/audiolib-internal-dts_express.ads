with Audiolib.Internal.DTS_Assets;
with Audiolib.Internal.DTS_Speakers;

--  DTS Express where it is left out (MEDIA_PATENTED_FORMATS=disabled): every frame is refused.
package Audiolib.Internal.DTS_Express is

   type Problem is (No_Problem, Left_Out);
   subtype Unsupported_Problem is Problem range Left_Out .. Left_Out;

   --  A sentence for a problem.
   function Image (Item : Problem) return String is
     (if Item = Left_Out then "DTS Express is not part of this build of audiolib" else "");

   type Decoder is tagged limited null record;

   function Memory return Byte_Count is (0);
   procedure Prepare (Item : in out Decoder) is null;
   function Initialized (Item : Decoder) return Boolean is (True);
   procedure Reset (Item : in out Decoder) is null;

   --  Result is always Left_Out.
   procedure Decode_Frame
     (Item : in out Decoder; Data : Byte_Array; Place : DTS_Assets.Extent; Result : out Problem);

   --  No frame.
   function Layout (Item : Decoder) return DTS_Speakers.Channel_Layout is (others => <>);
   function Sample_Rate (Item : Decoder) return Natural is (0);
   function Frames (Item : Decoder) return Natural is (0);
   function Sample (Item : Decoder; Channel : Positive; Frame : Natural) return Long_Float is (0.0);

end Audiolib.Internal.DTS_Express;
