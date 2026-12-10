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
    # chromiumGoogle（#85）：Google 账户登录变体——在 chromiumLoong 上注入 OAuth 凭证 gn 参数。
    # nixpkgs 的 chromium 只带 google_api_key（注明 NixOS 专用）且没有 client id/secret，
    # 缺了这两个就登录不了 Google 账户（同步被禁用）。凭证不进公开仓库（编译进二进制即半公开，
    # 但原文档不扩散）：放构建机本地 JSON（0600），用 --impure + 环境变量读：
    #   CHROMIUM_GOOGLE_API_FILE=/etc/nix/chromium-google-api.json nix build --impure .#chromiumGoogle
    # JSON 形如 {"client_id":"…apps.googleusercontent.com","client_secret":"…","api_key":"…（可选）"}。
    # 注入机制：gnFlags 是 mkGnFlags 生成的字符串，追加键值即可（drvPath 差检已验证生效，
    # 见 docs/18 §18.8）；api_key 可选——给了则追加覆盖 nixpkgs 默认值（gn --args 后写覆盖先写，
    # 构建时以 gn gen 输出复核），不给则沿用表达式自带的。
    chromiumGoogle =
      let
        credsFile = builtins.getEnv "CHROMIUM_GOOGLE_API_FILE";
        creds =
          if credsFile == "" then
            throw "chromiumGoogle：需要 CHROMIUM_GOOGLE_API_FILE 指向凭证 JSON（0600，不入库；格式见 flake.nix 注释）"
          else
            builtins.fromJSON (builtins.readFile credsFile);
        apiKeyArg = if creds ? api_key then " google_api_key=\"${creds.api_key}\"" else "";
        extra = " google_default_client_id=\"${creds.client_id}\" google_default_client_secret=\"${creds.client_secret}\"${apiKeyArg}";
      in
      chromiumLoong.overrideAttrs (o: { gnFlags = (o.gnFlags or "") + extra; });
  in {
    inherit chromiumLoong chromiumGoogle;
    chromiumNoPatch = pkgs.chromium;
    chromiumLoongNoAbbs2 = pkgs.chromium.browser.overrideAttrs (o: { patches = (o.patches or []) ++ [ ./patches/llvm10-loong64-emptydeps.patch ./patches/ffmpeg-config41.patch ./patches/abbs/dawn-cipd-loongarch.patch ./patches/xnnpack-loong64-riscv-scalar.patch ]; });
  };
}
