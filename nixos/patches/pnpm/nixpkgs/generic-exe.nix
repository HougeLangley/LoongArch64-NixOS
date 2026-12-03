# Proposal for loongson-community/nixpkgs: pkgs/development/tools/pnpm/generic-exe.nix
#
# pnpm >= 12 ships only a native single-binary build (`@pnpm/exe.<os>-<arch>`), and since
# pnpm 12.23.0 (pnpm/pnpm#14683, merged 2026-11-19) that includes `linux-loong64` (glibc).
# On loongarch64 the existing `generic-rust.nix` has no binary-cache build and compiles the
# Rust CLI (aws-lc, sqlite, embedded Node) from source; this builder instead re-packs the
# official loong64 binary exactly as npm would have laid it out, and rewrites its
# interpreter/RUNPATH to nixpkgs glibc + libgcc (what autoPatchelfHook does for other
# prebuilt binaries). Only the loongarch64-linux/glibc platform is produced.
#
# `meta.sourceProvenance` (lib.sourceTypes.binaryNativeCode) is declared on purpose; use it where the alternative is
# "no pnpm at all" (no Hydra/binary cache for the Rust build on this port).
{
  lib,
  stdenv,
  fetchurl,
  patchelf,
  glibc,
  libgcc,
  testers,

  version,
  wrapperHash,
  exeHash,
}:

stdenv.mkDerivation (finalAttrs: {
  pname = "pnpm";
  inherit version;

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  dontStrip = true;

  nativeBuildInputs = [ patchelf ];
  buildInputs = [
    glibc
    libgcc
  ];

  installPhase = ''
    runHook preInstall
    pkg="$out/lib/node_modules/pnpm"
    exeDir="$pkg/node_modules/@pnpm/exe.linux-loong64"
    mkdir -p "$out/bin" "$pkg" "$exeDir"
    tar -xzf ${fetchurl {
      url = "https://registry.npmjs.org/pnpm/-/pnpm-${finalAttrs.version}.tgz";
      hash = wrapperHash;
    }} --strip-components=1 -C "$pkg"
    tar -xzf ${fetchurl {
      url = "https://registry.npmjs.org/@pnpm/exe.linux-loong64/-/exe.linux-loong64-${finalAttrs.version}.tgz";
      hash = exeHash;
    }} --strip-components=1 -C "$exeDir"
    interpreter="$(cat "$NIX_CC/nix-support/dynamic-linker")"
    runpath="${lib.makeLibraryPath finalAttrs.buildInputs}"
    patchelf --set-interpreter "$interpreter" --set-rpath "$runpath" "$exeDir/pnpm"
    for name in pnpm pn pnpx pnx; do
      ln -f "$exeDir/pnpm" "$pkg/$name"
      ln -s "../lib/node_modules/pnpm/$name" "$out/bin/$name"
    done
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    "$out/bin/pnpm" --version | grep -qx "${finalAttrs.version}"
    runHook postInstallCheck
  '';

  passthru.tests.version = testers.testVersion { package = finalAttrs.finalPackage; };

  meta = {
    description = "Fast, disk space efficient package manager for JavaScript (official loong64 native build, repacked for NixOS)";
    homepage = "https://pnpm.io/";
    changelog = "https://github.com/pnpm/pnpm/releases/tag/v${finalAttrs.version}";
    license = lib.licenses.mit;
    mainProgram = "pnpm";
    platforms = [ "loongarch64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
