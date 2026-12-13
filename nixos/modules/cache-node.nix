# 二进制缓存打包节点（docs/13）：缓存盘挂载 + 发布 / 垃圾回收 / 自更新三个 service 与 timer
#
# 角色分工：本机（笔记本）构建并用 /etc/nix/loongarch64nix.secret 签名写入文件缓存 /srv/loongarch64nix-cache，
# rsync 到分发服务器（nginx 静态提供 https://loongarch64nix.homebrewloongarch64.site/cache），台式机与用户当 substituter 用。
# 脚本在同目录 cache-node/（publish.sh / gc.sh / update.sh），逻辑与边界见 docs/13。
{ lib, pkgs, ... }:

let
  tools = with pkgs; [ git python3 rsync openssh nix nvchecker util-linux psmisc ];
  # 脚本内联进 store 而不是引用源码树里的路径：flask 的 git 复制对未提交/意向添加的文件不稳定
  # 通知脚本（unstable-build 的 notify-failure.sh）打包进 store，经 UNSTABLE_NOTIFY
  # 提供给 cache-node 侧的告警脚本——部署后是 store 顶层单文件，不能按源码树相对路径找。
  notifyScript = pkgs.writeShellScript "loongarch64nix-unstable-notify-failure" (
    builtins.readFile ../unstable-build/notify-failure.sh
  );
  mk =
    name:
    pkgs.writeShellScript "loongarch64nix-${name}" ''
      export PATH=${lib.makeBinPath tools}:/run/current-system/sw/bin
      set -euo pipefail
      export UNSTABLE_NOTIFY=${notifyScript}
      # 共享：源码树对齐与每周切换前置检查（publish/update 共用）
      ${builtins.readFile ../cache-node/align-common.sh}
      ${builtins.readFile (../cache-node + "/${name}.sh")}
    '';
