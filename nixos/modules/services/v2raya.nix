# v2rayA：上游真实构建（总卡 #14 第 5 点；Human 指令：严格使用官方最新版本）
#
# 配方里的 pkgs.v2raya 由 flake.nix 的 upstreamV2raya overlay 指向 packages/v2raya——从官方仓库
# github.com/v2rayA/v2rayA 的最新 release 源码（v2.5.16，2026-11-28 用 GitHub API 实取）用 buildGoModule
# 构建，同时产出主程序 v2rayA 和 2.5.x 自带的核心 v2raya_core（基于 xray-core 合并编译）。
# 没有占位、别名或替代方案。来源与版本的验证命令见 docs/07 §6.1。
#
# NixOS 自带 services.v2raya 模块做的事：把包装进系统环境、以 root 运行 systemd 服务（透明代理需要
# iptables/nftables）。模块会 package.override { v2ray = cliPackage; }——2.5.x 不再使用外部核心，
# 这个 override 在我们的包里是兼容占位（参数被接受但不使用），保留是为了不改 NixOS 模块。
#
# Web 管理界面监听 2017 端口；首次使用在浏览器打开 http://<机器IP>:2017 创建管理员账号，再导入订阅。
# 局域网共享在 Web 界面「设置 → 地址与端口」里打开（与 host 上的 v2rayA 用法相同）。
{
  pkgs,
  ...
}:

{
  services.v2raya = {
    enable = true;
    package = pkgs.v2raya;
    # 2.5.x 自带 v2raya_core；这个值只满足 NixOS 模块的选项类型，不会被使用
    cliPackage = pkgs.v2ray;
  };

  # 放行 Web 管理界面端口（代理本身的端口由 v2rayA 的透明代理规则管理，不用在防火墙开）
  networking.firewall.allowedTCPPorts = [ 2017 ];
}
