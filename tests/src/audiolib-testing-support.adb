with Ada.Directories;
with Ada.Streams.Stream_IO;
with Ada.Strings.Unbounded;
with AUnit.Assertions;
with Audiolib.Descriptions;
with Audiolib.Readers;

package body Audiolib.Testing.Support is

   use type Byte_Offset;
   use type Audiolib.Descriptions.Sample_Kind;

   procedure Check (Condition : Boolean; Message : String) is
   begin
      AUnit.Assertions.Assert (Condition, Message);
   end Check;

   procedure Check_Status (Got, Want : Status_Code; Message : String) is
   begin
      AUnit.Assertions.Assert (Got = Want, Message & ": got " & Status_Image (Got) & ", want " & Status_Image (Want));
   end Check_Status;

   procedure Check_Equal (Got, Want : Long_Long_Integer; Message : String) is
   begin
      AUnit.Assertions.Assert (Got = Want, Message & ": got" & Got'Image & ", want" & Want'Image);
   end Check_Equal;

   procedure Check_Diagnostic
     (List : Audiolib.Diagnostics.Diagnostic_List; Code : Audiolib.Diagnostics.Diagnostic_Code; Message : String)
   is
      Seen : Ada.Strings.Unbounded.Unbounded_String;
      use Ada.Strings.Unbounded;
   begin
      for I in 1 .. List.Count loop
         Append (Seen, " " & Audiolib.Diagnostics.Code_Image (List.Items (I).Code));
      end loop;
      AUnit.Assertions.Assert (Audiolib.Diagnostics.Contains (List, Code),
                               Message & ": want " & Audiolib.Diagnostics.Code_Image (Code) & ", have"
                               & To_String (Seen));
   end Check_Diagnostic;

   overriding procedure Read_At
     (Item   : in out Scripted_Source;
      Offset : Byte_Count;
      Into   : out Byte_Array;
      Last   : out Byte_Offset;
      Status : out Status_Code) is
   begin
      Item.Calls := Item.Calls + 1;
      Last := Into'First - 1;
      if Item.Fail_At_Call /= 0 and then Item.Calls >= Item.Fail_At_Call then
         Status := Io_Error;
         return;
      end if;
      Status := Ok;
      if Offset >= Byte_Count (Item.Length) or else Into'Length = 0 then
         return;
      end if;
      declare
         Count : constant Byte_Offset :=
           Byte_Offset'Min (Item.Length - Byte_Offset (Offset), Into'Length);
      begin
         Into (Into'First .. Into'First + Count - 1) :=
           Item.Data (Byte_Offset (Offset) + 1 .. Byte_Offset (Offset) + Count);
         Last := Into'First + Count - 1;
      end;
   end Read_At;

   procedure Read_All
     (Data   : Byte_Array;
      Block  : Positive;
      Into   : in out Audiolib.Buffers.Buffer;
      Status : out Status_Code)
   is
      R     : Audiolib.Readers.Reader;
      Part  : Audiolib.Buffers.Buffer;
      Total : Natural := 0;
      S     : Status_Code;
   begin
      R.Open_Memory (Data, Status);
      if Status /= Ok then
         return;
      end if;
      declare
         Info : constant Audiolib.Descriptions.Description := R.Description;
      begin
         Into.Prepare (Info.Channels, Natural (Info.Total_Frames), Info.Kind,
                       (if Info.Kind = Audiolib.Descriptions.Integer_Samples then Info.Bits_Per_Sample else 0), S);
         loop
            R.Read (Part, Block, S);
            exit when S /= Ok;
            for C in 1 .. Info.Channels loop
               if Info.Kind = Audiolib.Descriptions.Integer_Samples then
                  declare
                     Samples : Audiolib.Buffers.Integer_Samples (0 .. Part.Frames - 1);
                  begin
                     Part.Get (C, Samples);
                     Into.Put (C, Total, Samples);
                  end;
               else
                  declare
                     Samples : Audiolib.Buffers.Float_Samples (0 .. Part.Frames - 1);
                  begin
                     Part.Get (C, Samples);
                     Into.Put (C, Total, Samples);
                  end;
               end if;
            end loop;
            Total := Total + Part.Frames;
         end loop;
         Into.Set_Frames (Total);
         Status := (if S = End_Of_Stream then Ok else S);
      end;
   end Read_All;

   procedure Write_File (Path : String; Data : Byte_Array) is
      File : Ada.Streams.Stream_IO.File_Type;
   begin
      Ada.Streams.Stream_IO.Create (File, Ada.Streams.Stream_IO.Out_File, Path);
      Ada.Streams.Stream_IO.Write (File, Data);
      Ada.Streams.Stream_IO.Close (File);
   end Write_File;

   function Scratch_Path (Name : String) return String is
      Dir : constant String := "artifacts";
   begin
      if not Ada.Directories.Exists (Dir) then
         Ada.Directories.Create_Path (Dir);
      end if;
      return Dir & "/" & Name;
   end Scratch_Path;

end Audiolib.Testing.Support;
