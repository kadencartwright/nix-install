# X1 Carbon Gen 12 (Core Ultra 7 165U) battery tuning. Imported only by the X1C
# profile. See docs/x1c-battery.md for the live measurements, EPP cliff analysis,
# feasibility assessment and rollback.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.hardware.x1cBattery;

  # The shared hypridle.conf (dotfiles input) uses pre-Lua `hyprctl dispatch dpms off`,
  # which Hyprland 0.57 rejects with a Lua syntax error, leaving the panel on and
  # hyprlock rendering at 60 Hz indefinitely while idle. Note that positional
  # `hl.dsp.dpms("on")` toggles DPMS in Hyprland 0.57.2; `{action="off"}` /
  # `{action="on"}` is the verified idempotent form.
  upstreamIdle = builtins.readFile "${inputs.dotfiles}/hyprland/hypridle.conf";
  fixedIdle = builtins.replaceStrings
    [ "hyprctl dispatch dpms off" "hyprctl dispatch dpms on" ]
    [
      "hyprctl dispatch 'hl.dsp.dpms({action=\"off\"})'"
      "hyprctl dispatch 'hl.dsp.dpms({action=\"on\"})'"
    ]
    upstreamIdle;
in
{
  options.hardware.x1cBattery = {
    batteryAwareBalanced = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Run UPower so power-profiles-daemon knows when the X1C is on battery and
        switches balanced from EPP balance_performance (128) to balance_power (192).

        Measured on this Core Ultra 7 165U (Meteor Lake): Intel HWP has a sharp
        hardware cliff between EPP 130 and 131. EPP 192 saves ~3.2-3.9 W on light
        workloads (bringing the isolated benchmark under 7.2 W), but slows single-
        thread CPU/UI bursts by 2.6-2.8x (failing the <= 1.10x AC latency gate and
        feeling nearly as sluggish as power-saver). Kept off by default so balanced
        on battery stays at EPP 128 (1.01-1.04x AC burst latency); opt in only when
        battery life on light reading matters more than burst responsiveness.
      '';
    };

    fixHypridleDpms = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Rewrite the shared dotfiles hypridle.conf for this host so DPMS off/on uses
        Hyprland 0.57's idempotent Lua syntax `hl.dsp.dpms({action="off"|"on"})`.
        Stops the locked panel and hyprlock 60 Hz redraw loop when idle (measured
        ~2.85 W psys / ~1.07 W package savings on B0, GPU RC6 86% -> 99.9%) with
        zero interactive responsiveness cost.
      '';
    };
  };

  config = lib.mkMerge [
    (lib.mkIf (cfg.batteryAwareBalanced || cfg.fixHypridleDpms) {
      assertions = [
        {
          assertion =
            config.services.power-profiles-daemon.enable
            && !config.services.tlp.enable
            && !config.services.auto-cpufreq.enable
            && !config.services.tuned.enable
            && config.powerManagement.cpuFreqGovernor == null;
          message = "x1cBattery: power-profiles-daemon must be the only CPU policy manager.";
        }
      ];
    })

    (lib.mkIf cfg.fixHypridleDpms {
      assertions = [
        {
          assertion =
            !(lib.hasInfix "dispatch dpms" fixedIdle)
            && lib.hasInfix ''hl.dsp.dpms({action="off"})'' fixedIdle
            && lib.hasInfix ''hl.dsp.dpms({action="on"})'' fixedIdle;
          message = "x1cBattery: the hypridle.conf DPMS rewrite no longer matches the dotfiles input.";
        }
      ];

      home-manager.users.k.xdg.configFile."hypr/hypridle.conf" = {
        source = lib.mkForce (pkgs.writeText "hypridle.conf" fixedIdle);
      };
    })

    (lib.mkIf cfg.batteryAwareBalanced {
      services.upower = {
        enable = true;
        # The EC already raises ACPI battery events; skip UPower's periodic polls.
        noPollBatteries = true;
        # No swap or hibernate on this host. Power off cleanly at the critical
        # level rather than attempting HybridSleep (the module default).
        criticalPowerAction = "PowerOff";
      };

      # upower.service is only D-Bus activated, and PPD watches it with
      # DO_NOT_AUTO_START, so start it at boot and before PPD.
      systemd.services.upower.wantedBy = [ "multi-user.target" ];
      systemd.services.power-profiles-daemon = {
        wants = [ "upower.service" ];
        after = [ "upower.service" ];
      };
    })
  ];
}
