# Firefox + 官方 zh-CN 界面语言包（nixpkgs 源码构建的 firefox 不带任何语言包，界面只会是英文）
#
# 做法：nixpkgs 的 firefox = wrapFirefox firefox-unwrapped { }（一个秒级的包装层，preferLocalBuild），
# 包装层的 lib/firefox/distribution/ 是真实目录（Firefox 启动时自动识别的全局扩展目录）。在包装层追加一步
# postInstall，把 Mozilla 发布页上与 firefox-unwrapped 同版本的 langpack-zh-CN xpi 放进去。
# 不碰 firefox-unwrapped：对它 overrideAttrs 会触发 Firefox 从源码重编译（龙芯上要数小时），
# 而语言包只是一个与架构无关、Mozilla 已签名的 xpi。
# 语言包版本跟随 firefox-unwrapped.version：升级 firefox 时 URL 跟着变，哈希失配会在构建期报出来，不会装错版本。
{
  lib,
  fetchurl,
  firefox-unwrapped,
  wrapFirefox,
}:

let
  langpack = fetchurl {
    url = "https://releases.mozilla.org/pub/firefox/releases/${firefox-unwrapped.version}/linux-x86_64/xpi/zh-CN.xpi";
    # 2026-12-11 预取实算（firefox-unwrapped 162.0，#107；162.0 的 zh-CN.xpi 经 nix store prefetch-file 验证）
    hash = "sha256-cfZWbg2R0M97cn0hmyI17Z1zqDI0smKxZRxPoWr6rMQ=";
  };
in
# 实测（docs/07 §11.3）：语言包装好后 Firefox 并不会自动跟随系统 locale（LANG=zh_CN 下界面仍英文），
# 需要 intl.locale.requested。用包装器的 extraPrefs 写进 mozilla.cfg：pref() 不是 lockPref，用户仍可在
# 「设置 → 语言」里改；不写死。
(wrapFirefox firefox-unwrapped {
  extraPrefs = ''pref("intl.locale.requested", "zh-CN");'';
}).overrideAttrs (old: {
  # 注意：这个包装器是 buildCommand 式派生项（单一脚本），不执行 postInstall 钩子——实测写进 postInstall 的步骤
  # 出现在派生项里、构建日志里却没执行（与 runCommand 同一个坑）。所以要接在 buildCommand 末尾。
  buildCommand = (old.buildCommand or "") + ''
    install -Dm644 ${langpack} "$out/lib/firefox/distribution/extensions/langpack-zh-CN@firefox.mozilla.org.xpi"
  '';
  meta = (old.meta or { }) // {
    description = (old.meta.description or "Firefox") + " (with official zh-CN UI language pack)";
  };
})
