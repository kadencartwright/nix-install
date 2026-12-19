# ThinkPad Z16 Gen 2 (Ryzen 9 PRO 7940HS, Radeon 780M + RX 6550M, 4K OLED)
# battery policy. Goal: 8 active hours (65 Wh full / 8 h ≈ 8.1 W average)
# without losing burst boost. See docs/z16-power.md for the evidence, the
# benchmark procedure and rollback.
#
# power-profiles-daemon remains the only CPU/platform power manager:
#   AC      -> performance (modules/hardware/power.nix, unchanged)
#   battery -> balanced: platform_profile=balanced, boost on,
#              min freq = lowest nonlinear, EPP=balance_power
# PPD 0.30 picks EPP balance_power over balance_performance only when UPower
# reports a discharging battery. UPower was not enabled before this module,
# so battery sessions ran at balance_performance. PPD power-saver is not used
# automatically, because on amd-pstate it disables boost (cpb=0).
{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.hardware.z16Power;

  # The shared hypridle.conf (dotfiles input) still uses the pre-Lua
  # `hyprctl dispatch dpms off`, which Hyprland 0.57's Lua config rejects, so
  # the panel was never switched off when idle. Rewrite it for this host only.
  upstreamIdle = builtins.readFile "${inputs.dotfiles}/hyprland/hypridle.conf";
  fixedIdle = builtins.replaceStrings
    [ "hyprctl dispatch dpms off" "hyprctl dispatch dpms on" ]
    [ "hyprctl dispatch 'hl.dsp.dpms(\"off\")'" "hyprctl dispatch 'hl.dsp.dpms(\"on\")'" ]
    upstreamIdle;
in
{
  options.hardware.z16Power.enable =
    lib.mkEnableOption "the ThinkPad Z16 Gen 2 battery and responsiveness policy";

  config = lib.mkIf cfg.enable {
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
            || config.hardware.system76.power-daemon.enable);
        message = "hardware.z16Power: power-profiles-daemon must be the only power manager (disable TLP, auto-cpufreq, tuned, system76).";
      }
      {
        assertion = !(lib.hasInfix "dispatch dpms" fixedIdle) && lib.hasInfix "hl.dsp.dpms(\"off\")" fixedIdle;
        message = "hardware.z16Power: the hypridle.conf DPMS rewrite no longer matches the dotfiles input.";
      }
    ];

    home-manager.users.k.xdg.configFile."hypr/hypridle.conf" = {
      source = lib.mkForce (pkgs.writeText "hypridle.conf" fixedIdle);
    };

    # Lets PPD see the battery state, which it needs to choose balance_power.
    # The Z16 has no swap, so UPower's default critical action (HybridSleep)
    # cannot work; shut down cleanly at 2% instead of losing power.
    services.upower = {
      enable = true;
      criticalPowerAction = "PowerOff";
    };
    # upower.service is only D-Bus activated, and PPD 0.30 connects to it with
    # G_DBUS_PROXY_FLAGS_DO_NOT_AUTO_START, so start it at boot, before PPD.
    systemd.services.upower.wantedBy = [ "multi-user.target" ];
    systemd.services.power-profiles-daemon = {
      wants = [ "upower.service" ];
      after = [ "upower.service" ];
    };

    # Keep the RX 6550M (1002:743f) runtime-suspended whenever the iGPU is
    # driving the display. This is amdgpu's default; the rule stops anything
    # else from pinning it on.
    services.udev.extraRules = ''
      ACTION=="add|bind", SUBSYSTEM=="pci", ATTR{vendor}=="0x1002", ATTR{device}=="0x743f", ATTR{power/control}="auto"
    '';
  };
}
