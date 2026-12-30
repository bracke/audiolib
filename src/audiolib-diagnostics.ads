package Audiolib.Diagnostics
  with Preelaborate
is

   --  @summary
   --  Bounded diagnostics with stable machine-readable codes.
   --  @description
   --  A diagnostic says what was found, where, and how serious it is. Its Code is stable across releases and
   --  documented in docs/ERRORS.md; consumers localise from the code. A Diagnostic_List holds at most
   --  Max_Diagnostics entries and counts the ones it had to drop, so hostile input cannot grow it. Details are
   --  bounded text written by the library; no raw input bytes or unbounded metadata are copied into one.

   --  How serious a diagnostic is.
   --  @enum Information A note that does not change the result.
   --  @enum Warning Something unusual was tolerated as the format allows.
   --  @enum Error The operation failed for this reason.
   type Severity_Level is (Information, Warning, Error);

   --  Stable diagnostic codes. docs/ERRORS.md lists every code with its meaning.
   --  @enum No_Diagnostic No condition (the default value of a record).
   --  @enum Generic_Malformed The input violates its format in a way no specific code describes.
   --  @enum Generic_Truncated The input ends inside a structure.
   --  @enum Generic_Unsupported A feature outside the supported subset.
   --  @enum Generic_Limit A bound of the limit set was exceeded.
   --  @enum Out_Of_Memory_Condition An allocation failed.
   --  @enum Invalid_Utf8_Replaced Invalid UTF-8 in a text field was replaced by U+FFFD (warning).
   --  @enum Field_Truncated A tag was cut at Max_Tag_Bytes (warning).
   --  @enum Tag_Limit More tags than Max_Tags, or more tag bytes than Max_Metadata_Bytes; the rest were skipped
   --  (warning).
   --  @enum Source_Open_Failed The file could not be opened.
   --  @enum Source_Read_Failed The source reported a read error.
   --  @enum Source_Short_Read Fewer bytes than required were available.
   --  @enum Source_Too_Large The source is larger than Max_Input_Bytes.
   --  @enum Detect_Need_More Too few bytes to decide the format.
   --  @enum Detect_Recognised_Unsupported The container was recognised but is not supported.
   --  @enum Wav_Bad_Chunk A RIFF chunk header is invalid.
   --  @enum Wav_Chunk_Overflow A chunk extends beyond the RIFF form or the source.
   --  @enum Wav_Missing_Format No "fmt " chunk.
   --  @enum Wav_Missing_Data No "data" chunk.
   --  @enum Wav_Duplicate_Chunk A second "fmt " or "data" chunk (the first is used; warning).
   --  @enum Wav_Bad_Format The format chunk is inconsistent (block align, byte rate, sizes, valid bits).
   --  @enum Wav_Unsupported_Format A format tag or subformat outside the supported subset.
   --  @enum Wav_Partial_Frame The data chunk ends with a partial frame, which is ignored (warning).
   --  @enum Wav_Size_Mismatch The RIFF size disagrees with the source; the smaller is used (warning).
   --  @enum Pcm_Bad_Layout A PCM layout (bits, container size, encoding) is invalid.
   --  @enum Pcm_Partial_Frame A PCM packet is not a whole number of frames.
   --  @enum Pcm_Padding_Not_Zero The padding bits below the valid bits of a sample are not zero; they were
   --  dropped (warning).
   --  @enum Pcm_Non_Finite A float sample is a NaN or an infinity; it was replaced by 0.0 (warning).
   --  @enum Config_Unknown_Identifier A container codec identifier without a mapping.
   --  @enum Config_Bad_Private Codec configuration bytes are invalid.
   --  @enum Config_Mismatch The configuration contradicts the container description.
   --  @enum Comment_Malformed A Vorbis comment block or field is malformed.
   --  @enum Flac_Missing_Streaminfo A FLAC stream without STREAMINFO first, or without any.
   --  @enum Flac_Bad_Streaminfo A STREAMINFO block with invalid values.
   --  @enum Flac_Bad_Metadata A FLAC metadata block that leaves its bytes, is forbidden or is repeated.
   --  @enum Flac_Bad_Frame_Header A FLAC frame header with a reserved or invalid field.
   --  @enum Flac_Header_Crc A FLAC frame header whose CRC-8 differs.
   --  @enum Flac_Frame_Crc A FLAC frame whose CRC-16 differs.
   --  @enum Flac_Bad_Subframe A FLAC subframe with a reserved or invalid field.
   --  @enum Flac_Bad_Residual A FLAC residual with a reserved method, partition order or value.
   --  @enum Flac_Sample_Overflow A FLAC sample outside the range of its bit depth.
   --  @enum Flac_Property_Change FLAC channels, bit depth or rate differing from STREAMINFO.
   --  @enum Flac_Block_Size A FLAC block size outside the STREAMINFO bounds.
   --  @enum Flac_Frame_Size A FLAC frame larger than the STREAMINFO maximum or the packet limit.
   --  @enum Flac_Total_Mismatch FLAC frames holding more or fewer samples than STREAMINFO states.
   --  @enum Flac_Md5_Mismatch Decoded FLAC audio differing from the STREAMINFO MD5.
   --  @enum Flac_Md5_Unchecked The FLAC MD5 was absent or could not be checked.
   --  @enum Flac_Lost_Sync Bytes skipped to the next FLAC frame header.
   --  @enum Flac_Bad_Seek_Table An ignored FLAC seek table.
   --  @enum Ogg_Bad_Page An Ogg page with an invalid header (capture pattern, version, segment table).
   --  @enum Ogg_Page_Crc An Ogg page whose CRC-32 differs; the page is skipped.
   --  @enum Ogg_Lost_Sync Bytes skipped to the next Ogg page.
   --  @enum Ogg_Missing_Page A gap in the page sequence of the decoded stream; the packet across it is dropped.
   --  @enum Ogg_Bad_Packet An Ogg packet that is too large, unterminated or out of place.
   --  @enum Ogg_No_Audio_Stream An Ogg link without a Vorbis, Opus or FLAC stream.
   --  @enum Ogg_Stream_Ignored Another logical stream of a link that is not decoded.
   --  @enum Ogg_Link_Change A chained link whose codec, channels or sample rate differ from the first link.
   --  @enum Ogg_Bad_Granule A granule position inconsistent with the decoded samples.
   --  @enum Vorbis_Bad_Header A Vorbis header packet of the wrong type, order, signature or framing.
   --  @enum Vorbis_Bad_Identification A Vorbis identification header with invalid values.
   --  @enum Vorbis_Bad_Codebook An invalid Vorbis codebook.
   --  @enum Vorbis_Bad_Floor An invalid Vorbis floor configuration.
   --  @enum Vorbis_Bad_Residue An invalid Vorbis residue configuration.
   --  @enum Vorbis_Bad_Mapping An invalid Vorbis mapping configuration.
   --  @enum Vorbis_Bad_Mode An invalid Vorbis mode configuration.
   --  @enum Vorbis_Bad_Packet A Vorbis audio packet that cannot be decoded; it is skipped.
   --  @enum Opus_Bad_Header An OpusHead or OpusTags header with the wrong signature, version or length.
   --  @enum Opus_Bad_Mapping An OpusHead channel mapping that breaks its family's rules.
   --  @enum Opus_Bad_Packet An Opus audio packet that cannot be decoded; it is skipped.
   --  @enum Aac_Bad_Configuration An AAC configuration or the first ADTS header is invalid.
   --  @enum Aac_Unsupported An AAC profile, sampling rate, channel layout or coding tool that is not supported.
   --  @enum Aac_Bad_Block A damaged AAC block; it gives no samples (an ADTS reader delivers silence instead).
   --  @enum Aac_Band_Replication An HE-AAC stream of which only the AAC-LC part is decoded.
   --  @enum Adts_Lost_Sync Bytes between ADTS frames were skipped.
   --  @enum Adts_Truncated_Frame The source ends inside an ADTS frame, which is ignored.
   --  @enum Ac3_Bad_Configuration An AC-3 or Enhanced AC-3 configuration or the first frame header is invalid.
   --  @enum Ac3_Unsupported A version, sampling rate, channel layout or tool of (Enhanced) AC-3 that is not supported.
   --  @enum Ac3_Bad_Frame A damaged (Enhanced) AC-3 frame; it gives no samples (a stream reader delivers silence).
   --  @enum Ac3_Lost_Sync Bytes between (Enhanced) AC-3 frames were skipped.
   --  @enum Ac3_Truncated_Frame The source ends inside an (Enhanced) AC-3 frame, which is ignored.
   --  @enum Dts_Bad_Configuration The first frame of a DTS stream or a DTS-HD file header is invalid.
   --  @enum Dts_Unsupported A version, channel layout or kind of DTS stream that is not supported.
   --  @enum Dts_Bad_Frame A damaged DTS frame; it gives no samples (a stream reader delivers silence).
   --  @enum Dts_Lost_Sync Bytes between DTS frames were skipped.
   --  @enum Dts_Truncated_Frame The source ends inside a DTS frame, which is ignored.
   --  @enum Mlp_Bad_Configuration The first major sync of an MLP or TrueHD stream is invalid, or it has no whole unit.
   --  @enum Mlp_Unsupported A rate, kind of samples or channels of MLP or TrueHD that is not supported, or changes.
   --  @enum Mlp_Bad_Unit A damaged MLP or TrueHD unit; it gives no samples (a stream reader delivers silence).
   --  @enum Mlp_Lost_Sync Bytes between MLP or TrueHD units were skipped.
   --  @enum Mlp_Truncated_Unit The source ends inside an MLP or TrueHD unit, which is ignored.
   --  @enum Mlp_Check_Failed The decoded sound does not have the checksum that the encoder stored (warning).
   --  @enum Alac_Bad_Configuration An invalid ALAC configuration (magic cookie).
   --  @enum Alac_Unsupported An ALAC version, bit depth or channel count that is not supported.
   --  @enum Alac_Bad_Packet A damaged ALAC packet; it gives no samples.
   --  @enum Mpeg_Bad_Configuration The rate or channels are not those of MPEG audio, or a stream has no whole frame.
   --  @enum Mpeg_Unsupported A change of the sampling rate within an MPEG audio stream.
   --  @enum Mpeg_Bad_Frame A damaged MPEG audio frame; it gives no samples (a stream reader delivers silence).
   --  @enum Mpeg_Missing_Data A Layer III frame needs data of frames that were not given; it is silent.
   --  @enum Mpeg_Lost_Sync Bytes between MPEG audio frames were skipped.
   --  @enum Mpeg_Truncated_Frame The source ends inside an MPEG audio frame, which is ignored.
   --  @enum Adpcm_Bad_Configuration ADPCM without channels or a rate, or with an impossible block size or list of
   --  coefficients.
   --  @enum Adpcm_Unsupported ADPCM codes of other than 4 bits.
   --  @enum Adpcm_Bad_Block An ADPCM block with an invalid header; it is silent (warning).
   --  @enum Adpcm_Partial_Block An ADPCM packet ends inside a block; what is there is decoded.
   --  @enum Flash_Bad_Configuration Flash ADPCM or Nellymoser without a rate, or ADPCM of other than 1 or 2 channels.
   --  @enum Flash_Bad_Packet A packet of Flash sound without a sample, or one that ends inside a block (warning).
   --  @enum Wma_Bad_Configuration A WAVEFORMATEX that no stream of Windows Media Audio can have, or a cut off one.
   --  @enum Wma_Bad_Packet A packet of Windows Media Audio that is damaged or too short.
   --  @enum Wma_Missing_Packet Packets of Windows Media Audio are missing before this one (warning).
   --  @enum Wma_Unsupported A feature of Windows Media Audio whose meaning is not known.
   --  @enum Tta_Bad_Header A TTA header or table of frame sizes that is damaged, or states more than the file holds.
   --  @enum Tta_Unsupported An encrypted TTA stream, or samples of more than 24 bits.
   --  @enum Tta_Bad_Frame A damaged TTA frame; it gives no samples.
   --  @enum Wavpack_Bad_Block A damaged WavPack block; it gives no samples.
   --  @enum Wavpack_Unsupported WavPack with one-bit sound (DSD).
   --  @enum Wavpack_Lost_Sync Bytes between WavPack blocks were skipped.
   --  @enum Wavpack_Truncated A WavPack file ends early, or states another length than its blocks have (warning).
   --  @enum Speex_Bad_Header A Speex header that is cut or states a mode, rate or channel count that is not defined.
   --  @enum Speex_Unsupported Another version of the Speex bit stream.
   --  @enum Speex_Bad_Packet A damaged Speex packet; it gives no samples.
   --  @enum Amr_Bad_Header An AMR file without a valid mark, channel count or whole frame, or packets with a channel
   --  count that is not defined.
   --  @enum Amr_Bad_Packet An AMR packet with a frame of a reserved kind, or one that is cut; it gives no samples.
   --  @enum Amr_Lost_Sync Bytes between AMR frames were skipped.
   --  @enum Amr_Truncated_Frame The source ends inside an AMR frame, which is ignored.
   --  @enum Aiff_Bad_Chunk Not an AIFF file, or a missing, short or misplaced chunk.
   --  @enum Aiff_Chunk_Overflow A chunk extends beyond the file; the samples are cut there (warning).
   --  @enum Aiff_Bad_Format An AIFF rate, channel count or sample size that is not usable.
   --  @enum Aiff_Unsupported_Format An AIFF-C compression that is not supported.
   --  @enum Aiff_Rate_Rounded An AIFF sample rate that is not a whole number was rounded (warning).
   --  @enum Au_Bad_Header Not an AU file, or impossible numbers in its header.
   --  @enum Au_Unsupported_Format An AU encoding that is not supported.
   --  @enum Au_Truncated An AU file ends before its samples do (warning).
   --  @enum Caf_Bad_Chunk Not a Core Audio file, or a missing, short or misplaced chunk.
   --  @enum Caf_Chunk_Overflow A chunk extends beyond the file; the audio data is cut there (warning).
   --  @enum Caf_Bad_Format A Core Audio description that contradicts itself, or ALAC without its configuration.
   --  @enum Caf_Unsupported_Format A Core Audio codec, version, rate or sample size that is not supported.
   --  @enum Caf_Bad_Packet_Table A packet table that is missing, damaged or states more than the file holds.
   --  @enum Caf_Partial_Frame The audio data ends inside a frame, which is ignored (warning).
   --  @enum Seek_Out_Of_Range A seek target beyond the end of the stream.
   type Diagnostic_Code is
     (No_Diagnostic,
      --  General.
      Generic_Malformed, Generic_Truncated, Generic_Unsupported, Generic_Limit, Out_Of_Memory_Condition,
      Invalid_Utf8_Replaced, Field_Truncated, Tag_Limit,
      --  Sources.
      Source_Open_Failed, Source_Read_Failed, Source_Short_Read, Source_Too_Large,
      --  Detection.
      Detect_Need_More, Detect_Recognised_Unsupported,
      --  WAV.
      Wav_Bad_Chunk, Wav_Chunk_Overflow, Wav_Missing_Format, Wav_Missing_Data, Wav_Duplicate_Chunk,
      Wav_Bad_Format, Wav_Unsupported_Format, Wav_Partial_Frame, Wav_Size_Mismatch,
      --  PCM.
      Pcm_Bad_Layout, Pcm_Partial_Frame, Pcm_Padding_Not_Zero, Pcm_Non_Finite,
      --  Configuration.
      Config_Unknown_Identifier, Config_Bad_Private, Config_Mismatch,
      --  Vorbis comments (FLAC and, from M3, Vorbis).
      Comment_Malformed,
      --  FLAC.
      Flac_Missing_Streaminfo, Flac_Bad_Streaminfo, Flac_Bad_Metadata, Flac_Bad_Frame_Header,
      Flac_Header_Crc, Flac_Frame_Crc, Flac_Bad_Subframe, Flac_Bad_Residual, Flac_Sample_Overflow,
      Flac_Property_Change, Flac_Block_Size, Flac_Frame_Size, Flac_Total_Mismatch, Flac_Md5_Mismatch,
      Flac_Md5_Unchecked, Flac_Lost_Sync, Flac_Bad_Seek_Table,
      --  Ogg.
      Ogg_Bad_Page, Ogg_Page_Crc, Ogg_Lost_Sync, Ogg_Missing_Page, Ogg_Bad_Packet, Ogg_No_Audio_Stream,
      Ogg_Stream_Ignored, Ogg_Link_Change, Ogg_Bad_Granule,
      --  Vorbis.
      Vorbis_Bad_Header, Vorbis_Bad_Identification, Vorbis_Bad_Codebook, Vorbis_Bad_Floor, Vorbis_Bad_Residue,
      Vorbis_Bad_Mapping, Vorbis_Bad_Mode, Vorbis_Bad_Packet,
      --  Opus.
      Opus_Bad_Header, Opus_Bad_Mapping, Opus_Bad_Packet,
      --  AAC.
      Aac_Bad_Configuration, Aac_Unsupported, Aac_Bad_Block, Aac_Band_Replication, Adts_Lost_Sync,
      Adts_Truncated_Frame,
      --  AC-3 and Enhanced AC-3.
      Ac3_Bad_Configuration, Ac3_Unsupported, Ac3_Bad_Frame, Ac3_Lost_Sync, Ac3_Truncated_Frame,
      --  DTS.
      Dts_Bad_Configuration, Dts_Unsupported, Dts_Bad_Frame, Dts_Lost_Sync, Dts_Truncated_Frame,
      --  MLP and TrueHD.
      Mlp_Bad_Configuration, Mlp_Unsupported, Mlp_Bad_Unit, Mlp_Lost_Sync, Mlp_Truncated_Unit, Mlp_Check_Failed,
      --  ALAC.
      Alac_Bad_Configuration, Alac_Unsupported, Alac_Bad_Packet,
      --  MPEG audio.
      Mpeg_Bad_Configuration, Mpeg_Unsupported, Mpeg_Bad_Frame, Mpeg_Missing_Data, Mpeg_Lost_Sync,
      Mpeg_Truncated_Frame,
      --  ADPCM.
      Adpcm_Bad_Configuration, Adpcm_Unsupported, Adpcm_Bad_Block, Adpcm_Partial_Block,
      --  The sound formats of Flash.
      Flash_Bad_Configuration, Flash_Bad_Packet, Wma_Bad_Configuration, Wma_Bad_Packet,
      Wma_Missing_Packet, Wma_Unsupported,
      --  TTA and WavPack.
      Tta_Bad_Header, Tta_Unsupported, Tta_Bad_Frame,
      Wavpack_Bad_Block, Wavpack_Unsupported, Wavpack_Lost_Sync, Wavpack_Truncated,
      --  Speex.
      Speex_Bad_Header, Speex_Unsupported, Speex_Bad_Packet,
      --  AMR.
      Amr_Bad_Header, Amr_Bad_Packet, Amr_Lost_Sync, Amr_Truncated_Frame,
      --  AIFF and AU files.
      Aiff_Bad_Chunk, Aiff_Chunk_Overflow, Aiff_Bad_Format, Aiff_Unsupported_Format, Aiff_Rate_Rounded,
      Au_Bad_Header, Au_Unsupported_Format, Au_Truncated,
      --  Core Audio files.
      Caf_Bad_Chunk, Caf_Chunk_Overflow, Caf_Bad_Format, Caf_Unsupported_Format, Caf_Bad_Packet_Table,
      Caf_Partial_Frame,
      --  Seeking.
      Seek_Out_Of_Range);

   --  The longest detail text, in bytes.
   Max_Detail : constant := 160;

   --  A bounded detail length.
   subtype Detail_Length is Natural range 0 .. Max_Detail;

   --  One diagnostic.
   --  @field Code The stable code.
   --  @field Severity How serious it is.
   --  @field Offset_Known Whether Offset is a source offset.
   --  @field Offset The source byte offset when Offset_Known.
   --  @field Frame_Known Whether Frame is meaningful.
   --  @field Frame A sample frame position when Frame_Known.
   --  @field Length The number of valid bytes of Detail.
   --  @field Detail Library-written context (chunk names, expected values).
   type Diagnostic is record
      Code         : Diagnostic_Code := No_Diagnostic;
      Severity     : Severity_Level := Information;
      Offset_Known : Boolean := False;
      Offset       : Byte_Count := 0;
      Frame_Known  : Boolean := False;
      Frame        : Frame_Count := 0;
      Length       : Detail_Length := 0;
      Detail       : String (1 .. Max_Detail) := [others => ' '];
   end record;

   --  The detail text of a diagnostic.
   --  @param Item The diagnostic.
   --  @return Its detail.
   function Detail_Text (Item : Diagnostic) return String is (Item.Detail (1 .. Item.Length));

   --  A diagnostic with a detail truncated to Max_Detail bytes at a UTF-8 boundary.
   --  @param Code The code.
   --  @param Severity The severity.
   --  @param Detail The detail text (library-written).
   --  @param Offset The source offset, or negative for none.
   --  @param Frame The frame position, or negative for none.
   --  @return The diagnostic.
   function Make
     (Code     : Diagnostic_Code;
      Severity : Severity_Level := Error;
      Detail   : String := "";
      Offset   : Long_Long_Integer := -1;
      Frame    : Long_Long_Integer := -1) return Diagnostic;

   --  The most diagnostics a list keeps.
   Max_Diagnostics : constant := 32;

   --  A position in a list.
   subtype Diagnostic_Index is Positive range 1 .. Max_Diagnostics;

   --  The kept diagnostics.
   type Diagnostic_Array is array (Diagnostic_Index) of Diagnostic;

   --  A bounded list of diagnostics.
   --  @field Count The number of kept diagnostics.
   --  @field Dropped How many were added after the list was full.
   --  @field Items The kept diagnostics, Items (1 .. Count).
   type Diagnostic_List is record
      Count   : Natural range 0 .. Max_Diagnostics := 0;
      Dropped : Natural := 0;
      Items   : Diagnostic_Array;
   end record;

   --  An empty list.
   Empty : constant Diagnostic_List := (Count => 0, Dropped => 0, Items => <>);

   --  Add a diagnostic, or count it as dropped when the list is full.
   --  @param List The list.
   --  @param Item The diagnostic.
   procedure Add (List : in out Diagnostic_List; Item : Diagnostic);

   --  Add a diagnostic built by Make.
   --  @param List The list.
   --  @param Code The code.
   --  @param Severity The severity.
   --  @param Detail The detail text.
   --  @param Offset The source offset, or negative for none.
   --  @param Frame The frame position, or negative for none.
   procedure Add
     (List     : in out Diagnostic_List;
      Code     : Diagnostic_Code;
      Severity : Severity_Level := Error;
      Detail   : String := "";
      Offset   : Long_Long_Integer := -1;
      Frame    : Long_Long_Integer := -1);

   --  Whether the list holds a diagnostic with Code.
   --  @param List The list.
   --  @param Code The code.
   --  @return True when one of the kept diagnostics has the code.
   function Contains (List : Diagnostic_List; Code : Diagnostic_Code) return Boolean;

   --  The lower-case name of a code, as docs/ERRORS.md lists it.
   --  @param Code The code.
   --  @return Its name, such as "wav_bad_chunk".
   function Code_Image (Code : Diagnostic_Code) return String;

end Audiolib.Diagnostics;
