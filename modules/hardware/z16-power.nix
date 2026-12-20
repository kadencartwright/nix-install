# ThinkPad Z16 Gen 2 (Ryzen 9 PRO 7940HS, Radeon 780M + RX 6550M, 4K OLED)
# battery and responsiveness policy. See docs/z16-power.md for the live
# measurements, policy comparison, feasibility analysis, and rollback.
#
# power-profiles-daemon remains the only CPU/platform power manager:
#   AC      -> performance (modules/hardware/power.nix, unchanged)
#   battery -> balanced: platform_profile=balanced, boost on,
#              min freq = lowest nonlinear, EPP=balance_performance (default)
#              or EPP=balance_power if batteryAwareBalanced is explicitly enabled.
#
# Live force-discharge trials (8-min matrix + DPMS-on RAPL/burst probe) showed
# that enabling UPower so PPD picks EPP=balance_power (B1) saves ~0.62-0.78 W
# but slows CPU+layout UI bursts by 1.14-1.18x AC (failing the <= 1.10x gate),
# while stock balanced/balance_performance (B0) stays at 1.04-1.05x AC. Keep
# batteryAwareBalanced off by default and ship the verified zero-regression wins:
# idempotent Hyprland 0.57 hypridle DPMS, dGPU runtime-PM udev pin, single-
# manager assertions, and OpenAmp removed from hosts/Z16.
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.hardware.z16Power;

  # Suspend only when running on battery so docked/AC sessions (builds, SSH)
  # stay awake while unplugged idle sessions enter s2idle after 20 minutes.
  suspendOnBattery = pkgs.writeShellScript "z16-suspend-on-battery" ''
    set -eu
    for supply in /sys/class/power_supply/*; do
      [ -r "$supply/type" ] && [ -r "$supply/online" ] || continue
      IFS= read -r type < "$supply/type"
      case "$type" in
        Mains|USB*|Wireless)
          IFS= read -r online < "$supply/online"
          if [ "$online" = 1 ]; then
            exit 0
          fi
          ;;
      esac
    done
    exec ${lib.getExe' pkgs.systemd "systemctl"} suspend
  '';

  # The shared hypridle.conf (dotfiles input) uses pre-Lua
  # `hyprctl dispatch dpms off|on`, which Hyprland 0.57 rejects, leaving the
  # OLED panel on indefinitely when idle. Positional `hl.dsp.dpms("on")` /
  # `("off")` toggles dpmsStatus on every call in Hyprland 0.57.2; the table
  # form `{action="off"}` / `{action="on"}` is verified idempotent on this host.
  # Also tighten DPMS off from 600s to 330s (30s after the 300s lock) and
  # enable battery-only s2idle suspend at 1200s (20 min).
  upstreamIdle = builtins.readFile "${inputs.dotfiles}/hyprland/hypridle.conf";
  fixedIdle =
    (builtins.replaceStrings
      [
        "timeout = 600"
        "hyprctl dispatch dpms off"
        "hyprctl dispatch dpms on"
      ]
      [
        "timeout = 330"
        "hyprctl dispatch 'hl.dsp.dpms({action=\"off\"})'"
        "hyprctl dispatch 'hl.dsp.dpms({action=\"on\"})'"
      ]
      upstreamIdle)
    + ''

      # Suspend after 20 min idle only when running on battery.
      listener {
          timeout = 1200
          on-timeout = ${suspendOnBattery}
      }
    '';
in
{
  options.hardware.z16Power = {
    enable = lib.mkEnableOption "the ThinkPad Z16 Gen 2 battery and responsiveness policy";

    quietFan = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Run thinkfan on the ThinkPad Z16 Gen 2 so the fan stays off (0 RPM)
        below 50 °C instead of spinning at ~2980 RPM at 35–40 °C under the
        balanced firmware profile (~0.8 W saved at light/idle load with zero
        CPU responsiveness cost). Hands full control back to ThinkPad EC
        `level auto` above 80 °C. Monitors only k10temp and thinkpad hwmon
        sensors, never the suspended RX 6550M dGPU. Takes effect once
        thinkpad_acpi loads with fan_control=1 (next reboot).
      '';
    };

    batteryAwareBalanced = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Run UPower (with criticalPowerAction = "PowerOff", since Z16 has no swap)
        so power-profiles-daemon 0.30 switches balanced on battery from EPP
        balance_performance (128) to balance_power (192).

        Measured on this Ryzen 9 PRO 7940HS: balance_power saves ~0.62-0.78 W
        (~20-25 min runtime) over balance_performance, but slows UI burst p95
        to 1.14-1.18x AC (failing the <= 1.10x responsiveness gate; B0 stays at
        1.04-1.05x AC). Disabled by default; opt in if the small battery gain
        outweighs the burst slowdown.
      '';
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        assertions = [
          {
            assertion = config.services.power-profiles-daemon.enable;
            message = "hardware.z16Power relies on power-profiles-daemon.";
          }
          {
            assertion =
              !(config.services.tlp.enable
                || config.services.auto-cpufreq.enable
                || config.services.tuned.enable
                || config.services.system76-scheduler.enable
                || config.hardware.system76.power-daemon.enable)
              && config.powerManagement.cpuFreqGovernor == null;
            message = "hardware.z16Power: power-profiles-daemon must be the only power manager (disable TLP, auto-cpufreq, tuned, system76, fixed cpuFreqGovernor).";
          }
          {
            assertion =
              let
                idlePlain = builtins.unsafeDiscardStringContext fixedIdle;
              in
              !(lib.hasInfix "dispatch dpms" idlePlain)
              && !(lib.hasInfix "timeout = 600" idlePlain)
              && lib.hasInfix "timeout = 330" idlePlain
              && lib.hasInfix ''hl.dsp.dpms({action="off"})'' idlePlain
              && lib.hasInfix ''hl.dsp.dpms({action="on"})'' idlePlain
              && lib.hasInfix "z16-suspend-on-battery" idlePlain;
            message = "hardware.z16Power: the hypridle.conf DPMS/timeout rewrite no longer matches the dotfiles input.";
          }
        ];

        home-manager.users.k.xdg.configFile."hypr/hypridle.conf" = {
          source = lib.mkForce (pkgs.writeText "hypridle.conf" fixedIdle);
        };

        # Keep the RX 6550M (1002:743f) runtime-suspended whenever the iGPU is
        # driving the display. This is amdgpu's default; the rule stops anything
        # else from pinning it on.
        services.udev.extraRules = ''
          ACTION=="add|bind", SUBSYSTEM=="pci", ATTR{vendor}=="0x1002", ATTR{device}=="0x743f", ATTR{power/control}="auto"
        '';
      }

      (lib.mkIf cfg.quietFan {
        # Keep the Z16 fan at 0 RPM below 50 °C (balanced EC firmware spins at
        # ~2980 RPM even at 35–40 °C, costing ~0.8 W), stepping smoothly up and
        # handing full control back to EC auto above 80 °C.
        services.thinkfan = {
          enable = true;
          extraArgs = [
            "-s"
            "5"
          ];
          sensors = [
            {
              type = "hwmon";
              query = "/sys/class/hwmon";
              name = "k10temp";
              indices = [ 1 ];
            }
            {
              type = "hwmon";
              query = "/sys/class/hwmon";
              name = "thinkpad";
              indices = [
                1
                3
                6
                7
              ];
            }
          ];
          fans = [
            {
              type = "tpacpi";
              query = "/proc/acpi/ibm/fan";
            }
          ];
          levels = [
            [ 0 0 50 ]
            [ 1 44 58 ]
            [ 2 52 65 ]
            [ 3 58 72 ]
            [ 5 66 78 ]
            [ 7 72 85 ]
            [ "level auto" 80 32767 ]
          ];
        };
      })

      (lib.mkIf cfg.batteryAwareBalanced {
        # Lets PPD see the battery state, which it needs to choose balance_power.
        # The Z16 has no swap, so UPower's default critical action (HybridSleep)
        # cannot work; shut down cleanly at 2% instead of losing power.
        services.upower = {
          enable = true;
          noPollBatteries = true;
          criticalPowerAction = "PowerOff";
        };
        # upower.service is only D-Bus activated, and PPD 0.30 connects to it with
        # G_DBUS_PROXY_FLAGS_DO_NOT_AUTO_START, so start it at boot, before PPD.
        systemd.services.upower.wantedBy = [ "multi-user.target" ];
        systemd.services.power-profiles-daemon = {
          wants = [ "upower.service" ];
          after = [ "upower.service" ];
        };
      })
    ]
  );
}
