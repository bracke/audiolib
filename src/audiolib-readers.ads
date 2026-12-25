with Audiolib.Buffers;
with Audiolib.Descriptions;
with Audiolib.Diagnostics;
with Audiolib.Limits;
with Audiolib.Sources;
private with Ada.Finalization;
private with Audiolib.Internal.Containers;

package Audiolib.Readers is

   --  @summary
   --  Reading audio files: open, describe, read decoded frames and seek to exact frames.
   --  @description
   --  A Reader detects the container of a source, parses its headers within the limits and describes the
   --  stream. Read then delivers decoded frames in order, at most Max_Frames (and at most Max_Block_Frames)
   --  per call; End_Of_Stream with an empty buffer follows the last frame. Seek moves to an exact frame, so
   --  that the next Read starts there. Diagnostics holds the diagnostics of the last operation only. A
   --  failed Open leaves the reader closed; a failed Read or Seek leaves it open at an unchanged or
   --  documented position.
   --
   --  A reader opened on a caller's source (Open) does not own it: the caller keeps it alive and unused
   --  until Close. Open_File and Open_Memory make the reader own its source.

   --  A reader.
   type Reader is tagged limited private;

   --  Open a stream on a caller's source.
   --  @param Item The reader; an open reader is closed first.
   --  @param Source The source, kept alive by the caller until Close.
   --  @param Status Ok; Unknown_Format, an unsupported status, a damage status, Over_Limit, Io_Error, or
   --  Invalid_Argument for an invalid limit set.
   --  @param Bounds The limits.
   procedure Open
     (Item   : in out Reader;
      Source : not null Sources.Source_Access;
      Status : out Status_Code;
      Bounds : Limits.Limits := Limits.Default);

   --  Open a file.
   --  @param Item The reader.
   --  @param Name The file name.
   --  @param Status As for Open; Io_Error when the file cannot be opened.
   --  @param Bounds The limits.
   procedure Open_File
     (Item   : in out Reader;
      Name   : String;
      Status : out Status_Code;
      Bounds : Limits.Limits := Limits.Default);

   --  Open a copy of bytes in memory.
   --  @param Item The reader.
   --  @param Data The bytes.
   --  @param Status As for Open.
   --  @param Bounds The limits.
   procedure Open_Memory
     (Item   : in out Reader;
      Data   : Byte_Array;
      Status : out Status_Code;
      Bounds : Limits.Limits := Limits.Default);

   --  Whether a stream is open.
   --  @param Item The reader.
   --  @return True after a successful open and before Close.
   function Is_Open (Item : Reader) return Boolean;

   --  The description of the open stream; after a failed open, as much as was parsed (container, codec,
   --  rate and channels when known).
   --  @param Item The reader.
   --  @return The description.
   function Description (Item : Reader) return Descriptions.Description;

   --  Decode the next frames.
   --  @param Item The reader.
   --  @param Into The buffer, refilled with 1 .. Max_Frames frames.
   --  @param Max_Frames The most frames wanted.
   --  @param Status Ok; End_Of_Stream (Into empty) after the last frame; a damage status (Into holds the frames
   --  decoded before the damage, possibly none); Integrity_Error when a checksum failed (Into holds the
   --  decoded frames); Invalid_State when no stream is open.
   procedure Read
     (Item       : in out Reader;
      Into       : in out Buffers.Buffer;
      Max_Frames : Positive;
      Status     : out Status_Code);

   --  Move to an exact frame.
   --  @param Item The reader.
   --  @param Frame The frame, 0 .. Total_Frames.
   --  @param Status Ok; Invalid_Argument beyond the end; Not_Seekable; a damage status; Invalid_State.
   procedure Seek (Item : in out Reader; Frame : Frame_Count; Status : out Status_Code);

   --  The frame the next Read starts at.
   --  @param Item The reader.
   --  @return The position.
   function Position (Item : Reader) return Frame_Count;

   --  The diagnostics of the last operation.
   --  @param Item The reader.
   --  @return The bounded list.
   function Diagnostics (Item : Reader) return Audiolib.Diagnostics.Diagnostic_List;

   --  Close the stream and release its source when the reader owns it.
   --  @param Item The reader.
   procedure Close (Item : in out Reader);

private

   type Owned_Memory_Access is access Sources.Memory_Source;
   type Owned_File_Access is access Sources.File_Source;

   type Reader is new Ada.Finalization.Limited_Controlled with record
      Open_Now : Boolean := False;
      Impl     : Internal.Containers.Reader_Access;
      Info     : Descriptions.Description;
      Diags    : Audiolib.Diagnostics.Diagnostic_List;
      Memory   : Owned_Memory_Access;
      File     : Owned_File_Access;
   end record;

   --  Close the reader and release what it owns.
   --  @param Item The object being finalised.
   overriding procedure Finalize (Item : in out Reader);

end Audiolib.Readers;
