# 龙芯 Chromium 第二阶段开关（默认关闭，2026-12-13 预置）：开启时把包装层
# chromiumLoongWrapped 加进系统包，并由 security.wrappers 提供 setuid 沙箱助手。
# 入口不叠加外层 makeWrapper——内层包装脚本自己无条件 --set CHROME_DEVEL_SANDBOX
# 指向商店路径，外层 export 会被覆盖回去；改为构建期 sed 替换内层脚本里那一行，
# 指向 /run/wrappers 下的 setuid 助手（只有 security.wrappers 产出的助手带 setuid 位）。
# 关闭时不引用任何 Chromium 派生，系统闭包与未加本模块时完全一致（构建机临时副本
# 对照求值证实）。
{
  config,
  lib,
  pkgs,
  chromiumLoongWrapped,
  ...
}:
let
  cfg = config.desktop.chromiumLoong;
in
{
  options.desktop.chromiumLoong.enable = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = "启用龙芯 Chromium（chromiumLoongWrapped）：加入系统包并由 security.wrappers 提供 setuid 沙箱助手。默认关闭；重编窗口验证通过后由主理人打开。";
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [
      # 入口不叠加外层 makeWrapper——内层包装脚本自己无条件 --set
      # CHROME_DEVEL_SANDBOX 指向商店路径，外层的 export 会被它覆盖回去。
      # 改为构建期 sed 直接替换内层脚本里那行，指向 /run/wrappers 下的 setuid 助手。
      (pkgs.runCommand "chromium-loong-desktop-entry"
        {
          meta.mainProgram = "chromium";
        }
        ''
          mkdir -p $out/bin $out/share
          sed 's|^export CHROME_DEVEL_SANDBOX=.*|export CHROME_DEVEL_SANDBOX="/run/wrappers/bin/__chromium-suid-sandbox"|' \
            ${chromiumLoongWrapped}/bin/chromium > $out/bin/chromium
          chmod +x $out/bin/chromium
          grep -q 'CHROME_DEVEL_SANDBOX="/run/wrappers/bin/__chromium-suid-sandbox"' $out/bin/chromium
          cp -r ${chromiumLoongWrapped}/share/. $out/share/
          chmod -R u+w $out/share
          # 2026-12-15：.desktop 的 Exec 也要指向入口自己的脚本；否则从 GNOME 点图标会
          # 直接执行包装层自己的 chromium，绕过 /run/wrappers 下的 setuid 沙箱助手。
          find $out/share -type f -name '*.desktop' -exec sed -i \
            -e "s|${chromiumLoongWrapped}/bin/chromium|$out/bin/chromium|g" {} +
          # 自检：所有 Exec 行必须指向 $out/bin/chromium（不再出现包装层路径）。
          if grep -rEh '^Exec=' $out/share | grep -vF "Exec=$out/bin/chromium" >/dev/null; then
            echo "desktop-entry: .desktop 的 Exec 仍指向包装层路径" >&2
            exit 1
          fi
        '')
    ];
    security.wrappers."__chromium-suid-sandbox" = {
      source = "${chromiumLoongWrapped.sandbox}/bin/__chromium-suid-sandbox";
      setuid = true;
      owner = "root";
      group = "root";
    };
  };
}