in
{
  # 缓存盘（Human 2026-12-02 指令）：可移动盘不进开机自动挂载——盘不在位/UUID 变化不得阻止启动。
  # 需要缓存时手动挂载： mkdir -p /srv/loongarch64nix-cache && mount -L LOONGARCH64NIX-C -o noatime /srv/loongarch64nix-cache

  environment.systemPackages = [ pkgs.git pkgs.python3 pkgs.rsync ];

  systemd.services.loongarch64nix-publish = {
    description = "LoongArch64 NixOS binary cache: build, sign and publish";
    after = [ "loongarch64nix-check-updates.service" ];
    serviceConfig = { Type = "oneshot"; Nice = 10; IOSchedulingClass = "idle"; };
    script = "${mk "publish"}";
  };
  systemd.timers.loongarch64nix-publish = {
    description = "Daily: build + publish the cache";
    wantedBy = [ "timers.target" ];
    timerConfig = { OnCalendar = "daily"; Persistent = true; RandomizedDelaySec = "30m"; };
  };

  # 上游版本巡检（docs/14）：夜间在发布之前跑 nvchecker，产出 updates.json / status.json 并同步到分发服务器
  # /srv/http/status/（落地页可读）。只检出、只告警：risk=manual 的包（内核/内核模块/兼容层）不自动构建。
  systemd.services.loongarch64nix-check-updates = {
    description = "LoongArch64 NixOS: check upstream versions with nvchecker (alert only)";
    serviceConfig = { Type = "oneshot"; Nice = 10; };
    # rsync 走 ssh：service 环境默认 PATH 无 openssh → 手动 rsync 会 Broken pipe；显式给 PATH。
    path = [ pkgs.openssh pkgs.rsync pkgs.util-linux ];
    # （Human 2026-12-02 指令）：缓存盘为手动挂载的可移动盘，不进启动关键路径。
    # 盘未挂载时整体跳过；已挂载时用 mk 助手（PATH/set -euo + check-updates.sh）并显式调用 rsync。
    script = ''
      if ! ${pkgs.util-linux}/bin/mountpoint -q /srv/loongarch64nix-cache; then
        echo "SKIP: cache disk not mounted (/srv/loongarch64nix-cache)"
        exit 0
      fi
      ${mk "check-updates"}
      ${pkgs.rsync}/bin/rsync -a /srv/loongarch64nix-cache/status/ root@43.132.149.98:/srv/http/status/
    '';
  };
  systemd.timers.loongarch64nix-check-updates = {
    description = "Nightly: upstream version check (before publish)";
    wantedBy = [ "timers.target" ];
    timerConfig = { OnCalendar = "*-*-* 02:30:00"; Persistent = true; };
  };

  systemd.services.loongarch64nix-gc = {
    description = "LoongArch64 NixOS binary cache: garbage collection";
    serviceConfig = { Type = "oneshot"; Nice = 19; IOSchedulingClass = "idle"; };
    script = "${mk "gc"}";
  };
  systemd.timers.loongarch64nix-gc = {
    description = "Weekly: store GC (30d) and cache size limit";
    wantedBy = [ "timers.target" ];
    timerConfig = { OnCalendar = "Sun *-*-* 05:00:00"; Persistent = true; };
  };

  systemd.services.loongarch64nix-update = {
    description = "LoongArch64 NixOS binary cache: switch this node to the freshly built system (reboot only if kernel changed)";
    # 本机切换期间不被重启/停止（2026-12-13 加）：本次切换里 update 单元自身文件也变了，
    # switch-to-configuration 重启本单元 → 主进程 SIGTERM → 立刻第二次启动 → 撞上仍在收尾的
    # 瞬态切换单元 exit 1 → OnFailure 发了假告警（系统实际已切到新代次）。restartIfChanged=false
    # + stopIfChanged=false：切换跳过本单元，本次按旧定义跑完；单元文件变化到下次启动或手动
    # `systemctl restart loongarch64nix-update.service` 才生效（可接受：下次运行前文件本就是新的）。
    restartIfChanged = false;
    stopIfChanged = false;
    serviceConfig = { Type = "oneshot"; };
    # 失败告警（2026-12-12 起）：切换失败时 OnFailure 触发告警单元（12-06 曾以退出 4
    # 失败且无人知晓，事后翻日志才发现）；文案点明失败与退出状态，与「落后主线」告警可区分。
    unitConfig.OnFailure = [ "loongarch64nix-update-alert.service" ];
    script = "${mk "update"}";
  };

  # 切换失败的告警单元（由上面的 OnFailure= 触发；无独立定时器）。
  systemd.services.loongarch64nix-update-alert = {
    description = "LoongArch64 NixOS binary cache: alert when the weekly self-update fails";
    serviceConfig = { Type = "oneshot"; };
    script = "${mk "alert-update-failure"}";
  };
  systemd.timers.loongarch64nix-update = {
    description = "Weekly: self-update, reboot only when the kernel changed";
    # 每周日 18:00 自动切换（2026-12-12 起）：原周日 04:00 与夜间构建第 1 段相撞
    # （切换会重载单元定义、可能打断构建段并覆盖队列副本，当日已临时停用），
    # 改到白天时点——夜间构建约 17:05 结束之后、00:00 的每日发布作业之前。
    # Persistent = false（2026-12-12 起）：true 会在改时点或重新启用时立刻补跑一次——
    # 12-12 17:50 实际发生（补跑覆盖了当天的手工切换）。错过一次周切换由「落后主线
    # 超 7 天」告警兜底，不需要补跑。启用/切换的时机应避开夜间构建窗口。
    # 启用/切换的时机应避开夜间构建窗口（00:30–约 17:05）。
    # 停用办法：把下面 wantedBy 改回 [ ]（如 2026-12-12 临时停用那样）。
    wantedBy = [ "timers.target" ];
    timerConfig = { OnCalendar = "Sun *-*-* 18:00:00"; Persistent = false; };
  };

  # 落后主线告警（2026-12-12 起）：每日 08:30 检查「运行系统对应的主线提交」落后
  # /srv/loongarch64nix-src（每日对齐的主线检出树）HEAD 是否超过 7 天；超过则走
  # 既有告警链路（notify-failure.sh 同口径 webhook）发告警，不超则静默退出 0。
  # 判据离线可复算：src 树 HEAD 的提交时间 vs 代次档链接
  # /nix/var/nix/profiles/system 的修改时间（最近一次切换时间；不用 /run/current-system——
  # 它随开机重建，mtime 等于开机时间，重启过的机器会误判为「刚切的」）。
  systemd.services.loongarch64nix-check-lag = {
    description = "LoongArch64 NixOS binary cache: alert if the running system lags origin/main by more than 7 days";
    serviceConfig = { Type = "oneshot"; };
    script = "${mk "check-lag"}";
  };
  systemd.timers.loongarch64nix-check-lag = {
    description = "Daily: alert when the running system lags the pinned mainline checkout too long";
    wantedBy = [ "timers.target" ];
    timerConfig = { OnCalendar = "*-*-* 08:30:00"; Persistent = true; };
  };
}
