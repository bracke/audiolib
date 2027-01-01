package body Audiolib.Internal.Encoders.Opus is

   overriding function Setup (Item : Opus_Encoder) return Byte_Array is ([1 .. 0 => 0]);

end Audiolib.Internal.Encoders.Opus;
