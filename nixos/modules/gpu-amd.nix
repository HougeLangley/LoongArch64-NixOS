# AMD GPU 稳定化（#61，docs/08 §18）
#
# 实测（2026-12-01）：Polaris11（1002:67EF）在 amdgpu 动态调频（DPM=auto）下，开机数分钟内出现
#   amdgpu 0000:07:00.0: ring gfx timeout … Process .Hyprland-wrapp thread Hyprland:cs0
#   → gfx_v8_0 IP block soft reset → Hyprland 的 GL 上下文丢失 → CHyprOpenGLImpl::begin() 硬断言 → watchdog 安全模式
# 同一系统闭包的上一次启动 10 小时零超时，说明不是配置/软件包问题，而是这张卡在 amdgpu 下的电源管理类挂起
# （同款签名：omarchy #12607；freedesktop bug 201957 用 amdgpu.dpm=0 绕过）。
#
# 第一档（最终落点）：开机后把 DPM 固定在 high（udev 规则 + 兜底服务）。实测把挂起从 30 分钟 4 次降到 32 分钟 1 次，且该次未导致 Hyprland abort。
#   可逆：echo auto > /sys/class/drm/card1/device/power_dpm_force_performance_level
#   实测缓解后（144Hz 完整配置 + 全屏 glxgears）零超时。
# 可逆：去掉 boot.kernelParams 那行即可回到第一档。
{ lib, pkgs, ... }:

{
  # 第二档 amdgpu.dpm=0 已试过并撤回（2026-12-02 08:18 重启实测）：关闭 DPM 后 power_dpm_* / pp_dpm_* 全部消失，
  # GPU 固定在 vBIOS 开机时钟，2560x1440@144Hz 下出现撕裂/闪屏——Human 日常可用性优先，不能用。
  # 下面的 boot.kernelParams 保持注释；若将来要试"中间档"，用 power_dpm_force_performance_level=high 以外的值对照。
  # 2026-12-02 对照实验「dpm=0 + 99.95Hz」结论：撕裂消失、挂起 0，但 Human 实测桌面卡顿完全不可用——固定 vBIOS 低时钟
  # 撑不动真实合成器负载。**撤回**（Human 可用性绝对优先）。最终落点 = 第一档：DPM=high + 144Hz，显示正常，挂起约 1 次/32 分钟且 GPU 自恢复。
  # boot.kernelParams = [ "amdgpu.dpm=0" ];   # 已试过并撤回，留作记录；再试需先解决固定时钟的性能问题
  # R9 实验①（2026-12-04，观澜）：RX580（Polaris20）在 GNOME 的高负载下出现 ring gfx timeout →
  # device wedged → gnome-shell ABRT + firefox SIGSEGV 级联（当日 17:31 实测 1 次）。
  # 关闭 BAPM（Polaris 代已知与挂起相关）：只改电源管理行为，不固定时钟，理论无性能副作用。
  # 观察指标：24h 内 dmesg "device wedged"/"ring gfx timeout" 次数（改前基线：2026-12-04 当天 1 次/8h）。
  # 回退：删掉下面这行 → rebuild switch → 重启。
  boot.kernelParams = [ "amdgpu.bapm=0" ];
  # 用 udev 规则在 amdgpu 设备出现的那一刻写入。第一版用 systemd oneshot + ConditionPathExists，实测在开机时被 skipped：
  # 条件在依赖解析阶段（amdgpu 绑定之前）就已求值，等到 multi-user 时再也不会重跑（2026-12-02 07:30 实测）。
  services.udev.extraRules = ''
    # drm_minor 设备上没有 DRIVER 环境变量（udevadm info 实测），用 PCI vendor 匹配 AMD 设备
    ACTION=="add", SUBSYSTEM=="drm", KERNEL=="card*", ATTR{device/vendor}=="0x1002", RUN+="${lib.getExe pkgs.bash} -c 'echo high > /sys$devpath/device/power_dpm_force_performance_level'"
  '';
  # 开机后兜底一次（万一 udev 规则没赶上），并留下日志便于核对
  systemd.services.amdgpu-dpm-high = {
    description = "Force amdgpu DPM performance level to high (Polaris ring gfx timeout workaround, #61)";
    after = [ "multi-user.target" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = { Type = "oneshot"; RemainAfterExit = true; };
    script = ''
      for d in /sys/class/drm/card*/device; do
        [ -e "$d/power_dpm_force_performance_level" ] || continue
        [ "$(cat "$d/vendor" 2>/dev/null)" = "0x1002" ] || continue
        echo high > "$d/power_dpm_force_performance_level" && echo "amdgpu: $d -> high"
      done
    '';
  };
}
