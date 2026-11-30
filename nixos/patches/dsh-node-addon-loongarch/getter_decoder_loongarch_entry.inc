Result<GetterPattern> MatchLoongArchFieldGetter(void* getter,
                                                 std::string_view platform_tag,
                                                 size_t window_bytes) {
  if (window_bytes > kHardenedGetterCodeWindowBytes) {
    window_bytes = kHardenedGetterCodeWindowBytes;
  }
  const size_t words = window_bytes / sizeof(uint32_t);
  if (words == 0) return Failure("loongarch64 getter window is too small to decode");

  std::array<uint32_t, kHardenedGetterCodeWindowBytes / sizeof(uint32_t)> code{};
  std::memcpy(code.data(), getter, words * sizeof(code[0]));

  bool found_load = false;
  bool has_frame = false;
  size_t offset = 0;

  for (size_t index = 0; index < words; index++) {
    const uint32_t insn = code[index];

    if (IsLoongArchReturn(insn)) {
      if (!found_load) {
        return Failure("loongarch64 getter returned without loading a field");
      }
      if (!IsPlausibleOffset(offset)) {
        return Failure("loongarch64 parsed getter offset is implausible");
      }
      std::string shape;
      if (has_frame) shape += "frame-";
      shape += "ld.d-a0-[this-a0]-ret";

      GetterPattern pattern;
      pattern.offset = offset;
      std::string text(platform_tag);
      text += ' ';
      text += shape;
      pattern.pattern = std::move(text);
      return Result<GetterPattern>::Ok(pattern);
    }

    if (IsLoongArchFrameInsn(insn)) {
      has_frame = true;
      continue;
    }
    if (IsLoongArchZeroMove(insn)) continue;

    size_t candidate = 0;
    if (DecodeLoongArchFieldLoad(insn, &candidate)) {
      if (found_load) {
        return Failure("loongarch64 getter loads more than one field");
      }
      found_load = true;
      offset = candidate;
      continue;
    }

    return Failure("loongarch64 getter contains an unrecognized instruction");
  }

  return Failure("loongarch64 getter did not terminate with ret");
}
