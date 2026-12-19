# X1 Carbon Gen 12 (Core Ultra 7 165U) battery tuning. Imported only by the X1C
# profile. See docs/x1c-battery.md for the evidence, trials and rollback.
{ config, lib, ... }:

let
  cfg = config.hardware.x1cBattery;
in
{
  options.hardware.x1cBattery.batteryAwareBalanced = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = ''
      Run UPower so power-profiles-daemon knows when the X1C is on battery.
      PPD 0.30's intel_pstate driver then uses EPP balance_power (EPB 8) for the
      balanced profile on battery instead of balance_performance (EPB 6), which it
      uses whenever UPower is absent. Turbo, the platform profile (DYTC balanced),
      the governor and max_perf_pct are unchanged, so short bursts still reach
      full turbo. AC/performance and manual power-saver behave as before.
    '';
  };

  config = lib.mkIf cfg.batteryAwareBalanced {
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
  };
}
