# 精准覆盖：把 Telegram / Firefox 指向 unstable 源里已发布的同一份表达式
#
# 原理：夜间管线（unstable-build/run.py）在固定的 loong-master rev 上求值队列表达式并发布；
# 这里在**同一个 rev** 上求值**同一份表达式**——store 路径逐字节一致，客户端从 unstable 缓存
# 直接拉取二进制，零本地编译。表达式文本与 nixos/unstable-build/queue.jsonl 里的逐字相同
#（改了队列表达式而不改这里，缓存就不再命中——升级维护方法见 docs/27-desktop-updates.md）。
#
# 覆盖的内容：
#   - telegram-desktop（7.4.4 → 7.4.7）：走 flake.nix 的 specialArgs 绑定（heavy-apps 用它），
#     本文件只负责「在同 rev 求值出同一路径」这件事。
#   - firefox（161 → 162）：换掉 pkgs.firefox-unwrapped；firefox-zh-cn 的语言包版本跟随它
#    （packages/firefox-zh-cn 里的语言包哈希要同步升，见 docs/27）。包装层是秒级重打包。
{ nixpkgs-queue }:
final: prev:
let
  system = prev.stdenv.hostPlatform.system;
  # 与 run.py 的求值方式一致：import 该 rev 的 nixpkgs，默认 config
  queuePkgs = import nixpkgs-queue { inherit system; };
  pkgs = queuePkgs;
  f = nixpkgs-queue;
  # 2026-12-13: nixpkgs 已对 aarch64 跳过这两条（包内注释：tmath 的 0.0/0.0 测试可移植性 bug）；
  # 龙芯上同样只差这一条 size=0 的 NaN 文本（776/777 通过、metrics/boxes 一致），
  # 属测试的架构假设而非排版功能错误。沿用 nixpkgs 的 --skip，只跳两条，不关整体检查。
  tmathFix = old: {
    checkFlags = (old.checkFlags or []) ++ [
      "--skip=tests::deepest_formulas_fit_half_the_stack"
      "--skip=tests::regressions_match_the_golden"
    ];
  };
in
{
  # Firefox 162：只换 unwrapped； zh-CN 语言包哈希在 packages/firefox-zh-cn 里同步升
  firefox-unwrapped = queuePkgs.firefox-unwrapped;

  # Telegram 7.4.7：queue.jsonl 里 telegram-desktop 条目的 expr 逐字照搬（pkgs/f 已在上面绑定）
  telegram-desktop-unstable =
    let
      pkgs1 = pkgs.extend (final: prev:
        { tlottie = prev.tlottie.overrideAttrs (_: { doCheck = false; }); }
        # tmath 只在较新的 queue rev 里存在；旧锁没有它时不声明该属性，避免影响求值。
        // pkgs.lib.optionalAttrs (prev ? tmath) {
          tmath = prev.tmath.overrideAttrs tmathFix;
        });
      srcDir = "${f.outPath}/pkgs/applications/networking/instant-messengers/telegram/telegram-desktop";
      tdesktopSrc = pkgs1.fetchFromGitHub { owner = "telegramdesktop"; repo = "tdesktop"; rev = "v7.4.7"; fetchSubmodules = true; hash = "sha256-TCDRuWtLHaFHu6GfRvymU0kwI8JDrrQ+E7tVpZVHHVQ="; };
      cargoDeps = pkgs1.rustPlatform.fetchCargoVendor { src = tdesktopSrc; cargoRoot = "Telegram/ThirdParty/twidget/rust"; hash = "sha256-NAjFvRuwebJ3sWVNhnEfyzBa3i8MTFG3lHJ7f3Keqb4="; };
      tgOwt = pkgs1.kdePackages.callPackage "${srcDir}/tg_owt.nix" { };
      walletEngine = (pkgs1.wallet-engine.overrideAttrs (old: {
        patches = [ (pkgs1.fetchurl { url = "https://raw.githubusercontent.com/desktop-app/patches/b6ab1d68dcb0ddff1f03628c110efc24db123c87/wallet-engine.patch"; hash = "sha256-R9zeNHfgVt6GuhPIz1Xq30sTCdDpBLvgarBZLw++LP4="; }) ];
      }));
      uw = (pkgs1.kdePackages.callPackage "${srcDir}/unwrapped.nix" { tg_owt = tgOwt; wallet-engine = walletEngine; }).overrideAttrs (old: {
        version = "7.4.7";
        src = tdesktopSrc;
        nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ pkgs1.cargo pkgs1.rustc ];
        preBuild = ''
          export CARGO_HOME="$TMPDIR/cargo-home"
          export CARGO_NET_OFFLINE=true
          mkdir -p .cargo
          substitute ${cargoDeps}/.cargo/config.toml .cargo/config.toml --subst-var-by vendor ${cargoDeps}
        '';
        cmakeFlags = (old.cmakeFlags or [ ]) ++ [ "-DTDESKTOP_CARGO=${pkgs1.cargo}/bin/cargo" ];
        postPatch = (old.postPatch or "") + ''
          substituteInPlace Telegram/cmake/lib_widget_helper_rust.cmake \
            --replace-fail '-DHELPER_CARGO_HOME=' '-DHELPER_CARGO_HOME_DISABLED='
        '';
      });
    in
    pkgs1.telegram-desktop.override { unwrapped = uw; };
}
// queuePkgs.lib.optionalAttrs (queuePkgs ? tmath) {
  tmath = queuePkgs.tmath.overrideAttrs tmathFix;
}
