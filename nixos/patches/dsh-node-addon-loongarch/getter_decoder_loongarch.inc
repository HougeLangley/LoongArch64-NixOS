// ---------------------------------------------------------------------------
// LoongArch64 (LP64D): `this` in $a0, result in $a0. Fixed 4-byte instructions,
// walked one at a time like the AArch64 matcher. Recognized shapes (observed on
// nixpkgs nodejs 24.22.3 / GCC 16, and their benign variants):
//
//   addi.d $sp, $sp, -16; st.d $fp, $sp, 8; addi.d $fp, $sp, 16;
//   ld.d   $fp, $sp, 8;    ld.d $a0, $a0, <off>; addi.d $sp, $sp, 16;
//   or     $tX, $zero, $zero; ret
//
// Everything else fails closed.
// ---------------------------------------------------------------------------
bool DecodeLoongArchFieldLoad(uint32_t insn, size_t* offset) {
  constexpr uint32_t kLdD = 0x28c00000u;      // ld.d   rd, rj, si12
  constexpr uint32_t kLdptrD = 0x26000000u;   // ldptr.d rd, rj, si14 (scaled by 8)
  constexpr uint32_t kOpcodeMask = 0xffc00000u;
  constexpr uint32_t kRegA0 = 4;
  if ((insn & kOpcodeMask) != kLdD && (insn & kOpcodeMask) != kLdptrD) return false;
  if ((insn & 0x1f) != kRegA0 || ((insn >> 5) & 0x1f) != kRegA0) return false;
  if ((insn & kOpcodeMask) == kLdD) {
    const uint32_t si12 = (insn >> 10) & 0xfffu;
    const int32_t value = static_cast<int32_t>(si12 << 20) >> 20;
    if (value < 0) return false;
    *offset = static_cast<size_t>(value);
    return true;
  }
  const uint32_t si14 = (insn >> 10) & 0x3fffu;
  const int32_t value = static_cast<int32_t>(si14 << 18) >> 18;
  if (value < 0) return false;
  *offset = static_cast<size_t>(value) * 8;
  return true;
}

bool IsLoongArchFrameInsn(uint32_t insn) {
  constexpr uint32_t kOpcodeMask = 0xffc00000u;
  constexpr uint32_t kAddiD = 0x02c00000u;
  constexpr uint32_t kStD = 0x29c00000u;
  constexpr uint32_t kLdD = 0x28c00000u;
  constexpr uint32_t kRegRa = 1;
  constexpr uint32_t kRegSp = 3;
  constexpr uint32_t kRegFp = 22;
  const uint32_t rd = insn & 0x1f;
  const uint32_t rj = (insn >> 5) & 0x1f;
  const uint32_t opcode = insn & kOpcodeMask;
  if (opcode == kAddiD) {
    // addi.d $sp, $sp, imm / addi.d $fp, $sp, imm
    return rj == kRegSp && (rd == kRegSp || rd == kRegFp);
  }
  if (opcode == kStD) {
    // st.d $fp|$ra, $sp, imm
    return rj == kRegSp && (rd == kRegFp || rd == kRegRa);
  }
  if (opcode == kLdD) {
    // ld.d $fp|$ra, $sp, imm (frame restore; the field load reads from $a0)
    return rj == kRegSp && (rd == kRegFp || rd == kRegRa);
  }
  return false;
}

bool IsLoongArchZeroMove(uint32_t insn) {
  constexpr uint32_t kRegZero = 0;
  if ((insn & 0xffff8000u) == 0x00150000u) {  // or rd, rj, rk
    const uint32_t rj = (insn >> 5) & 0x1f;
    const uint32_t rk = (insn >> 10) & 0x1f;
    return rj == kRegZero || rk == kRegZero;
  }
  if ((insn & 0xffc00000u) == 0x03800000u) {  // ori rd, rj, ui12
    return ((insn >> 5) & 0x1f) == kRegZero && ((insn >> 10) & 0xfffu) == 0;
  }
  return false;
}

bool IsLoongArchReturn(uint32_t insn) {
  return insn == 0x4c000020u;  // jirl $zero, $ra, 0
}
