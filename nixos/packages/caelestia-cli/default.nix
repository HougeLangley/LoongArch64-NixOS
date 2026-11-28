# caelestia-cli —— Caelestia 的控制脚本（Python：配色方案、壁纸、截图、锁屏等）
#
# 来源：github:caelestia-dots/cli 的 default.nix（rev ea4cc5e2，GPL-3.0），按 loongarch64 适配后 vendor。
# 与上游的差别（见 docs/07-caelestia-build.md §2）：
#   1. 源码改为 fetchFromGitHub 固定 rev + narHash；
#   2. 去掉 dart-sass 硬依赖：nixpkgs 的 dart-sass 是 x86_64/aarch64 预编译二进制，龙芯无包。
#      上游只在 apply_discord（给 Discord 生成主题）一处调用 `sass`，且该函数本就有异常保护；
#      这里加一行补丁：系统里没有 sass 时直接跳过 Discord 主题生成，其余功能不受影响。
#      这条改动值得反馈上游（见 docs/09）。
{
  lib,
  fetchFromGitHub,
  python3,
  installShellFiles,
  swappy,
  libnotify,
  slurp,
  wl-clipboard,
  cliphist,
  xdg-utils,
  grim,
  fuzzel,
  gpu-screen-recorder,
  ffmpeg,
  dconf,
  killall,
  caelestia-shell,
  withShell ? false,
  discordBin ? "discord",
  qtctStyle ? "Darkly",
}:
python3.pkgs.buildPythonApplication rec {
  pname = "caelestia-cli";
  version = "0-unstable-2026-11-28";

  src = fetchFromGitHub {
    owner = "caelestia-dots";
    repo = "cli";
    rev = "ea4cc5e28d54ee3c1a10ff0cf309d5e36c2a641f";
    hash = "sha256-WDW7qJRKnKSQJJZsjcM1zWsArTVYSiSXWn0swQ/7UTs=";
  };
  pyproject = true;

  build-system = with python3.pkgs; [
    hatch-vcs
    hatchling
  ];

  dependencies = with python3.pkgs; [
    materialyoucolor
    pillow
  ];

  pythonImportsCheck = [ "caelestia" ];

  nativeBuildInputs = [ installShellFiles ];
  propagatedBuildInputs =
    [
      swappy
      libnotify
      slurp
      wl-clipboard
      cliphist
      xdg-utils
      grim
      fuzzel
      gpu-screen-recorder
      ffmpeg
      dconf
      killall
    ]
    ++ lib.optional withShell caelestia-shell;

  # hatch-vcs 要求 PEP 440 版本串；Nix 风格的 "0-unstable-…" 它不接受（实测 Invalid version），
  # 所以给 Python 构建后端一个合法的占位版本，Nix 派生项的 version 仍用日期形式
  env.SETUPTOOLS_SCM_PRETEND_VERSION = "0.0.0";

  # 上游的 patchPhase：把 `qs -c caelestia` 换成本包的 caelestia-shell 可执行名等
  patchPhase = ''
      runHook prePatch

      substituteInPlace src/caelestia/subcommands/shell.py \
        --replace-fail '"qs", "-c", "caelestia"' '"caelestia-shell"'
      substituteInPlace src/caelestia/subcommands/screenshot.py \
        --replace-fail '"qs", "-c", "caelestia"' '"caelestia-shell"'

      substituteInPlace src/caelestia/subcommands/toggle.py \
        --replace-fail 'discord' ${discordBin} \
        --replace-fail '["todoist"]' '["todoist.desktop"]'

      substituteInPlace src/caelestia/data/templates/qtengine.json \
        --replace-fail 'Darkly' '${qtctStyle}'

      # 龙芯适配：没有 sass（dart-sass 无龙芯包）就跳过 Discord 主题编译
      substituteInPlace src/caelestia/utils/theme.py \
        --replace-fail 'def apply_discord(scss: str) -> None:' 'def apply_discord(scss: str) -> None:
          if shutil.which("sass") is None:
              return'

      runHook postPatch
    '';

  postInstall = "installShellCompletion completions/caelestia.fish";

  meta = {
    description = "The main control script for the Caelestia dotfiles";
    homepage = "https://github.com/caelestia-dots/cli";
    license = lib.licenses.gpl3Only;
    mainProgram = "caelestia";
    platforms = lib.platforms.linux;
  };
}
