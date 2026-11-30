# DSH 桌面启动器：用一个独立的 Firefox "应用窗口"打开 DeepSeek Harness 的 Web GUI（默认 http://127.0.0.1:3080）
#
# 背景（#35 / docs/07 §13）：dsh-tauri 桌面版的 WebView 运行时是 Electron，龙芯没有 Electron，所以无法原生打包；
# DSH 本体是 Node、龙芯原生可跑，Web GUI 已可用。本包交付"桌面图标 → 一键独立窗口打开 DSH"的体验（#39）。
#
# 为什么不是 firefox --ssb：Firefox 的 Site Specific Browser / PWA 在 86 版就移除了；143+ 的"web apps"（任务栏固定站点）
# 只有 Windows 有。Linux 上可行的做法是：独立 profile（不碰用户日常的 Firefox）+ user.js 关掉首启页/默认浏览器询问/
# 书签栏，+ userChrome.css 把标签栏、地址栏折叠掉；用 --no-remote --new-instance --profile 另起一个实例，
# 这样它不和用户已开的 Firefox 共用进程，关掉也不影响别的窗口。
#
# 服务端：启动器先探测 127.0.0.1:3080，没在跑就用 systemd-run --user 拉起 `dsh web --no-open --port 3080`
# （没有 systemd-run 时退回 nohup），等端口应答后再开窗口；找不到 dsh 命令就发一条桌面通知并直接开窗口（由 Firefox 显示连接失败）。
# 可调环境变量：DSH_WEB_URL（默认 http://127.0.0.1:3080）、DSH_WEB_PORT（默认 3080）。
{
  lib,
  stdenvNoCC,
  makeWrapper,
  firefox,
  curl,
  systemd,
  coreutils,
  gnused,
  writeText,
}:
let
  port = "3080";
  url = "http://127.0.0.1:${port}";

  userJs = writeText "dsh-launcher-user.js" ''
    // DSH 桌面启动器的 Firefox profile（独立于用户日常 profile）
    // 允许 profile 里的 chrome/userChrome.css 生效（Firefox 69+ 默认关闭）
    user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);
    // 启动即打开 DSH，跳过首启页 / 新版欢迎页
    user_pref("browser.startup.homepage", "${url}/");
    user_pref("browser.startup.page", 1);
    user_pref("browser.startup.homepage_override.mstone", "ignore");
    user_pref("browser.aboutwelcome.enabled", false);
    user_pref("datareporting.policy.dataSubmissionPolicyBypassNotification", true);
    user_pref("browser.shell.checkDefaultBrowser", false);
    // 应用窗口观感：不显示书签栏；用系统标题栏（Hyprland 画标题栏，可拖动），标签栏与地址栏由 userChrome.css 折叠
    user_pref("browser.toolbars.bookmarks.visibility", "never");
    user_pref("browser.tabs.inTitlebar", 0);
    user_pref("browser.uidensity", 1);
    // 关闭会话恢复的"恢复上一次窗口"弹窗、密码保存提示，减少打扰
    user_pref("browser.sessionstore.restore_on_startup", 1);
    user_pref("browser.startup.couldRestoreSession.count", 0);
    user_pref("signon.rememberSignons", false);
    user_pref("browser.formfill.enable", false);
    // 中文界面（与 firefox-zh-cn 一致）
    user_pref("intl.locale.requested", "zh-CN");
    // DSH 是重前端应用，关掉标签页卸载（后台标签被省内存卸载会打断任务）
    user_pref("browser.tabs.unloadOnLowMemory", false);
  '';

  userChrome = writeText "dsh-launcher-userChrome.css" ''
    /* DSH 桌面启动器：把浏览器界面元素折叠掉，只留页面内容区（系统标题栏由 Hyprland 画） */
    @namespace url("http://www.mozilla.org/keymaster/gatekeeper/there.is.only.xul");
    #TabsToolbar,
    #nav-bar,
    #PersonalToolbar,
    #sidebar-box,
    #sidebar-splitter,
    #fullscr-toggler,
    #library-animatable-box,
    #downloads-button {
      visibility: collapse !important;
    }
    /* 折叠后窗口顶部不留空白 */
    #navigator-toolbox {
      min-height: 0 !important;
      padding-top: 0 !important;
    }
    :root {
      --tabpanel-background-color: transparent;
    }
  '';

  icon = writeText "dsh.svg" ''
    <svg xmlns="http://www.w3.org/2000/svg" width="128" height="128" viewBox="0 0 128 128">
      <defs>
        <linearGradient id="g" x1="0" y1="0" x2="1" y2="1">
          <stop offset="0" stop-color="#1f6feb"/>
          <stop offset="1" stop-color="#5b3df5"/>
        </linearGradient>
      </defs>
      <rect x="4" y="4" width="120" height="120" rx="28" fill="url(#g)"/>
      <text x="64" y="80" font-family="Inter, Noto Sans, sans-serif" font-size="44" font-weight="700"
            fill="#ffffff" text-anchor="middle">DSH</text>
    </svg>
  '';

  desktopItem = writeText "dsh-desktop.desktop" ''
    [Desktop Entry]
    Type=Application
    Name=DSH
    Name[zh_CN]=DSH
    Comment=DeepSeek Harness (Firefox app window)
    Comment[zh_CN]=DeepSeek Harness 桌面入口（独立窗口）
    Exec=dsh-desktop
    Icon=dsh
    Terminal=false
    Categories=Development;Network;
    StartupWMClass=Navigator
    Actions=
    PrefersNonDefaultGPU=false
  '';

  profileSrc = stdenvNoCC.mkDerivation {
    pname = "dsh-launcher-profile";
    version = "1";
    dontUnpack = true;
    dontBuild = true;
    installPhase = ''
      runHook preInstall
      install -Dm644 ${userJs} "$out/user.js"
      install -Dm644 ${userChrome} "$out/chrome/userChrome.css"
      runHook postInstall
    '';
  };
in
stdenvNoCC.mkDerivation {
  pname = "dsh-launcher";
  version = "1.0.0";

  dontUnpack = true;
  dontBuild = true;

  nativeBuildInputs = [ makeWrapper ];

  installPhase = ''
    runHook preInstall
    install -Dm644 ${desktopItem} "$out/share/applications/dsh-desktop.desktop"
    install -Dm644 ${icon} "$out/share/icons/hicolor/scalable/apps/dsh.svg"
    install -d "$out/lib/dsh-launcher"
    cp -r ${profileSrc}/. "$out/lib/dsh-launcher/"
    # 脚本单独装成 755（源码文件在 store 里不保证有可执行位，makeWrapper 会拒绝包装）
    install -m755 ${./dsh-desktop.sh} "$out/lib/dsh-launcher/dsh-desktop.sh"
    makeWrapper "$out/lib/dsh-launcher/dsh-desktop.sh" "$out/bin/dsh-desktop" \
      --prefix PATH : ${
        lib.makeBinPath [
          curl
          systemd
          coreutils
          gnused
        ]
      } \
      --set DSH_LAUNCHER_PROFILE_SRC "$out/lib/dsh-launcher" \
      --set DSH_LAUNCHER_FIREFOX "${firefox}/bin/firefox" \
      --set DSH_LAUNCHER_URL "${url}" \
      --set DSH_LAUNCHER_PORT "${port}"
    runHook postInstall
  '';

  meta = {
    description = "Desktop launcher that opens the DeepSeek Harness Web GUI in a standalone Firefox app window";
    platforms = lib.platforms.linux;
    mainProgram = "dsh-desktop";
  };
}
