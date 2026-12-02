# 可选：重型应用（telegram-desktop；thunderbird / krita 暂缓，见下）+ 两款国产闭源应用（微信/QQ，#34）
#       + LibreOffice 无 Java 版（#51/#52 起替代 WPS 365）
#
# 这个模块**不**在默认配置里（configuration.nix 不导入它）。原因：NixOS 会把 specialisation 的
# toplevel 一起构建进主系统的 toplevel，所以不能靠 specialisation 做"可选"——实测发现
# `nix build .` 会直接开始下载 thunderbird 的 831 MB 源码。改成单独的 flake 输出：
#   nixosConfigurations.loongarch64-heavy  = 默认模块 + 本模块（见 flake.nix）
#   packages.loongarch64-linux.heavy-apps  = 只有应用的 buildEnv
# 用法：
#   nix build .#nixosConfigurations.loongarch64-heavy.config.system.build.toplevel   # 数小时
#   sudo nixos-rebuild test --flake .#loongarch64-heavy                               # 部署含它们的系统
#   nix build .#heavy-apps                                                            # 或只构建应用环境
# 实测（2026-11-28，nix build --dry-run）：
#   thunderbird-161.0      → 本地编译 Thunderbird 本体 + nodejs
#   krita-6.0.4.1          → 本地编译 krita + opencv + mlt + pyqt6 等 29 个派生项
#   telegram-desktop-7.4.4 → 本地编译 telegram + tg_owt(WebRTC) + tde2e 等 23 个派生项
#     （#34：改用 clang 21.1.8 stdenv——GCC 16.2 / 15.3 编它都会触发编译器内部错误；并关掉 tlottie 的计时类单测）
#
# #34 放置决定（卡面要求说明理由）：
#   - **内核模块 la_ow_syscall 放主系统**（modules/kernel.nix）：它是微信 / QQ 这两款"旧世界"程序运行的前提，
#     必须随每次启动加载，而且体积极小（一个 .ko）；放主系统才能保证无论装哪个变体模块都在。
#   - **两款应用本体放本 heavy 变体**：它们都是 unfree 的官方闭源二进制（重打包），主系统闭包保持"全部自由软件 +
#     体积最小"更干净；需要的人部署 `loongarch64-heavy` 变体即可。两款都不需要本地编译，所以这个变体里它们
#     不增加编译时间（变体里真正耗时的是 thunderbird / krita / telegram）。
#   - deepseek-harness-desktop：接入位在 flake.nix 的 specialArgs（`dsh-desktop`），#35 打包完成后传入即自动装上。
{
  lib,
  pkgs,
  telegram-desktop,
  qq-loongarch64,
  wechat-loongarch64,
  # #52：WPS 365 弃用（新建文档卡死，Human 决策），办公套件改 LibreOffice（无 Java，#51）
  libreoffice-loongarch64,
  dsh-desktop ? null,
  ...
}:

{
  environment.systemPackages =
    with pkgs;
    [
      # thunderbird 161.0 在 loongarch64 上暂缓（2026-11-30，#38 部署实测）：龙芯缓存没有，需全本地编译数小时（含捆绑的
      # llama.cpp AI 组件）；#38 第二轮在 gkrust（Rust 部分）处被 rustc 1.99.1 的 SIGBUS 打断（解码 rmeta 时，与 #16 的
      # eza rustc 段错误同族——高负载下编译器偶发崩），连锁拖垮 heavy 闭包。待机器空闲时单独重编（nix build .#thunderbird）
      # 成功后再恢复这一行。
      # thunderbird
      # krita 6.0.4.1 在 loongarch64 上暂缓（2026-11-30，#38 部署时实测）：它的依赖 mlt 7.42.0 在 configure 阶段报
      # "getaddrinfo_a not found in libanl"（glibc 2.41+ 删除了 libanl，loong-master 的 mlt 还是 autotools 构建并保留该检查），
      # krita / gavl / frei0r 连锁失败，拖垮整个 heavy 闭包。上游 nixpkgs 的 mlt 已改为 cmake 构建、无此检查，
      # 待 mlt 修好（overlay 换 cmake 构建或打补丁）后恢复这一行。
      # krita
    ]
    ++ [
      telegram-desktop
      qq-loongarch64
      wechat-loongarch64
      # #52：WPS 365 弃用（新建文档卡死归根因二，Human 决策），办公套件改 LibreOffice（无 Java，#51）
      libreoffice-loongarch64
    ]
    # 接入位：#35 把 dsh-desktop 传进来时装上；没传就跳过（不报错，不占位凑数）
    ++ lib.optionals (dsh-desktop != null) [ dsh-desktop ];
}
