{ pkgs, pkgsUnstable }:

pkgs.writeShellApplication {
  name = "display-control";
  runtimeInputs = [
    pkgs.brightnessctl
    pkgs.coreutils
    pkgs.dbus
    pkgs.ddcutil
    pkgs.gawk
    pkgs.jq
    pkgs.socat
    pkgsUnstable.hyprland
  ];
  text = builtins.readFile ../scripts/display-control.sh;
}
