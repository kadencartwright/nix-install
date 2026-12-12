{ pkgs, ... }:

{
  imports = [
    ../common/default.nix
    ../../modules/hardware/profiles/z16.nix
    ./hardware-configuration.nix
    ./openamp.nix
  ];

  networking.hostName = "Z16";
  environment.systemPackages = [ (pkgs.callPackage ../../packages/bf1943-reborn { }) ];
}
