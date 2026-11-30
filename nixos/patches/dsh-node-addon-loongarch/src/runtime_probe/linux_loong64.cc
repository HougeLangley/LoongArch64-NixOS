#include "parser.h"

#include "getter_decoder.h"
#include "helper.h"

namespace esplus::node::require_builtin {

Result<GetterPattern> ParseLinuxLoongArchBuiltinModuleRequireGetterOffset(
    void* getter) {
  // LoongArch64 LP64D: `this` in $a0, result in $a0. Node built with GCC on
  // loongarch64 (nixpkgs 24.22.3, GCC 16) emits an 8-instruction body with a
  // frame record (32 bytes), so the field load sits past the standard window
  // and is reached by the wide-window retry, exactly like hardened x86-64.
  return DecodeGetterWithWideWindowRetry(getter, "linux-loong64",
                                        MatchLoongArchFieldGetter);
}

}  // namespace esplus::node::require_builtin
