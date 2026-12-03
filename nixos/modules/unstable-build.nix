# NixOS-Unstable 批构管线（#74）：每日 01:00–06:00 窗口构建 + 每包签名 + 增量发布 + 7 天保留
#
# 与 stable 缓存节点（cache-node.nix）完全隔离：
#   - 独立缓存目录 /srv/loongarch64nix-cache-unstable
#   - 独立签名键 /etc/nix/loongarch64nix-unstable.secret（loongarch64nix-unstable-cache-1）
#   - 独立公网通道 /cache-unstable/ 与状态页 /status/unstable-build.{md,json}
# 设计见 docs/15-unstable.md §15.5–15.6、§15.13。
{ config, lib, pkgs, ... }:

let
  cfg = config.services.loongarch64nix-unstable;
  tools = with pkgs; [ python3 nix rsync openssh util-linux coreutils ];
  runPy = pkgs.writeText "loongarch64nix-unstable-run.py"
    (builtins.readFile ../unstable-build/run.py);
  retentionPy = pkgs.writeText "loongarch64nix-unstable-retention.py"
    (builtins.readFile ../unstable-build/retention.py);
  queue = pkgs.writeText "loongarch64nix-unstable-queue.jsonl"
    (builtins.readFile ../unstable-build/queue.jsonl);
  publish = pkgs.writeShellScript "loongarch64nix-unstable-publish" ''
    export PATH=${lib.makeBinPath tools}:/run/current-system/sw/bin
    export UNSTABLE_BASE=${cfg.base}
    export UNSTABLE_CACHE=${cfg.cacheDir}
    export UNSTABLE_VPS=${cfg.vps}
    set -euo pipefail
    ${builtins.readFile ../unstable-build/publish.sh}
  '';
in
{
  options.services.loongarch64nix-unstable = {
    enable = lib.mkEnableOption "NixOS-Unstable 批构管线（W0/W1 试点，docs/15）";
    rev = lib.mkOption {
      type = lib.types.str;
      default = "0ff1aae797fc469769d26895ac2a393ba5a01e17";
      description = "loong-master 的显式 rev（不跟分支；升 rev 是仓库维护动作）";
    };
    base = lib.mkOption {
      type = lib.types.str;
      default = "/srv/unstable-build";
      description = "运行时目录（queue/state/logs/progress）";
    };
    cacheDir = lib.mkOption {
      type = lib.types.str;
      default = "/srv/loongarch64nix-cache-unstable";
      description = "unstable 独立文件缓存目录";
    };
    keyFile = lib.mkOption {
      type = lib.types.str;
      default = "/etc/nix/loongarch64nix-unstable.secret";
      description = "unstable 缓存签名私钥路径";
    };
    vps = lib.mkOption {
      type = lib.types.str;
      default = "root@43.132.149.98";
      description = "分发服务器（rsync 目标主机）";
    };
    retentionDays = lib.mkOption {
      type = lib.types.int;
      default = 7;
      description = "保留天数（PMO 2026-12-03 决策：最近 7 天）";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.services.loongarch64nix-unstable-build = {
      description = "NixOS-Unstable 批构：构建队列 → 每包签名入独立缓存 → 增量发布 → 7 天保留";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      path = tools;
      serviceConfig = {
        Type = "oneshot";
        Nice = 10;
        IOSchedulingClass = "idle";
        # 构建窗口 01:00–06:00（PMO 决策）：01:00 + ≤15m 随机延迟后起算，5h 上限 ≈ 06:15 前结束
        TimeoutStartSec = "5h";
      };
      script = ''
        set -euo pipefail
        install -d -m755 ${cfg.base} ${cfg.base}/logs ${cfg.cacheDir}
        install -m644 ${queue} ${cfg.base}/queue.jsonl
        UNSTABLE_BASE=${cfg.base} \
        UNSTABLE_CACHE=${cfg.cacheDir} \
        UNSTABLE_KEY=${cfg.keyFile} \
          python3 ${runPy} --rev ${cfg.rev}
        ${publish}
        python3 ${retentionPy} \
          --state ${cfg.base}/state.jsonl \
          --cache ${cfg.cacheDir} \
          --days ${toString cfg.retentionDays} \
          --rsync --vps ${cfg.vps}
      '';
    };

    systemd.timers.loongarch64nix-unstable-build = {
      description = "每日 01:00（随机延迟 ≤15 分钟）构建 NixOS-Unstable 增量";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "*-*-* 01:00:00";
        Persistent = true;
        RandomizedDelaySec = "15m";
      };
    };
  };
}
