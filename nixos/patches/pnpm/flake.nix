{
  description = "pnpm for LoongArch64 (glibc) NixOS: the official @pnpm/exe.linux-loong64 native build, repacked for NixOS";

  inputs.nixpkgs.url = "github:loongson-community/nixpkgs/loong-master";

  outputs = { self, nixpkgs }:
    let
      systems = [ "loongarch64-linux" ];
      forAllSystems = nixpkgs.lib.genAttrs systems;
    in
    {
      packages = forAllSystems (system:
        rec {
          pnpm = nixpkgs.legacyPackages.${system}.callPackage ./package.nix { };
          default = pnpm;
        });

      checks = forAllSystems (system: {
        pnpm = self.packages.${system}.pnpm;
      });

      # For the main flake / system closure: `pnpm-loong64 = pkgs.callPackage ./patches/pnpm/package.nix {}`,
      # or `environment.systemPackages = [ (pkgs.callPackage ./patches/pnpm/package.nix {}) ]`.
      overlays.default = _final: prev: {
        pnpm-loong64 = prev.callPackage ./package.nix { };
      };
    };
}
