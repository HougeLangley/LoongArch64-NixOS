-- Caelestia dots 变量覆盖（LoongArch64 NixOS）
-- 上游默认值见 dots 仓库 hypr/variables.lua；这里只改本机需要改的。
return {
    -- dots 默认 sweet-cursors 不在 nixpkgs，用已安装的 Bibata（Human x86 配置同款）
    cursorTheme = "Bibata-Modern-Ice",
    cursorSize = 24,

    -- dots 默认编辑器 codium 本机未装，用 micro
    editor = "micro",

    -- 浏览器保持 dots 默认 firefox（已安装）
    browser = "firefox",

    -- 本机没有 swap 分区，不能 suspend-then-hibernate，直接挂起到内存
    sleepGestureCmd = "systemctl suspend",
}
