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
      # #30 原型用的包集：QQ / 微信 / WPS 是 unfree（官方闭源二进制），只在原型包上放开 unfree，不改全局 pkgs
      # （这个 nixpkgs 的 unfree 检查读的是导入时的 config，用 extend 设 allowUnfree 不生效，所以单独 import 一份）
      unfree = import nixpkgs {
        inherit system;
        config.allowUnfree = true;
        overlays = buildFixes;
      };

      # ---------- 旧世界 ABI 兼容层与三款国产应用（#30 调研 → #34 落地，详见 docs/11）----------
      # 微信 / QQ / WPS 的官方龙芯包是"旧世界" ABI，新世界 glibc 直接运行报 GLIBC_2.27 not found；
      # AOSC 的 liblol = 内核模块 la_ow_syscall（modules/kernel.nix 加载）+ 用户空间预加载库（本处 liblol，
      # 由三个重打包包经 specialArgs 传入、在 installCheck 阶段把 ELF 改由它的加载器启动）。
      liblol = unfree.callPackage ./packages/liblol { };
      # #64：la_ow_syscall 必须与实际运行的内核同版本（vermagic），台式机改用 linux-kernel-org 后随它构建
      la-ow-syscall = (pkgs.linuxPackagesFor linux-kernel-org).callPackage ./packages/la-ow-syscall { };
      qq-loongarch64 = unfree.callPackage ./packages/qq { inherit liblol; };
      wechat-loongarch64 = unfree.callPackage ./packages/wechat { inherit liblol; };
      wps-office-loongarch64 = unfree.callPackage ./packages/wps-office { inherit liblol; };
      # LibreOffice 26.8.3.1 无 Java + 关 Skia（#51；nixpkgs 表达式自带 withJava 开关，Skia 假定 clang 故关）
      libreoffice-loongarch64 = pkgs.callPackage ./packages/libreoffice-loongarch64 { };
      # linux 跟随 kernel.org stable（#62 自动更新管线演示包；版本/哈希由巡检+人工放行更新）
      # 属性名不能带点（nix 会把 linux-7.3 当成嵌套路径 linux-7 → 3），所以叫 linux-kernel-org
      # 用 import 而不是 callPackage：NixOS 的 boot.kernelPackages 会对 kernel 调 .override（传 features/randstructSeed），
      # callPackage 的 .override 只认本文件的参数，会报 "unexpected argument 'features'"；import 返回的仍是 generic.nix 的 override
      linux-kernel-org = import ./packages/linux-kernel-org { inherit (pkgs) lib linuxPackages_latest fetchurl pkgs; };
      linuxPackages-kernel-org = pkgs.linuxPackagesFor linux-kernel-org;
      # telegram-desktop 7.4.4 在龙芯上的三处修正（#30 / #34 实测）：
      #  ① tlottie 有两个"渲染须在帧预算内完成"的计时类单测在龙芯上失败（240 通过 / 2 失败），关 checkPhase；
      #  ② GCC 16.2.0 在 style_giveaway.cpp 处编译器内部错误（RTL cprop 段错误）；换 GCC 15.3.0 后在 calls_group_menu.cpp
      #     处又段错误；再放开栈上限（ulimit -s unlimited）后过了前两处，却在 core_settings.h 处打印诊断时崩在 GC 标记——
      #     三处互不相同、横跨两个 GCC 版本，不像单个确定的编译器 bug，更像龙芯上编译器持续高负载下不稳定
      #     （#16 时 rustc 1.99.1 编 eza 也偶发段错误）。改用 clang 21.1.8 的 stdenv（另一个后端，libstdc++ ABI 兼容，
      #     依赖仍是 nixpkgs 的 gcc 构建），并保留 ulimit；见 docs/07 §12.4。
      telegram-desktop =
        let
          tg-tlottie = (pkgs.extend (_: super: {
            tlottie = super.tlottie.overrideAttrs (old: { doCheck = false; });
          })).telegram-desktop;
          # 包装器 passthru.unwrapped 是真正的编译派生项；换 clang stdenv（GCC 15/16 在龙芯上编 telegram 各崩过一次，
          # 位置互不相同：RTL cprop / 段错误 / 打印诊断时的 GC 标记——像编译器在持续高负载下不稳定，换后端），再放开栈上限
          unwrapped-clang = (tg-tlottie.override { stdenv = pkgs.clangStdenv; }).unwrapped;
        # #64 Human 根因：Telegram 的"OpenGL 加速"（高级 → 实验性）触发 Polaris11 的 amdgpu ring gfx timeout →
        # GPU 复位 → Hyprland/Firefox 连带崩溃（docs/08 §18.8）。持久化在 modules/home.nix：用户级 desktop 条目给
        # Telegram 加 LIBGL_ALWAYS_SOFTWARE=1（Mesa 软件 GL），不改这个包——改包装层会触发 3 小时的 telegram 重编译
        # （unwrapped 输出已被 GC，缓存里也没有，2026-12-02 实测）。
        in
        tg-tlottie.override {
          unwrapped = unwrapped-clang.overrideAttrs (old: {
            # 顺带放开栈上限（编译器自身进程不再受 8 MB 限制）
            preBuild = (old.preBuild or "") + "\nulimit -s unlimited\n";
          });
        };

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
              # #34：旧世界兼容层、三款国产应用、telegram（heavy-apps 模块使用）
              la-ow-syscall
              telegram-desktop
              qq-loongarch64
              wechat-loongarch64
              # #52：WPS 365 弃用（新建文档卡死，Human 决策，见 docs/11 §8），办公套件改 LibreOffice（无 Java，#51）
              libreoffice-loongarch64
              # #64：台式机内核跟随 kernel.org stable（modules/kernel.nix 用）
              linux-kernel-org
              ;
            home-manager-input = home-manager;
            # 原生 DSH 桌面（#82 第二项，2026-12-10 完成）：传给 heavy-apps 模块装进系统。
            # 用 self.packages 取，保证系统里装的和 `nix build .#deepseek-harness-desktop`、
            # unstable 缓存里发布的是同一个产物。原先这里是 null（接入位留空）。
            # 注意：部署树的这一行曾被还原成 null 并切换过一次系统，桌面上就没有图标了（22:50 发现，已恢复）。
            dsh-desktop = self.packages.${system}.deepseek-harness-desktop;
          };
          modules = [
            ./configuration.nix
            # 让 NixOS 自己实例化的 pkgs 也带上同一份修补（cpptrace 关单测、v2raya yarn 缓存走代理）
            { nixpkgs.overlays = buildFixes; }
          ] ++ extraModules;
        };

      # 默认桌面 = GNOME 51（Human 2026-12-04 决定「GNOME 为以后默认桌面」），保留国产/重型应用。
      # Caelestia/Hyprland 作为并存备选（loongarch64-heavy）；切换只需 nixos-rebuild switch --flake .#loongarch64-heavy
      nixosSystem = mkSystem [ ./modules/desktop/gnome.nix ./modules/desktop/heavy-apps.nix ];
    in
    {
      # 整机配置（默认，不含重型应用）
      nixosConfigurations.${hostName} = nixosSystem;

      # 备选：Caelestia/Hyprland + 重型/国产应用（#80 起 GNOME 为默认，此变体保留可随时切回）：
      #   sudo nixos-rebuild switch --flake .#loongarch64-heavy
      nixosConfigurations."${hostName}-heavy" = mkSystem [ ./modules/desktop/autologin.nix ./modules/desktop/heavy-apps.nix ];

      # GNOME 桌面变体（#80）：完整 GNOME（GDM + gnome-session + 组件），与 hyprland 变体并存
      nixosConfigurations."${hostName}-gnome" = mkSystem [ ./modules/desktop/gnome.nix ];
      # GNOME + 国产/重型应用（台式机实际切换目标：all apps preserved）
      nixosConfigurations."${hostName}-gnome-heavy" = mkSystem [ ./modules/desktop/gnome.nix ./modules/desktop/heavy-apps.nix ];

      # 龙芯笔记本 3A6000：Wi-Fi + rtw89 的差异模块 + 二进制缓存打包节点（docs/12、docs/13）
      #   nix build .#nixosConfigurations.loongarch64-laptop.config.system.build.toplevel
      #   nixos-rebuild switch --flake .#loongarch64-laptop   （在笔记本上）
      nixosConfigurations."loongarch64-laptop" = mkSystem [
        ./modules/laptop.nix
        ./modules/cache-node.nix
        ./modules/unstable-build.nix
      ];

      packages.${system} = rec {
        # 默认输出 = 整个系统闭包
        default = nixosSystem.config.system.build.toplevel;

        # 可选：只构建 heavy 变体里那组应用的环境（nix profile install / nix shell 用）；与 modules/desktop/heavy-apps.nix 同清单
        heavy-apps = pkgs.buildEnv {
          name = "heavy-apps";
          paths = with pkgs; [
            # thunderbird / krita 暂缓（原因与恢复条件见 modules/desktop/heavy-apps.nix）
            # thunderbird
            # krita 暂缓（mlt 在龙芯 configure 失败，见 modules/desktop/heavy-apps.nix）
            # krita
          ] ++ [
            telegram-desktop
            qq-loongarch64
            wechat-loongarch64
            # #52：WPS 365 弃用，办公套件改 LibreOffice（无 Java，#51）
            libreoffice-loongarch64
          ];
        };

        # vendor 的三个包，方便单独构建/调试
        inherit caelestia-shell caelestia-cli m3shapes;

        # #21/#25：v2raya 2.5.16（overlay 后的 pkgs.v2raya）、WowType、Firefox zh-CN、adw-gtk3-dark 兼容主题
        inherit (pkgs) v2raya;
        wowtype = pkgs.callPackage ./packages/wowtype { };
        # #34：旧世界 ABI 兼容层（la-ow-syscall 内核模块 + liblol 用户空间）、三款国产应用（官方 LoongArch64
        # 包重打包，经 liblol 加载器启动）、telegram-desktop（gcc15 + 关 tlottie 计时单测）
        # #39：DSH 桌面启动器（独立 Firefox 应用窗口 + .desktop），主系统 apps.nix 也装入
        dsh-launcher = pkgs.callPackage ./packages/dsh-launcher { firefox = pkgs.callPackage ./packages/firefox-zh-cn { }; };
        # #82 第二项：原生 DSH 桌面（LoongArch64：Rust 宿主从源码构建 + 龙芯社区 Electron 43.7.7 + 官方同版本
        # 离线包资源 + 龙芯版 dsh 内核），安装布局与官方离线包一致；来源、哈希与取舍见各目录说明，整体说明见 docs/20。
        # 构建：nix build .#deepseek-harness-desktop
        # （上游许可证是 MIT + 禁止商业性二次开发的附加条款，不是 OSI 开源许可证，所以用放开了 unfree 的包集）
        tailwindcss-oxide-loongarch64 = pkgs.callPackage ./packages/tailwindcss-oxide-loong64 { };
        # #82 后续：dsh 内核必需的 require-builtin 原生插件的龙芯平台包，从上游源码 + 三个龙芯补丁构建
        # 与下面 system 平台包的说明见各包文件头；dsh-core-loongarch64 经参数使用它们（属性名带连字符，不能 inherit，要显式写）
        node-addon-require-builtin-loongarch64 = pkgs.callPackage ./packages/node-addon-require-builtin-loongarch64 { };
        # 同上：会话写租约的 flock 插件 + Landlock 启动器的龙芯平台包，从入口包随附的源码构建
        node-addon-system-loongarch64 = unfree.callPackage ./packages/node-addon-system-loongarch64 { };
        dsh-core-loongarch64 = unfree.callPackage ./packages/dsh-core-loong64 {
          node-addon-require-builtin-loongarch64 = node-addon-require-builtin-loongarch64;
          node-addon-system-loongarch64 = node-addon-system-loongarch64;
        };
        deepseek-harness-desktop = unfree.callPackage ./packages/deepseek-harness-desktop {
          # 属性名带连字符，不能 inherit，要显式写
          dsh-core-loongarch64 = dsh-core-loongarch64;
          tailwindcss-oxide-loongarch64 = tailwindcss-oxide-loongarch64;
        };
        inherit
          la-ow-syscall
          liblol
          qq-loongarch64
          wechat-loongarch64
          wps-office-loongarch64
          telegram-desktop
          libreoffice-loongarch64
          linux-kernel-org
          linuxPackages-kernel-org
          ;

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
