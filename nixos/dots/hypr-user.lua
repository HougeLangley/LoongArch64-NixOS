-- Caelestia dots 用户级覆写（LoongArch64 NixOS）
-- 这个文件在 Hyprland 配置的最后加载，优先级最高；由 home-manager 托管为
-- ~/.config/caelestia/hypr-user.lua（见 modules/home.nix）。
--
-- ★ 所有需要图形环境的自启程序必须包在 hyprland.start 事件里：
--   顶层 hl.exec_cmd 在「配置加载阶段」执行，此时 Wayland 还没就绪，
--   fcitx5 等守护进程拿不到 WAYLAND_DISPLAY（Human 避坑记录里的输入法失效根源）。
--
-- dots 自带的 execs.lua 已经处理：gnome-keyring、cliphist、trash-empty、gammastep、
-- mpris-proxy、`caelestia shell -d` 拉起 shell。但它硬编码了 Arch 的路径
-- （/usr/lib/polkit-gnome/…、/usr/lib/geoclue-2.0/…），在 NixOS 上不存在，需要在这里补。

-- ★★ 显示器模式（换机器必改）★★
-- 本机：HDMI-A-1 = 小米 2560×1440 显示器（EDID 型号 XMI 10161 "Mi Monitor"）。它在 2560x1440 下有四档：
-- 59.95Hz（EDID 首选）、99.95Hz、120.00Hz、143.98Hz（#41 用 hyprctl monitors availableModes 实取）。
-- 这一行把分辨率和刷新率钉死，重启后仍然生效；它在本文件里，所以优先级高于 dots 的默认值
-- （dots 默认是 mode="preferred"，即跟随显示器自己声明的首选模式——对本屏只是 59.95Hz）。
-- 2026-12-02（#61）曾试 amdgpu.dpm=0 + @99.95Hz（Polaris11 动态调频导致 GPU 挂起 → 安全模式；关 DPM 后 144Hz 撕裂）：
-- 撕裂消失但桌面卡顿不可用，已整体撤回。Human 随后指定 @120（144 的下一档）+ DPM=high，观察挂起频率是否随刷新率变化
-- （EDID 档位：59.95 / 99.95 / 120 / 143.98；见 nixos/modules/gpu-amd.nix 与 docs/08 §18）。
-- **换显示器必须改成你自己的值**：用 `hyprctl monitors`
-- 看availableModes；高刷不是所有屏/线材都吃得住——若闪屏、黑屏、显示器 OSD 报"超出范围"，先退到 @120，
-- 再不行退到 @59.95；恢复方法见 docs/07「显示器配置（必读）」。
-- 输出名（HDMI-A-1）也要按你的接口改；没有写到的输出仍走 dots 默认（preferred）。
hl.monitor({
    output   = "HDMI-A-1",
    mode     = "2560x1440@59.95",
    position = "auto",
    scale    = 1,
})

hl.on("hyprland.start", function()
    -- polkit 认证代理：NixOS 的真实路径（dots 硬编码的 /usr/lib/… 不存在）
    hl.exec_cmd("/run/current-system/sw/libexec/polkit-gnome-authentication-agent-1")
    -- fcitx5 中文输入法（Wayland text-input 前端）
    hl.exec_cmd("fcitx5 -d --replace")
    -- 夜灯：昆明坐标（dots 的 geoclue 代理路径在 NixOS 不存在，直接给坐标）
    hl.exec_cmd("gammastep -l 25.04:102.71")
    -- 拉起 hyprland-session.target → graphical-session.target（xdg-desktop-portal 需要）
    hl.exec_cmd("systemctl --user start hyprland-session.target")
end)

-- 本机是台式机 + 有线网卡 + 单显示器：显示器模式已在上面显式钉死（不再依赖 dots 的 preferred 默认），
-- 触摸板/HiDPI/XWayland 缩放相关的覆写（Human x86 笔记本需要）这里都不需要。
