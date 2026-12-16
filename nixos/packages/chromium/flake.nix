{
  inputs.nixpkgs.url = "github:loongson-community/nixpkgs/loong-master";
  outputs = { self, nixpkgs }: let
    base = import nixpkgs { system = "loongarch64-linux"; };
    patched = base.applyPatches { name = "nixpkgs-patched"; src = nixpkgs; patches = [ ./patches/rosetta-loongarch.patch ./patches/chromium-nojava.patch ./patches/chromium-noswiftshader.patch ]; };
    pkgs = import patched { system = "loongarch64-linux"; config.allowUnfree = true; };
    abbsPatches = [
      ./patches/abbs/0013-AOSCOS-third_party-swiftshader-add-LoongArch-support.patch.loongarch64
      ./patches/abbs/0014-rebased.patch
      ./patches/abbs/0015-AOSCOS-third_party-crashpad-add-LoongArch-support.patch.loongarch64
      ./patches/abbs/0016-AOSCOS-third_party-dav1d-add-LoongArch-support.patch.loongarch64
      ./patches/abbs/0017-AOSCOS-third_party-ffmpeg-add-LoongArch-support.patch.loongarch64
      ./patches/abbs/0018-AOSCOS-build-add-medium-code-model-for-LoongArch-Rust.patch.loongarch64
      ./patches/abbs/0019-AOSCOS-gpu-add-Loongson-GPU-blocklist.patch.loongarch64
      # 0020 dropped: 其 loong64 源集清单是旧版生成物；改用 xnnpack-loong64-riscv-scalar.patch
      #   （复用 158 自带 riscv64 的 141 个标量回退源集，2026-12-09 实测 gn gen/ninja/符号核对通过）
      ./patches/abbs/0021-rebased.patch ./patches/abbs/lsx-compiler-cpu-abi.patch
      # LoongArch：syscall_sets.cc 的 IsMmap 架构条件补 __loongarch__（沙箱 mmap 被 seccomp 拒的修复，1 行）
      ./patches/abbs/0023-loongarch-is-mmap-syscall-set.patch
      # 0022 dropped: 158 原生 v8 loong64 后端已含更优修复（code-generator-loong64.cc:1433 实测）
    ];
    # 编译缓存（ccache）：nixpkgs 的 chromium 在 common.nix 里用
    #   overrideCC llvmPackages.stdenv (llvmPackages.stdenv.cc.override { bintools })
    # 自建 buildPlatformLlvmStdenv（lld 链接器），且用的是 pkgsBuildBuild.rustc.llvmPackages。
    # 这里只替换 chromium 这个包的 pkgsBuildBuild（把 rustc 的 llvmPackages.stdenv.cc 包上 ccache），
    # 不换包集 stdenv、不影响依赖与二进制缓存；其他包求值仍走原来的 pkgs。
    # 用包集级 overlay 改 pkgsBuildBuild（chromium/default.nix 里 common.nix 经
    # newScope chromium 调用，pkgsBuildBuild 由这个作用域的包集供给，包级 override 传不进去）。
    ccachePkgs = pkgs.extend (final: prev: {
      pkgsBuildBuild = prev.pkgsBuildBuild // {
        rustc = prev.pkgsBuildBuild.rustc // {
          llvmPackages = let l = prev.pkgsBuildBuild.rustc.llvmPackages; in l // {
            stdenv = final.ccacheStdenv.override { stdenv = l.stdenv; };
          };
        };
      };
    });
    ccacheGuardHook = pkgs.runCommand "ccache-guard-hook" { } ''
      mkdir -p $out/nix-support
      echo 'source ${./ccache-guard.sh}' > $out/nix-support/setup-hook
    '';
    chromiumLoong = ccachePkgs.chromium.browser.overrideAttrs (o: {
      patches = (o.patches or []) ++ abbsPatches ++ [ ./patches/llvm10-loong64-emptydeps.patch ./patches/ffmpeg-config41.patch ./patches/abbs/dawn-cipd-loongarch.patch ./patches/xnnpack-loong64-riscv-scalar.patch ];
      # 缓存目录在构建机本地；只有在允许写它的构建方式下才真正生效（现实中需要
      # `nix build --option sandbox false`，见 docs/18「编译缓存」：relaxed 沙箱仍只读，
      # 默认沙箱看不到 /srv）。默认沙箱下 ccache 会因目录不可写回退为普通编译。
      CCACHE_DIR = "/srv/chromium-ccache";
      CCACHE_MAXSIZE = "50G";
      CCACHE_BASEDIR = "/srv/chromium-build";
      CCACHE_IGNOREOPTIONS = "-frandom-seed=*";
      # 默认沙箱里 /srv 不可写；守卫经 setup hook 注入（不依赖 buildPhase），不可用则 CCACHE_DISABLE=1。
      nativeBuildInputs = (o.nativeBuildInputs or []) ++ [ ccacheGuardHook ];
      CCACHE_COMPRESS = "true";
      # 2026-12-16 最终链接失败（Argument list too long，exit 126）的根因：链接用 @chrome.rsp，
      # cc-wrapper 会先把响应文件展开成参数；普通 clang wrapper 默认 NIX_CC_USE_RESPONSE_FILE:-1，
      # 会把展开后的参数再写回新的响应文件；ccache 包装的 wrapper 默认 :-0（clang-wrapper-23.1.5
      # 与 ccache-links-wrapper-4.14.3 的 bin/clang++ 第 274 行），直接把全部参数 exec，超过本机
      # ARG_MAX（2,097,152）→ E2BIG。让 ccache 包装也默认走响应文件；不撤销缓存接线。
      NIX_CC_USE_RESPONSE_FILE = "1";
    });
    # chromiumGoogle 已摒弃：Human 2026-12-12 决定彻底放弃「带 Google 凭证的 chromium」（带凭证也达不到
    # Chrome 的登录体验）；今后只保留纯 Chromium（chromiumLoong，笔记本构建、经分发服务器分发、不带任何
    # 个人凭证），台式机默认浏览器是 Firefox。本仓库不再读取任何凭证文件或环境变量。
    # 保留这个同名输出只为让旧命令（nix build .#chromiumGoogle）得到明确说明，而不是一个含糊的「属性不存在」。
    chromiumGoogle = throw "chromiumGoogle 已摒弃（2026-12-12 Human 决定）：不再维护带 Google 凭证的 chromium，也不再读取任何凭证文件/环境变量；请改用 chromiumLoong（纯 Chromium，笔记本构建、经二进制分发服务器分发）";
    # 日常使用包装（2026-12-13 加，第一阶段）：可执行入口 + .desktop + 图标 + 沙箱接线，零 Chromium 构建。
    # 沙箱接线：sandbox 输出里若有 chrome_sandbox（setuid）则设 CHROME_DEVEL_SANDBOX 指向它；
    # 当前该输出为空 → chromium 走用户命名空间沙箱（内核 user.max_user_namespaces 已启用，实测见 docs/18）。
    # 沙箱助手实际路径：sandbox 输出下的 bin/__chromium-suid-sandbox（browser.nix 从构建树
    # out/Release/chrome_sandbox 复制而来；nix store 会剥掉 setuid 位，非 root 实测时需临时副本
    # chmod 4755 或由 security.wrappers 提供）。
    chromiumLoongWrapped = pkgs.runCommand "chromium-loong-wrapped-${chromiumLoong.version}" {
      unwrapped = chromiumLoong.out;
      sandbox = chromiumLoong.sandbox or null;
      nativeBuildInputs = [ pkgs.makeWrapper ];
      preferLocalBuild = true;
      meta = { description = "chromiumLoong 的日常使用包装（.desktop、图标、沙箱接线）"; };
    } ''
      mkdir -p $out/bin $out/share/applications
      if [ -n "$sandbox" ] && [ -f "$sandbox/bin/__chromium-suid-sandbox" ]; then
        makeWrapper $unwrapped/libexec/chromium/chromium $out/bin/chromium \
          --set CHROME_DEVEL_SANDBOX $sandbox/bin/__chromium-suid-sandbox
      else
        makeWrapper $unwrapped/libexec/chromium/chromium $out/bin/chromium
      fi
      sed "s|^Exec=chromium|Exec=$out/bin/chromium|g" \
        $unwrapped/share/applications/chromium-browser.desktop \
        > $out/share/applications/chromium-browser.desktop
      mkdir -p $out/share
      cp -r $unwrapped/share/icons $out/share/icons
    '';
  in {
    inherit chromiumLoong chromiumGoogle chromiumLoongWrapped;
    chromiumNoPatch = pkgs.chromium;
    chromiumLoongNoAbbs2 = pkgs.chromium.browser.overrideAttrs (o: { patches = (o.patches or []) ++ [ ./patches/llvm10-loong64-emptydeps.patch ./patches/ffmpeg-config41.patch ./patches/abbs/dawn-cipd-loongarch.patch ./patches/xnnpack-loong64-riscv-scalar.patch ]; });
  };
}
