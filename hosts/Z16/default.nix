{
  imports = [
    ../common/default.nix
    ../../modules/hardware/profiles/z16.nix
    ./hardware-configuration.nix
    # OpenAmp is disabled for now (2026-12-19). Re-enable by restoring:
    # ./openamp.nix
  ];

  networking.hostName = "Z16";
}
