# Proposal for loongson-community/nixpkgs: pkgs/development/tools/pnpm/default.nix
#
# Diff against loong-master (rev 0ff1aae797fc469769d26895ac2a393ba5a01e17):
#   - `stdenv` added to the argument list
#   - the "12" variant learns an `exeVersion`/`wrapperHash`/`exeHash` triple
#   - `callPnpmExe` (./generic-exe.nix) and a `callPnpm` that, on loongarch64-linux,
#     builds the official loong64 native binary instead of the Rust CLI from source
# Everything else is byte-identical to the original.
{
  lib,
  stdenv,
  callPackage,
}:
let
  inherit (lib) mapAttrs' nameValuePair;

  variants = {
    # 10.29.3 made a breaking change: https://github.com/pnpm/pnpm/issues/10601.
    # Pnpm packages that depend on electron builder must be upgraded to 26.8.2 or newer
    # otherwise a runtime error will occur when launching the application.
    "10_29_2" = {
      version = "10.29.2";
      hash = "sha256-hAL2daH0zJ1PJ7v6s1wtSi4dfrATHfA9rQlhnoZnTQw=";
      knownVulnerabilities = [
        "CVE-2026-48995"
        "CVE-2026-50014"
        "CVE-2026-50015"
        "CVE-2026-50016"
        "CVE-2026-50017"
        "CVE-2026-50573"
        "CVE-2026-55699"
        "CVE-2026-59194"
        "CVE-2026-59195"
        "CVE-2026-59196"
        "CVE-2026-82392"
        "CVE-2026-82393"
      ];
    };
    # 10.34.1 made a breaking change that causes
    # ERR_PNPM_MISSING_TARBALL_INTEGRITY error for some packages.
    "10_34_0" = {
      version = "10.34.0";
      hash = "sha256-WOFDJYhx31FYm2UcBiBdq+xIdmpdu6PCWZm2m1C+WY4=";
      knownVulnerabilities = [
        "CVE-2026-55487"
        "CVE-2026-55698"
        "CVE-2026-55180"
        "CVE-2026-55697"
        "CVE-2026-59194"
        "CVE-2026-59195"
        "CVE-2026-59196"
        "CVE-2026-82392"
        "CVE-2026-82393"
      ];
    };
    "10" = {
      version = "10.34.7";
      hash = "sha256-xyn2U44AXSNIiZEEZv0cTESv+wso6obZP8+IqhrvppQ=";
    };
    "11" = {
      version = "11.27.0";
      hash = "sha256-QKMlFaJVB/jyJt+74lOA4vBTlEwuzGTAwcuYtBy7ke8=";
    };
    "12" = {
      version = "12.9.0";
      srcHash = "sha256-lcs9nh9GIKfy5QYabUCj/pIpePAjLeeKBlu4UKm8zgM=";
      cargoHash = "sha256-Kyow1HuClzc8qBh1GUUaboOB28ut321hUNVSzctyKEE=";
      # webpki-root-certs 1.0.10 removes emSign ECC Root CA - G3.
      # rustls-webpki 0.103.16 blocks the revoked eMudhra intermediates.
      cargoPatches = [ ./12-bump-webpki.patch ];
      # loongarch64-linux only: the Rust CLI has no binary-cache build there, while upstream
      # ships a native loong64 (glibc) binary since 12.23.0 (pnpm/pnpm#14683). `callPnpm`
      # re-packs that one instead; see generic-exe.nix.
      exeVersion = "12.25.1";
      wrapperHash = "sha256-r74cj8OcgN9m1q6S+3RU70hJtROW29wNIf2cCWgNY2k=";
      exeHash = "sha256-Y3tFMYGlrqKKk3GFxtUz0NrDGyRtKa8b7HR9a8fslPo=";
    };
  };

  callPnpmNode =
    variant:
    callPackage ./generic.nix (
      variant
      // {
        #FIXME: remove this hack in a future version.
        nodejs = null; # Passing null to detect out-of-tree overrides
      }
    );

  callPnpmRust = callPackage ./generic-rust.nix;

  callPnpmExe = callPackage ./generic-exe.nix;

  callPnpm =
    variant:
    if variant ? cargoHash && stdenv.hostPlatform.isLoongArch64 && variant ? exeVersion then
      callPnpmExe {
        inherit (variant) wrapperHash exeHash;
        version = variant.exeVersion;
      }
    else if variant ? cargoHash then
      callPnpmRust variant
    else
      callPnpmNode variant;

  mkPnpm = versionSuffix: variant: nameValuePair "pnpm_${versionSuffix}" (callPnpm variant);
in
mapAttrs' mkPnpm variants
