# Caelestia Shell 的 home-manager 模块（programs.caelestia）
#
# 来源：github:caelestia-dots/shell 的 nix/hm-module.nix（rev 77a7e1e7，GPL-3.0），逻辑原样 vendor。
# 唯一改动：上游通过 `importApply ./nix/hm-module.nix self` 从 flake 自身取默认包
# （self.packages.${system}.with-cli 与 self.inputs.caelestia-cli.packages...），
# 这里改为由调用方显式传入两个参数 { caelestia-shell, caelestia-cli }，因为我们的包来自
# 本仓库 packages/ 的 callPackage，不在 flake 的 packages 输出里。
#
# 用法（见 modules/home.nix）：imports = [ (import ./packages/caelestia-hm-module.nix { inherit caelestia-shell caelestia-cli; }) ];
# 注意：不要设置 programs.caelestia.settings —— shell.json 由 shell 自己写回（Human 避坑 #26）。
{
  caelestia-shell,
  caelestia-cli,
}:
{
  config,
  pkgs,
  lib,
  ...
}:
let
  cli-default = caelestia-cli;
  shell-default = caelestia-shell;

  cfg = config.programs.caelestia;
in
{
  imports = [
    (lib.mkRenamedOptionModule [ "programs" "caelestia" "environment" ] [
      "programs"
      "caelestia"
      "systemd"
      "environment"
    ])
  ];
  options = with lib; {
    programs.caelestia = {
      enable = mkEnableOption "Enable Caelestia shell";
      package = mkOption {
        type = types.package;
        default = shell-default;
        description = "The package of Caelestia shell";
      };
      systemd = {
        enable = mkOption {
          type = types.bool;
          default = true;
          description = "Enable the systemd service for Caelestia shell";
        };
        target = mkOption {
          type = types.str;
          description = ''
            The systemd target that will automatically start the Caelestia shell.
          '';
          default = config.wayland.systemd.target;
        };
        environment = mkOption {
          type = types.listOf types.str;
          description = "Extra Environment variables to pass to the Caelestia shell systemd service.";
          default = [ ];
          example = [
            "QT_QPA_PLATFORMTHEME=gtk3"
          ];
        };
      };
      settings = mkOption {
        type = types.attrsOf types.anything;
        default = { };
        description = "Caelestia shell settings";
      };
      extraConfig = mkOption {
        type = types.str;
        default = "";
        description = "Caelestia shell extra configs written to shell.json";
      };
      cli = {
        enable = mkEnableOption "Enable Caelestia CLI";
        package = mkOption {
          type = types.package;
          default = cli-default;
          description = "The package of Caelestia CLI"; # Doesn't override the shell's CLI, only change from home.packages
        };
        settings = mkOption {
          type = types.attrsOf types.anything;
          default = { };
          description = "Caelestia CLI settings";
        };
        extraConfig = mkOption {
          type = types.str;
          default = "";
          description = "Caelestia CLI extra configs written to cli.json";
        };
      };
    };
  };

  config =
    let
      cli = cfg.cli.package;
      shell = cfg.package;
    in
    lib.mkIf cfg.enable {
      systemd.user.services.caelestia = lib.mkIf cfg.systemd.enable {
        Unit = {
          Description = "Caelestia Shell Service";
          After = [ cfg.systemd.target ];
          PartOf = [ cfg.systemd.target ];
          X-Restart-Triggers = lib.mkIf (cfg.settings != { }) [
            "${config.xdg.configFile."caelestia/shell.json".source}"
          ];
        };

        Service = {
          Type = "exec";
          ExecStart = "${shell}/bin/caelestia-shell";
          Restart = "on-failure";
          RestartSec = "5s";
          TimeoutStopSec = "5s";
          Environment =
            [
              "QT_QPA_PLATFORM=wayland"
            ]
            ++ cfg.systemd.environment;

          Slice = "session.slice";
        };

        Install = {
          WantedBy = [ cfg.systemd.target ];
        };
      };

      xdg.configFile =
        let
          mkConfig =
            c:
            lib.pipe (
              if c.extraConfig != "" then c.extraConfig else "{}"
            ) [
              builtins.fromJSON
              (lib.recursiveUpdate c.settings)
              builtins.toJSON
            ];
          shouldGenerate = c: c.extraConfig != "" || c.settings != { };
        in
        {
          "caelestia/shell.json" = lib.mkIf (shouldGenerate cfg) {
            text = mkConfig cfg;
          };
          "caelestia/cli.json" = lib.mkIf (shouldGenerate cfg.cli) {
            text = mkConfig cfg.cli;
          };
        };

      home.packages = [ shell ] ++ lib.optional cfg.cli.enable cli;
    };
}
