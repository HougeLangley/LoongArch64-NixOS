# 台式机「每周日更新」单元：Human 新规定（台式机不本地编译、周日窗口更新）的落地。
# 模块显式提供脚本依赖的工具（path）与随模块下发的依赖脚本（商店路径），不依赖 /root/deploy 碰巧有副本。
{ config, lib, pkgs, ... }:
let
  cfg = config.services.desktop-weekly-update;
  weeklyScript = pkgs.writeShellScript "desktop-weekly-update" (builtins.readFile ../desktop-update/weekly-update.sh);
  alignLib = ../cache-node/align-common.sh;
  applyIdentity = ../scripts/apply-local-identity.sh;
  checkIdentity = ../scripts/check-identity-before-switch.sh;
in
{
  options.services.desktop-weekly-update = {
    enable = lib.mkEnableOption "台式机每周日 00:00–08:00 的二进制更新单元（禁止本地构建）";
  };

  config = lib.mkIf cfg.enable {
    # 状态记录目录（格式约定见预检脚本，预检读「上次结果」用）；目录属主 root
    systemd.tmpfiles.rules = [
      "d /var/lib/loongarch64nix-weekly-update 0755 root root -"
      "d /root/deploy 0700 root root -"   # 确保放行审计日志所在目录存在（周更单元要往 deploy.log 留痕）
    ];

    systemd.services.desktop-weekly-update = {
      description = "台式机每周日更新（只取二进制，--max-jobs 0 禁止本地构建）";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      # 脚本用到的全部工具（systemd 默认 PATH 没有这些）
      path = with pkgs; [
        nixos-rebuild
        git
        curl
        coreutils
        util-linux
        systemd   # systemctl：切换后健康检查用
        gnugrep
        gnused
        gawk          # 身份回填脚本 apply-local-identity.sh 硬依赖 awk
        openssh
        bash
      ];
      environment = {
        DEPLOY_TREE = "/root/nixos-git/nixos";
        # 属性名唯一出处：仓库 nixos/deploy-attr.txt（发布作业构建前会断言同一出处）
        FLAKE_ATTR = builtins.replaceStrings [ "\n" ] [ "" ] (builtins.readFile ../deploy-attr.txt);
        ALIGN_LIB = "${alignLib}";
        APPLY_IDENTITY = "${applyIdentity}";
        CHECK_IDENTITY = "${checkIdentity}";
        IDENTITY_JSON = "/root/identity/identity.json";
        WEBHOOK_FILE = "/etc/nix/loongarch64nix-unstable-webhook";
        LOG_FILE = "/var/log/desktop-weekly-update.log";
      };
      serviceConfig = {
        Type = "oneshot";
        TimeoutStartSec = "9h";   # 窗口 00:00–08:00：脚本内含 15 分钟重试等待
      };
      script = ''
        exec ${weeklyScript}
      '';
    };

    systemd.timers.desktop-weekly-update = {
      description = "每周日 00:00 触发台式机更新（不补跑）";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "Sun *-*-* 00:00:00";
        Persistent = false;
        RandomizedDelaySec = 0;
        Unit = "desktop-weekly-update.service";
      };
    };
  };
}
