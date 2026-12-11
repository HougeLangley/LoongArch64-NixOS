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
  revResolve = pkgs.writeShellScript "loongarch64nix-unstable-rev-resolve" ''
    export PATH=${lib.makeBinPath tools}:/run/current-system/sw/bin
    export UNSTABLE_REV_FILE=${cfg.revFile}
    export UNSTABLE_PINNED=${cfg.rev}
    ${builtins.readFile ../unstable-build/rev-resolve.sh}
  '';
  revCheck = pkgs.writeShellScript "loongarch64nix-unstable-rev-check" ''
    export PATH=${lib.makeBinPath tools}:/run/current-system/sw/bin
    export UNSTABLE_REV_FILE=${cfg.revFile}
    export UNSTABLE_BASE=${cfg.base}
    set -uo pipefail
    ${builtins.readFile ../unstable-build/rev-check.sh}
  '';
  notify = pkgs.writeShellScript "loongarch64nix-unstable-notify" ''
    export PATH=${lib.makeBinPath tools}:/run/current-system/sw/bin
    export UNSTABLE_BASE=${cfg.base}
    export UNSTABLE_ALERT_WEBHOOK=${cfg.alertWebhook}
    export UNSTABLE_ALERT_WEBHOOK_FILE=${cfg.alertWebhookFile}
    set -uo pipefail
    ${builtins.readFile ../unstable-build/notify-failure.sh}
  '';
  # #91：构建服务被超时/信号杀掉时，trap ERR 覆盖不到，经服务收尾步骤读取服务结果记账。
  # success=正常结束不记；exit-code=trap ERR 已记账告警，跳过避免重复；
  # 其余（timeout/signal/watchdog 等）记台账并调告警脚本。
  stopPost = pkgs.writeShellScript "loongarch64nix-unstable-build-stoppost" ''
    export PATH=${lib.makeBinPath tools}:/run/current-system/sw/bin
    export UNSTABLE_BASE=${cfg.base}
    export UNSTABLE_ALERT_WEBHOOK=${cfg.alertWebhook}
    export UNSTABLE_ALERT_WEBHOOK_FILE=${cfg.alertWebhookFile}
    set -uo pipefail
    RESULT="''${SERVICE_RESULT:-unknown}"
    case "$RESULT" in
      success|exit-code) exit 0 ;;
    esac
    ${notify} --stage service --pkg loongarch64nix-unstable-build \
      --error "构建服务以 $RESULT 结束（trap ERR 覆盖不到，经 ExecStopPost 记账；结果来自 systemd 服务状态）" \
      --exit "''${EXIT_CODE:-}" || true
    exit 0
  '';
in
{
  options.services.loongarch64nix-unstable = {
    enable = lib.mkEnableOption "NixOS-Unstable 批构管线（W0/W1 试点，docs/15）";
    rev = lib.mkOption {
      type = lib.types.str;
      default = "0ff1aae797fc469769d26895ac2a393ba5a01e17";
      description = "钉死的 loong-master rev：rev 文件缺失/非法时的回退值（保证可复现）";
    };
    revFile = lib.mkOption {
      type = lib.types.str;
      default = "/etc/nix/loongarch64nix-unstable-rev";
      description = "由 rev-check 服务维护的当前 rev 文件（0600；内容为 40 位 hex）";
    };
    revFollow = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "是否启用每日 rev-check 服务（查 loong-master head 并更新 rev 文件）";
    };
    revCheckCalendar = lib.mkOption {
      type = lib.types.str;
      default = "*-*-* 00:30:00";
      description = "rev-check 定时器时间（应在 01:00 构建之前）";
    };
    alertWebhook = lib.mkOption {
      type = lib.types.str;
      default = "";
      description = "失败告警 webhook URL（ntfy/Telegram/通用；建议放文件而不是直接写配置）";
    };
    alertWebhookFile = lib.mkOption {
      type = lib.types.str;
      default = "/etc/nix/loongarch64nix-unstable-webhook";
      description = "webhook URL 文件（0600，可含 token；环境变量未设置时读取）";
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
        # #91：超时/信号被杀也进台账并告警（trap ERR 覆盖不到 SIGTERM）
        ExecStopPost = stopPost;
      };
      script = ''
        set -Eeuo pipefail
        export UNSTABLE_NOTIFY=${notify}
        export UNSTABLE_ALERT_WEBHOOK=${cfg.alertWebhook}
        export UNSTABLE_ALERT_WEBHOOK_FILE=${cfg.alertWebhookFile}
        STEP=build
        trap 'rc=$?; ${notify} --stage "''${STEP:-service}" --error "service step failed (exit $rc)" --exit "$rc" || true; exit $rc' ERR
        install -d -m755 ${cfg.base} ${cfg.base}/logs ${cfg.cacheDir}
        install -m644 ${queue} ${cfg.base}/queue.jsonl
        REV="$(${revResolve})"
        if ! printf '%s' "$REV" | grep -qE '^[0-9a-f]{40}$'; then
          echo "WARN：解析出的 rev 非法（'$REV'），跳过本轮构建" >&2
          exit 0
        fi
        if ! nix flake metadata "github:loongson-community/nixpkgs/$REV" --json >/dev/null 2>&1; then
          echo "WARN：rev $REV 无法通过 nix flake metadata 校验（不存在/网络问题），跳过本轮构建" >&2
          exit 0
        fi
        echo "使用 rev：$REV（rev 文件：${cfg.revFile}，钉死回退：${cfg.rev}）"
        UNSTABLE_BASE=${cfg.base} \
        UNSTABLE_CACHE=${cfg.cacheDir} \
        UNSTABLE_KEY=${cfg.keyFile} \
          python3 ${runPy} --rev "$REV"
        STEP=publish
        ${publish}
        STEP=retention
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

    systemd.services.loongarch64nix-unstable-rev-check = lib.mkIf cfg.revFollow {
      description = "查 loong-master head 并更新 unstable rev 文件（失败保持旧值）";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      path = tools;
      serviceConfig = {
        Type = "oneshot";
        Nice = 10;
      };
      script = ''
        set -euo pipefail
        install -d -m755 ${cfg.base}
        ${revCheck}
      '';
    };

    systemd.timers.loongarch64nix-unstable-rev-check = lib.mkIf cfg.revFollow {
      description = "每日 00:30 更新 unstable rev（01:00 构建前）";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "${cfg.revCheckCalendar}";
        Persistent = true;
        RandomizedDelaySec = "5m";
      };
    };
  };
}
