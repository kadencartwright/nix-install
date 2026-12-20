{ inputs, lib, ... }:

{
  imports = [
    inputs.nixos-hardware.nixosModules.lenovo-thinkpad-z
    inputs.nixos-hardware.nixosModules.common-cpu-amd
    inputs.nixos-hardware.nixosModules.common-cpu-amd-pstate
    inputs.nixos-hardware.nixosModules.common-gpu-amd
    ../power-bench.nix
    ../z16-power.nix
  ];

  hardware.enableRedistributableFirmware = true;
  hardware.cpu.amd.updateMicrocode = lib.mkDefault true;
  hardware.graphics.enable = true;

  services.power-profiles-daemon.autoSwitchOnPowerSource.enable = true;
  hardware.batteryCare.enable = true;

  # Battery and responsiveness policy + shared benchmark harness (docs/z16-power.md).
  # Live trials rejected balance_power (B1, 1.14-1.18x AC burst p95) against the
  # <= 1.10x sluggishness gate for only ~0.62-0.78 W saved; keep batteryAwareBalanced
  # off so stock PPD balanced stays on balance_performance (B0, 1.04-1.05x AC).
  hardware.z16Power.enable = true;
  hardware.z16Power.batteryAwareBalanced = false;
  hardware.powerBench.enable = true;
  hardware.powerBench.policyHelper.enable = true;
}
