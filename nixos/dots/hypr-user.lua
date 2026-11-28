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

-- 本机是台式机 + 有线网卡 + 单显示器，显示器用 dots 默认的 preferred 模式即可，
-- 触摸板/HiDPI/XWayland 缩放相关的覆写（Human x86 笔记本需要）这里都不需要。
