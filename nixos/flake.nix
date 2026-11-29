# NixOS 配方入口（flake）——LoongArch64（龙芯）基础系统 + Caelestia 桌面 + v2rayA
#
# 常用命令（在本目录下执行）：
#   nix build .                                   # 构建整个系统闭包，result -> /nix/store/...-nixos-system-loongarch64-<版本>
#   nix build .#caelestia-shell                   # 单独构建 Caelestia shell
#   nix flake check                               # 评估并构建一次系统闭包
#   nix run .#nixos-install -- --root /mnt --flake .#loongarch64   # 全新安装
#   sudo nixos-rebuild switch --flake .#loongarch64                # 装好以后，改了配置重建并切换
#
# 目录结构：
#   flake.nix / flake.lock        本文件：输入与输出；锁定 nixpkgs/home-manager 的精确提交
#   configuration.nix             系统主配置：把硬件配置和各功能模块拼成一台完整的机器
#   hardware-configuration.nix    硬件相关：磁盘分区、引导加载器、显卡、内核模块
#   modules/*.nix                 Nix 设置、网络、用户、内核与工具链
#   modules/desktop/*.nix         Hyprland 桌面、音频、字体、输入法、应用清单（heavy-apps 为可选特化）
#   modules/services/v2raya.nix   v2rayA 上游真实构建 + 服务
#   modules/home.nix              home-manager 用户层：Caelestia shell、dots 安装与覆写
#   packages/                     从上游 vendor 的 caelestia-shell / caelestia-cli / m3shapes 表达式与 HM 模块
#   patches/                      龙芯移植补丁（目前：utmp-raw 加 loongarch64）
#   dots/                         Caelestia dots 的两个 Lua 覆写与 fcitx5 图标
{
  description = "NixOS 配方：LoongArch64（龙芯）基础系统 + Caelestia 桌面 + v2rayA";

  inputs = {
    # 龙芯社区维护的 nixpkgs 分支（Nix4Loong 项目）。官方 NixOS/nixpkgs 对 loongarch64-linux
    # 只是 Tier 3 平台，很多关键改动尚未上游化；loong-master 分支含 loongarch64-linux 的
    # flakes 支持与全部龙芯包。具体提交由 flake.lock 锁定。
    nixpkgs.url = "github:loongson-community/nixpkgs/loong-master";

    # 用户层配置（Caelestia shell 的 home-manager 模块需要它）。跟随我们的 nixpkgs，
    # 保证整台机器只有一份 nixpkgs。
    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      home-manager,
    }:
    let
      system = "loongarch64-linux";
      hostName = "loongarch64";

      # ---------- 平台修补（只影响构建期，不改变系统功能）----------
      # cpptrace：上游 CMake 默认把单元测试一起编译（CPPTRACE_BUILD_TESTING 默认 ON）。
      # 在 loongarch64 上链接 test/unittest 时，gtest 相关代码在链接松弛（relaxation）下
      # 出现重定位溢出：
      #   relocation truncated to fit: R_LARCH_PCREL20_S2 against `raw_trace_multi_1()'
      # 整个 cpptrace 构建因此失败，连带 quickshell → caelestia-shell → 系统闭包全部失败。
      # 运行库本身与测试无关，关掉测试即可，cpptrace 库内容不变。
      loongarchFixes = final: prev: {
        cpptrace = prev.cpptrace.overrideAttrs (old: {
          cmakeFlags = (old.cmakeFlags or [ ]) ++ [ "-DCPPTRACE_BUILD_TESTING=OFF" ];
        });
      };

      # ---------- 国内网络修补（只影响构建期）----------
      # v2rayA 的前端 yarn 依赖缓存（fetchYarnDeps）由 prefetch-yarn-deps 用 Node 从 registry.yarnpkg.com
      # 逐个拉取（1000+ 个包）。Node 默认不读 https_proxy 环境变量，于是直连 Cloudflare，
      # 目标机实测 36 分钟才拉了 1068 个。Node ≥ 24 支持 NODE_USE_ENV_PROXY=1 让 http/https 客户端
      # 跟随环境里的代理；固定输出派生项会从 nix 客户端环境拿到代理变量（见 docs/07 §5.3）。
      # 直接改 v2raya 不行（offlineCache 藏在它的 web 子派生项里），所以给 prefetch-yarn-deps 工具本身再包一层。
      chinaNetworkFixes = final: prev: {
        prefetch-yarn-deps = prev.prefetch-yarn-deps.overrideAttrs (old: {
          postInstall = (old.postInstall or "") + ''
            wrapProgram $out/bin/prefetch-yarn-deps --set NODE_USE_ENV_PROXY 1
          '';
        });
      };

      # ---------- v2rayA：官方上游最新 release（Human 指令「v2raya 严格使用 v2rayA/v2rayA 的最新版本」）----------
      # nixpkgs 打的是 2.2.7.5；这里用 packages/v2raya 从官方仓库 v2.5.16 源码构建（同时产出 v2rayA 与自带的
      # v2raya_core）。services.v2raya.package = pkgs.v2raya 会自动拿到这个版本；来源与版本验证见 docs/07 §6.1。
      upstreamV2raya = final: prev: {
        v2raya = final.callPackage ./packages/v2raya { };
      };

      buildFixes = [
        loongarchFixes
        chinaNetworkFixes
        upstreamV2raya
      ];

      # 本 flake 自建的包（caelestia 三包）用这份 pkgs（extend 只接受单个函数，用 composeManyExtensions 合并）
      pkgs = nixpkgs.legacyPackages.${system}.extend (nixpkgs.lib.composeManyExtensions buildFixes);

      # ---------- vendor 的 Caelestia 三包（表达式在 packages/，来源与改动见各文件头）----------
      m3shapes = pkgs.callPackage ./packages/m3shapes { };

      # shell 与 cli 互相引用（shell 带 cli 启动器，cli 可选带 shell）：先构建不含 cli 的 shell，
      # 再构建 cli，最后用 .override 得到「带 cli」的 shell（与上游 flake 的 with-cli 输出等价）
      caelestia-shell-base = pkgs.callPackage ./packages/caelestia-shell {
        inherit m3shapes;
        caelestia-cli = null;
        withCli = false;
      };
      caelestia-cli = pkgs.callPackage ./packages/caelestia-cli {
        caelestia-shell = caelestia-shell-base;
        withShell = false;
      };
      caelestia-shell = caelestia-shell-base.override {
        inherit caelestia-cli;
        withCli = true;
      };

      # home-manager 模块（上游 hm-module.nix 的 vendor 版，接受两个包作参数）
      caelestia-hm-module = import ./packages/caelestia-hm-module.nix;

      # dots 本体（Hyprland 的 Lua 配置、fish/foot/fastfetch/btop/micro/thunar/starship 配置），
      # 由 home.nix 的 activation 复制到 ~/.config
      caelestia-dots = pkgs.fetchFromGitHub {
        owner = "caelestia-dots";
        repo = "caelestia";
        rev = "66125ba4c71072fe1a290f40c9656b7917b7a8c9";
        hash = "sha256-NNLicFSXQdcciGKq91/z5W4fyqQQBrmo5geKjZajaHA=";
      };

      # mkSystem extraModules：同一套模块，可选地叠加额外模块
      mkSystem =
        extraModules:
        nixpkgs.lib.nixosSystem {
          inherit system;
          specialArgs = {
            inherit
              nixpkgs
              caelestia-shell
              caelestia-cli
              caelestia-dots
              caelestia-hm-module
              ;
            home-manager-input = home-manager;
          };
          modules = [
            ./configuration.nix
            # 让 NixOS 自己实例化的 pkgs 也带上同一份修补（cpptrace 关单测、v2raya yarn 缓存走代理）
            { nixpkgs.overlays = buildFixes; }
          ] ++ extraModules;
        };

      nixosSystem = mkSystem [ ];
    in
    {
      # 整机配置（默认，不含重型应用）
      nixosConfigurations.${hostName} = nixosSystem;

      # 可选：带 thunderbird / krita / telegram-desktop 的完整系统。这三个包在龙芯上要本地
      # 重编译数小时，所以不放进默认配置（NixOS 的 specialisation 会被一起构建进主系统 toplevel，
      # 不能用来做"可选"）；需要时：
      #   nix build .#nixosConfigurations.loongarch64-heavy.config.system.build.toplevel
      #   sudo nixos-rebuild test --flake .#loongarch64-heavy
      nixosConfigurations."${hostName}-heavy" = mkSystem [ ./modules/desktop/heavy-apps.nix ];

      packages.${system} = {
        # 默认输出 = 整个系统闭包
        default = nixosSystem.config.system.build.toplevel;

        # 可选：只构建三个重型应用的环境（nix profile install / nix shell 用）
        heavy-apps = pkgs.buildEnv {
          name = "heavy-apps";
          paths = with pkgs; [
            thunderbird
            krita
            telegram-desktop
          ];
        };

        # vendor 的三个包，方便单独构建/调试
        inherit caelestia-shell caelestia-cli m3shapes;

        # #21/#25：v2raya 2.5.16（overlay 后的 pkgs.v2raya）、WowType、Firefox zh-CN、adw-gtk3-dark 兼容主题
        inherit (pkgs) v2raya;
        wowtype = pkgs.callPackage ./packages/wowtype { };
        firefox-zh-cn = pkgs.callPackage ./packages/firefox-zh-cn { };
        adw-gtk3-dark-compat = pkgs.callPackage ./packages/adw-gtk3-dark-compat { };

        # 安装阶段要用的官方工具，与系统闭包来自同一份 nixpkgs
        inherit (nixosSystem.config.system.build)
          nixos-install
          nixos-generate-config
          ;
        nixos-enter = pkgs.nixos-enter;
      };

      # nix flake check：评估并构建一次系统闭包
      checks.${system}.system = nixosSystem.config.system.build.toplevel;
    };
}
