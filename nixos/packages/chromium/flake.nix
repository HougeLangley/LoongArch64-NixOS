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
      # 0022 dropped: 158 原生 v8 loong64 后端已含更优修复（code-generator-loong64.cc:1433 实测）
    ];
    chromiumLoong = pkgs.chromium.browser.overrideAttrs (o: { patches = (o.patches or []) ++ abbsPatches ++ [ ./patches/llvm10-loong64-emptydeps.patch ./patches/ffmpeg-config41.patch ./patches/abbs/dawn-cipd-loongarch.patch ./patches/xnnpack-loong64-riscv-scalar.patch ]; });
  in {
    inherit chromiumLoong;
    chromiumNoPatch = pkgs.chromium;
    chromiumLoongNoAbbs2 = pkgs.chromium.browser.overrideAttrs (o: { patches = (o.patches or []) ++ [ ./patches/llvm10-loong64-emptydeps.patch ./patches/ffmpeg-config41.patch ./patches/abbs/dawn-cipd-loongarch.patch ./patches/xnnpack-loong64-riscv-scalar.patch ]; });
  };
}
