# Host-neutral battery + responsiveness trial tools. Not imported from common:
# each host profile that wants it imports this file and enables the options.
# See docs/power-bench.md.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.hardware.powerBench;
  src = ../../packages/power-bench;

  powerBench = pkgs.writeShellApplication {
    name = "power-bench";
    runtimeInputs = [ config.services.power-profiles-daemon.package ];
    text = ''exec ${lib.getExe pkgs.python3} ${src}/power_bench.py "$@"'';
  };

  uiBench = pkgs.writeShellApplication {
    name = "ui-bench";
    text = ''
      export PLAYWRIGHT=${pkgs.playwright-driver}
      export CHROMIUM="''${CHROMIUM:-${lib.getExe pkgs.chromium}}"
      exec ${lib.getExe pkgs.nodejs} ${src}/ui-bench.cjs "$@"
    '';
  };

  # Unattended runs: a headless wlroots compositor (cage) on the boot-VGA iGPU
  # render node, isolated from the user's (possibly locked) desktop session.
  uiBenchIsolated = pkgs.writeShellApplication {
    name = "ui-bench-isolated";
    runtimeInputs = [
      pkgs.cage
      pkgs.coreutils
      uiBench
    ];
    text = builtins.readFile (src + "/ui-bench-isolated.sh");
  };

  powerPolicy = pkgs.writeShellApplication {
    name = "power-policy";
    runtimeInputs = [
      pkgs.coreutils
      config.services.power-profiles-daemon.package
    ];
    text = builtins.readFile (src + "/power-policy.sh");
  };
in
{
  options.hardware.powerBench = {
    enable = lib.mkEnableOption "the power-bench / ui-bench trial tools for the primary user";
    policyHelper.enable = lib.mkEnableOption ''
      the root `power-policy` helper and a passwordless sudo rule for user k limited to it.
      It only writes validated EPP, platform_profile, turbo/boost and intel max_perf_pct
      values, transiently, and restores the saved values on `power-policy restore`'';
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      home-manager.users.k.home.packages = [
        powerBench
        uiBench
        uiBenchIsolated
      ];
    })

    (lib.mkIf cfg.policyHelper.enable {
      assertions = [
        {
          assertion = config.services.power-profiles-daemon.enable;
          message = "power-policy restores against power-profiles-daemon; enable it.";
        }
      ];
      environment.systemPackages = [ powerPolicy ];
      security.sudo.extraRules = [
        {
          users = [ "k" ];
          commands = [
            {
              command = "${lib.getExe powerPolicy}";
              options = [ "NOPASSWD" ];
            }
            {
              command = "/run/current-system/sw/bin/power-policy";
              options = [ "NOPASSWD" ];
            }
          ];
        }
      ];
    })
  ];
}
