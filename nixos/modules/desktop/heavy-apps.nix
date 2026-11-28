# 可选：重型应用（thunderbird / krita / telegram-desktop），需本地重编译数小时
#
# 这个模块**不**在默认配置里（configuration.nix 不导入它）。原因：NixOS 会把 specialisation 的
# toplevel 一起构建进主系统的 toplevel，所以不能靠 specialisation 做"可选"——实测发现
# `nix build .` 会直接开始下载 thunderbird 的 831 MB 源码。改成单独的 flake 输出：
#   nixosConfigurations.loongarch64-heavy  = 默认模块 + 本模块（见 flake.nix）
#   packages.loongarch64-linux.heavy-apps  = 只有这三个应用的 buildEnv
# 用法：
#   nix build .#nixosConfigurations.loongarch64-heavy.config.system.build.toplevel   # 几小时
#   sudo nixos-rebuild test --flake .#loongarch64-heavy                               # 部署含它们的系统
#   nix build .#heavy-apps                                                            # 或只构建应用环境
# 实测（2026-11-28，nix build --dry-run）：
#   thunderbird-161.0      → 本地编译 Thunderbird 本体 + nodejs
#   krita-6.0.4.1          → 本地编译 krita + opencv + mlt + pyqt6 等 29 个派生项
#   telegram-desktop-7.4.4 → 本地编译 telegram + tg_owt(WebRTC) + tde2e 等 23 个派生项
{
  pkgs,
  ...
}:

{
  environment.systemPackages = with pkgs; [
    thunderbird
    krita
    telegram-desktop
  ];
}
