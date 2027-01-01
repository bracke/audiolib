with Audiolib.Descriptions;

--  AAC where it is left out (MEDIA_PATENTED_FORMATS=disabled): what the readers and decoders use of the package of this
--  name in src/patented. No configuration can be parsed, and so no decoder is ever started.
package Audiolib.Internal.AAC is

   use type Byte_Offset;

   Frame_Length     : constant := 1_024;
   Max_ADTS_Frame   : constant := 8_191;
   ADTS_Header_Bytes : constant := 7;

   type Problem is (No_Problem, Truncated, Left_Out);
   subtype Unsupported_Problem is Problem range Left_Out .. Left_Out;

   type Profile_Kind is (Main, Low_Complexity, Scalable_Rate, Long_Term);
   type Presence is (Unknown, Present);

   type Configuration is record
      Sample_Rate      : Natural := 0;
      Channels         : Channel_Count := 0;
      Positions        : Descriptions.Position_Array := [others => Descriptions.Unassigned];
      Layout_Known     : Boolean := False;
      Band_Replication : Presence := Unknown;
      Unified          : Boolean := False;
   end record;

   type ADTS_Header is record
      Header_Bytes : Natural := 0;
      Frame_Bytes  : Natural := 0;
      Blocks       : Positive := 1;
   end record;

   function Output_Rate (Config : Configuration) return Natural is (Config.Sample_Rate);
   function Output_Channels (Config : Configuration) return Natural is (Config.Channels);
   function Output_Length (Config : Configuration) return Positive is (if Config.Unified then 1 else Frame_Length);
   function Latency (Config : Configuration) return Natural is (if Config.Unified then 1 else 0);
   function History (Config : Configuration) return Positive is (if Config.Unified then 2 else 1);
   function Alignment (Config : Configuration) return Positive is (if Config.Unified then 2 else 1);
   function Announced (Data : Byte_Array; Config : Configuration) return Byte_Array is
     (if Config.Unified then Data (Data'First .. Data'First - 1) else Data);
   function Independent (Config : Configuration; First : Byte) return Boolean is
     (not Config.Unified and then First'Valid);

   --  Problem is always Left_Out.
   procedure Parse_Configuration (Data : Byte_Array; Config : out Configuration; Result : out Problem);
   procedure Make_Configuration
     (Sample_Rate : Natural; Channel_Configuration : Natural; Config : out Configuration; Result : out Problem);
   procedure Configuration_Of (Header : ADTS_Header; Config : out Configuration; Result : out Problem);
   procedure Adopt_Layout
     (Data : Byte_Array; From : Byte_Offset; Config : in out Configuration; Result : out Problem);

   --  Valid is always False.
   procedure Parse_ADTS (Data : Byte_Array; From : Byte_Offset; Header : out ADTS_Header; Valid : out Boolean);
   function Same_Stream (Left, Right : ADTS_Header) return Boolean is (Left = Right);

   procedure Adopt_Rate (Config : in out Configuration; Stated : Natural) is null;
   procedure Examine (Config : in out Configuration; Data : Byte_Array; From : Byte_Offset) is null;

   type Decoder is tagged limited null record;

   --  Result is always Left_Out.
   procedure Decode_Block
     (Item : in out Decoder; Data : Byte_Array; From : Byte_Offset; Next : out Byte_Offset; Result : out Problem);
   function Sample (Item : Decoder; Channel : Positive; Frame : Natural) return Long_Float is (0.0);
   function Band_Replication_Seen (Item : Decoder) return Boolean is (False);
   procedure Reset (Item : in out Decoder) is null;

end Audiolib.Internal.AAC;
