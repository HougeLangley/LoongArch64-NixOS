# pnpm for LoongArch64 (glibc) NixOS, built from the official npm release artifacts.
#
# Why this exists (docs/16-pnpm.md):
# - pnpm >= 11 is no longer a plain Node.js program: the `pnpm` npm package is a thin wrapper whose
#   `package.json#bin` points at a *native* single-binary build (Node SEA style, Node + pnpm JS
#   bundled by pnpm's own CI) shipped as the optional dependency `@pnpm/exe.<os>-<arch>[-musl]`.
# - Since pnpm 12.23.0 (2026-11-22) upstream publishes `@pnpm/exe.linux-loong64` (glibc only),
#   and `pnpm@12.24.0+` lists it in optionalDependencies — so `npm install -g pnpm` on a LoongArch64
#   Linux with glibc fetches a real loong64 binary (no porting needed).
# - That binary is linked against a foreign glibc (`/lib64/ld-linux-loongarch-lp64d.so.1`,
#   libgcc_s.so.1, libm.so.6, libc.so.6; needs GLIBC_2.36 or newer) and NixOS has no /lib64,
#   so it cannot exec as-is. This derivation re-packs it exactly as npm would have laid it out
#   and rewrites the interpreter/RUNPATH to the nixpkgs glibc + libgcc — the same thing
#   autoPatchelfHook does for other prebuilt binaries.
# - nixpkgs' own `pnpm` (pkgs/development/tools/pnpm/generic-rust.nix, 12.9.0 on loong-master)
#   builds pnpm's Rust launcher from source with aws-lc + sqlite, which does not have a
#   loongarch64 binary-cache build and is far heavier than needed; `pnpm_10` is the last pure-JS
#   release and needs Node on PATH at run time.
#
# Consumer-facing layout (identical to `npm install -g --prefix $out pnpm@${version}`):
#   $out/bin/{pnpm,pn,pnpx,pnx} -> ../lib/node_modules/pnpm/<name>
#   $out/lib/node_modules/pnpm/            the `pnpm` npm package (wrapper + dist/ payload)
#   $out/lib/node_modules/pnpm/node_modules/@pnpm/exe.linux-loong64/pnpm   the loong64 binary
#   $out/lib/node_modules/pnpm/{pnpm,pn,pnpx,pnx}                           hard links to that binary
#
# Maintenance: bump `version` + the two `hash` values (see update.sh in this directory), run
# `nix build` in this directory, then `nix run .#pnpm -- --version`.
{
  lib,
  stdenv,
  fetchurl,
  patchelf,
  glibc,
  libgcc,
}:

let
  version = "12.25.1";
  # `pnpm` npm package: wrapper scripts + dist/node_modules payload (get-pnpm, node-gyp, ...)
  # (registry.npmjs.org; behind the GFW swap in https://registry.npmmirror.com — same tarballs.)
  pnpmWrapper = fetchurl {
    url = "https://registry.npmjs.org/pnpm/-/pnpm-${version}.tgz";
    hash = "sha256-r74cj8OcgN9m1q6S+3RU70hJtROW29wNIf2cCWgNY2k=";
  };
  # The platform package pnpm's optionalDependencies select on linux/loong64/glibc.
  # Only a glibc build is released for loong64 (no `-musl`), so this derivation is
  # glibc-only by construction.
  pnpmExe = fetchurl {
    url = "https://registry.npmjs.org/@pnpm/exe.linux-loong64/-/exe.linux-loong64-${version}.tgz";
    hash = "sha256-Y3tFMYGlrqKKk3GFxtUz0NrDGyRtKa8b7HR9a8fslPo=";
  };
in
stdenv.mkDerivation (finalAttrs: {
  pname = "pnpm";
  inherit version;

  # Both tarballs are unpacked explicitly in installPhase (npm's layout, see header);
  # nothing for the generic unpack phase to do.
  src = null;
  dontUnpack = true;

  nativeBuildInputs = [ patchelf ];
  # RUNPATH targets for the prebuilt binary: libgcc_s.so.1 (libgcc), libm.so.6 + libc.so.6 (glibc).
  buildInputs = [
    glibc
    libgcc
  ];

  dontConfigure = true;
  dontBuild = true;
  # Keep the upstream binary byte-for-byte except for the ELF interpreter/RUNPATH patchelf rewrites;
  # it is a Node single-executable (the JS payload lives in a section strip has no business with),
  # and it is already built with -s upstream.
  dontStrip = true;

  installPhase = ''
    runHook preInstall

    pkg="$out/lib/node_modules/pnpm"
    exeDir="$pkg/node_modules/@pnpm/exe.linux-loong64"

    mkdir -p "$out/bin" "$pkg" "$exeDir"
    tar -xzf "${pnpmWrapper}" --strip-components=1 -C "$pkg"
    tar -xzf "${pnpmExe}" --strip-components=1 -C "$exeDir"

    # Repack the native binary for NixOS: nixpkgs glibc loader + RUNPATH (see header).
    exe="$exeDir/pnpm"
    interpreter="$(cat "$NIX_CC/nix-support/dynamic-linker")"
    runpath="${lib.makeLibraryPath finalAttrs.buildInputs}"
    patchelf --set-interpreter "$interpreter" --set-rpath "$runpath" "$exe"
    patchelf --print-interpreter "$exe" | grep -q "^/nix/store/" \
      || { echo "patchelf did not set a nix interpreter" >&2; exit 1; }

    # install.js (pnpm's preinstall) links the binary over the placeholder bin scripts; do the same
    # (-f: the wrapper package ships shebang-less `sh` placeholders under these very names).
    for name in pnpm pn pnpx pnx; do
      ln -f "$exe" "$pkg/$name"
      ln -s "../lib/node_modules/pnpm/$name" "$out/bin/$name"
    done

    runHook postInstall
  '';

  # Run the binary once in the build sandbox: proves the interpreter/RUNPATH are complete.
  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    "$out/bin/pnpm" --version | grep -qx "${version}" \
      || { echo "pnpm --version did not print ${version}" >&2; exit 1; }
    runHook postInstallCheck
  '';

  passthru = {
    # Consumers that need the raw upstream tarballs (e.g. to mirror or re-verify).
    inherit pnpmWrapper pnpmExe;
    # `packageManager`-style identifier, handy for pnpm's own version checks.
    packageManager = "pnpm@${version}";
  };

  meta = {
    description = "Fast, disk space efficient package manager for JavaScript (official loong64 native build, repacked for NixOS)";
    homepage = "https://pnpm.io/";
    changelog = "https://github.com/pnpm/pnpm/releases/tag/v${version}";
    license = lib.licenses.mit;
    mainProgram = "pnpm";
    platforms = [ "loongarch64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
})
