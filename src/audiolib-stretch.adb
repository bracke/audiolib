package body Audiolib.Stretch is
   procedure Configure (Item : in out Stretcher; Rate : Positive; Channels : Channel_Count;
                        Speed : Speed_Range; Preserve_Pitch : Boolean := True) is
   begin
      Item.Engine.Configure (Rate, Channels, Speed, Preserve_Pitch);
   end Configure;

   procedure Reset (Item : in out Stretcher) is
   begin
      Item.Engine.Reset;
   end Reset;

   function Channels (Item : Stretcher) return Channel_Count is (Item.Engine.Channels);

   procedure Push (Item : in out Stretcher; Input : Buffers.Buffer) is
   begin
      Item.Engine.Push (Input);
   end Push;

   procedure Finish (Item : in out Stretcher) is
   begin
      Item.Engine.Finish;
   end Finish;

   procedure Pull (Item : in out Stretcher; Output : in out Buffers.Buffer; Max_Frames : Positive) is
   begin
      Item.Engine.Pull (Output, Max_Frames);
   end Pull;
end Audiolib.Stretch;
