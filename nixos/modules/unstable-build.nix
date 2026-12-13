# NixOS-Unstable 批构管线：每日 01:00–06:00 窗口构建 + 每包签名 + 增量发布 + 7 天保留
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
  # 重包队列（2026-12-12 加，重包单独排段的设计与落地）：4 小时级大包（当前仅 telegram-desktop）单独排段，
  # 由重包实例（build-heavy，周日 19:00）用独立状态目录构建；新增 4 小时级包由主理人在此文件加入。
  queueHeavy = pkgs.writeText "loongarch64nix-unstable-queue-heavy.jsonl"
    (builtins.readFile ../unstable-build/queue-heavy.jsonl);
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
  # 告警脚本按 base 参数化（2026-12-12 加）：重包实例的失败台账写在它自己的 base 下。
  mkNotify = { base ? cfg.base }: pkgs.writeShellScript "loongarch64nix-unstable-notify" ''
    export PATH=${lib.makeBinPath tools}:/run/current-system/sw/bin
    export UNSTABLE_BASE=${base}
    export UNSTABLE_ALERT_WEBHOOK=${cfg.alertWebhook}
    export UNSTABLE_ALERT_WEBHOOK_FILE=${cfg.alertWebhookFile}
    set -uo pipefail
    ${builtins.readFile ../unstable-build/notify-failure.sh}
  '';
  # 周六晚「台式机周更就绪」只读巡检（2026-12-13 加）：在窗口之前查目标闭包完整性与前置，
  # 不就绪就经现有告警接线发说明性告警，留出周六晚到周日凌晨的补救时间。
  weeklyReadinessClosureCheck = pkgs.writeText "loongarch64nix-check-desktop-closure.sh"
    (builtins.readFile ../cache-node/check-desktop-closure.sh);
  weeklyReadiness = pkgs.writeShellScript "loongarch64nix-weekly-readiness" ''
    export PATH=${lib.makeBinPath (with pkgs; [ bash coreutils gnugrep gnused gawk curl git nix systemd ])}:/run/current-system/sw/bin
    export UNSTABLE_BASE=${cfg.base}
    export UNSTABLE_WEEKLY_SRC=/srv/loongarch64nix-src
    export UNSTABLE_WEEKLY_IDENTITY=/root/identity/desktop-identity.json
    export UNSTABLE_WEEKLY_CLOSURE_CHECK=${weeklyReadinessClosureCheck}
    export UNSTABLE_NOTIFY=${mkNotify { }}
    set -uo pipefail
    ${builtins.readFile ../unstable-build/check-weekly-readiness.sh}
  '';
  # 构建服务被超时/信号杀掉时，trap ERR 覆盖不到，经服务收尾步骤读取服务结果记账。
  # success=正常结束不记；exit-code=trap ERR 已记账告警，跳过避免重复；
  # 其余（timeout/signal/watchdog 等）记台账并调告警脚本。
  # 收尾记账脚本按 base 参数化（2026-12-12 加）：重包实例超时/信号被杀时记它自己的台账。
  mkStopPost = { base ? cfg.base }: pkgs.writeShellScript "loongarch64nix-unstable-build-stoppost" ''
    export PATH=${lib.makeBinPath tools}:/run/current-system/sw/bin
    export UNSTABLE_BASE=${base}
    export UNSTABLE_ALERT_WEBHOOK=${cfg.alertWebhook}
    export UNSTABLE_ALERT_WEBHOOK_FILE=${cfg.alertWebhookFile}
    set -uo pipefail
    RESULT="''${SERVICE_RESULT:-unknown}"
    case "$RESULT" in
      success|exit-code) exit 0 ;;
    esac
    ${mkNotify { inherit base; }} --stage service --pkg loongarch64nix-unstable-build \
      --error "构建服务以 $RESULT 结束（trap ERR 覆盖不到，经 ExecStopPost 记账；结果来自 systemd 服务状态）" \
      --exit "''${EXIT_CODE:-}" || true
    exit 0
  '';
  # 三段共用的服务脚本生成器（体面收尾 → 完结判定 → 完结才发布）。
  # 2026-12-12 加三个可选参数（重包实例用，常规三段不传即保持原行为）：
  #   base = 状态目录（重包实例 /srv/unstable-build-heavy）；queueFile = 队列文件（重包用
  #   自己的 queue-heavy.jsonl）；noPublish = true 时跳过发布与同步（重包产物留共享缓存，
  #   常规段下次发布同步出去），保留清理仍用自己的台账照跑。
  mkSegService =
    {
      name ? null, # 段名（只用于单元命名，生成器内不用）
      segment,
      budget,
      final ? false,
      nextNote,
      description,
      base ? cfg.base,
      queueFile ? queue,
      noPublish ? false,
    }:
    {
      inherit description;
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      path = tools;
      serviceConfig = {
        Type = "oneshot";
        Nice = 10;
        IOSchedulingClass = "idle";
        # 每段硬上限 5h 兜底（正常段在预算内自己体面收尾，到不了这里）
        TimeoutStartSec = "5h";
        # 超时/信号被杀也进台账并告警（trap ERR 覆盖不到 SIGTERM）
        ExecStopPost = mkStopPost { inherit base; };
      };
      script = ''
        set -Eeuo pipefail
        export UNSTABLE_NOTIFY=${mkNotify { inherit base; }}
        export UNSTABLE_ALERT_WEBHOOK=${cfg.alertWebhook}
        export UNSTABLE_ALERT_WEBHOOK_FILE=${cfg.alertWebhookFile}
        export UNSTABLE_NEXT_SEGMENT=${lib.escapeShellArg nextNote}
        STEP=build
        trap 'rc=$?; ${mkNotify { inherit base; }} --stage "''${STEP:-service}" --error "service step failed (exit $rc)" --exit "$rc" || true; exit $rc' ERR
        install -d -m755 ${base} ${base}/logs ${cfg.cacheDir}
        install -m644 ${queueFile} ${base}/queue.jsonl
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
        # 本段开始前先记一次「队列是否已完结」（只读）——后面据此判断要不要重复发布
        ALREADY_COMPLETE=0
        if UNSTABLE_BASE=${base} python3 ${runPy} --rev "$REV" --queue-complete >/dev/null 2>&1; then
          ALREADY_COMPLETE=1
        fi
        UNSTABLE_BASE=${base} \
        UNSTABLE_CACHE=${cfg.cacheDir} \
        UNSTABLE_KEY=${cfg.keyFile} \
          python3 ${runPy} --rev "$REV" --budget-minutes ${toString budget} --segment ${toString segment} ${lib.optionalString final "--final-segment"}
        # 队列完结才发布（不发残缺批次）；未完结则安静收尾，留待下一段
        if UNSTABLE_BASE=${base} python3 ${runPy} --rev "$REV" --queue-complete; then
          ${lib.optionalString noPublish ''
            # 重包实例：跳过发布与 VPS 同步（产物已签名进共享缓存，常规段下次发布自然同步出去）；
            # 保留清理用自己的台账、只做本地清理（不 --rsync --vps：不给周日晚单元增加 VPS 依赖，
            # 新产物由周一 00:05 的常规发布同步出去）
            STEP=retention
            python3 ${retentionPy} \
              --state ${base}/state.jsonl \
              --cache ${cfg.cacheDir} \
              --days ${toString cfg.retentionDays}
          ''}
          ${lib.optionalString (!noPublish) ''
            # 本段无新编、且本段开始前队列就已完结 → 跳过发布与同步（不多跑一次 VPS 同步）
            OKSEG=$(python3 -c "import json; print(json.loads(open('${base}/segments.jsonl').readlines()[-1]).get('ok', 0))" 2>/dev/null || echo 1)
            if [ "$OKSEG" -gt 0 ] || [ "$ALREADY_COMPLETE" = "0" ]; then
              # 发布与保留清理移出构建窗口（2026-12-13 加）：写标记后触发独立单元，
              # 构建段的 5h 硬上限只管构建；--no-block 让段单元立刻收尾，不与发布互锁。
              printf '%s\n' "segment=${toString segment} at $(date -u +%FT%TZ)" > ${base}/publish-request.flag
              systemctl start --no-block loongarch64nix-unstable-publish-segment.service
            else
              echo "本段无新编的包且队列早已完结，跳过发布与同步"
            fi
          ''}
        else
          echo "本段收尾：队列未完结，剩余包留待下一段（见 segments.jsonl 与状态页）"
        fi
      '';
    };
  # 三段定义：段号、预算、当天是否最后一段、状态页上的「下一段」提示文字
  segments = [
    {
      name = "build";
      segment = 1;
      budget = builtins.head cfg.segmentBudgets;
      final = false;
      nextNote = "07:30";
      description = "NixOS-Unstable 批构（主段）：构建队列 → 每包签名入独立缓存 → 完结后增量发布 → 7 天保留";
    }
    {
      name = "build-cont1";
      segment = 2;
      budget = builtins.elemAt cfg.segmentBudgets 1;
      final = false;
      nextNote = "13:00";
      description = "NixOS-Unstable 批构（接续段 2）：主段没编完的包接着编";
    }
    {
      name = "build-cont2";
      segment = 3;
      budget = builtins.elemAt cfg.segmentBudgets 2;
      final = true;
      nextNote = "明天 01:00";
      description = "NixOS-Unstable 批构（当天最后一段）";
    }
    ];
  contSegments = builtins.tail segments;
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
    # 分段接续。主段 01:00 不变（预算 270 分钟）；接续段 07:30、13:00（预算各 240）。
    # 时间线：主段最晚 06:00 收、段 2 最晚 12:30 收、段 3 起 13:00——段间不重叠；
    # run.py 自带 flock：到点而未结束的段会让后一段秒退，不会起第二个构建实例。
    segmentBudgets = lib.mkOption {
      type = lib.types.listOf lib.types.int;
      default = [ 270 240 240 ];
      description = "各段的时间预算（分钟）：主段/接续段 1/接续段 2";
    };
    segmentCalendars = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "*-*-* 07:30:00" "*-*-* 13:00:00" ];
      description = "接续段定时器时间（主段保持 01:00 不变，不在此列）";
    };
  };

  config = lib.mkIf cfg.enable {
    # 主段 + 两个接续段由同一生成器产生；主段名字与定时器保持不变
    systemd.services = {
      loongarch64nix-unstable-build = mkSegService (builtins.head segments);
      # 段末增量发布与保留清理的独立单元（2026-12-13 加）：由段脚本结尾
      # `systemctl start --no-block` 触发（写有 publish-request.flag 才干活）。
      # 为什么独立：段单元 TimeoutStartSec=5h 是构建硬上限（预算 240 分钟 + 余量），
      # 发布混在段里时，构建越久留给发布的时间越少，超时会把「已构建已签名」的
      # 产物掐在半路（2026-12-13 第 2 段：构建 234 分钟后发布 66 分钟被杀，108 条
      # 输出 107 条 narinfo 没上分发服务器）。独立后：
      #   超时上界 6h，依据=全量缓存一次性发布 50 GiB ÷ publish.sh bwlimit
      #   （默认 4096 KB/s ≈ 4 MB/s）≈ 3.6h + rsync 最多 3 次重试余量 → 6h；
      #   常规增量（几十条 narinfo）数分钟完成；
      #   互斥不并发：oneshot 运行中再 start 会被 systemd 排队合并，不会双写分发服务器；
      #   不阻塞下一段构建：段脚本 --no-block 触发后立即收尾；
      #   告警分类（stage=publish，退出码 3）与台账口径不变（复用同一 publish/retention）。
      loongarch64nix-unstable-publish-segment = {
        description = "NixOS-Unstable 段末增量发布与保留清理（构建窗口外独立执行）";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        path = tools;
        serviceConfig = {
          Type = "oneshot";
          Nice = 10;
          IOSchedulingClass = "idle";
          TimeoutStartSec = "6h";
          ExecStopPost = mkStopPost { };
        };
        script = ''
          set -Eeuo pipefail
          export UNSTABLE_NOTIFY=${mkNotify { }}
          export UNSTABLE_ALERT_WEBHOOK=${cfg.alertWebhook}
          export UNSTABLE_ALERT_WEBHOOK_FILE=${cfg.alertWebhookFile}
          install -d -m755 ${cfg.base}
          FLAG=${cfg.base}/publish-request.flag
          if [ ! -f "$FLAG" ]; then
            echo "无发布请求（publish-request.flag 不存在），退出 0"
            exit 0
          fi
          REV="$(${revResolve})"
          if ! UNSTABLE_BASE=${cfg.base} python3 ${runPy} --rev "$REV" --queue-complete >/dev/null 2>&1; then
            echo "队列未完结，移除标记退出（残缺批次不发布）"
            rm -f "$FLAG"
            exit 0
          fi
          STEP=publish
          trap 'rc=$?; ${mkNotify { }} --stage "''${STEP:-publish}" --error "publish step failed (exit $rc)" --exit "$rc" || true; exit $rc' ERR
          ${publish}
          STEP=retention
          python3 ${retentionPy} \
            --state ${cfg.base}/state.jsonl \
            --cache ${cfg.cacheDir} \
            --days ${toString cfg.retentionDays} \
            --rsync --vps ${cfg.vps}
          rm -f "$FLAG"
        '';
      };
      # 重包实例（2026-12-12 加，重包单独排段的设计与落地）：4 小时级大包每周单独构建；独立状态目录、
      # 自己的重包队列；跳过发布与同步（产物已签名进共享缓存，常规段下次发布同步出去）；
      # 保留清理用自己的台账。预算 280 = telegram 历史最慢 259.8 + 20 余量；硬超时 300 分钟
      # 与 mkSegService 的 TimeoutStartSec "5h" 一致。run.py 零改动复用。
      loongarch64nix-unstable-build-heavy = mkSegService {
        name = "build-heavy";
        segment = 4;
        budget = 280;
        final = true;
        base = "/srv/unstable-build-heavy";
        queueFile = queueHeavy;
        noPublish = true;
        nextNote = "下周一 00:05";
        description = "NixOS-Unstable 批构（重包段，每周日）：4 小时级大包单独构建，跳过发布、保留用自己的台账";
      };
      loongarch64nix-unstable-rev-check = lib.mkIf cfg.revFollow {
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
      loongarch64nix-weekly-readiness = {
        description = "周六晚检查台式机周更是否就绪（只读；不就绪发说明性告警）";
        after = [ "network-online.target" ];
        wants = [ "network-online.target" ];
        path = with pkgs; [ bash coreutils systemd ];
        serviceConfig = {
          Type = "oneshot";
          Nice = 10;
        };
        script = "exec ${weeklyReadiness}";
      };
    } // lib.listToAttrs (map
      (s: lib.nameValuePair "loongarch64nix-unstable-${s.name}" (mkSegService s))
      contSegments);

    systemd.timers = {
      loongarch64nix-unstable-build = {
        description = "每日 01:00（随机延迟 ≤15 分钟）构建 NixOS-Unstable 增量";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "*-*-* 01:00:00";
          Persistent = true;
          RandomizedDelaySec = "15m";
        };
      };
      loongarch64nix-unstable-rev-check = lib.mkIf cfg.revFollow {
        description = "每日 00:30 更新 unstable rev（01:00 构建前）";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "${cfg.revCheckCalendar}";
          Persistent = true;
          RandomizedDelaySec = "5m";
        };
      };
      # 重包定时器（2026-12-12 加）：周日 19:00——在 18:00 的每周自动切换完成后、
      # 周一 00:00 的回收/发布作业之前；预算 280 分钟收在约 23:30，硬超时 5 小时兜底。
      # Persistent=false：错过的触发不补跑（避免落进夜间窗口，与接续段同一约定）。
      loongarch64nix-unstable-build-heavy = {
        description = "每周日 19:00 构建重包（telegram-desktop；预算 280 分钟、硬超时 5 小时）";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "Sun *-*-* 19:00:00";
          Persistent = false;
        };
      };
      # 周六晚就绪巡检（2026-12-13 加）：周六 20:00 没有夜间段（段1 周日 01:00 起），
      # 错过后不补跑（补跑可能撞上周日 00:00–08:00 的窗口）。
      loongarch64nix-weekly-readiness = {
        description = "每周六 20:00（随机 ≤10 分钟）检查台式机周更就绪（不补跑）";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = "Sat *-*-* 20:00:00";
          Persistent = false;
          RandomizedDelaySec = "10m";
        };
      };
    } // lib.listToAttrs (lib.imap0
      (i: s: lib.nameValuePair "loongarch64nix-unstable-${s.name}" {
        description = "${s.description}（定时器）";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = builtins.elemAt cfg.segmentCalendars i;
          # 白砚验收建议：接续段只是追进度，错过的段不补跑——否则重启后补跑的段会
          # 经 flock 挤掉主段（主段拿不到锁秒退、当天无最后一段告警），与「段间不叠」相悖。
          Persistent = false;
          RandomizedDelaySec = "5m";
        };
      })
      contSegments);
  };
}
