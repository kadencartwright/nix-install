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
  hardware.z16Power.enable = true;
  hardware.powerBench.enable = true;
  hardware.powerBench.policyHelper.enable = true;
}
