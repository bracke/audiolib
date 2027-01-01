package body Audiolib.Internal.AAC is

   procedure Parse_Configuration (Data : Byte_Array; Config : out Configuration; Result : out Problem) is
      pragma Unreferenced (Data);
   begin
      Config := (others => <>);
      Result := Left_Out;
   end Parse_Configuration;

   procedure Make_Configuration
     (Sample_Rate : Natural; Channel_Configuration : Natural; Config : out Configuration; Result : out Problem)
   is
      pragma Unreferenced (Sample_Rate, Channel_Configuration);
   begin
      Config := (others => <>);
      Result := Left_Out;
   end Make_Configuration;

   procedure Configuration_Of (Header : ADTS_Header; Config : out Configuration; Result : out Problem) is
      pragma Unreferenced (Header);
   begin
      Config := (others => <>);
      Result := Left_Out;
   end Configuration_Of;

   procedure Adopt_Layout
     (Data : Byte_Array; From : Byte_Offset; Config : in out Configuration; Result : out Problem)
   is
      pragma Unreferenced (Data, From, Config);
   begin
      Result := Left_Out;
   end Adopt_Layout;

   procedure Parse_ADTS (Data : Byte_Array; From : Byte_Offset; Header : out ADTS_Header; Valid : out Boolean) is
      pragma Unreferenced (Data, From);
   begin
      Header := (others => <>);
      Valid := False;
   end Parse_ADTS;

   procedure Decode_Block
     (Item : in out Decoder; Data : Byte_Array; From : Byte_Offset; Next : out Byte_Offset; Result : out Problem)
   is
      pragma Unreferenced (Item, Data);
   begin
      Next := From;
      Result := Left_Out;
   end Decode_Block;

end Audiolib.Internal.AAC;
