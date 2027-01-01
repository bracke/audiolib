with Audiolib.Internal.DTS;
with Audiolib.Internal.DTS_Assets;
with Audiolib.Internal.DTS_Fixed;
with Audiolib.Internal.DTS_Speakers;

--  The lossless part of DTS-HD where it is left out (MEDIA_PATENTED_FORMATS=disabled): Parse finds none that it can
--  read, and so the core of a frame is played.
package Audiolib.Internal.DTS_Lossless is

   type Problem is (No_Problem, Waiting, No_Room, Left_Out);
   subtype Unsupported_Problem is Problem range Left_Out .. Left_Out;

   --  A sentence for a problem.
   function Image (Item : Problem) return String is
     (if Item = Left_Out then "lossless DTS-HD sound is not part of this build of audiolib" else "");

   type Decoder is tagged limited null record;

   procedure Prepare (Item : in out Decoder; Room : Byte_Count) is null;
   procedure Leave_Heights (Item : in out Decoder; Leave : Boolean) is null;
   procedure Reset (Item : in out Decoder) is null;

   --  Result is always Left_Out.
   procedure Parse (Item : in out Decoder; Data : Byte_Array; Asset : DTS_Assets.Asset; Result : out Problem);

   function Needs_Core (Item : Decoder) return Boolean is (False);
   function Core_Rate (Item : Decoder) return Natural is (0);

   procedure Finish
     (Item : in out Decoder; Core : DTS.Decoder; With_Core, Approximate : Boolean; Result : out Problem);

   --  No frame.
   function Damaged (Item : Decoder) return Boolean is (False);
   function Layout (Item : Decoder) return DTS_Speakers.Channel_Layout is (others => <>);
   function Sample_Rate (Item : Decoder) return Natural is (0);
   function Frames (Item : Decoder) return Natural is (0);
   function Bits (Item : Decoder) return Positive is (16);
   function Sample (Item : Decoder; Channel : Positive; Frame : Natural) return DTS_Fixed.Number is (0);

end Audiolib.Internal.DTS_Lossless;
