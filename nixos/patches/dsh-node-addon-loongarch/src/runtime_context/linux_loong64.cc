#include "helper.h"

namespace esplus::node::require_builtin {

Result<CurrentContextRead> ReadLinuxLoong64CurrentV8Context(
    void* isolate,
    const CurrentContextSymbols& symbols) {
  // LoongArch64 LP64D (glibc and musl agree): a pointer-sized v8::Local<Context>
  // is returned directly in $a0, like x86-64 and AArch64.
  return ReadDirectCurrentV8Context("linux-loong64", isolate, symbols);
}

}  // namespace esplus::node::require_builtin
