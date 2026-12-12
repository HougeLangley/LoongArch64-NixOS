# 二进制缓存打包节点（docs/13）：缓存盘挂载 + 发布 / 垃圾回收 / 自更新三个 service 与 timer
#
# 角色分工：本机（笔记本）构建并用 /etc/nix/loongarch64nix.secret 签名写入文件缓存 /srv/loongarch64nix-cache，
# rsync 到分发服务器（nginx 静态提供 https://loongarch64nix.homebrewloongarch64.site/cache），台式机与用户当 substituter 用。
# 脚本在同目录 cache-node/（publish.sh / gc.sh / update.sh），逻辑与边界见 docs/13。
{ lib, pkgs, ... }:

let
  tools = with pkgs; [ git python3 rsync openssh nix nvchecker util-linux ];
  # 脚本内联进 store 而不是引用源码树里的路径：flask 的 git 复制对未提交/意向添加的文件不稳定
  mk =
    name:
    pkgs.writeShellScript "loongarch64nix-${name}" ''
      export PATH=${lib.makeBinPath tools}:/run/current-system/sw/bin
      set -euo pipefail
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
    serviceConfig = { Type = "oneshot"; };
    script = "${mk "update"}";
  };
  systemd.timers.loongarch64nix-update = {
    description = "Weekly: self-update, reboot only when the kernel changed";
    # 停用（2026-12-12）：每周日 04:00 的触发正落在夜间构建第 1 段（01:07–05:47）中间，
    # 切换会重载单元定义、可能打断构建段并覆盖队列副本，故先停用；运行时已 stop。
    # 恢复：把下面 wantedBy 改回 [ "timers.target" ] 即可。注意 Persistent = true：
    # 若在错过触发时刻之后重新启用，会立刻补跑一次。
    # 长期方案待定：错开时段后再启用。
    wantedBy = [ ];
    timerConfig = { OnCalendar = "Sun *-*-* 04:00:00"; Persistent = true; };
  };
}
