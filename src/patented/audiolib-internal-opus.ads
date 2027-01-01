--  Opus (RFC 6716 as updated by RFC 8251): the range decoder, the packet parser, SILK, CELT and the decoder
--  that joins them. The reference source of RFC 6716 Appendix A is the normative specification of Opus and is
--  read as such (owner decision 2026-12-26, plan §1.1); this implementation is written for audiolib, and each
--  unit names the clause and the reference functions it implements.
package Audiolib.Internal.Opus
  with Preelaborate
is
   --  The largest compressed frame (RFC 6716 §3.2.1, [R2]).
   Max_Frame_Bytes : constant := 1_275;

   --  The most frames of one packet (120 ms of 2.5 ms frames, [R5]).
   Max_Frames : constant := 48;
end Audiolib.Internal.Opus;
